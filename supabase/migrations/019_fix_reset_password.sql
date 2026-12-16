-- 019: fix "operator does not exist: character varying = uuid" when a
-- Super Admin sets a temporary password. auth.refresh_tokens.user_id is a
-- text column, so the user id is compared as text.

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
  -- auth.refresh_tokens.user_id is text, not uuid.
  delete from auth.refresh_tokens where user_id = p_user::text;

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
