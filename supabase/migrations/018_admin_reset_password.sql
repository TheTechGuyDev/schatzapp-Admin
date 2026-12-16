-- 018: Super Admin can set a temporary password for any admin/staff member.
-- Needed because MFA-enrolled admins cannot complete the email reset link
-- (it requires an AAL2 session), and some inboxes pre-open the one-time link.
-- The member signs in with the temp password, passes MFA, then is forced to
-- set a new password.

create extension if not exists pgcrypto with schema extensions;

-- Flag that forces a password change on the member's next (AAL2) sign-in.
alter table public.admin_users
  add column if not exists must_change_password boolean not null default false;

-- Super Admin sets a temporary password for another admin/staff member.
create or replace function public.admin_reset_member_password(
  p_user uuid,
  p_temp text,
  p_reason text
) returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  a record;
begin
  if not public.admin_is_super() then
    raise exception 'Only a Super Admin can reset passwords.'
      using errcode = '42501';
  end if;
  perform public.admin_need_reason(p_reason);
  if p_user = auth.uid() then
    raise exception 'Use your own profile to change your own password.'
      using errcode = '42501';
  end if;
  if p_temp is null or length(p_temp) < 8 then
    raise exception 'Temporary password must be at least 8 characters.'
      using errcode = '22023';
  end if;

  select a2.*, r.name as role_name into a
    from public.admin_users a2
    join public.admin_roles r on r.id = a2.role_id
   where a2.user_id = p_user;
  if a.user_id is null then
    raise exception 'Admin not found' using errcode = 'P0002';
  end if;

  -- Set the password (GoTrue verifies this bcrypt hash) and confirm the email.
  update auth.users
     set encrypted_password = extensions.crypt(p_temp, extensions.gen_salt('bf')),
         email_confirmed_at = coalesce(email_confirmed_at, now()),
         updated_at = now()
   where id = p_user;

  -- Force a fresh sign-in with the temp password.
  delete from auth.sessions where user_id = p_user;
  delete from auth.refresh_tokens where user_id = p_user;

  -- Make them choose a new password after they sign in and pass MFA.
  update public.admin_users
     set must_change_password = true
   where user_id = p_user;

  perform public.admin_log(
    'Reset Admin Password', 'Roles & Permissions',
    'Set a temporary password for ' || a.full_name || ' (' || a.role_name || ')',
    p_reason, null, null, p_user);
end $function$;

grant execute on function public.admin_reset_member_password(uuid, text, text)
  to authenticated;

-- A member clears their own flag after setting a new password.
create or replace function public.admin_clear_must_change()
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  update public.admin_users
     set must_change_password = false
   where user_id = auth.uid();
end $function$;

grant execute on function public.admin_clear_must_change() to authenticated;

-- Expose the flag through admin_me so the app can force the change.
create or replace function public.admin_me()
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  s record;
  perms text[];
begin
  select * into s from public.admin_self() limit 1;
  if s.user_id is null or s.status = 'disabled' then
    return jsonb_build_object('is_admin', false);
  end if;
  if public.admin_aal2() then
    if s.is_super then
      select array_agg(key order by sort) into perms from public.admin_permissions;
    else
      select array_agg(permission_key) into perms
        from public.admin_role_permissions where role_id = s.role_id;
    end if;
    update public.admin_users
       set last_active_at = now(),
           status = case when status = 'invited' then 'active' else status end
     where user_id = s.user_id;
  end if;
  return jsonb_build_object(
    'is_admin', true,
    'mfa', public.admin_aal2(),
    'user_id', s.user_id,
    'full_name', s.full_name,
    'email', s.email,
    'status', s.status,
    'role_key', s.role_key,
    'role_name', s.role_name,
    'is_super', s.is_super,
    'must_change_password',
      coalesce((select must_change_password from public.admin_users
                 where user_id = s.user_id), false),
    'permissions', coalesce(to_jsonb(perms), '[]'::jsonb));
end $function$;
