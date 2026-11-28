-- =============================================================================
-- SchatzApp Admin Panel · Migration 001 · Admin accounts, roles, permissions
-- and the tamper-resistant audit log.
--
-- Safe for the mobile app: only NEW tables/functions prefixed "admin_" are
-- created. No existing table is changed. Safe to run more than once.
--
-- Security model
--  * Admins are Supabase Auth users (email + password) with a row in
--    admin_users. App users (phone login) are never admins by default.
--  * Every admin call needs MFA: the JWT must be "aal2" (authenticator code).
--  * Tables have RLS on and NO write policies. All changes go through the
--    SECURITY DEFINER functions below, which check permissions first.
--  * Super Admin can never be given through a normal role change (trigger).
--  * The audit log is append-only and hash-chained; UPDATE/DELETE are blocked
--    for everyone, including the service role.
-- =============================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------------
create table if not exists public.admin_permissions (
  key        text primary key,
  grp        text not null,
  label      text not null,
  sensitive  boolean not null default false,
  sort       int not null default 0
);

create table if not exists public.admin_roles (
  id          uuid primary key default gen_random_uuid(),
  key         text not null unique,
  name        text not null,
  description text not null default '',
  is_system   boolean not null default false,
  is_super    boolean not null default false,
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create table if not exists public.admin_role_permissions (
  role_id        uuid not null references public.admin_roles(id) on delete cascade,
  permission_key text not null references public.admin_permissions(key) on delete cascade,
  primary key (role_id, permission_key)
);

create table if not exists public.admin_users (
  user_id        uuid primary key references auth.users(id) on delete restrict,
  email          text not null,
  full_name      text not null,
  role_id        uuid not null references public.admin_roles(id),
  status         text not null default 'invited'
                 check (status in ('invited', 'active', 'disabled')),
  invited_by     uuid references auth.users(id),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  last_active_at timestamptz
);
create index if not exists admin_users_role_idx on public.admin_users(role_id);

create table if not exists public.admin_audit_log (
  id            bigint generated always as identity primary key,
  created_at    timestamptz not null default now(),
  admin_id      uuid,
  admin_name    text,
  admin_role    text,
  action        text not null,
  module        text not null,
  status        text not null default 'success'
                check (status in ('success', 'failed', 'pending', 'info')),
  description   text,
  reason        text,
  old_value     jsonb,
  new_value     jsonb,
  target_user   uuid,
  target_ref    text,
  ip            text,
  user_agent    text,
  prev_hash     text,
  hash          text
);
create index if not exists admin_audit_created_idx on public.admin_audit_log(created_at desc);
create index if not exists admin_audit_admin_idx   on public.admin_audit_log(admin_id);
create index if not exists admin_audit_module_idx  on public.admin_audit_log(module);
create index if not exists admin_audit_target_idx  on public.admin_audit_log(target_user);

-- ---------------------------------------------------------------------------
-- 2. Audit log: hash chain + append-only
-- ---------------------------------------------------------------------------
create or replace function public.admin_audit_chain()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  last_hash text;
begin
  perform pg_advisory_xact_lock(hashtext('admin_audit_chain'));
  select hash into last_hash from public.admin_audit_log
   order by id desc limit 1;
  new.created_at := now();
  new.prev_hash := coalesce(last_hash, 'GENESIS');
  new.hash := encode(extensions.digest(
    new.prev_hash || '|' || new.created_at::text || '|' ||
    coalesce(new.admin_id::text, '') || '|' || new.action || '|' ||
    new.module || '|' || new.status || '|' ||
    coalesce(new.description, '') || '|' || coalesce(new.reason, '') || '|' ||
    coalesce(new.old_value::text, '') || '|' ||
    coalesce(new.new_value::text, '') || '|' ||
    coalesce(new.target_user::text, '') || '|' ||
    coalesce(new.target_ref, ''),
    'sha256'), 'hex');
  return new;
end $$;

drop trigger if exists trg_admin_audit_chain on public.admin_audit_log;
create trigger trg_admin_audit_chain
  before insert on public.admin_audit_log
  for each row execute function public.admin_audit_chain();

create or replace function public.admin_audit_immutable()
returns trigger
language plpgsql
as $$
begin
  raise exception 'Audit log entries cannot be changed or deleted'
    using errcode = '42501';
end $$;

drop trigger if exists trg_admin_audit_immutable on public.admin_audit_log;
create trigger trg_admin_audit_immutable
  before update or delete on public.admin_audit_log
  for each row execute function public.admin_audit_immutable();

drop trigger if exists trg_admin_audit_no_truncate on public.admin_audit_log;
create trigger trg_admin_audit_no_truncate
  before truncate on public.admin_audit_log
  for each statement execute function public.admin_audit_immutable();

-- ---------------------------------------------------------------------------
-- 3. Helpers
-- ---------------------------------------------------------------------------

-- Request IP and browser, from the API gateway headers.
create or replace function public.admin_request_meta()
returns table (ip text, user_agent text)
language sql
stable
as $$
  select
    split_part(coalesce(
      (current_setting('request.headers', true)::json ->> 'x-forwarded-for'),
      (current_setting('request.headers', true)::json ->> 'cf-connecting-ip'),
      ''), ',', 1),
    coalesce(current_setting('request.headers', true)::json ->> 'user-agent', '');
$$;

-- True when the JWT was issued after the authenticator code (MFA).
create or replace function public.admin_aal2()
returns boolean
language sql
stable
as $$
  select coalesce(auth.jwt() ->> 'aal', '') = 'aal2';
$$;

-- The signed-in admin row (any status), or nothing.
create or replace function public.admin_self()
returns table (user_id uuid, full_name text, email text, status text,
               role_id uuid, role_key text, role_name text,
               is_super boolean, role_active boolean)
language sql
stable
security definer
set search_path = public
as $$
  select a.user_id, a.full_name, a.email, a.status, r.id, r.key, r.name,
         r.is_super, r.active
    from public.admin_users a
    join public.admin_roles r on r.id = a.role_id
   where a.user_id = auth.uid();
$$;

-- Active admin who passed MFA.
create or replace function public.admin_is_active()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.admin_aal2() and exists (
    select 1 from public.admin_self() s
     where s.status <> 'disabled' and (s.role_active or s.is_super));
$$;

create or replace function public.admin_is_super()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.admin_is_active() and exists (
    select 1 from public.admin_self() s where s.is_super);
$$;

create or replace function public.admin_has_perm(p text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.admin_is_active() and (
    exists (select 1 from public.admin_self() s where s.is_super)
    or exists (
      select 1 from public.admin_self() s
        join public.admin_role_permissions rp on rp.role_id = s.role_id
       where rp.permission_key = p));
$$;

-- Raises "not allowed" unless the admin has the permission.
create or replace function public.admin_require(p text)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.admin_has_perm(p) then
    raise exception 'Not allowed (%).', p using errcode = '42501';
  end if;
end $$;

-- Writes an audit entry as the signed-in admin.
create or replace function public.admin_log(
  p_action text, p_module text, p_description text,
  p_reason text default null, p_old jsonb default null,
  p_new jsonb default null, p_target_user uuid default null,
  p_target_ref text default null, p_status text default 'success')
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  s record;
  m record;
begin
  select * into s from public.admin_self() limit 1;
  select * into m from public.admin_request_meta() limit 1;
  insert into public.admin_audit_log(
    admin_id, admin_name, admin_role, action, module, status, description,
    reason, old_value, new_value, target_user, target_ref, ip, user_agent)
  values (
    auth.uid(), s.full_name, s.role_name, p_action, p_module, p_status,
    p_description, p_reason, p_old, p_new, p_target_user, p_target_ref,
    m.ip, m.user_agent);
end $$;

-- Reason check used by every changing action.
create or replace function public.admin_need_reason(p_reason text)
returns void
language plpgsql
immutable
as $$
begin
  if p_reason is null or length(trim(p_reason)) < 10 then
    raise exception 'A reason of at least 10 characters is required.'
      using errcode = '22023';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 4. Guard: Super Admin is never given through a normal role change
-- ---------------------------------------------------------------------------
create or replace function public.admin_users_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  new_super boolean;
  old_super boolean := false;
begin
  select is_super into new_super from public.admin_roles where id = new.role_id;
  if tg_op = 'UPDATE' then
    select is_super into old_super from public.admin_roles where id = old.role_id;
  end if;
  if (coalesce(new_super, false) or coalesce(old_super, false))
     and coalesce(new_super, false) is distinct from coalesce(old_super, false)
     and coalesce(current_setting('schatz.allow_super_change', true), '') <> 'on'
  then
    raise exception 'Super Admin can only be given or removed through the '
      'dual-approval process.' using errcode = '42501';
  end if;
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists trg_admin_users_guard on public.admin_users;
create trigger trg_admin_users_guard
  before insert or update on public.admin_users
  for each row execute function public.admin_users_guard();

-- ---------------------------------------------------------------------------
-- 5. Seed: permissions and roles (client's role list)
-- ---------------------------------------------------------------------------
insert into public.admin_permissions(key, grp, label, sensitive, sort) values
  ('dashboard.view',          'Reports & Analytics', 'View dashboard', false, 1),
  ('users.view',              'User Management', 'View and search users', false, 10),
  ('users.profile',           'User Management', 'Open user profiles', false, 11),
  ('users.devices',           'User Management', 'View devices and logins', true, 12),
  ('users.investigate',       'User Management', 'Open investigation records and notes', true, 13),
  ('users.notes',             'User Management', 'Add investigation notes', false, 14),
  ('users.restrict',          'User Management', 'Restrict / restore accounts', false, 15),
  ('users.suspend',           'User Management', 'Suspend / reactivate accounts', false, 16),
  ('users.block',             'User Management', 'Permanently block accounts', true, 17),
  ('users.flag',              'User Management', 'Flag accounts for investigation', false, 18),
  ('users.export',            'User Management', 'Export user lists', true, 19),
  ('kyc.view',                'User Management', 'View KYC submissions', true, 20),
  ('kyc.decide',              'User Management', 'Approve / reject KYC', false, 21),
  ('requests.view',           'User Management', 'View account requests', false, 22),
  ('requests.decide',         'User Management', 'Approve / reject account requests', false, 23),
  ('transactions.view',       'Transactions', 'View individual user transactions', true, 30),
  ('transactions.trace',      'Transactions', 'Use Transaction Trace', true, 31),
  ('wallets.view',            'Transactions', 'View wallets', false, 32),
  ('wallets.restrict',        'Transactions', 'Restrict / restore wallets', false, 33),
  ('wallets.adjust.request',  'Transactions', 'Request wallet adjustments', true, 34),
  ('wallets.adjust.approve',  'Transactions', 'Approve wallet adjustments', true, 35),
  ('deposits.view',           'Transactions', 'View deposits and top-ups', false, 36),
  ('deposits.approve',        'Transactions', 'Confirm bank deposits', true, 37),
  ('cards.view',              'Transactions', 'View saved cards', false, 38),
  ('giftcards.view',          'Transactions', 'View gift cards', false, 39),
  ('giftcards.unloaded',      'Transactions', 'View purchased but unloaded gift cards', true, 40),
  ('airtime.view',            'Transactions', 'View airtime and data', false, 41),
  ('finance.view',            'Financial', 'View company-wide finances', true, 50),
  ('finance.reconcile',       'Financial', 'Run reconciliation', true, 51),
  ('providers.view',          'Financial', 'View third-party providers', true, 52),
  ('providers.fund',          'Financial', 'Record provider funding', true, 53),
  ('finance.settings',        'Financial', 'Change fees and limits', true, 54),
  ('disputes.view',           'Content Management', 'View complaints and disputes', false, 60),
  ('disputes.manage',         'Content Management', 'Handle complaints and disputes', false, 61),
  ('disputes.assign',         'Content Management', 'Assign cases to other admins', false, 62),
  ('support.view',            'Content Management', 'View support tickets', false, 63),
  ('support.manage',          'Content Management', 'Reply to and resolve tickets', false, 64),
  ('moderation.view',         'Content Management', 'View reported content', false, 65),
  ('moderation.act',          'Content Management', 'Remove content and warn users', false, 66),
  ('notifications.view',      'Content Management', 'View notifications', false, 67),
  ('notifications.send',      'Content Management', 'Send notifications', false, 68),
  ('reports.view',            'Reports & Analytics', 'View reports', false, 70),
  ('reports.export',          'Reports & Analytics', 'Export reports', true, 71),
  ('audit.view',              'Reports & Analytics', 'View audit logs', true, 72),
  ('audit.export',            'Reports & Analytics', 'Export audit logs', true, 73),
  ('roles.view',              'System Settings', 'View roles and admins', false, 80),
  ('roles.manage',            'System Settings', 'Create and edit roles', true, 81),
  ('admins.view',             'System Settings', 'View admin accounts', false, 82),
  ('admins.create',           'System Settings', 'Invite administrators', true, 83),
  ('admins.manage',           'System Settings', 'Change admin roles and status', true, 84),
  ('settings.view',           'System Settings', 'View system settings', false, 85),
  ('settings.manage',         'System Settings', 'Change general settings', false, 86),
  ('settings.critical',       'System Settings', 'Request critical setting changes', true, 87),
  ('compliance.retention',    'System Settings', 'Manage retention and legal holds', true, 88),
  ('system.health',           'System Settings', 'View system health and errors', false, 89)
on conflict (key) do update
  set grp = excluded.grp, label = excluded.label,
      sensitive = excluded.sensitive, sort = excluded.sort;

insert into public.admin_roles(key, name, description, is_system, is_super) values
  ('super_admin',     'Super Administrator', 'Full control. Changes to Super Admins need two approvals.', true, true),
  ('administrator',   'Administrator', 'Only the sections assigned by a Super Admin', true, false),
  ('user_management', 'User Management', 'Users, search, account info and restrictions', false, false),
  ('customer_support','Customer Support', 'Complaints, tickets and status updates', false, false),
  ('investigation',   'Investigation', 'User transactions, devices, tracing and notes', false, false),
  ('finance',         'Finance', 'Financial reports, providers and reconciliation', false, false),
  ('gift_card',       'Gift Card', 'Gift card purchases, loading and complaints', false, false),
  ('kyc',             'KYC & Verification', 'Review, approve or reject verifications', false, false),
  ('technical',       'Technical', 'System health, API connections and errors', false, false),
  ('compliance',      'Compliance', 'Compliance cases, legal holds and retention', false, false),
  ('read_only',       'Read-Only', 'Views permitted sections only, changes nothing', true, false)
on conflict (key) do nothing;

-- Default permissions per role (only added on first run; edits made in the
-- admin panel are kept).
do $$
declare
  seed constant jsonb := '{
    "administrator":    ["dashboard.view","users.view","users.profile","disputes.view","disputes.manage","support.view","support.manage","reports.view","users.notes"],
    "user_management":  ["dashboard.view","users.view","users.profile","users.restrict","users.suspend","users.flag","requests.view","requests.decide","kyc.view"],
    "customer_support": ["dashboard.view","users.view","users.profile","disputes.view","disputes.manage","support.view","support.manage","moderation.view","requests.view"],
    "investigation":    ["dashboard.view","users.view","users.profile","users.devices","users.investigate","users.notes","users.flag","transactions.view","transactions.trace","wallets.view","giftcards.view","disputes.view","reports.view"],
    "finance":          ["dashboard.view","finance.view","finance.reconcile","providers.view","providers.fund","deposits.view","deposits.approve","wallets.view","wallets.adjust.approve","transactions.view","reports.view","reports.export"],
    "gift_card":        ["dashboard.view","giftcards.view","giftcards.unloaded","disputes.view","users.view","transactions.view"],
    "kyc":              ["dashboard.view","users.view","users.profile","kyc.view","kyc.decide"],
    "technical":        ["dashboard.view","system.health","settings.view","audit.view"],
    "compliance":       ["dashboard.view","users.view","users.profile","users.investigate","disputes.view","audit.view","reports.view","compliance.retention","settings.view"],
    "read_only":        ["dashboard.view","users.view","reports.view"]
  }';
  k text;
  p text;
  rid uuid;
begin
  for k in select jsonb_object_keys(seed) loop
    select id into rid from public.admin_roles where key = k;
    if rid is null then continue; end if;
    if exists (select 1 from public.admin_role_permissions where role_id = rid) then
      continue;
    end if;
    for p in select jsonb_array_elements_text(seed -> k) loop
      insert into public.admin_role_permissions(role_id, permission_key)
      values (rid, p) on conflict do nothing;
    end loop;
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 6. Row Level Security (read only; writes go through functions)
-- ---------------------------------------------------------------------------
alter table public.admin_permissions      enable row level security;
alter table public.admin_roles            enable row level security;
alter table public.admin_role_permissions enable row level security;
alter table public.admin_users            enable row level security;
alter table public.admin_audit_log        enable row level security;

revoke all on public.admin_permissions, public.admin_roles,
  public.admin_role_permissions, public.admin_users, public.admin_audit_log
  from anon;
revoke insert, update, delete, truncate on public.admin_permissions,
  public.admin_roles, public.admin_role_permissions, public.admin_users,
  public.admin_audit_log from authenticated;

drop policy if exists admin_permissions_read on public.admin_permissions;
create policy admin_permissions_read on public.admin_permissions
  for select to authenticated using (public.admin_is_active());

drop policy if exists admin_roles_read on public.admin_roles;
create policy admin_roles_read on public.admin_roles
  for select to authenticated using (public.admin_is_active());

drop policy if exists admin_role_permissions_read on public.admin_role_permissions;
create policy admin_role_permissions_read on public.admin_role_permissions
  for select to authenticated using (public.admin_is_active());

drop policy if exists admin_users_read on public.admin_users;
create policy admin_users_read on public.admin_users
  for select to authenticated
  using (user_id = auth.uid() or public.admin_has_perm('admins.view'));

drop policy if exists admin_audit_read on public.admin_audit_log;
create policy admin_audit_read on public.admin_audit_log
  for select to authenticated using (public.admin_has_perm('audit.view'));

-- ---------------------------------------------------------------------------
-- 7. API functions used by the admin panel
-- ---------------------------------------------------------------------------

-- Who am I? Works before MFA (so the app knows whether to enrol or ask for
-- the code); permissions are only returned after MFA.
create or replace function public.admin_me()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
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
    'permissions', coalesce(to_jsonb(perms), '[]'::jsonb));
end $$;

-- Sign-in / sign-out events (called by the app right after MFA / on logout).
create or replace function public.admin_record_session(p_event text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from public.admin_self()) then
    return;
  end if;
  if p_event not in ('signed_in', 'signed_out', 'idle_timeout', 'mfa_enrolled') then
    raise exception 'Unknown event' using errcode = '22023';
  end if;
  perform public.admin_log(
    case p_event
      when 'signed_in' then 'Signed In'
      when 'signed_out' then 'Signed Out'
      when 'idle_timeout' then 'Session Timed Out'
      else 'Authenticator Enrolled' end,
    'Security',
    'Admin ' || replace(p_event, '_', ' '));
end $$;

-- Failed authenticator code (called by the app before it has aal2).
create or replace function public.admin_record_failed_mfa()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from public.admin_self()) then
    return;
  end if;
  perform public.admin_log('Failed MFA Code', 'Security',
    'Wrong authenticator code entered', null, null, null, null, null, 'failed');
end $$;

create or replace function public.admin_list_permissions()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.admin_require('roles.view');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'key', key, 'group', grp, 'label', label, 'sensitive', sensitive)
      order by sort)
    from public.admin_permissions), '[]'::jsonb);
end $$;

create or replace function public.admin_list_roles()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.admin_require('roles.view');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', r.id, 'key', r.key, 'name', r.name,
      'description', r.description, 'is_system', r.is_system,
      'is_super', r.is_super, 'active', r.active,
      'users', (select count(*) from public.admin_users a
                 where a.role_id = r.id and a.status <> 'disabled'),
      'permissions', case when r.is_super
        then (select coalesce(jsonb_agg(key), '[]') from public.admin_permissions)
        else (select coalesce(jsonb_agg(permission_key), '[]')
                from public.admin_role_permissions where role_id = r.id) end,
      'finance', r.is_super or exists (
        select 1 from public.admin_role_permissions
         where role_id = r.id and permission_key = 'finance.view'))
      order by r.is_super desc, r.is_system desc, r.name)
    from public.admin_roles r), '[]'::jsonb);
end $$;

-- Create (p_id null) or edit a role and its permissions.
create or replace function public.admin_save_role(
  p_id uuid, p_name text, p_description text, p_permissions text[],
  p_reason text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  rid uuid := p_id;
  old_perms text[];
  bad text;
begin
  perform public.admin_require('roles.manage');
  perform public.admin_need_reason(p_reason);
  if p_name is null or length(trim(p_name)) < 3 then
    raise exception 'Role name is too short.' using errcode = '22023';
  end if;
  select k into bad from unnest(coalesce(p_permissions, '{}')) as u(k)
   where not exists (select 1 from public.admin_permissions ap where ap.key = u.k)
   limit 1;
  if bad is not null then
    raise exception 'Unknown permission %', bad using errcode = '22023';
  end if;
  -- Company finances and admin management stay with Super Admins unless a
  -- Super Admin grants them.
  if not public.admin_is_super() and exists (
       select 1 from unnest(coalesce(p_permissions, '{}')) k
        where k in ('finance.view', 'finance.settings', 'roles.manage',
                    'admins.manage', 'admins.create', 'settings.critical'))
  then
    raise exception 'Only a Super Admin can grant financial or admin-management '
      'permissions.' using errcode = '42501';
  end if;

  if rid is null then
    insert into public.admin_roles(key, name, description)
    values (
      lower(regexp_replace(trim(p_name), '[^a-zA-Z0-9]+', '_', 'g')) || '_' ||
        substr(gen_random_uuid()::text, 1, 4),
      trim(p_name), coalesce(p_description, ''))
    returning id into rid;
    old_perms := '{}';
  else
    select * into r from public.admin_roles where id = rid;
    if r.id is null then
      raise exception 'Role not found' using errcode = 'P0002';
    end if;
    if r.is_super then
      raise exception 'Super Administrator permissions cannot be edited.'
        using errcode = '42501';
    end if;
    select coalesce(array_agg(permission_key), '{}') into old_perms
      from public.admin_role_permissions where role_id = rid;
    update public.admin_roles
       set name = case when is_system then name else trim(p_name) end,
           description = coalesce(p_description, description),
           updated_at = now()
     where id = rid;
    delete from public.admin_role_permissions where role_id = rid;
  end if;

  insert into public.admin_role_permissions(role_id, permission_key)
  select rid, k from unnest(coalesce(p_permissions, '{}')) k
  on conflict do nothing;

  perform public.admin_log(
    case when p_id is null then 'Created Role' else 'Updated Permissions' end,
    'Roles & Permissions',
    case when p_id is null then 'Created role "' || trim(p_name) || '"'
         else 'Changed permissions of "' || trim(p_name) || '"' end,
    p_reason, to_jsonb(old_perms), to_jsonb(p_permissions), null, rid::text);
  return rid;
end $$;

create or replace function public.admin_set_role_active(
  p_id uuid, p_active boolean, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
begin
  perform public.admin_require('roles.manage');
  perform public.admin_need_reason(p_reason);
  select * into r from public.admin_roles where id = p_id;
  if r.id is null or r.is_super then
    raise exception 'This role cannot be changed.' using errcode = '42501';
  end if;
  update public.admin_roles set active = p_active, updated_at = now()
   where id = p_id;
  perform public.admin_log(
    case when p_active then 'Activated Role' else 'Deactivated Role' end,
    'Roles & Permissions', r.name, p_reason,
    jsonb_build_object('active', r.active), jsonb_build_object('active', p_active),
    null, p_id::text);
end $$;

create or replace function public.admin_delete_role(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
begin
  perform public.admin_require('roles.manage');
  perform public.admin_need_reason(p_reason);
  select * into r from public.admin_roles where id = p_id;
  if r.id is null or r.is_system then
    raise exception 'System roles cannot be deleted.' using errcode = '42501';
  end if;
  if exists (select 1 from public.admin_users where role_id = p_id) then
    raise exception 'Move this role''s admins to another role first.'
      using errcode = '23503';
  end if;
  delete from public.admin_roles where id = p_id;
  perform public.admin_log('Deleted Role', 'Roles & Permissions', r.name,
    p_reason, to_jsonb(r), null, null, p_id::text);
end $$;

create or replace function public.admin_list_admins()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.admin_require('admins.view');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'user_id', a.user_id, 'full_name', a.full_name, 'email', a.email,
      'status', a.status, 'role_id', r.id, 'role_name', r.name,
      'is_super', r.is_super, 'last_active_at', a.last_active_at,
      'created_at', a.created_at,
      'mfa', exists (select 1 from auth.mfa_factors f
                      where f.user_id = a.user_id and f.status = 'verified'))
      order by r.is_super desc, a.full_name)
    from public.admin_users a join public.admin_roles r on r.id = a.role_id),
    '[]'::jsonb);
end $$;

create or replace function public.admin_change_role(
  p_user uuid, p_role uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a record;
  nr record;
begin
  perform public.admin_require('admins.manage');
  perform public.admin_need_reason(p_reason);
  if p_user = auth.uid() then
    raise exception 'You cannot change your own role.' using errcode = '42501';
  end if;
  select a2.*, r.name role_name, r.is_super into a
    from public.admin_users a2 join public.admin_roles r on r.id = a2.role_id
   where a2.user_id = p_user;
  select * into nr from public.admin_roles where id = p_role;
  if a.user_id is null or nr.id is null then
    raise exception 'Admin or role not found' using errcode = 'P0002';
  end if;
  if a.is_super or nr.is_super then
    raise exception 'Super Admin changes need the dual-approval process.'
      using errcode = '42501';
  end if;
  update public.admin_users set role_id = p_role where user_id = p_user;
  perform public.admin_log('Changed Admin Role', 'Roles & Permissions',
    a.full_name || ': ' || a.role_name || ' to ' || nr.name, p_reason,
    jsonb_build_object('role', a.role_name), jsonb_build_object('role', nr.name),
    p_user);
end $$;

create or replace function public.admin_set_admin_status(
  p_user uuid, p_status text, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a record;
begin
  perform public.admin_require('admins.manage');
  perform public.admin_need_reason(p_reason);
  if p_status not in ('active', 'disabled') then
    raise exception 'Unknown status' using errcode = '22023';
  end if;
  if p_user = auth.uid() then
    raise exception 'You cannot change your own account.' using errcode = '42501';
  end if;
  select a2.*, r.is_super into a
    from public.admin_users a2 join public.admin_roles r on r.id = a2.role_id
   where a2.user_id = p_user;
  if a.user_id is null then
    raise exception 'Admin not found' using errcode = 'P0002';
  end if;
  if a.is_super then
    raise exception 'Super Admin accounts are changed through the '
      'dual-approval process.' using errcode = '42501';
  end if;
  update public.admin_users set status = p_status where user_id = p_user;
  perform public.admin_log(
    case when p_status = 'disabled' then 'Disabled Admin' else 'Enabled Admin' end,
    'Roles & Permissions', a.full_name, p_reason,
    jsonb_build_object('status', a.status), jsonb_build_object('status', p_status),
    p_user);
end $$;

-- Used only by the admin-users Edge Function (service role) after it sent
-- the invite email.
create or replace function public.admin_register_invite(
  p_user uuid, p_email text, p_name text, p_role uuid, p_invited_by uuid,
  p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  inviter record;
begin
  select * into r from public.admin_roles where id = p_role;
  if r.id is null or r.is_super or not r.active then
    raise exception 'Pick an active role (Super Admin cannot be invited).'
      using errcode = '42501';
  end if;
  insert into public.admin_users(user_id, email, full_name, role_id, invited_by)
  values (p_user, lower(p_email), p_name, p_role, p_invited_by);
  select a.full_name, rr.name role_name into inviter
    from public.admin_users a join public.admin_roles rr on rr.id = a.role_id
   where a.user_id = p_invited_by;
  insert into public.admin_audit_log(admin_id, admin_name, admin_role, action,
    module, description, reason, new_value, target_user)
  values (p_invited_by, inviter.full_name, inviter.role_name, 'Invited Admin',
    'Roles & Permissions', 'Invited ' || p_name || ' (' || lower(p_email) ||
    ') as ' || r.name, p_reason, jsonb_build_object('role', r.name), p_user);
end $$;

-- Used only by the Edge Function to log service-side actions.
create or replace function public.admin_log_as(
  p_admin uuid, p_action text, p_module text, p_description text,
  p_reason text, p_target_user uuid, p_status text default 'success')
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a record;
begin
  select ad.full_name, r.name role_name into a
    from public.admin_users ad join public.admin_roles r on r.id = ad.role_id
   where ad.user_id = p_admin;
  insert into public.admin_audit_log(admin_id, admin_name, admin_role, action,
    module, status, description, reason, target_user)
  values (p_admin, a.full_name, a.role_name, p_action, p_module, p_status,
    p_description, p_reason, p_target_user);
end $$;

-- One-time setup of the FIRST Super Admin. Runs only from the SQL Editor
-- (not callable from the app) and only while no Super Admin exists.
create or replace function public.admin_bootstrap_super(p_email text, p_name text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid;
  rid uuid;
begin
  if exists (select 1 from public.admin_users a
               join public.admin_roles r on r.id = a.role_id where r.is_super) then
    raise exception 'A Super Admin already exists. Use the dual-approval process.';
  end if;
  select id into uid from auth.users where lower(email) = lower(p_email);
  if uid is null then
    raise exception 'No Auth user with email %. Invite it first in '
      'Authentication > Users.', p_email;
  end if;
  select id into rid from public.admin_roles where key = 'super_admin';
  perform set_config('schatz.allow_super_change', 'on', true);
  insert into public.admin_users(user_id, email, full_name, role_id, status)
  values (uid, lower(p_email), p_name, rid, 'invited')
  on conflict (user_id) do update set role_id = rid, full_name = p_name;
  insert into public.admin_audit_log(admin_id, admin_name, admin_role, action,
    module, description, reason, target_user)
  values (null, 'System', 'Setup', 'Bootstrapped Super Admin',
    'Roles & Permissions', p_name || ' (' || lower(p_email) || ')',
    'First Super Admin created from the SQL Editor', uid);
  return 'Super Admin ready: ' || p_name;
end $$;

-- ---------------------------------------------------------------------------
-- 8. Who may call what
-- ---------------------------------------------------------------------------
revoke execute on function public.admin_bootstrap_super(text, text) from public, anon, authenticated;
revoke execute on function public.admin_register_invite(uuid, text, text, uuid, uuid, text) from public, anon, authenticated;
revoke execute on function public.admin_log_as(uuid, text, text, text, text, uuid, text) from public, anon, authenticated;
revoke execute on function public.admin_log(text, text, text, text, jsonb, jsonb, uuid, text, text) from public, anon, authenticated;
revoke execute on function public.admin_audit_chain() from public, anon, authenticated;
grant execute on function public.admin_register_invite(uuid, text, text, uuid, uuid, text) to service_role;
grant execute on function public.admin_log_as(uuid, text, text, text, text, uuid, text) to service_role;

do $$
declare
  f text;
begin
  foreach f in array array[
    'admin_me()', 'admin_record_session(text)', 'admin_record_failed_mfa()',
    'admin_list_permissions()', 'admin_list_roles()',
    'admin_save_role(uuid, text, text, text[], text)',
    'admin_set_role_active(uuid, boolean, text)',
    'admin_delete_role(uuid, text)', 'admin_list_admins()',
    'admin_change_role(uuid, uuid, text)',
    'admin_set_admin_status(uuid, text, text)',
    'admin_has_perm(text)', 'admin_is_active()', 'admin_is_super()']
  loop
    execute format('revoke execute on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

-- Check: should return 11 roles and 55 permissions.
select (select count(*) from public.admin_roles) as roles,
       (select count(*) from public.admin_permissions) as permissions;
