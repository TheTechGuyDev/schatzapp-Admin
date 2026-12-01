-- 014: the admin-users Edge Function (service role) must read roles and admin
-- accounts. Without SELECT, every role looked invalid ("Super Admin cannot be
-- invited") and the Super Admin check on reset_mfa silently returned false.
grant select on public.admin_roles to service_role;
grant select on public.admin_users to service_role;
