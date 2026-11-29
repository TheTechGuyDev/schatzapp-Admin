-- =============================================================================
-- SchatzApp Admin Panel · Migration 004 · Users, investigation, KYC
--
-- Part A closes holes where the app could change protected values directly:
--   * wallets: a user could set their own balance, status or KYC result
--   * wallet_transactions: a user could insert or edit ledger rows
--   * schatz_giftcards / gift_cards: a user could create their own cards
--   * kyc_submissions: a user could mark their own KYC as verified
--   * profiles: a user could lift their own suspension
--   * credit_wallet_topup: credited any amount instantly with no payment
--     check. Top-ups now wait for admin approval (Deposits module).
-- Rows written by SECURITY DEFINER functions (current_user = owner) are not
-- affected, so all existing RPCs keep working.
--
-- Part B is the admin side: account status (restricted / suspended /
-- blocked), wallet restrictions and investigation flags, enforced by
-- triggers so the app cannot bypass them; plus user list, profile,
-- investigation and KYC review functions. Every action needs a reason and
-- is written to the audit log.
-- =============================================================================

-- True when the statement comes straight from the app (anon key + user JWT),
-- not from a SECURITY DEFINER function.
create or replace function public.from_client()
returns boolean
language sql
stable
as $$ select current_user in ('authenticated', 'anon') $$;

-- ---------------------------------------------------------------------------
-- A1. wallets
-- ---------------------------------------------------------------------------
create or replace function public.wallets_client_guard()
returns trigger
language plpgsql
as $$
begin
  if not public.from_client() then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.balance := 0;
    new.schatz_balance := 0;
    new.kyc_status := 'not_started';
    new.wallet_status := 'active';
    new.pin_hash := null;
    new.pin_attempt_count := 0;
    new.pin_blocked_until := null;
    new.pin_verified_until := null;
    new.reset_token := null;
    new.reset_token_expires_at := null;
    new.reset_attempt_count := 0;
    new.reset_blocked_until := null;
    new.schatz_account_number := null;
    new.social_topup_account_number := null;
    new.crypto_topup_account_number := null;
    return new;
  end if;
  if new.id is distinct from old.id
     or new.user_id is distinct from old.user_id
     or new.balance is distinct from old.balance
     or new.schatz_balance is distinct from old.schatz_balance
     or new.currency is distinct from old.currency
     or new.wallet_status is distinct from old.wallet_status
     or new.schatz_account_number is distinct from old.schatz_account_number
     or new.social_topup_account_number is distinct from old.social_topup_account_number
     or new.crypto_topup_account_number is distinct from old.crypto_topup_account_number
     or new.pin_hash is distinct from old.pin_hash
     or new.pin_attempt_count is distinct from old.pin_attempt_count
     or new.pin_blocked_until is distinct from old.pin_blocked_until
     or new.pin_verified_until is distinct from old.pin_verified_until
     or new.reset_token is distinct from old.reset_token
     or new.reset_token_expires_at is distinct from old.reset_token_expires_at
     or new.reset_attempt_count is distinct from old.reset_attempt_count
     or new.reset_blocked_until is distinct from old.reset_blocked_until then
    raise exception 'This wallet field can only be changed by SchatzApp.'
      using errcode = '42501';
  end if;
  -- KYC: the app may only move to "pending" (after submitting documents).
  if new.kyc_status is distinct from old.kyc_status
     and not (new.kyc_status = 'pending'
              and old.kyc_status in ('not_started', 'rejected')) then
    raise exception 'KYC status can only be changed by a reviewer.'
      using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists aa_wallets_client_guard on public.wallets;
create trigger aa_wallets_client_guard
  before insert or update on public.wallets
  for each row execute function public.wallets_client_guard();

-- ---------------------------------------------------------------------------
-- A2. Ledger and gift cards: the app reads only; writes go through RPCs.
-- ---------------------------------------------------------------------------
do $$
declare p record;
begin
  for p in
    select tablename, policyname from pg_policies
     where schemaname = 'public'
       and ((tablename = 'wallet_transactions' and cmd in ('INSERT', 'UPDATE', 'DELETE'))
         or (tablename = 'schatz_giftcards' and cmd in ('INSERT', 'UPDATE', 'DELETE'))
         or (tablename = 'gift_cards' and cmd in ('INSERT', 'UPDATE', 'DELETE'))
         or (tablename = 'wallet_topups' and cmd in ('INSERT', 'UPDATE', 'DELETE')))
  loop
    execute format('drop policy %I on public.%I', p.policyname, p.tablename);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- A3. KYC submissions: the app submits; only reviewers decide.
-- ---------------------------------------------------------------------------
create or replace function public.kyc_client_guard()
returns trigger
language plpgsql
as $$
begin
  if not public.from_client() then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.status := 'pending';
    new.reviewed_at := null;
    new.reviewed_by := null;
    new.rejection_reason := null;
    new.rejection_reasons := null;
    new.submitted_at := coalesce(new.submitted_at, now());
    return new;
  end if;
  if new.status is distinct from old.status
     or new.reviewed_at is distinct from old.reviewed_at
     or new.reviewed_by is distinct from old.reviewed_by
     or new.rejection_reason is distinct from old.rejection_reason
     or new.rejection_reasons is distinct from old.rejection_reasons
     or new.user_id is distinct from old.user_id then
    raise exception 'KYC decisions are made by SchatzApp reviewers.'
      using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists aa_kyc_client_guard on public.kyc_submissions;
create trigger aa_kyc_client_guard
  before insert or update on public.kyc_submissions
  for each row execute function public.kyc_client_guard();

-- ---------------------------------------------------------------------------
-- A4. Profiles: account status is set by admins only.
-- ---------------------------------------------------------------------------
create or replace function public.profiles_client_guard()
returns trigger
language plpgsql
as $$
begin
  if not public.from_client() then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.chat_status := 'active';
  elsif new.chat_status is distinct from old.chat_status then
    raise exception 'Account status can only be changed by SchatzApp.'
      using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists aa_profiles_client_guard on public.profiles;
create trigger aa_profiles_client_guard
  before insert or update on public.profiles
  for each row execute function public.profiles_client_guard();

-- Name change requests always start as pending.
create or replace function public.name_change_client_guard()
returns trigger
language plpgsql
as $$
begin
  if public.from_client() then
    new.status := 'pending';
    new.admin_note := null;
    new.reviewed_at := null;
    new.reviewed_by := null;
  end if;
  return new;
end $$;

drop trigger if exists aa_name_change_client_guard on public.name_change_requests;
create trigger aa_name_change_client_guard
  before insert on public.name_change_requests
  for each row execute function public.name_change_client_guard();

-- ---------------------------------------------------------------------------
-- A5. Top-ups wait for approval instead of crediting instantly.
-- ---------------------------------------------------------------------------
create or replace function public.credit_wallet_topup(
  p_amount_schatz numeric, p_reference text,
  p_method text default 'bank_transfer')
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  w record;
begin
  if v_user_id is null then
    return json_build_object('success', false, 'message', 'Not authenticated');
  end if;
  if p_amount_schatz is null or p_amount_schatz <= 0 then
    return json_build_object('success', false, 'message', 'Invalid amount');
  end if;
  select balance, schatz_balance into w from public.wallets
   where user_id = v_user_id;
  if not found then
    return json_build_object('success', false, 'message', 'Wallet not found');
  end if;
  if exists (select 1 from public.wallet_topups where reference = p_reference) then
    return json_build_object('success', false, 'message', 'Duplicate reference');
  end if;

  insert into public.wallet_topups (user_id, amount_schatz, method, reference, status)
  values (v_user_id, p_amount_schatz, coalesce(p_method, 'bank_transfer'),
          p_reference, 'pending');

  return json_build_object(
    'success', true,
    'pending', true,
    'status', 'pending',
    'message', 'Top-up received. Your wallet will be credited once your payment is confirmed.',
    'new_balance', w.balance,
    'new_schatz_balance', w.schatz_balance);
end $$;

-- =============================================================================
-- Part B. Admin side
-- =============================================================================

create table if not exists public.admin_user_state (
  user_id uuid primary key references auth.users(id) on delete cascade,
  status text not null default 'active'
    check (status in ('active', 'restricted', 'suspended', 'blocked')),
  status_until timestamptz,
  status_reason text,
  wallet_blocks text[] not null default '{}',
  wallet_reason text,
  flagged boolean not null default false,
  flag_reason text,
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.admin_user_notes (
  id bigserial primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  admin_id uuid,
  admin_name text,
  body text not null,
  created_at timestamptz not null default now()
);
create index if not exists admin_user_notes_user on public.admin_user_notes(user_id, created_at desc);

alter table public.admin_user_state enable row level security;
alter table public.admin_user_notes enable row level security;
drop policy if exists admin_user_state_read on public.admin_user_state;
create policy admin_user_state_read on public.admin_user_state
  for select to authenticated using (public.admin_has_perm('users.view'));
drop policy if exists admin_user_notes_read on public.admin_user_notes;
create policy admin_user_notes_read on public.admin_user_notes
  for select to authenticated using (public.admin_has_perm('users.notes'));

-- Effective status: a suspension past its end date counts as active.
create or replace function public.user_effective_status(p_user uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select case when s.status = 'suspended' and s.status_until is not null
                     and s.status_until <= now() then 'active'
                else s.status end
      from public.admin_user_state s where s.user_id = p_user), 'active');
$$;

-- Raises if the account may not do this. p_action: chat | transfers |
-- withdrawals | topups | giftcards | airtime
create or replace function public.account_guard(p_user uuid, p_action text)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  st text;
  blocks text[];
begin
  if p_user is null or current_setting('schatz.admin_op', true) = 'on' then
    return;
  end if;
  st := public.user_effective_status(p_user);
  if st <> 'active' then
    raise exception 'This account is %. Please contact SchatzApp support.', st
      using errcode = '42501';
  end if;
  if p_action <> 'chat' then
    select wallet_blocks into blocks from public.admin_user_state
     where user_id = p_user;
    if blocks is not null and p_action = any(blocks) then
      raise exception 'This wallet action is restricted on your account. Please contact SchatzApp support.'
        using errcode = '42501';
    end if;
  end if;
end $$;

create or replace function public.guard_message_sender()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.message_type <> 'system' then
    perform public.account_guard(new.sender_id, 'chat');
  end if;
  return new;
end $$;
drop trigger if exists aa_guard_message_sender on public.messages;
create trigger aa_guard_message_sender
  before insert on public.messages
  for each row execute function public.guard_message_sender();

create or replace function public.guard_call_caller()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.account_guard(new.caller_id, 'chat');
  return new;
end $$;
drop trigger if exists aa_guard_call_caller on public.calls;
create trigger aa_guard_call_caller
  before insert on public.calls
  for each row execute function public.guard_call_caller();

create or replace function public.guard_wallet_txn()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  act text := case new.type::text
    when 'send_money_out' then 'transfers'
    when 'schatz_transfer_out' then 'transfers'
    when 'airtime' then 'airtime'
    when 'data' then 'airtime'
    when 'giftcard_purchase' then 'giftcards'
    when 'schatz_purchase' then 'giftcards'
    when 'topup' then 'topups'
    else null end;
begin
  if act is not null then
    perform public.account_guard(new.user_id, act);
  end if;
  return new;
end $$;
drop trigger if exists aa_guard_wallet_txn on public.wallet_transactions;
create trigger aa_guard_wallet_txn
  before insert on public.wallet_transactions
  for each row execute function public.guard_wallet_txn();

create or replace function public.guard_wallet_topup()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.account_guard(new.user_id, 'topups');
  return new;
end $$;
drop trigger if exists aa_guard_wallet_topup on public.wallet_topups;
create trigger aa_guard_wallet_topup
  before insert on public.wallet_topups
  for each row execute function public.guard_wallet_topup();

-- ---------------------------------------------------------------------------
-- B1. User list
-- ---------------------------------------------------------------------------
create or replace function public.admin_users_list(
  p_search text default null, p_limit int default 2000)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, auth
as $$
declare
  q text := nullif(lower(trim(coalesce(p_search, ''))), '');
begin
  perform public.admin_require('users.view');
  return coalesce((
    select jsonb_agg(r order by r->>'created_at' desc)
      from (
        select jsonb_build_object(
          'id', p.id,
          'name', p.full_name,
          'username', coalesce(p.username, ''),
          'avatar_url', p.avatar_url,
          'email', coalesce(w.email, u.email, ''),
          'phone', coalesce(p.phone_number, u.phone, ''),
          'account_no', coalesce(w.social_topup_account_number, ''),
          'sfz_no', coalesce(w.schatz_account_number, ''),
          'country_code', coalesce(w.wallet_country_code, ''),
          'country', coalesce(c.name, ''),
          'status', public.user_effective_status(p.id),
          'status_until', s.status_until,
          'wallet_blocks', coalesce(to_jsonb(s.wallet_blocks), '[]'::jsonb),
          'flagged', coalesce(s.flagged, false),
          'kyc', coalesce(w.kyc_status::text, 'none'),
          'has_wallet', w.id is not null,
          'sfz_balance', coalesce(w.schatz_balance, 0),
          'local_balance', coalesce(w.balance, 0),
          'currency', coalesce(w.currency, ''),
          'created_at', p.created_at,
          'last_seen_at', coalesce(p.last_seen_at, u.last_sign_in_at),
          'last_sign_in_at', u.last_sign_in_at,
          'is_online', p.is_online) r
          from public.profiles p
          left join auth.users u on u.id = p.id
          left join public.wallets w on w.user_id = p.id
          left join public.supported_countries c on c.iso_code = w.wallet_country_code
          left join public.admin_user_state s on s.user_id = p.id
         where q is null
            or lower(p.full_name) like '%' || q || '%'
            or lower(coalesce(p.username, '')) like '%' || q || '%'
            or lower(coalesce(w.email, u.email, '')) like '%' || q || '%'
            or coalesce(p.phone_number, '') like '%' || q || '%'
            or lower(coalesce(w.schatz_account_number, '')) like '%' || q || '%'
            or coalesce(w.social_topup_account_number, '') like '%' || q || '%'
            or p.id::text = q
         order by p.created_at desc
         limit greatest(1, least(p_limit, 5000))) x), '[]'::jsonb);
end $$;

create or replace function public.admin_users_stats()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('users.view');
  return (
    with u as (
      select p.id, p.created_at, p.last_seen_at,
             public.user_effective_status(p.id) st,
             coalesce(s.flagged, false) flagged,
             coalesce(array_length(s.wallet_blocks, 1), 0) > 0 wallet_restricted
        from public.profiles p
        left join public.admin_user_state s on s.user_id = p.id)
    select jsonb_build_object(
      'total', count(*),
      'new_7d', count(*) filter (where created_at > now() - interval '7 days'),
      'new_prev_7d', count(*) filter (where created_at > now() - interval '14 days'
                                        and created_at <= now() - interval '7 days'),
      'active_30d', count(*) filter (where st = 'active'
                                       and last_seen_at > now() - interval '30 days'),
      'inactive', count(*) filter (where st = 'active'
                                     and (last_seen_at is null
                                          or last_seen_at <= now() - interval '30 days')),
      'restricted', count(*) filter (where st = 'restricted'),
      'suspended', count(*) filter (where st = 'suspended'),
      'blocked', count(*) filter (where st = 'blocked'),
      'flagged', count(*) filter (where flagged),
      'wallet_restricted', count(*) filter (where wallet_restricted),
      'recent_actions', coalesce((
        select jsonb_agg(jsonb_build_object('action', l.action,
                 'description', l.description, 'at', l.created_at,
                 'target_user', l.target_user) order by l.id desc)
          from (select * from public.admin_audit_log
                 where module = 'Users' and status = 'success'
                   and action <> 'Viewed Record'
                 order by id desc limit 6) l), '[]'::jsonb))
      from u);
end $$;

-- ---------------------------------------------------------------------------
-- B2. Single user profile (access is logged)
-- ---------------------------------------------------------------------------
create or replace function public.admin_user_get(p_user uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  res jsonb;
begin
  perform public.admin_require('users.view');
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'User not found.' using errcode = 'P0002';
  end if;

  select jsonb_build_object(
    'profile', (select jsonb_build_object(
        'id', p.id, 'name', p.full_name, 'username', p.username,
        'phone', p.phone_number, 'avatar_url', p.avatar_url,
        'about', p.about_text, 'created_at', p.created_at,
        'last_seen_at', p.last_seen_at, 'is_online', p.is_online,
        'chat_status', p.chat_status, 'number_visibility', p.number_visibility,
        'message_policy', p.message_policy,
        'app_password_set', p.app_password_hash is not null)
        from public.profiles p where p.id = p_user),
    'auth', (select jsonb_build_object(
        'email', u.email, 'phone', u.phone, 'created_at', u.created_at,
        'last_sign_in_at', u.last_sign_in_at, 'banned_until', u.banned_until,
        'confirmed', u.email_confirmed_at is not null or u.phone_confirmed_at is not null)
        from auth.users u where u.id = p_user),
    'wallet', (select jsonb_build_object(
        'id', w.id, 'sfz_balance', w.schatz_balance, 'local_balance', w.balance,
        'currency', w.currency, 'kyc', w.kyc_status, 'status', w.wallet_status,
        'sfz_no', w.schatz_account_number,
        'account_no', w.social_topup_account_number,
        'crypto_no', w.crypto_topup_account_number,
        'email', w.email, 'phone', w.wallet_phone_number,
        'country_code', w.wallet_country_code,
        'country', (select name from public.supported_countries
                     where iso_code = w.wallet_country_code),
        'pin_set', w.pin_hash is not null,
        'pin_blocked_until', w.pin_blocked_until,
        'pin_attempts', w.pin_attempt_count,
        'created_at', w.created_at)
        from public.wallets w where w.user_id = p_user),
    'state', jsonb_build_object(
        'status', public.user_effective_status(p_user),
        'until', (select status_until from public.admin_user_state where user_id = p_user),
        'reason', (select status_reason from public.admin_user_state where user_id = p_user),
        'wallet_blocks', coalesce((select to_jsonb(wallet_blocks) from public.admin_user_state
                                    where user_id = p_user), '[]'::jsonb),
        'wallet_reason', (select wallet_reason from public.admin_user_state where user_id = p_user),
        'flagged', coalesce((select flagged from public.admin_user_state where user_id = p_user), false),
        'flag_reason', (select flag_reason from public.admin_user_state where user_id = p_user)),
    'kyc', (select to_jsonb(k) - 'id_front_url' - 'id_back_url' - 'selfie_url'
                    || jsonb_build_object('has_front', k.id_front_url is not null,
                                          'has_back', k.id_back_url is not null,
                                          'has_selfie', k.selfie_url is not null)
              from public.kyc_submissions k where k.user_id = p_user
             order by k.created_at desc limit 1),
    'web_devices', coalesce((select jsonb_agg(jsonb_build_object(
        'id', d.id, 'name', d.device_name, 'browser', d.browser, 'os', d.os,
        'ip', d.ip_address, 'location', d.location, 'method', d.login_method,
        'created_at', d.created_at, 'last_active_at', d.last_active_at,
        'revoked_at', d.revoked_at, 'revoked_reason', d.revoked_reason)
        order by d.last_active_at desc)
        from public.web_devices d where d.user_id = p_user), '[]'::jsonb),
    'app_devices', coalesce((select jsonb_agg(jsonb_build_object(
        'name', d.device_name, 'type', d.device_type,
        'created_at', d.created_at, 'last_active_at', d.last_active_at)
        order by d.last_active_at desc)
        from public.user_devices d where d.user_id = p_user), '[]'::jsonb),
    'transactions', coalesce((select jsonb_agg(public.admin_txn_json(t) order by t.created_at desc)
        from (select * from public.wallet_transactions where user_id = p_user
               order by created_at desc limit 100) t), '[]'::jsonb),
    'counts', jsonb_build_object(
        'conversations', (select count(*) from public.conversation_participants
                           where user_id = p_user and left_at is null),
        'messages', (select count(*) from public.messages where sender_id = p_user),
        'calls', (select count(*) from public.calls where caller_id = p_user or callee_id = p_user),
        'contacts', (select count(*) from public.contacts where owner_id = p_user),
        'reports_against', (select count(*) from public.message_reports where reported_user_id = p_user),
        'blocked_by', (select count(*) from public.blocked_users where blocked_id = p_user)),
    'reports', coalesce((select jsonb_agg(jsonb_build_object(
        'id', r.id, 'reason', r.reason, 'status', r.status, 'created_at', r.created_at,
        'reporter', (select full_name from public.profiles where id = r.reporter_id))
        order by r.created_at desc)
        from public.message_reports r where r.reported_user_id = p_user), '[]'::jsonb),
    'name_requests', coalesce((select jsonb_agg(to_jsonb(n) order by n.created_at desc)
        from public.name_change_requests n where n.user_id = p_user), '[]'::jsonb),
    'history', coalesce((select jsonb_agg(jsonb_build_object(
        'action', l.action, 'description', l.description, 'reason', l.reason,
        'admin', l.admin_name, 'role', l.admin_role, 'at', l.created_at,
        'old', l.old_value, 'new', l.new_value, 'status', l.status)
        order by l.id desc)
        from (select * from public.admin_audit_log where target_user = p_user
                and action <> 'Viewed Record' order by id desc limit 100) l), '[]'::jsonb),
    'notes', case when public.admin_has_perm('users.notes') then
        coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'body', n.body,
          'admin', n.admin_name, 'at', n.created_at) order by n.id desc)
          from public.admin_user_notes n where n.user_id = p_user), '[]'::jsonb)
      else null end)
  into res;

  perform public.admin_log('Viewed Record', 'Users', 'Opened user profile',
    null, null, null, p_user, null, 'info');
  return res;
end $$;

-- Shared transaction shape for admin screens.
create or replace function public.admin_txn_json(t public.wallet_transactions)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'id', t.id, 'reference', t.reference, 'type', t.type, 'status', t.status,
    'amount', t.amount, 'fee', t.fee_amount, 'currency', t.currency,
    'balance_after', t.balance_after, 'provider', t.provider,
    'provider_reference', t.provider_reference, 'metadata', t.metadata,
    'created_at', t.created_at, 'updated_at', t.updated_at,
    'user_id', t.user_id, 'wallet_id', t.wallet_id,
    'user_name', (select full_name from public.profiles where id = t.user_id),
    'user_email', (select email from public.wallets where id = t.wallet_id),
    'user_sfz', (select schatz_account_number from public.wallets where id = t.wallet_id),
    'counterparty_id', coalesce(t.metadata->>'recipientUserId', t.metadata->>'senderUserId',
                                t.metadata->>'recipientUserId'),
    'counterparty_name', (select full_name from public.profiles
       where id::text = coalesce(t.metadata->>'recipientUserId', t.metadata->>'senderUserId')));
$$;

-- ---------------------------------------------------------------------------
-- B3. Account actions
-- ---------------------------------------------------------------------------
create or replace function public.admin_user_set_status(
  p_user uuid, p_status text, p_until timestamptz, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  old_st text := public.user_effective_status(p_user);
  perm text;
  ban timestamptz;
begin
  perform public.admin_need_reason(p_reason);
  if p_status not in ('active', 'restricted', 'suspended', 'blocked') then
    raise exception 'Unknown status.' using errcode = '22023';
  end if;
  perm := case coalesce(nullif(p_status, 'active'), old_st)
            when 'restricted' then 'users.restrict'
            when 'suspended' then 'users.suspend'
            when 'blocked' then 'users.block'
            else 'users.restrict' end;
  perform public.admin_require(perm);
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'User not found.' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.admin_users where user_id = p_user) then
    raise exception 'Admin accounts are managed in Roles & Permissions.'
      using errcode = '42501';
  end if;
  if p_status = 'suspended' and (p_until is null or p_until <= now()) then
    raise exception 'Choose when the suspension ends.' using errcode = '22023';
  end if;

  insert into public.admin_user_state(user_id) values (p_user)
    on conflict (user_id) do nothing;
  update public.admin_user_state
     set status = p_status,
         status_until = case when p_status = 'suspended' then p_until else null end,
         status_reason = case when p_status = 'active' then null else p_reason end,
         updated_at = now(), updated_by = auth.uid()
   where user_id = p_user;

  update public.profiles
     set chat_status = case p_status when 'active' then 'active'
                                     when 'blocked' then 'disabled'
                                     else 'suspended' end::chat_status
   where id = p_user;

  -- Sign-in: suspended and blocked accounts cannot sign in or refresh.
  ban := case p_status when 'suspended' then p_until
                       when 'blocked' then now() + interval '100 years'
                       else null end;
  update auth.users set banned_until = ban where id = p_user;
  if p_status in ('suspended', 'blocked') then
    delete from auth.sessions where user_id = p_user;
    update public.web_devices set revoked_at = now(),
           revoked_reason = 'Account ' || p_status || ' by SchatzApp'
     where user_id = p_user and revoked_at is null;
  end if;

  perform public.admin_log(
    case p_status when 'active' then 'Restored Account'
                  when 'restricted' then 'Restricted Account'
                  when 'suspended' then 'Suspended Account'
                  else 'Blocked Account' end,
    'Users',
    case p_status when 'suspended'
      then 'Suspended until ' || to_char(p_until at time zone 'UTC', 'Mon DD, YYYY HH24:MI') || ' UTC'
      else 'Account status set to ' || p_status end,
    p_reason, jsonb_build_object('status', old_st),
    jsonb_build_object('status', p_status, 'until', p_until), p_user);
  return jsonb_build_object('status', p_status);
end $$;

create or replace function public.admin_user_set_flag(
  p_user uuid, p_flag boolean, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.admin_require('users.flag');
  perform public.admin_need_reason(p_reason);
  insert into public.admin_user_state(user_id) values (p_user)
    on conflict (user_id) do nothing;
  update public.admin_user_state
     set flagged = p_flag, flag_reason = case when p_flag then p_reason end,
         updated_at = now(), updated_by = auth.uid()
   where user_id = p_user;
  perform public.admin_log(
    case when p_flag then 'Flagged User' else 'Removed Flag' end, 'Users',
    case when p_flag then 'Flagged for investigation' else 'Investigation flag removed' end,
    p_reason, jsonb_build_object('flagged', not p_flag),
    jsonb_build_object('flagged', p_flag), p_user);
end $$;

-- p_blocks: any of transfers, withdrawals, topups, giftcards, airtime.
-- Empty array lifts the restriction.
create or replace function public.admin_wallet_set_blocks(
  p_user uuid, p_blocks text[], p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  old_blocks text[];
  b text;
begin
  perform public.admin_require('wallets.restrict');
  perform public.admin_need_reason(p_reason);
  foreach b in array coalesce(p_blocks, '{}') loop
    if b not in ('transfers', 'withdrawals', 'topups', 'giftcards', 'airtime') then
      raise exception 'Unknown wallet action: %', b using errcode = '22023';
    end if;
  end loop;
  insert into public.admin_user_state(user_id) values (p_user)
    on conflict (user_id) do nothing;
  select wallet_blocks into old_blocks from public.admin_user_state where user_id = p_user;
  update public.admin_user_state
     set wallet_blocks = coalesce(p_blocks, '{}'),
         wallet_reason = case when coalesce(array_length(p_blocks, 1), 0) > 0 then p_reason end,
         updated_at = now(), updated_by = auth.uid()
   where user_id = p_user;
  update public.wallets
     set wallet_status = case when coalesce(array_length(p_blocks, 1), 0) > 0
                              then 'suspended' else 'active' end::wallet_status
   where user_id = p_user;
  perform public.admin_log(
    case when coalesce(array_length(p_blocks, 1), 0) > 0
         then 'Restricted Wallet' else 'Lifted Wallet Restriction' end,
    'Wallets',
    case when coalesce(array_length(p_blocks, 1), 0) > 0
         then 'Blocked: ' || array_to_string(p_blocks, ', ')
         else 'All wallet actions available again' end,
    p_reason, jsonb_build_object('blocked', to_jsonb(old_blocks)),
    jsonb_build_object('blocked', to_jsonb(coalesce(p_blocks, '{}'))), p_user);
end $$;

create or replace function public.admin_user_revoke_sessions(p_user uuid, p_reason text)
returns int
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  n int;
begin
  perform public.admin_require('users.devices');
  perform public.admin_need_reason(p_reason);
  delete from auth.sessions where user_id = p_user;
  update public.web_devices set revoked_at = now(),
         revoked_reason = 'Signed out by SchatzApp support'
   where user_id = p_user and revoked_at is null;
  get diagnostics n = row_count;
  perform public.admin_log('Signed Out Devices', 'Users',
    'Ended all sessions (' || n || ' web devices)', p_reason, null, null, p_user);
  return n;
end $$;

create or replace function public.admin_wallet_unlock_pin(p_user uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.admin_require('wallets.restrict');
  perform public.admin_need_reason(p_reason);
  update public.wallets
     set pin_attempt_count = 0, pin_blocked_until = null,
         reset_attempt_count = 0, reset_blocked_until = null
   where user_id = p_user;
  perform public.admin_log('Unlocked Wallet PIN', 'Wallets',
    'Cleared failed PIN attempts', p_reason, null, null, p_user);
end $$;

create or replace function public.admin_user_add_note(p_user uuid, p_body text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  s record;
begin
  perform public.admin_require('users.notes');
  if p_body is null or length(trim(p_body)) < 3 then
    raise exception 'Write a note first.' using errcode = '22023';
  end if;
  select * into s from public.admin_self() limit 1;
  insert into public.admin_user_notes(user_id, admin_id, admin_name, body)
  values (p_user, auth.uid(), s.full_name, trim(p_body));
  perform public.admin_log('Added Note', 'Users', 'Investigation note added',
    null, null, jsonb_build_object('note', left(trim(p_body), 500)), p_user);
end $$;

-- ---------------------------------------------------------------------------
-- B4. Investigation view (reason required, access logged). Shows links and
-- activity metadata only; message contents are not exposed.
-- ---------------------------------------------------------------------------
create or replace function public.admin_user_investigate(p_user uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  res jsonb;
  my_email text := (select lower(email) from public.wallets where user_id = p_user);
  my_phone text := (select phone_number from public.profiles where id = p_user);
begin
  perform public.admin_require('users.investigate');
  perform public.admin_need_reason(p_reason);

  select jsonb_build_object(
    'linked', coalesce((
      select jsonb_agg(x) from (
        select jsonb_build_object('id', p.id, 'name', p.full_name,
                 'status', public.user_effective_status(p.id),
                 'why', string_agg(distinct why, ', ')) x
          from (
            select d2.user_id uid, 'Same IP ' || d2.ip_address why
              from public.web_devices d1
              join public.web_devices d2 on d2.ip_address = d1.ip_address
                                        and d2.user_id <> d1.user_id
             where d1.user_id = p_user and d1.ip_address is not null
                   and d1.ip_address <> ''
            union all
            select w.user_id, 'Same wallet email'
              from public.wallets w
             where my_email is not null and lower(w.email) = my_email
               and w.user_id <> p_user
            union all
            select pr.id, 'Same phone number'
              from public.profiles pr
             where my_phone is not null and pr.phone_number = my_phone
               and pr.id <> p_user) l
          join public.profiles p on p.id = l.uid
         group by p.id, p.full_name
         limit 50) y), '[]'::jsonb),
    'counterparties', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.cid, 'name', p.full_name,
               'sent', c.sent, 'received', c.received, 'count', c.n,
               'last_at', c.last_at) order by c.n desc)
        from (
          select coalesce(metadata->>'recipientUserId', metadata->>'senderUserId') cid,
                 sum(amount) filter (where type = 'send_money_out') sent,
                 sum(amount) filter (where type = 'send_money_in') received,
                 count(*) n, max(created_at) last_at
            from public.wallet_transactions
           where user_id = p_user and type in ('send_money_out', 'send_money_in')
             and (metadata ? 'recipientUserId' or metadata ? 'senderUserId')
           group by 1 order by n desc limit 30) c
        left join public.profiles p on p.id::text = c.cid), '[]'::jsonb),
    'conversations', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'type', c.type,
               'name', coalesce(c.name, (
                 select string_agg(p.full_name, ', ')
                   from public.conversation_participants cp2
                   join public.profiles p on p.id = cp2.user_id
                  where cp2.conversation_id = c.id and cp2.user_id <> p_user)),
               'members', (select count(*) from public.conversation_participants cp3
                            where cp3.conversation_id = c.id and cp3.left_at is null),
               'sent', (select count(*) from public.messages m
                         where m.conversation_id = c.id and m.sender_id = p_user),
               'total', (select count(*) from public.messages m
                          where m.conversation_id = c.id),
               'locked', cp.private_lock,
               'last_at', c.last_message_at) order by c.last_message_at desc nulls last)
        from public.conversation_participants cp
        join public.conversations c on c.id = cp.conversation_id
       where cp.user_id = p_user), '[]'::jsonb),
    'calls', coalesce((
      select jsonb_agg(jsonb_build_object('id', k.id, 'type', k.call_type,
               'status', k.status, 'started_at', k.started_at,
               'duration', k.duration_seconds, 'group', k.is_group,
               'outgoing', k.caller_id = p_user,
               'peer', (select full_name from public.profiles
                         where id = case when k.caller_id = p_user then k.callee_id
                                         else k.caller_id end))
               order by k.started_at desc)
        from (select * from public.calls where caller_id = p_user or callee_id = p_user
               order by started_at desc limit 50) k), '[]'::jsonb),
    'blocked', coalesce((
      select jsonb_agg(jsonb_build_object('name', p.full_name, 'at', b.created_at,
               'by_user', b.blocker_id = p_user))
        from public.blocked_users b
        join public.profiles p on p.id = case when b.blocker_id = p_user
                                              then b.blocked_id else b.blocker_id end
       where b.blocker_id = p_user or b.blocked_id = p_user), '[]'::jsonb))
  into res;

  perform public.admin_log('Viewed Investigation', 'Users',
    'Opened investigation view', p_reason, null, null, p_user, null, 'info');
  return res;
end $$;

-- ---------------------------------------------------------------------------
-- B5. KYC review
-- ---------------------------------------------------------------------------
alter table public.kyc_submissions
  add column if not exists escalated boolean not null default false,
  add column if not exists escalation_note text;

create or replace function public.admin_kyc_list(p_status text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('kyc.view');
  return jsonb_build_object(
    'rows', coalesce((
      select jsonb_agg(to_jsonb(k) || jsonb_build_object(
               'user_name', p.full_name, 'username', p.username,
               'phone', p.phone_number, 'email', w.email,
               'sfz_no', w.schatz_account_number,
               'reviewer', (select full_name from public.admin_users
                             where user_id = k.reviewed_by))
               order by k.submitted_at desc nulls last, k.created_at desc)
        from public.kyc_submissions k
        left join public.profiles p on p.id = k.user_id
        left join public.wallets w on w.user_id = k.user_id
       where p_status is null
          or (p_status = 'escalated' and k.status = 'pending' and k.escalated)
          or (p_status <> 'escalated' and k.status = p_status)), '[]'::jsonb),
    'stats', (select jsonb_build_object(
        'total', count(*),
        'pending', count(*) filter (where status = 'pending'),
        'verified', count(*) filter (where status = 'verified'),
        'rejected', count(*) filter (where status = 'rejected'),
        'escalated', count(*) filter (where status = 'pending' and escalated),
        'today', count(*) filter (where reviewed_at > date_trunc('day', now())))
        from public.kyc_submissions));
end $$;

-- p_decision: verified | rejected | escalated
create or replace function public.admin_kyc_decide(
  p_id uuid, p_decision text, p_reasons text[], p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  k record;
begin
  perform public.admin_require('kyc.decide');
  perform public.admin_need_reason(p_reason);
  if p_decision not in ('verified', 'rejected', 'escalated') then
    raise exception 'Unknown decision.' using errcode = '22023';
  end if;
  select * into k from public.kyc_submissions where id = p_id for update;
  if not found then
    raise exception 'Submission not found.' using errcode = 'P0002';
  end if;
  if k.status <> 'pending' then
    raise exception 'This submission was already %.', k.status using errcode = '22023';
  end if;
  if p_decision = 'rejected' and coalesce(array_length(p_reasons, 1), 0) = 0 then
    raise exception 'Choose at least one rejection reason.' using errcode = '22023';
  end if;

  if p_decision = 'escalated' then
    update public.kyc_submissions
       set escalated = true, escalation_note = p_reason, updated_at = now()
     where id = p_id;
  else
    update public.kyc_submissions
       set status = p_decision,
           rejection_reasons = case when p_decision = 'rejected' then p_reasons end,
           rejection_reason = case when p_decision = 'rejected'
                                   then array_to_string(p_reasons, '; ') end,
           reviewed_at = now(),
           reviewed_by = auth.uid(),
           updated_at = now()
     where id = p_id;
  end if;

  if p_decision <> 'escalated' then
    update public.wallets
       set kyc_status = p_decision::wallet_kyc_status
     where user_id = k.user_id;
  end if;

  perform public.admin_log(
    case p_decision when 'verified' then 'Approved KYC'
                    when 'rejected' then 'Rejected KYC'
                    else 'Escalated KYC' end,
    'KYC Verification',
    coalesce(k.first_name || ' ' || k.last_name, 'KYC submission'),
    p_reason, jsonb_build_object('status', k.status),
    jsonb_build_object('status', p_decision, 'reasons', to_jsonb(p_reasons)),
    k.user_id, p_id::text);
end $$;

-- KYC images: short-lived signed links are made by the panel through Storage;
-- this returns the stored paths only to reviewers (logged).
create or replace function public.admin_kyc_documents(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  k record;
begin
  perform public.admin_require('kyc.view');
  select * into k from public.kyc_submissions where id = p_id;
  if not found then
    raise exception 'Submission not found.' using errcode = 'P0002';
  end if;
  perform public.admin_log('Viewed Record', 'KYC Verification',
    'Opened KYC documents', null, null, null, k.user_id, p_id::text, 'info');
  return jsonb_build_object('front', k.id_front_url, 'back', k.id_back_url,
                            'selfie', k.selfie_url);
end $$;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------
revoke all on function public.admin_users_list(text, int) from public, anon;
revoke all on function public.admin_users_stats() from public, anon;
revoke all on function public.admin_user_get(uuid) from public, anon;
revoke all on function public.admin_txn_json(public.wallet_transactions) from public, anon, authenticated;
revoke all on function public.admin_user_set_status(uuid, text, timestamptz, text) from public, anon;
revoke all on function public.admin_user_set_flag(uuid, boolean, text) from public, anon;
revoke all on function public.admin_wallet_set_blocks(uuid, text[], text) from public, anon;
revoke all on function public.admin_user_revoke_sessions(uuid, text) from public, anon;
revoke all on function public.admin_wallet_unlock_pin(uuid, text) from public, anon;
revoke all on function public.admin_user_add_note(uuid, text) from public, anon;
revoke all on function public.admin_user_investigate(uuid, text) from public, anon;
revoke all on function public.admin_kyc_list(text) from public, anon;
revoke all on function public.admin_kyc_decide(uuid, text, text[], text) from public, anon;
revoke all on function public.admin_kyc_documents(uuid) from public, anon;
revoke all on function public.account_guard(uuid, text) from public, anon, authenticated;
revoke all on function public.user_effective_status(uuid) from public, anon, authenticated;

grant execute on function public.admin_users_list(text, int) to authenticated;
grant execute on function public.admin_users_stats() to authenticated;
grant execute on function public.admin_user_get(uuid) to authenticated;
grant execute on function public.admin_user_set_status(uuid, text, timestamptz, text) to authenticated;
grant execute on function public.admin_user_set_flag(uuid, boolean, text) to authenticated;
grant execute on function public.admin_wallet_set_blocks(uuid, text[], text) to authenticated;
grant execute on function public.admin_user_revoke_sessions(uuid, text) to authenticated;
grant execute on function public.admin_wallet_unlock_pin(uuid, text) to authenticated;
grant execute on function public.admin_user_add_note(uuid, text) to authenticated;
grant execute on function public.admin_user_investigate(uuid, text) to authenticated;
grant execute on function public.admin_kyc_list(text) to authenticated;
grant execute on function public.admin_kyc_decide(uuid, text, text[], text) to authenticated;
grant execute on function public.admin_kyc_documents(uuid) to authenticated;
