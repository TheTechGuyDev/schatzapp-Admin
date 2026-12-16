-- 020: Support Chats, several roles per admin, new-admin onboarding with
-- Super Admin approval, role pages, Super-Admin-only gift card codes,
-- Account Requests removed, and notifications by country.
-- Run AFTER schatzapp docs/sql/065. Safe to run more than once.

-- ---------------------------------------------------------------------------
-- 1. Permissions: Support Chats in, Account Requests out
-- ---------------------------------------------------------------------------
insert into public.admin_permissions(key, grp, label, sensitive, sort) values
  ('chats.view',   'Content Management', 'View support chats', false, 62),
  ('chats.manage', 'Content Management', 'Reply to support chats', false, 63)
on conflict (key) do nothing;

delete from public.admin_permissions where key in ('requests.view', 'requests.decide');

-- ---------------------------------------------------------------------------
-- 2. Several roles per admin
-- ---------------------------------------------------------------------------
-- admin_users.role_id stays the main role; extra roles live here.
create table if not exists public.admin_user_roles (
  user_id uuid not null references public.admin_users(user_id) on delete cascade,
  role_id uuid not null references public.admin_roles(id) on delete cascade,
  primary key (user_id, role_id)
);
alter table public.admin_user_roles enable row level security;

-- ---------------------------------------------------------------------------
-- 3. Onboarding: new admins send their details, a Super Admin approves
-- ---------------------------------------------------------------------------
alter table public.admin_users add column if not exists onboarding_status text;
alter table public.admin_users add column if not exists legal_name text;
alter table public.admin_users add column if not exists phone text;
alter table public.admin_users add column if not exists address text;
alter table public.admin_users add column if not exists id_card_path text;
alter table public.admin_users add column if not exists selfie_path text;
alter table public.admin_users add column if not exists signature_path text;
alter table public.admin_users add column if not exists onboarding_note text;
alter table public.admin_users add column if not exists submitted_at timestamptz;
alter table public.admin_users add column if not exists reviewed_by uuid;
alter table public.admin_users add column if not exists reviewed_at timestamptz;

-- Admins already using the panel are approved; invited ones (and every new
-- admin) must send their details first. Super Admins never need to.
update public.admin_users a
   set onboarding_status = case when a.status = 'invited'
                                 and not exists (select 1 from public.admin_roles r
                                                  where r.id = a.role_id and r.is_super)
                                then 'needed' else 'approved' end
 where a.onboarding_status is null;
alter table public.admin_users alter column onboarding_status set default 'needed';
alter table public.admin_users alter column onboarding_status set not null;
alter table public.admin_users drop constraint if exists admin_users_onboarding_check;
alter table public.admin_users add constraint admin_users_onboarding_check
  check (onboarding_status in ('needed', 'submitted', 'approved', 'rejected'));

-- Active admin = passed MFA, not disabled, and approved (Super Admins always).
create or replace function public.admin_is_active()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.admin_aal2() and exists (
    select 1 from public.admin_self() s
      join public.admin_users a on a.user_id = s.user_id
     where s.status <> 'disabled' and (s.role_active or s.is_super)
       and (s.is_super or a.onboarding_status = 'approved'));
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
       where rp.permission_key = p)
    or exists (
      select 1 from public.admin_user_roles ur
        join public.admin_roles r on r.id = ur.role_id and r.active and not r.is_super
        join public.admin_role_permissions rp on rp.role_id = ur.role_id
       where ur.user_id = auth.uid() and rp.permission_key = p));
$$;

-- All role names of an admin (main role first).
create or replace function public.admin_role_names(p_user uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select string_agg(name, ', ' order by main desc, name) from (
    select r.name, true main from public.admin_users a join public.admin_roles r on r.id = a.role_id
     where a.user_id = p_user
    union
    select r.name, false from public.admin_user_roles ur join public.admin_roles r on r.id = ur.role_id
     where ur.user_id = p_user) x;
$$;

create or replace function public.admin_me()
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  s record;
  a record;
  perms text[];
begin
  select * into s from public.admin_self() limit 1;
  if s.user_id is null or s.status = 'disabled' then
    return jsonb_build_object('is_admin', false);
  end if;
  select * into a from public.admin_users where user_id = s.user_id;
  if public.admin_aal2() then
    if s.is_super then
      select array_agg(key order by sort) into perms from public.admin_permissions;
    elsif a.onboarding_status = 'approved' then
      select array_agg(distinct permission_key) into perms
        from public.admin_role_permissions
       where role_id = s.role_id
          or role_id in (select ur.role_id from public.admin_user_roles ur
                           join public.admin_roles r on r.id = ur.role_id and r.active
                          where ur.user_id = s.user_id);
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
    'role_name', public.admin_role_names(s.user_id),
    'is_super', s.is_super,
    'onboarding', case when s.is_super then 'approved' else a.onboarding_status end,
    'onboarding_note', a.onboarding_note,
    'must_change_password', coalesce(a.must_change_password, false),
    'permissions', coalesce(to_jsonb(perms), '[]'::jsonb));
end $function$;

-- Private files: ID card, selfie and signature.
insert into storage.buckets (id, name, public, file_size_limit)
values ('admin-onboarding', 'admin-onboarding', false, 10485760)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists admin_onboarding_insert on storage.objects;
create policy admin_onboarding_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'admin-onboarding'
              and split_part(name, '/', 1) = auth.uid()::text
              and public.admin_aal2()
              and exists (select 1 from public.admin_users where user_id = auth.uid()));
drop policy if exists admin_onboarding_read on storage.objects;
create policy admin_onboarding_read on storage.objects
  for select to authenticated
  using (bucket_id = 'admin-onboarding'
         and (split_part(name, '/', 1) = auth.uid()::text or public.admin_is_super()));

create or replace function public.admin_onboarding_submit(
  p_legal_name text, p_phone text, p_address text,
  p_id_card text, p_selfie text, p_signature text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  a record;
begin
  if not public.admin_aal2() then
    raise exception 'Sign in with your authenticator code first.' using errcode = '42501';
  end if;
  select * into a from public.admin_users where user_id = me;
  if a.user_id is null or a.status = 'disabled' then
    raise exception 'Not an admin account.' using errcode = '42501';
  end if;
  if a.onboarding_status = 'approved' then
    raise exception 'Your details are already approved.' using errcode = '22023';
  end if;
  if length(btrim(coalesce(p_legal_name, ''))) < 3 or length(btrim(coalesce(p_phone, ''))) < 7
     or length(btrim(coalesce(p_address, ''))) < 5 then
    raise exception 'Fill in your legal name, phone number and address.' using errcode = '22023';
  end if;
  if coalesce(p_id_card, '') = '' or coalesce(p_selfie, '') = '' or coalesce(p_signature, '') = '' then
    raise exception 'Add your ID card, a selfie and your signature.' using errcode = '22023';
  end if;
  if split_part(p_id_card, '/', 1) <> me::text or split_part(p_selfie, '/', 1) <> me::text
     or split_part(p_signature, '/', 1) <> me::text then
    raise exception 'Bad file.' using errcode = '22023';
  end if;
  update public.admin_users
     set legal_name = btrim(p_legal_name), phone = btrim(p_phone), address = btrim(p_address),
         id_card_path = p_id_card, selfie_path = p_selfie, signature_path = p_signature,
         onboarding_status = 'submitted', onboarding_note = null, submitted_at = now()
   where user_id = me;
  insert into public.admin_audit_log(admin_id, admin_name, admin_role, action, module, description, target_user)
  values (me, a.full_name, public.admin_role_names(me), 'Sent Onboarding Details',
          'Roles & Permissions', a.full_name || ' sent their details for approval', me);
end $$;

create or replace function public.admin_onboarding_decide(p_user uuid, p_approve boolean, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a record;
begin
  if not public.admin_is_super() then
    raise exception 'Only a Super Admin can approve new admins.' using errcode = '42501';
  end if;
  perform public.admin_need_reason(p_reason);
  select * into a from public.admin_users where user_id = p_user;
  if a.user_id is null then raise exception 'Admin not found' using errcode = 'P0002'; end if;
  if a.onboarding_status <> 'submitted' then
    raise exception 'There is nothing to review for this admin.' using errcode = '22023';
  end if;
  update public.admin_users
     set onboarding_status = case when p_approve then 'approved' else 'rejected' end,
         onboarding_note = case when p_approve then null else btrim(p_reason) end,
         reviewed_by = auth.uid(), reviewed_at = now()
   where user_id = p_user;
  perform public.admin_log(
    case when p_approve then 'Approved New Admin' else 'Rejected New Admin Details' end,
    'Roles & Permissions', a.full_name || ' (' || a.email || ')', p_reason, null, null, p_user);
end $$;

-- One admin's full profile (for the details panel).
create or replace function public.admin_profile_get(p_user uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  res jsonb;
begin
  perform public.admin_require('admins.view');
  select jsonb_build_object(
      'user_id', a.user_id, 'full_name', a.full_name, 'email', a.email, 'status', a.status,
      'role_id', a.role_id, 'role_name', r.name, 'is_super', r.is_super,
      'roles', public.admin_role_names(a.user_id),
      'extra_role_ids', coalesce((select jsonb_agg(role_id) from public.admin_user_roles
                                   where user_id = a.user_id), '[]'::jsonb),
      'created_at', a.created_at, 'last_active_at', a.last_active_at,
      'invited_by', (select full_name from public.admin_users where user_id = a.invited_by),
      'mfa', exists (select 1 from auth.mfa_factors f where f.user_id = a.user_id and f.status = 'verified'),
      'onboarding_status', a.onboarding_status, 'onboarding_note', a.onboarding_note,
      'legal_name', a.legal_name, 'phone', a.phone, 'address', a.address,
      'submitted_at', a.submitted_at, 'reviewed_at', a.reviewed_at,
      'reviewed_by', (select full_name from public.admin_users where user_id = a.reviewed_by),
      -- File paths only for Super Admins (the files are private).
      'id_card_path', case when public.admin_is_super() then a.id_card_path end,
      'selfie_path', case when public.admin_is_super() then a.selfie_path end,
      'signature_path', case when public.admin_is_super() then a.signature_path end)
    into res
    from public.admin_users a join public.admin_roles r on r.id = a.role_id
   where a.user_id = p_user;
  if res is null then raise exception 'Admin not found' using errcode = 'P0002'; end if;
  perform public.admin_log('Viewed Admin Profile', 'Roles & Permissions',
    coalesce(res->>'full_name', ''), null, null, null, p_user, null, 'info');
  return res;
end $$;

-- Give an admin one or more roles. The first role is the main one.
create or replace function public.admin_set_roles(p_user uuid, p_roles uuid[], p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a record;
  old_names text;
  new_names text;
begin
  perform public.admin_require('admins.manage');
  perform public.admin_need_reason(p_reason);
  if p_user = auth.uid() then
    raise exception 'You cannot change your own roles.' using errcode = '42501';
  end if;
  if coalesce(array_length(p_roles, 1), 0) = 0 then
    raise exception 'Pick at least one role.' using errcode = '22023';
  end if;
  select a2.*, r.is_super into a
    from public.admin_users a2 join public.admin_roles r on r.id = a2.role_id
   where a2.user_id = p_user;
  if a.user_id is null then raise exception 'Admin not found' using errcode = 'P0002'; end if;
  if a.is_super then
    raise exception 'Super Admin changes need the dual-approval process.' using errcode = '42501';
  end if;
  if exists (select 1 from public.admin_roles where id = any(p_roles) and (is_super or not active))
     or (select count(*) from public.admin_roles where id = any(p_roles)) <> (select count(distinct x) from unnest(p_roles) x) then
    raise exception 'Pick active roles only (Super Admin is never given here).' using errcode = '42501';
  end if;
  old_names := public.admin_role_names(p_user);
  update public.admin_users set role_id = p_roles[1] where user_id = p_user;
  delete from public.admin_user_roles where user_id = p_user;
  insert into public.admin_user_roles(user_id, role_id)
  select p_user, x from unnest(p_roles[2:]) x where x <> p_roles[1]
  on conflict do nothing;
  new_names := public.admin_role_names(p_user);
  perform public.admin_log('Changed Admin Roles', 'Roles & Permissions',
    a.full_name || ': ' || coalesce(old_names, '') || ' to ' || coalesce(new_names, ''), p_reason,
    jsonb_build_object('roles', old_names), jsonb_build_object('roles', new_names), p_user);
end $$;

-- Admin list with all roles and onboarding state.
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
      'status', a.status, 'role_id', r.id, 'role_name', public.admin_role_names(a.user_id),
      'extra_role_ids', coalesce((select jsonb_agg(role_id) from public.admin_user_roles
                                   where user_id = a.user_id), '[]'::jsonb),
      'is_super', r.is_super, 'last_active_at', a.last_active_at,
      'created_at', a.created_at,
      'onboarding', case when r.is_super then 'approved' else a.onboarding_status end,
      'mfa', exists (select 1 from auth.mfa_factors f
                      where f.user_id = a.user_id and f.status = 'verified'))
      order by r.is_super desc, a.full_name)
    from public.admin_users a join public.admin_roles r on r.id = a.role_id),
    '[]'::jsonb);
end $$;

-- Users per role counts extra roles too.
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
      'users', (select count(distinct a.user_id) from public.admin_users a
                 where a.status <> 'disabled'
                   and (a.role_id = r.id or exists (select 1 from public.admin_user_roles ur
                                                     where ur.user_id = a.user_id and ur.role_id = r.id))),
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

-- ---------------------------------------------------------------------------
-- 4. Each role only sees its own pages
-- ---------------------------------------------------------------------------
do $$
declare
  m constant jsonb := '{
    "administrator":    ["dashboard.view","users.view","users.profile","users.notes","kyc.view","kyc.decide",
                         "disputes.view","disputes.manage","support.view","support.manage","chats.view","chats.manage",
                         "moderation.view","moderation.act","notifications.view","notifications.send","reports.view"],
    "customer_support": ["chats.view","chats.manage","support.view","support.manage",
                         "disputes.view","disputes.manage","users.view"],
    "finance":          ["transactions.view","wallets.view","wallets.adjust.approve","deposits.view","deposits.approve",
                         "cards.view","airtime.view","reports.view","reports.export","finance.view",
                         "finance.reconcile","providers.view","providers.fund"],
    "gift_card":        ["giftcards.view","giftcards.unloaded"],
    "investigation":    ["users.view","users.profile","users.devices","users.investigate","users.notes","users.flag",
                         "transactions.view","transactions.trace","wallets.view","disputes.view"],
    "kyc":              ["kyc.view","kyc.decide","users.view","users.profile"],
    "user_management":  ["users.view","users.profile","users.restrict","users.suspend","users.flag","kyc.view"],
    "compliance":       ["users.view","users.profile","users.investigate","disputes.view","reports.view",
                         "audit.view","compliance.retention"],
    "technical":        ["settings.view","system.health","audit.view"],
    "read_only":        ["dashboard.view","reports.view"]
  }';
  k text;
  rid uuid;
begin
  for k in select jsonb_object_keys(m) loop
    select id into rid from public.admin_roles where key = k;
    if rid is null then continue; end if;
    delete from public.admin_role_permissions where role_id = rid;
    insert into public.admin_role_permissions(role_id, permission_key)
    select rid, p from jsonb_array_elements_text(m->k) p
     where exists (select 1 from public.admin_permissions where key = p)
    on conflict do nothing;
  end loop;
end $$;

insert into public.admin_audit_log(admin_id, admin_name, admin_role, action, module, description, reason)
values (null, 'System', 'Setup', 'Updated Role Pages', 'Roles & Permissions',
        'Each role now only sees its own pages', 'Migration 020');

-- ---------------------------------------------------------------------------
-- 5. Gift card codes: show or void, Super Admin only
-- ---------------------------------------------------------------------------
create or replace function public.admin_giftcard_reveal(p_id uuid, p_reason text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  g record;
begin
  if not public.admin_is_super() then
    raise exception 'Only a Super Admin can show gift card codes.' using errcode = '42501';
  end if;
  perform public.admin_need_reason(p_reason);
  select * into g from public.schatz_giftcards where id = p_id;
  if not found then
    raise exception 'Gift card not found.' using errcode = 'P0002';
  end if;
  perform public.admin_log('Revealed Gift Card Code', 'Gift Cards',
    'Code ending ' || right(g.code, 4) || ' shown', p_reason, null, null,
    g.purchased_by_user_id, p_id::text, 'info');
  return g.code;
end $$;

create or replace function public.admin_giftcard_void(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  g record;
begin
  if not public.admin_is_super() then
    raise exception 'Only a Super Admin can void gift cards.' using errcode = '42501';
  end if;
  perform public.admin_need_reason(p_reason);
  select * into g from public.schatz_giftcards where id = p_id for update;
  if not found then
    raise exception 'Gift card not found.' using errcode = 'P0002';
  end if;
  if g.status not in ('unclaimed', 'sent') then
    raise exception 'Only unredeemed cards can be voided (this one is %).', g.status
      using errcode = '22023';
  end if;
  update public.schatz_giftcards set status = 'expired', updated_at = now() where id = p_id;
  perform public.admin_log('Voided Gift Card', 'Gift Cards',
    'SFZ ' || g.value || ' card ending ' || right(g.code, 4) || ' can no longer be redeemed',
    p_reason, jsonb_build_object('status', g.status), jsonb_build_object('status', 'expired'),
    g.purchased_by_user_id, p_id::text);
end $$;

-- ---------------------------------------------------------------------------
-- 6. Side menu counts (Account Requests gone; Support Chats and approvals in)
-- ---------------------------------------------------------------------------
create or replace function public.admin_nav_counts()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.admin_is_active() then
    raise exception 'Not an active admin.' using errcode = '42501';
  end if;
  return jsonb_strip_nulls(jsonb_build_object(
    'kyc', case when public.admin_has_perm('kyc.view') then
      (select count(*) from public.kyc_submissions where status = 'pending') end,
    'deposits', case when public.admin_has_perm('deposits.view') then
      (select count(*) from public.wallet_topups where status = 'pending') end,
    'support', case when public.admin_has_perm('support.view') then
      (select count(*) from public.support_requests where status = 'open') end,
    'chats', case when public.admin_has_perm('chats.view') then
      (select count(*) from public.app_support_cases c
        where c.status = 'waiting'
           or (c.status = 'answering' and exists (
                 select 1 from public.app_support_messages x
                  where x.case_id = c.id and x.sender = 'user'
                    and x.created_at > coalesce(c.staff_read_at, 'epoch'::timestamptz)))) end,
    'disputes', case when public.admin_has_perm('disputes.view') then
      (select count(*) from public.admin_cases where status in ('new', 'escalated')) end,
    'moderation', case when public.admin_has_perm('moderation.view') then
      (select count(*) from public.message_reports where status = 'pending') end,
    'wallets', case when public.admin_has_perm('wallets.view') then
      (select count(*) from public.admin_wallet_adjustments where status = 'pending') end,
    'roles', case when public.admin_is_super() then
      (select count(*) from public.admin_users where onboarding_status = 'submitted') end,
    'settings', case when public.admin_has_perm('settings.view') then
      (select count(*) from public.admin_approvals where status = 'pending' and expires_at > now()) end));
end $$;
revoke all on function public.admin_nav_counts() from public, anon;
grant execute on function public.admin_nav_counts() to authenticated;

-- ---------------------------------------------------------------------------
-- 7. Notifications: every country with users, and who is active (2 months)
-- ---------------------------------------------------------------------------
create or replace function public.admin_phone_cc(p_phone text)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select d.iso_code from public.admin_dial_directory d
                    where ltrim(coalesce(p_phone, ''), '+') like ltrim(d.dial_code, '+') || '%'
                    order by d.supported desc, length(d.dial_code) desc limit 1), 'OTHER');
$$;
revoke all on function public.admin_phone_cc(text) from public, anon, authenticated;

create or replace function public.admin_notifications_overview()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.admin_require('notifications.view');
  drop table if exists _act60;
  create temp table _act60 on commit drop as
    select distinct user_id from public.user_activity_days(now() - interval '60 days');
  return jsonb_build_object(
    'broadcasts', coalesce((select jsonb_agg(to_jsonb(b) || jsonb_build_object(
          'read', (select count(*) from public.notifications n where n.broadcast_id = b.id and n.is_read))
          order by b.created_at desc) from public.admin_broadcasts b), '[]'::jsonb),
    'templates', coalesce((select jsonb_agg(to_jsonb(t) order by t.name)
          from public.admin_notification_templates t), '[]'::jsonb),
    'by_type', coalesce((select jsonb_agg(jsonb_build_object('type', type, 'count', c, 'read', r) order by c desc)
          from (select type, count(*) c, count(*) filter (where is_read) r
                  from public.notifications group by 1) x), '[]'::jsonb),
    'totals', (select jsonb_build_object('sent', count(*), 'read', count(*) filter (where is_read))
                 from public.notifications where type = 'admin_message'),
    'countries', coalesce((select jsonb_agg(jsonb_build_object(
          'code', x.cc, 'name', coalesce(d.name, x.cc), 'dial', coalesce(d.dial_code, ''),
          'users', x.n, 'active', x.a) order by coalesce(d.name, x.cc))
        from (select public.admin_phone_cc(p.phone_number) cc, count(*) n,
                     count(*) filter (where exists (select 1 from _act60 t where t.user_id = p.id)) a
                from public.profiles p
               where not exists (select 1 from public.admin_users au where au.user_id = p.id)
               group by 1) x
        left join public.admin_dial_directory d on d.iso_code = x.cc
       where x.cc <> 'OTHER'), '[]'::jsonb));
end $$;

create or replace function public.admin_notify_send(
  p_title text, p_body text, p_audience text, p_value text, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  b uuid := gen_random_uuid();
  n int;
  lbl text;
begin
  perform public.admin_require('notifications.send');
  perform public.admin_need_reason(p_reason);
  if coalesce(length(trim(p_title)), 0) < 3 or coalesce(length(trim(p_body)), 0) < 5 then
    raise exception 'Write a title and a message.' using errcode = '22023';
  end if;
  if p_audience not in ('user', 'all', 'country', 'wallet', 'kyc_verified', 'inactive') then
    raise exception 'Choose who receives it.' using errcode = '22023';
  end if;
  if p_audience = 'user' and not exists (select 1 from public.profiles where id::text = p_value) then
    raise exception 'User not found.' using errcode = 'P0002';
  end if;

  insert into public.notifications(user_id, type, title, body, status, broadcast_id)
  select p.id, 'admin_message', left(trim(p_title), 120), left(trim(p_body), 1000), 'none', b
    from public.profiles p
   where case p_audience
     when 'user' then p.id::text = p_value
     when 'all' then true
     when 'country' then public.admin_phone_cc(p.phone_number) = p_value
                      or exists (select 1 from public.wallets w where w.user_id = p.id
                                   and w.wallet_country_code = p_value)
     when 'wallet' then exists (select 1 from public.wallets w where w.user_id = p.id)
     when 'kyc_verified' then exists (select 1 from public.wallets w where w.user_id = p.id
                                        and w.kyc_status = 'verified')
     when 'inactive' then coalesce(p.last_seen_at, p.created_at) < now() - interval '30 days'
   end
   and not exists (select 1 from public.admin_users a where a.user_id = p.id);
  get diagnostics n = row_count;

  lbl := case p_audience
    when 'user' then (select full_name from public.profiles where id::text = p_value)
    when 'all' then 'All users'
    when 'country' then coalesce((select name from public.admin_dial_directory where iso_code = p_value), p_value)
    when 'wallet' then 'Wallet holders'
    when 'kyc_verified' then 'KYC verified users'
    else 'Inactive 30+ days' end;
  insert into public.admin_broadcasts(id, title, body, audience, audience_value, audience_label,
    recipients, sent_by, sent_name)
  values (b, trim(p_title), trim(p_body), p_audience, p_value, lbl, n, auth.uid(), public.admin_name());
  perform public.admin_log('Sent Notification', 'Notifications',
    '"' || left(trim(p_title), 60) || '" to ' || lbl || ' (' || n || ')', p_reason, null,
    jsonb_build_object('title', p_title, 'body', left(p_body, 300), 'recipients', n),
    case when p_audience = 'user' then p_value::uuid end, b::text);
  return jsonb_build_object('id', b, 'recipients', n);
end $$;

-- ---------------------------------------------------------------------------
-- 8. Who may call what
-- ---------------------------------------------------------------------------
do $$
declare f text;
begin
  foreach f in array array[
    'admin_is_active()', 'admin_has_perm(text)', 'admin_me()', 'admin_role_names(uuid)',
    'admin_onboarding_submit(text, text, text, text, text, text)',
    'admin_onboarding_decide(uuid, boolean, text)', 'admin_profile_get(uuid)',
    'admin_set_roles(uuid, uuid[], text)', 'admin_list_admins()', 'admin_list_roles()',
    'admin_giftcard_reveal(uuid, text)', 'admin_giftcard_void(uuid, text)',
    'admin_notifications_overview()',
    'admin_notify_send(text, text, text, text, text)']
  loop
    execute format('revoke execute on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

notify pgrst, 'reload schema';
