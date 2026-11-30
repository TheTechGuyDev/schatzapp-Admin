-- =============================================================================
-- SchatzApp Admin Panel · Migration 010 · Super Admin protection, retention,
-- legal hold and settings
--
-- Two-Super-Admin approval (client requirement 11) for:
--   promoting to Super Admin, removing a Super Admin, changing the bank
--   account users pay into, changing a retention rule, changing a critical
--   setting.
-- Each approval needs a fresh password + authenticator sign-in (within the
-- last 10 minutes, read from the signed session token). The requester's own
-- request counts as the first approval; a different Super Admin, who is not
-- the person being promoted or removed, gives the second. Requests expire
-- after 24 hours. Every attempt, including failed ones, is audited.
-- =============================================================================

-- True when this session signed in with password AND authenticator within
-- the last p_minutes (Supabase puts both methods in the token's amr claim).
create or replace function public.admin_fresh_auth(p_minutes int default 10)
returns boolean
language sql
stable
as $$
  select exists (
      select 1 from jsonb_array_elements(coalesce(auth.jwt()->'amr', '[]'::jsonb)) a
       where a->>'method' = 'totp'
         and (a->>'timestamp')::bigint >= extract(epoch from now())::bigint - p_minutes * 60)
     and exists (
      select 1 from jsonb_array_elements(coalesce(auth.jwt()->'amr', '[]'::jsonb)) a
       where a->>'method' = 'password'
         and (a->>'timestamp')::bigint >= extract(epoch from now())::bigint - p_minutes * 60);
$$;

create table if not exists public.admin_approvals (
  id uuid primary key default gen_random_uuid(),
  ref text unique not null default ('SAR-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6))),
  kind text not null check (kind in ('promote_super', 'remove_super', 'bank_account',
                                     'retention_change', 'setting_change')),
  title text not null,
  target_admin uuid,
  payload jsonb not null default '{}'::jsonb,
  old_value jsonb,
  status text not null default 'pending'
    check (status in ('pending', 'executed', 'rejected', 'cancelled', 'expired')),
  approvals jsonb not null default '[]'::jsonb,
  requested_by uuid not null,
  requested_name text,
  requested_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '24 hours',
  reason text not null,
  closed_by uuid,
  closed_name text,
  closed_at timestamptz,
  close_reason text
);
alter table public.admin_approvals enable row level security;
drop policy if exists admin_approvals_read on public.admin_approvals;
create policy admin_approvals_read on public.admin_approvals for select to authenticated
  using (public.admin_has_perm('settings.view'));

-- ---------------------------------------------------------------------------
-- Retention and legal hold
-- ---------------------------------------------------------------------------
create table if not exists public.admin_retention_policies (
  record_type text primary key,
  label text not null,
  years int not null check (years between 0 and 50),
  action text not null check (action in ('anonymise', 'delete', 'keep')),
  basis text,
  sort int not null default 0,
  updated_at timestamptz not null default now(),
  updated_name text
);
insert into public.admin_retention_policies(record_type, label, years, action, basis, sort) values
  ('wallet_ledger', 'Wallet ledger and transactions', 7, 'anonymise', 'Financial record keeping (target 7 years)', 1),
  ('deposits', 'Deposits and payment records', 7, 'anonymise', 'Financial record keeping', 2),
  ('giftcards', 'Gift card records', 7, 'anonymise', 'Financial record keeping', 3),
  ('kyc', 'KYC documents and data', 5, 'delete', 'After account closure; NDPA data minimisation', 4),
  ('cases', 'Complaints and disputes', 5, 'anonymise', 'Consumer protection and complaints handling', 5),
  ('support', 'Support tickets', 3, 'anonymise', 'Service records', 6),
  ('devices', 'Device and sign-in records', 2, 'delete', 'Security monitoring', 7),
  ('audit', 'Admin audit log', 7, 'keep', 'Tamper-resistant accountability record', 8)
on conflict (record_type) do nothing;

create table if not exists public.admin_legal_holds (
  id uuid primary key default gen_random_uuid(),
  ref text unique not null default ('LH-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6))),
  user_id uuid not null references auth.users(id) on delete restrict,
  scope text not null default 'all' check (scope in ('all', 'financial', 'chats', 'kyc')),
  authority text,
  authority_ref text,
  reason text not null,
  placed_by uuid,
  placed_name text,
  placed_at timestamptz not null default now(),
  released_by uuid,
  released_name text,
  released_at timestamptz,
  release_reason text
);
create index if not exists admin_legal_holds_user on public.admin_legal_holds(user_id) where released_at is null;
alter table public.admin_retention_policies enable row level security;
alter table public.admin_legal_holds enable row level security;
drop policy if exists admin_retention_read on public.admin_retention_policies;
create policy admin_retention_read on public.admin_retention_policies for select to authenticated
  using (public.admin_has_perm('settings.view'));
drop policy if exists admin_legal_holds_read on public.admin_legal_holds;
create policy admin_legal_holds_read on public.admin_legal_holds for select to authenticated
  using (public.admin_has_perm('compliance.retention'));

-- A user's records cannot be deleted while a legal hold is active, including
-- when the user closes their account (the delete fails as a whole).
create or replace function public.legal_hold_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := case tg_table_name when 'profiles' then (to_jsonb(old)->>'id')::uuid
                                 else (to_jsonb(old)->>'user_id')::uuid end;
begin
  if exists (select 1 from public.admin_legal_holds where user_id = uid and released_at is null) then
    raise exception 'These records are under legal hold and cannot be deleted.' using errcode = '42501';
  end if;
  return old;
end $$;

do $$
declare t text;
begin
  foreach t in array array['profiles', 'wallets', 'wallet_transactions', 'wallet_topups',
                           'kyc_submissions', 'support_requests', 'web_devices']
  loop
    execute format('drop trigger if exists aa_legal_hold_guard on public.%I', t);
    execute format('create trigger aa_legal_hold_guard before delete on public.%I
                    for each row execute function public.legal_hold_guard()', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Settings
-- ---------------------------------------------------------------------------
create table if not exists public.admin_settings (
  key text primary key,
  value jsonb not null,
  label text not null,
  grp text not null,
  critical boolean not null default false,
  sort int not null default 0,
  updated_at timestamptz not null default now(),
  updated_name text
);
insert into public.admin_settings(key, value, label, grp, critical, sort) values
  ('site_name', '"SchatzApp Admin"', 'Panel name', 'general', false, 1),
  ('timezone', '"Africa/Lagos"', 'Default timezone', 'general', false, 2),
  ('date_format', '"MMM DD, YYYY"', 'Date format', 'general', false, 3),
  ('support_email', '"support@schatzapp.com"', 'Support email shown to users', 'general', false, 4),
  ('items_per_page', '20', 'Rows per page in tables', 'general', false, 5)
on conflict (key) do nothing;
alter table public.admin_settings enable row level security;
drop policy if exists admin_settings_read on public.admin_settings;
create policy admin_settings_read on public.admin_settings for select to authenticated
  using (public.admin_has_perm('settings.view'));

-- ---------------------------------------------------------------------------
-- Approvals
-- ---------------------------------------------------------------------------
create or replace function public.admin_need_fresh_auth(p_ref text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.admin_is_super() then
    raise exception 'Only Super Admins can do this.' using errcode = '42501';
  end if;
  if not public.admin_fresh_auth(10) then
    raise exception 'Confirm with your password and authenticator code first.' using errcode = '42501';
  end if;
end $$;

create or replace function public.admin_super_count()
returns int
language sql
stable
security definer
set search_path = public
as $$
  select count(*)::int from public.admin_users a join public.admin_roles r on r.id = a.role_id
   where r.is_super and a.status = 'active';
$$;

create or replace function public.admin_approval_execute(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.admin_approvals;
  new_role uuid;
begin
  select * into a from public.admin_approvals where id = p_id;
  perform set_config('schatz.allow_super_change', 'on', true);
  if a.kind = 'promote_super' then
    update public.admin_users set role_id = (select id from public.admin_roles where key = 'super_admin')
     where user_id = a.target_admin;
  elsif a.kind = 'remove_super' then
    select id into new_role from public.admin_roles
     where key = coalesce(a.payload->>'new_role', 'administrator') and not is_super;
    update public.admin_users set role_id = new_role where user_id = a.target_admin;
  elsif a.kind = 'bank_account' then
    if exists (select 1 from public.bank_transfer_settings) then
      update public.bank_transfer_settings
         set account_name = a.payload->>'account_name', bank_name = a.payload->>'bank_name',
             iban = a.payload->>'iban', currency = a.payload->>'currency', updated_at = now()
       where id = (select id from public.bank_transfer_settings order by updated_at desc limit 1);
    else
      insert into public.bank_transfer_settings(account_name, bank_name, iban, currency, updated_at)
      values (a.payload->>'account_name', a.payload->>'bank_name', a.payload->>'iban',
              a.payload->>'currency', now());
    end if;
  elsif a.kind = 'retention_change' then
    update public.admin_retention_policies
       set years = (a.payload->>'years')::int, action = a.payload->>'action',
           updated_at = now(), updated_name = 'Approved (' || a.ref || ')'
     where record_type = a.payload->>'record_type';
  elsif a.kind = 'setting_change' then
    update public.admin_settings set value = a.payload->'value', updated_at = now(),
           updated_name = 'Approved (' || a.ref || ')'
     where key = a.payload->>'key';
  end if;
  perform set_config('schatz.allow_super_change', 'off', true);
  update public.admin_approvals set status = 'executed', closed_at = now() where id = p_id;
  perform public.admin_log('Executed Approval', 'Security',
    a.ref || ' · ' || a.title || ' (approved by two Super Admins)', a.reason,
    a.old_value, a.payload, null, a.ref);
end $$;
revoke all on function public.admin_approval_execute(uuid) from public, anon, authenticated;

create or replace function public.admin_approval_request(
  p_kind text, p_target uuid, p_payload jsonb, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  t record;
  ttl text;
  old jsonb;
  pl jsonb := coalesce(p_payload, '{}'::jsonb);
  r public.admin_approvals;
begin
  perform public.admin_need_reason(p_reason);
  begin
    perform public.admin_need_fresh_auth(p_kind);
  exception when others then
    perform public.admin_log('Approval Attempt Failed', 'Security',
      replace(p_kind, '_', ' ') || ' · ' || sqlerrm, p_reason, null, null, null, null, 'failed');
    return jsonb_build_object('error', sqlerrm);
  end;

  if p_kind in ('promote_super', 'remove_super') then
    select a.*, ro.is_super into t from public.admin_users a
      join public.admin_roles ro on ro.id = a.role_id where a.user_id = p_target;
    if t.user_id is null or t.status <> 'active' then
      raise exception 'Choose an active admin.' using errcode = '22023';
    end if;
    if p_target = auth.uid() then
      raise exception 'You cannot request this for yourself.' using errcode = '42501';
    end if;
  end if;

  if p_kind = 'promote_super' then
    if t.is_super then raise exception 'This admin is already a Super Admin.' using errcode = '22023'; end if;
    if public.admin_super_count() < 2 then
      raise exception 'Two Super Admins are needed first. The second is set up directly by the system owner.'
        using errcode = '22023';
    end if;
    ttl := 'Promote ' || t.full_name || ' to Super Admin';
  elsif p_kind = 'remove_super' then
    if not t.is_super then raise exception 'This admin is not a Super Admin.' using errcode = '22023'; end if;
    if public.admin_super_count() < 3 then
      raise exception 'At least two Super Admins must remain, so one cannot be removed now.'
        using errcode = '22023';
    end if;
    ttl := 'Remove Super Admin from ' || t.full_name;
  elsif p_kind = 'bank_account' then
    if coalesce(pl->>'account_name', '') = '' or coalesce(pl->>'bank_name', '') = ''
       or coalesce(pl->>'iban', '') = '' or coalesce(pl->>'currency', '') = '' then
      raise exception 'Fill in every bank field.' using errcode = '22023';
    end if;
    pl := jsonb_build_object('account_name', trim(pl->>'account_name'), 'bank_name', trim(pl->>'bank_name'),
            'iban', upper(replace(trim(pl->>'iban'), ' ', '')), 'currency', upper(trim(pl->>'currency')));
    select to_jsonb(b) - 'id' into old from public.bank_transfer_settings b order by updated_at desc limit 1;
    ttl := 'Change bank account users pay into';
  elsif p_kind = 'retention_change' then
    select to_jsonb(p) into old from public.admin_retention_policies p where record_type = pl->>'record_type';
    if old is null then raise exception 'Unknown record type.' using errcode = '22023'; end if;
    if (pl->>'years')::int not between 0 and 50 or pl->>'action' not in ('anonymise', 'delete', 'keep') then
      raise exception 'Choose valid years and action.' using errcode = '22023';
    end if;
    ttl := 'Change retention: ' || (old->>'label');
  elsif p_kind = 'setting_change' then
    select to_jsonb(s) into old from public.admin_settings s where key = pl->>'key' and critical;
    if old is null then raise exception 'Not a critical setting.' using errcode = '22023'; end if;
    ttl := 'Change setting: ' || (old->>'label');
  else
    raise exception 'Unknown request.' using errcode = '22023';
  end if;

  if exists (select 1 from public.admin_approvals where kind = p_kind and status = 'pending'
               and expires_at > now() and coalesce(target_admin::text, '') = coalesce(p_target::text, '')
               and (p_kind not in ('retention_change', 'setting_change')
                    or payload->>'record_type' = pl->>'record_type' or payload->>'key' = pl->>'key')) then
    raise exception 'A request like this is already waiting.' using errcode = '22023';
  end if;

  insert into public.admin_approvals(kind, title, target_admin, payload, old_value, approvals,
    requested_by, requested_name, reason)
  values (p_kind, ttl, p_target, pl, old,
    jsonb_build_array(jsonb_build_object('id', auth.uid(), 'name', public.admin_name(), 'at', now())),
    auth.uid(), public.admin_name(), p_reason)
  returning * into r;
  perform public.admin_log('Requested Approval', 'Security', r.ref || ' · ' || ttl || ' (1 of 2)',
    p_reason, old, pl, null, r.ref, 'pending');
  return jsonb_build_object('id', r.id, 'ref', r.ref);
end $$;

create or replace function public.admin_approval_approve(p_id uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.admin_approvals;
begin
  perform public.admin_need_reason(p_reason);
  select * into a from public.admin_approvals where id = p_id for update;
  if not found then raise exception 'Request not found.' using errcode = 'P0002'; end if;
  begin
    perform public.admin_need_fresh_auth(a.ref);
    if a.status <> 'pending' then
      raise exception 'This request is already %.', a.status using errcode = '22023';
    end if;
    if a.expires_at <= now() then
      raise exception 'This request expired. Ask for a new one.' using errcode = '22023';
    end if;
    if a.target_admin = auth.uid() then
      raise exception 'You cannot approve a request about yourself.' using errcode = '42501';
    end if;
    if exists (select 1 from jsonb_array_elements(a.approvals) x where (x->>'id')::uuid = auth.uid()) then
      raise exception 'You already approved this. A different Super Admin must approve.' using errcode = '42501';
    end if;
  exception when others then
    -- Returned (not raised) so the failed attempt stays in the audit log.
    perform public.admin_log('Approval Attempt Failed', 'Security', a.ref || ' · ' || sqlerrm,
      p_reason, null, null, null, a.ref, 'failed');
    return jsonb_build_object('error', sqlerrm);
  end;

  update public.admin_approvals
     set approvals = approvals || jsonb_build_array(jsonb_build_object('id', auth.uid(),
           'name', public.admin_name(), 'at', now(), 'reason', p_reason))
   where id = p_id;
  perform public.admin_log('Approved Request', 'Security', a.ref || ' · ' || a.title || ' (2 of 2)',
    p_reason, null, null, null, a.ref);
  perform public.admin_approval_execute(p_id);
  return jsonb_build_object('status', 'executed');
end $$;

-- Reject (any other Super Admin) or cancel (the requester).
create or replace function public.admin_approval_reject(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.admin_approvals;
  mine boolean;
begin
  perform public.admin_need_reason(p_reason);
  if not public.admin_is_super() then
    raise exception 'Only Super Admins can do this.' using errcode = '42501';
  end if;
  select * into a from public.admin_approvals where id = p_id for update;
  if not found then raise exception 'Request not found.' using errcode = 'P0002'; end if;
  if a.status <> 'pending' then
    raise exception 'This request is already %.', a.status using errcode = '22023';
  end if;
  mine := a.requested_by = auth.uid();
  update public.admin_approvals
     set status = case when mine then 'cancelled' else 'rejected' end,
         closed_by = auth.uid(), closed_name = public.admin_name(), closed_at = now(),
         close_reason = p_reason
   where id = p_id;
  perform public.admin_log(case when mine then 'Cancelled Request' else 'Rejected Request' end,
    'Security', a.ref || ' · ' || a.title, p_reason, null, null, null, a.ref);
end $$;

create or replace function public.admin_approvals_list()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.admin_require('settings.view');
  update public.admin_approvals set status = 'expired', closed_at = now()
   where status = 'pending' and expires_at <= now();
  return jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(a) || jsonb_build_object(
        'target_name', (select full_name from public.admin_users where user_id = a.target_admin),
        'target_email', (select email from public.admin_users where user_id = a.target_admin))
        order by (a.status = 'pending') desc, a.requested_at desc)
      from public.admin_approvals a), '[]'::jsonb),
    'super_count', public.admin_super_count(),
    'i_am_super', public.admin_is_super(),
    'fresh', public.admin_fresh_auth(10));
end $$;

-- ---------------------------------------------------------------------------
-- Retention, legal hold
-- ---------------------------------------------------------------------------
create or replace function public.admin_retention_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  y int;
  held uuid[] := coalesce((select array_agg(user_id) from public.admin_legal_holds where released_at is null), '{}');
begin
  perform public.admin_require('settings.view');
  return jsonb_build_object(
    'policies', coalesce((select jsonb_agg(to_jsonb(p) || jsonb_build_object('due',
        case p.record_type
          when 'wallet_ledger' then (select count(*) from public.wallet_transactions
            where created_at < now() - make_interval(years => p.years) and not (user_id = any(held)))
          when 'deposits' then (select count(*) from public.wallet_topups
            where created_at < now() - make_interval(years => p.years) and not (user_id = any(held)))
          when 'giftcards' then (select count(*) from public.schatz_giftcards
            where created_at < now() - make_interval(years => p.years))
          when 'kyc' then (select count(*) from public.kyc_submissions
            where created_at < now() - make_interval(years => p.years) and not (user_id = any(held)))
          when 'cases' then (select count(*) from public.admin_cases
            where created_at < now() - make_interval(years => p.years))
          when 'support' then (select count(*) from public.support_requests
            where created_at < now() - make_interval(years => p.years) and not (user_id = any(held)))
          when 'devices' then (select count(*) from public.web_devices
            where created_at < now() - make_interval(years => p.years) and not (user_id = any(held)))
          else 0 end) order by p.sort)
      from public.admin_retention_policies p), '[]'::jsonb),
    'holds', case when public.admin_has_perm('compliance.retention') then
        coalesce((select jsonb_agg(to_jsonb(h) || jsonb_build_object(
          'user_name', (select full_name from public.profiles where id = h.user_id),
          'user_phone', (select phone_number from public.profiles where id = h.user_id))
          order by (h.released_at is null) desc, h.placed_at desc)
        from public.admin_legal_holds h), '[]'::jsonb) else null end);
end $$;

create or replace function public.admin_legal_hold_place(
  p_user uuid, p_scope text, p_authority text, p_authority_ref text, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  h public.admin_legal_holds;
begin
  perform public.admin_require('compliance.retention');
  perform public.admin_need_reason(p_reason);
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'User not found.' using errcode = 'P0002';
  end if;
  insert into public.admin_legal_holds(user_id, scope, authority, authority_ref, reason, placed_by, placed_name)
  values (p_user, coalesce(p_scope, 'all'), nullif(trim(coalesce(p_authority, '')), ''),
          nullif(trim(coalesce(p_authority_ref, '')), ''), p_reason, auth.uid(), public.admin_name())
  returning * into h;
  perform public.admin_log('Placed Legal Hold', 'Compliance', h.ref || ' · ' || h.scope ||
    coalesce(' · ' || h.authority, ''), p_reason, null,
    jsonb_build_object('scope', h.scope, 'authority', h.authority, 'authority_ref', h.authority_ref),
    p_user, h.ref);
  return jsonb_build_object('id', h.id, 'ref', h.ref);
end $$;

create or replace function public.admin_legal_hold_release(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  h public.admin_legal_holds;
begin
  perform public.admin_require('compliance.retention');
  perform public.admin_need_reason(p_reason);
  select * into h from public.admin_legal_holds where id = p_id for update;
  if not found or h.released_at is not null then
    raise exception 'Active hold not found.' using errcode = 'P0002';
  end if;
  update public.admin_legal_holds
     set released_at = now(), released_by = auth.uid(), released_name = public.admin_name(),
         release_reason = p_reason
   where id = p_id;
  perform public.admin_log('Released Legal Hold', 'Compliance', h.ref, p_reason,
    jsonb_build_object('active', true), jsonb_build_object('active', false), h.user_id, h.ref);
end $$;

-- ---------------------------------------------------------------------------
-- Settings, countries, security overview, system health
-- ---------------------------------------------------------------------------
create or replace function public.admin_settings_get()
returns jsonb
language plpgsql
stable
security definer
set search_path = public, auth
as $$
begin
  perform public.admin_require('settings.view');
  return jsonb_build_object(
    'settings', coalesce((select jsonb_agg(to_jsonb(s) order by s.grp, s.sort)
                 from public.admin_settings s), '[]'::jsonb),
    'countries', coalesce((select jsonb_agg(to_jsonb(c) || jsonb_build_object(
        'users', (select count(*) from public.profiles p
                   where ltrim(p.phone_number, '+') like ltrim(c.dial_code, '+') || '%'))
        order by c.name) from public.supported_countries c), '[]'::jsonb),
    'bank', (select to_jsonb(b) - 'id' from public.bank_transfer_settings b order by updated_at desc limit 1),
    'security', jsonb_build_object(
      'admins', (select count(*) from public.admin_users where status = 'active'),
      'admins_mfa', (select count(*) from public.admin_users a where a.status = 'active'
                      and exists (select 1 from auth.mfa_factors f where f.user_id = a.user_id
                                    and f.status = 'verified')),
      'supers', public.admin_super_count(),
      'failed_7d', (select count(*) from public.admin_audit_log
                     where status = 'failed' and created_at > now() - interval '7 days'),
      'sign_ins_7d', (select count(*) from public.admin_audit_log
                       where action = 'Signed In' and created_at > now() - interval '7 days'),
      'sensitive_views_7d', (select count(*) from public.admin_audit_log
                              where action like 'Viewed%' and created_at > now() - interval '7 days')));
end $$;

create or replace function public.admin_setting_save(p_key text, p_value jsonb, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.admin_settings;
begin
  perform public.admin_require('settings.manage');
  perform public.admin_need_reason(p_reason);
  select * into s from public.admin_settings where key = p_key for update;
  if not found then raise exception 'Unknown setting.' using errcode = 'P0002'; end if;
  if s.critical then
    raise exception 'This is a critical setting. Send it for two-Super-Admin approval.' using errcode = '42501';
  end if;
  update public.admin_settings set value = p_value, updated_at = now(), updated_name = public.admin_name()
   where key = p_key;
  perform public.admin_log('Changed Setting', 'System Settings', s.label, p_reason,
    jsonb_build_object('value', s.value), jsonb_build_object('value', p_value));
end $$;

-- Turning a country off stops new sign-ups from it in the app.
create or replace function public.admin_country_save(
  p_iso text, p_name text, p_dial text, p_currency text, p_active boolean, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  old jsonb;
begin
  perform public.admin_require('settings.manage');
  perform public.admin_need_reason(p_reason);
  if p_iso !~ '^[A-Za-z]{2}$' or coalesce(trim(p_name), '') = '' or p_dial !~ '^\+?[0-9]{1,4}$'
     or p_currency !~ '^[A-Za-z]{3}$' then
    raise exception 'Use a 2-letter country code, a dial code like +234 and a 3-letter currency.'
      using errcode = '22023';
  end if;
  select to_jsonb(c) into old from public.supported_countries c where iso_code = upper(p_iso);
  insert into public.supported_countries(iso_code, name, dial_code, currency_code, is_active)
  values (upper(p_iso), trim(p_name), '+' || ltrim(p_dial, '+'), upper(p_currency), coalesce(p_active, true))
  on conflict (iso_code) do update
    set name = excluded.name, dial_code = excluded.dial_code,
        currency_code = excluded.currency_code, is_active = excluded.is_active;
  perform public.admin_log(case when old is null then 'Added Country' else 'Changed Country' end,
    'System Settings', trim(p_name) || ' (' || upper(p_iso) || ')' ||
      case when coalesce(p_active, true) then '' else ' · sign-ups off' end,
    p_reason, old, jsonb_build_object('name', p_name, 'dial', p_dial, 'currency', p_currency,
      'active', p_active));
end $$;

create or replace function public.admin_system_health()
returns jsonb
language plpgsql
security definer
set search_path = public, storage
as $$
declare
  chain jsonb;
begin
  perform public.admin_require('system.health');
  chain := public.admin_audit_verify();
  return jsonb_build_object(
    'db_size', pg_database_size(current_database()),
    'tables', coalesce((select jsonb_agg(jsonb_build_object('name', relname, 'rows', n_live_tup,
        'size', pg_total_relation_size(relid)) order by pg_total_relation_size(relid) desc)
      from (select * from pg_stat_user_tables where schemaname = 'public'
             order by pg_total_relation_size(relid) desc limit 8) t), '[]'::jsonb),
    'storage', coalesce((select jsonb_agg(jsonb_build_object('bucket', bucket_id, 'files', c, 'size', s)
        order by s desc)
      from (select bucket_id, count(*) c, coalesce(sum((metadata->>'size')::bigint), 0) s
              from storage.objects group by 1) x), '[]'::jsonb),
    'failed_txn_24h', (select count(*) from public.wallet_transactions
                        where status = 'failed' and created_at > now() - interval '24 hours'),
    'stuck_purchases', (select count(*) from public.wallet_transactions
                         where status = 'pending' and created_at < now() - interval '15 minutes'),
    'pending_deposits', (select count(*) from public.wallet_topups where status = 'pending'),
    'active_web_sessions', (select count(*) from public.web_devices
                             where revoked_at is null and (expires_at is null or expires_at > now())),
    'online_users', (select count(*) from public.profiles where is_online),
    'messages_24h', (select count(*) from public.messages where created_at > now() - interval '24 hours'),
    'calls_24h', (select count(*) from public.calls where started_at > now() - interval '24 hours'),
    'failed_calls_24h', (select count(*) from public.calls where started_at > now() - interval '24 hours'
                          and status::text in ('failed', 'missed')),
    'audit_chain', chain,
    'last_audit', (select max(created_at) from public.admin_audit_log),
    'checked_at', now());
end $$;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------
revoke all on function public.admin_fresh_auth(int) from public, anon;
grant execute on function public.admin_fresh_auth(int) to authenticated;
revoke all on function public.admin_need_fresh_auth(text) from public, anon, authenticated;
revoke all on function public.admin_super_count() from public, anon;
do $$
declare f text;
begin
  foreach f in array array[
    'admin_approval_request(text, uuid, jsonb, text)', 'admin_approval_approve(uuid, text)',
    'admin_approval_reject(uuid, text)', 'admin_approvals_list()', 'admin_retention_overview()',
    'admin_legal_hold_place(uuid, text, text, text, text)', 'admin_legal_hold_release(uuid, text)',
    'admin_settings_get()', 'admin_setting_save(text, jsonb, text)',
    'admin_country_save(text, text, text, text, boolean, text)', 'admin_system_health()',
    'admin_super_count()']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
