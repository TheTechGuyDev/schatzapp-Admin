-- =============================================================================
-- SchatzApp Admin Panel · Migration 002 · Up to two initial Super Admins
--
-- The client's rule: dual approval applies once there are MORE THAN TWO Super
-- Admins. So the first two Super Admins (developer + client) can be set up
-- from the SQL Editor; the third and later need the dual-approval process.
-- Still not callable from the app (only the project owner can run it).
-- =============================================================================
create or replace function public.admin_bootstrap_super(p_email text, p_name text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid;
  rid uuid;
  supers int;
begin
  select count(*) into supers
    from public.admin_users a join public.admin_roles r on r.id = a.role_id
   where r.is_super and a.status <> 'disabled';
  if supers >= 2 then
    raise exception 'There are already 2 Super Admins. A third one needs the '
      'dual-approval process.';
  end if;
  select id into uid from auth.users where lower(email) = lower(p_email);
  if uid is null then
    raise exception 'No Auth user with email %. Create it first in '
      'Authentication > Users.', p_email;
  end if;
  select id into rid from public.admin_roles where key = 'super_admin';
  perform set_config('schatz.allow_super_change', 'on', true);
  insert into public.admin_users(user_id, email, full_name, role_id, status)
  values (uid, lower(p_email), p_name, rid, 'invited')
  on conflict (user_id) do update set role_id = rid, full_name = p_name;
  insert into public.admin_audit_log(admin_id, admin_name, admin_role, action,
    module, description, reason, target_user)
  values (null, 'System', 'Setup', 'Set Up Super Admin',
    'Roles & Permissions', p_name || ' (' || lower(p_email) || ')',
    'Initial Super Admin ' || (supers + 1) || ' of 2, set up from the SQL Editor',
    uid);
  return 'Super Admin ready: ' || p_name;
end $$;

revoke execute on function public.admin_bootstrap_super(text, text)
  from public, anon, authenticated;

select 'ok' as result;
