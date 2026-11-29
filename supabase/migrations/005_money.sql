-- =============================================================================
-- SchatzApp Admin Panel · Migration 005 · Money
--
-- Transactions, Trace, wallets, wallet adjustments (maker-checker: the admin
-- who requests cannot approve), deposit approval, bank transfer details,
-- gift cards, saved cards and the finance overview. Read functions need the
-- module's view permission; every change needs a reason and is audited.
-- =============================================================================

-- Debits made by an admin adjustment get their own ledger type.
alter type public.wallet_transaction_type add value if not exists 'adjustment';

alter table public.wallet_topups
  add column if not exists decided_by uuid,
  add column if not exists decided_name text,
  add column if not exists decided_at timestamptz,
  add column if not exists decision_note text;

-- ---------------------------------------------------------------------------
-- Transactions
-- ---------------------------------------------------------------------------
create or replace function public.admin_txn_list(
  p_from timestamptz default null, p_limit int default 3000)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('transactions.view');
  return coalesce((
    select jsonb_agg(public.admin_txn_json(t) order by t.created_at desc)
      from (select * from public.wallet_transactions
             where p_from is null or created_at >= p_from
             order by created_at desc
             limit greatest(1, least(p_limit, 10000))) t), '[]'::jsonb);
end $$;

create or replace function public.admin_txn_stats(p_days int default 30)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  since timestamptz := now() - make_interval(days => greatest(p_days, 1));
  prev timestamptz := now() - make_interval(days => greatest(p_days, 1) * 2);
begin
  perform public.admin_require('transactions.view');
  return (
    select jsonb_build_object(
      'count', count(*) filter (where created_at >= since),
      'count_prev', count(*) filter (where created_at >= prev and created_at < since),
      'success', count(*) filter (where created_at >= since and status = 'success'),
      'failed', count(*) filter (where created_at >= since and status = 'failed'),
      'pending', count(*) filter (where status = 'pending'),
      'reversed', count(*) filter (where created_at >= since and status = 'reversed'),
      'sfz_moved', coalesce(sum(amount) filter (where created_at >= since
                     and status = 'success' and type in ('send_money_out', 'schatz_transfer_out')), 0),
      'fees', coalesce(sum(fee_amount) filter (where created_at >= since
                     and status = 'success'), 0),
      'by_type', coalesce((select jsonb_agg(jsonb_build_object('type', type, 'count', n))
                   from (select type::text, count(*) n from public.wallet_transactions
                          where created_at >= since group by 1 order by 2 desc) x), '[]'::jsonb),
      'daily', coalesce((select jsonb_agg(jsonb_build_object('day', d, 'count', n,
                   'failed', f) order by d)
                   from (select date_trunc('day', created_at)::date d, count(*) n,
                                count(*) filter (where status = 'failed') f
                           from public.wallet_transactions
                          where created_at >= now() - interval '14 days'
                          group by 1) x), '[]'::jsonb))
      from public.wallet_transactions);
end $$;

-- ---------------------------------------------------------------------------
-- Trace: follow money from any reference, code or account number.
-- ---------------------------------------------------------------------------
create or replace function public.admin_trace(p_query text, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  q text := trim(coalesce(p_query, ''));
  root public.wallet_transactions;
  refs text[] := '{}';
  steps jsonb := '[]'::jsonb;
  gc public.schatz_giftcards;
  tp public.wallet_topups;
  acct public.wallets;
begin
  perform public.admin_require('transactions.trace');
  perform public.admin_need_reason(p_reason);
  if length(q) < 4 then
    raise exception 'Enter a reference, code or account number.' using errcode = '22023';
  end if;

  -- 1. A ledger reference / id / provider reference
  select * into root from public.wallet_transactions t
   where t.reference = q or t.id::text = q or t.provider_reference = q
      or t.idempotency_key::text = q
   order by created_at limit 1;

  -- 2. A Schatz gift card code
  if root.id is null then
    select * into gc from public.schatz_giftcards
     where upper(code) = upper(q) or id::text = q limit 1;
    if gc.id is not null then
      select * into root from public.wallet_transactions where id = gc.transaction_id;
    end if;
  end if;

  -- 3. A top-up reference
  if root.id is null and gc.id is null then
    select * into tp from public.wallet_topups where reference = q or id::text = q limit 1;
  end if;

  -- 4. An account number: return the account and its latest movements
  if root.id is null and gc.id is null and tp.id is null then
    select w.* into acct from public.wallets w
     where upper(w.schatz_account_number) = upper(q)
        or w.social_topup_account_number = q
        or w.crypto_topup_account_number = q
     limit 1;
  end if;

  if root.id is not null then
    refs := array[root.reference];
    if root.metadata ? 'pairedReference' then
      refs := refs || (root.metadata->>'pairedReference');
    end if;
    -- related fee rows point at the same pair
    refs := refs || coalesce((select array_agg(reference) from public.wallet_transactions
                               where metadata->>'pairedReference' = any(refs)), '{}');
    steps := coalesce((
      select jsonb_agg(public.admin_txn_json(t) order by t.created_at, t.type)
        from public.wallet_transactions t
       where t.reference = any(refs)
          or t.metadata->>'pairedReference' = any(refs)
          or (root.related_message_id is not null and t.related_message_id = root.related_message_id)), '[]'::jsonb);
    if gc.id is null then
      select * into gc from public.schatz_giftcards where transaction_id = root.id limit 1;
    end if;
    if gc.id is not null then
      steps := steps || coalesce((
        select jsonb_agg(public.admin_txn_json(t))
          from public.wallet_transactions t
         where t.reference = 'schatz_redeem_' || gc.id::text), '[]'::jsonb);
    end if;
  end if;

  perform public.admin_log('Traced Transaction', 'Transactions',
    'Trace for "' || left(q, 60) || '"', p_reason, null, null,
    coalesce(root.user_id, tp.user_id, acct.user_id), left(q, 120), 'info');

  return jsonb_build_object(
    'query', q,
    'kind', case when root.id is not null and gc.id is not null then 'giftcard'
                 when root.id is not null then 'transaction'
                 when tp.id is not null then 'topup'
                 when acct.id is not null then 'account'
                 else 'none' end,
    'steps', steps,
    'giftcard', case when gc.id is null then null else jsonb_build_object(
        'id', gc.id, 'code_last4', right(gc.code, 4), 'value', gc.value,
        'currency', gc.currency, 'status', gc.status, 'delivery', gc.delivery_method,
        'recipient_email', gc.recipient_email, 'created_at', gc.created_at,
        'redeemed_at', gc.redeemed_at,
        'buyer', (select full_name from public.profiles where id = gc.purchased_by_user_id),
        'buyer_id', gc.purchased_by_user_id,
        'recipient', (select full_name from public.profiles where id = gc.recipient_user_id),
        'redeemer', (select full_name from public.profiles where id = gc.redeemed_by_user_id),
        'redeemer_id', gc.redeemed_by_user_id) end,
    'topup', case when tp.id is null then null else jsonb_build_object(
        'id', tp.id, 'reference', tp.reference, 'amount', tp.amount_schatz,
        'method', tp.method, 'status', tp.status, 'created_at', tp.created_at,
        'decided_name', tp.decided_name, 'decided_at', tp.decided_at,
        'user_id', tp.user_id,
        'user', (select full_name from public.profiles where id = tp.user_id)) end,
    'account', case when acct.id is null then null else jsonb_build_object(
        'user_id', acct.user_id,
        'name', (select full_name from public.profiles where id = acct.user_id),
        'sfz_no', acct.schatz_account_number, 'sfz_balance', acct.schatz_balance,
        'status', public.user_effective_status(acct.user_id),
        'recent', coalesce((select jsonb_agg(public.admin_txn_json(t) order by t.created_at desc)
                    from (select * from public.wallet_transactions where user_id = acct.user_id
                           order by created_at desc limit 25) t), '[]'::jsonb)) end);
end $$;

-- ---------------------------------------------------------------------------
-- Wallets
-- ---------------------------------------------------------------------------
create or replace function public.admin_wallets_list()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('wallets.view');
  return jsonb_build_object(
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', w.id, 'user_id', w.user_id, 'name', p.full_name,
          'email', w.email, 'phone', w.wallet_phone_number,
          'sfz_no', w.schatz_account_number,
          'account_no', w.social_topup_account_number,
          'sfz_balance', w.schatz_balance, 'local_balance', w.balance,
          'currency', w.currency, 'kyc', w.kyc_status,
          'wallet_status', w.wallet_status,
          'blocks', coalesce(to_jsonb(s.wallet_blocks), '[]'::jsonb),
          'account_status', public.user_effective_status(w.user_id),
          'country_code', w.wallet_country_code,
          'country', (select name from public.supported_countries where iso_code = w.wallet_country_code),
          'pin_set', w.pin_hash is not null,
          'pin_blocked', w.pin_blocked_until is not null and w.pin_blocked_until > now(),
          'created_at', w.created_at,
          'last_txn_at', (select max(created_at) from public.wallet_transactions t where t.wallet_id = w.id),
          'last_txn_type', (select type from public.wallet_transactions t where t.wallet_id = w.id
                             order by created_at desc limit 1))
          order by w.schatz_balance desc)
        from public.wallets w
        left join public.profiles p on p.id = w.user_id
        left join public.admin_user_state s on s.user_id = w.user_id), '[]'::jsonb),
    'stats', (select jsonb_build_object(
        'count', count(*),
        'sfz_total', coalesce(sum(schatz_balance), 0),
        'negative_local', count(*) filter (where balance < 0),
        'restricted', (select count(*) from public.admin_user_state
                        where coalesce(array_length(wallet_blocks, 1), 0) > 0),
        'kyc_verified', count(*) filter (where kyc_status = 'verified'),
        'kyc_pending', count(*) filter (where kyc_status = 'pending'),
        'pin_blocked', count(*) filter (where pin_blocked_until > now()))
        from public.wallets),
    'adjustments', coalesce((
      select jsonb_agg(to_jsonb(a) || jsonb_build_object(
          'user_name', (select full_name from public.profiles where id = a.user_id),
          'sfz_no', (select schatz_account_number from public.wallets where user_id = a.user_id))
          order by a.requested_at desc)
        from (select * from public.admin_wallet_adjustments
               order by requested_at desc limit 200) a), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------------
-- Wallet adjustments (maker-checker)
-- ---------------------------------------------------------------------------
create table if not exists public.admin_wallet_adjustments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  direction text not null check (direction in ('credit', 'debit')),
  amount numeric not null check (amount > 0),
  reason text not null,
  related_ref text,
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  requested_by uuid not null,
  requested_name text,
  requested_at timestamptz not null default now(),
  decided_by uuid,
  decided_name text,
  decided_at timestamptz,
  decision_note text,
  txn_reference text
);
alter table public.admin_wallet_adjustments enable row level security;
drop policy if exists admin_wallet_adjustments_read on public.admin_wallet_adjustments;
create policy admin_wallet_adjustments_read on public.admin_wallet_adjustments
  for select to authenticated using (public.admin_has_perm('wallets.view'));

create or replace function public.admin_adjust_request(
  p_user uuid, p_direction text, p_amount numeric, p_related_ref text, p_reason text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  s record;
  new_id uuid;
begin
  perform public.admin_require('wallets.adjust.request');
  perform public.admin_need_reason(p_reason);
  if p_direction not in ('credit', 'debit') or p_amount is null or p_amount <= 0 then
    raise exception 'Enter a valid amount and direction.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.wallets where user_id = p_user) then
    raise exception 'This user has no wallet.' using errcode = 'P0002';
  end if;
  select * into s from public.admin_self() limit 1;
  insert into public.admin_wallet_adjustments(user_id, direction, amount, reason,
    related_ref, requested_by, requested_name)
  values (p_user, p_direction, round(p_amount, 2), p_reason,
          nullif(trim(coalesce(p_related_ref, '')), ''), auth.uid(), s.full_name)
  returning id into new_id;
  perform public.admin_log('Requested Adjustment', 'Wallets',
    initcap(p_direction) || ' of SFZ ' || round(p_amount, 2) || ' requested',
    p_reason, null, jsonb_build_object('direction', p_direction, 'amount', round(p_amount, 2),
    'related_ref', p_related_ref), p_user, new_id::text, 'pending');
  return new_id;
end $$;

create or replace function public.admin_adjust_decide(
  p_id uuid, p_approve boolean, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a record;
  w record;
  s record;
  ref text := 'ADJ-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10));
  new_sfz numeric;
begin
  perform public.admin_need_reason(p_reason);
  select * into a from public.admin_wallet_adjustments where id = p_id for update;
  if not found then
    raise exception 'Request not found.' using errcode = 'P0002';
  end if;
  if a.status <> 'pending' then
    raise exception 'This request was already %.', a.status using errcode = '22023';
  end if;
  -- The requester may cancel their own request; deciding needs another admin.
  if a.requested_by = auth.uid() then
    if p_approve then
      raise exception 'Another admin must approve your own request.' using errcode = '42501';
    end if;
    perform public.admin_require('wallets.adjust.request');
  else
    perform public.admin_require('wallets.adjust.approve');
  end if;
  select * into s from public.admin_self() limit 1;

  if p_approve then
    select * into w from public.wallets where user_id = a.user_id for update;
    if a.direction = 'debit' and w.schatz_balance < a.amount then
      raise exception 'The wallet has only SFZ %.', round(w.schatz_balance, 2) using errcode = '22023';
    end if;
    new_sfz := w.schatz_balance + case when a.direction = 'credit' then a.amount else -a.amount end;
    perform set_config('schatz.admin_op', 'on', true);
    update public.wallets set schatz_balance = new_sfz, updated_at = now() where id = w.id;
    insert into public.wallet_transactions(wallet_id, user_id, type, status, amount,
      fee_amount, currency, balance_after, provider, provider_reference, reference, metadata)
    values (w.id, a.user_id,
      (case when a.direction = 'credit' then 'refund' else 'adjustment' end)::public.wallet_transaction_type,
      'success', a.amount, 0, 'SCHATZ', new_sfz, 'schatzapp', a.related_ref, ref,
      jsonb_build_object('adminAdjustment', true, 'direction', a.direction,
                         'note', case when a.direction = 'credit' then 'Refund from SchatzApp'
                                      else 'Correction by SchatzApp' end,
                         'relatedReference', a.related_ref, 'requestId', a.id));
    perform set_config('schatz.admin_op', 'off', true);
  end if;

  update public.admin_wallet_adjustments
     set status = case when p_approve then 'approved'
                       when a.requested_by = auth.uid() then 'cancelled'
                       else 'rejected' end,
         decided_by = auth.uid(), decided_name = s.full_name, decided_at = now(),
         decision_note = p_reason,
         txn_reference = case when p_approve then ref end
   where id = p_id;

  perform public.admin_log(
    case when p_approve then 'Approved Adjustment'
         when a.requested_by = auth.uid() then 'Cancelled Adjustment'
         else 'Rejected Adjustment' end,
    'Wallets',
    initcap(a.direction) || ' of SFZ ' || a.amount ||
      case when p_approve then ' applied (' || ref || ')' else '' end,
    p_reason,
    case when p_approve then jsonb_build_object('sfz_balance', w.schatz_balance) end,
    case when p_approve then jsonb_build_object('sfz_balance', new_sfz) end,
    a.user_id, coalesce(case when p_approve then ref end, a.id::text));
end $$;

-- ---------------------------------------------------------------------------
-- Deposits (wallet top-ups)
-- ---------------------------------------------------------------------------
create or replace function public.admin_deposits_list()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('deposits.view');
  return jsonb_build_object(
    'rows', coalesce((
      select jsonb_agg(to_jsonb(t) || jsonb_build_object(
          'user_name', p.full_name, 'email', w.email, 'phone', p.phone_number,
          'sfz_no', w.schatz_account_number, 'account_no', w.social_topup_account_number,
          'account_status', public.user_effective_status(t.user_id),
          'kyc', w.kyc_status,
          'same_amount_24h', (select count(*) from public.wallet_topups t2
                               where t2.user_id = t.user_id and t2.id <> t.id
                                 and t2.created_at > t.created_at - interval '24 hours'
                                 and t2.created_at < t.created_at + interval '24 hours'))
          order by (t.status = 'pending') desc, t.created_at desc)
        from public.wallet_topups t
        left join public.profiles p on p.id = t.user_id
        left join public.wallets w on w.user_id = t.user_id), '[]'::jsonb),
    'stats', (select jsonb_build_object(
        'pending', count(*) filter (where status = 'pending'),
        'pending_sfz', coalesce(sum(amount_schatz) filter (where status = 'pending'), 0),
        'approved_today', count(*) filter (where status = 'completed'
                                             and coalesce(decided_at, created_at) > date_trunc('day', now())),
        'approved_30d_sfz', coalesce(sum(amount_schatz) filter (where status = 'completed'
                               and coalesce(decided_at, created_at) > now() - interval '30 days'), 0),
        'rejected_30d', count(*) filter (where status = 'rejected'
                               and decided_at > now() - interval '30 days'),
        'total', count(*))
        from public.wallet_topups),
    'bank', (select to_jsonb(b) from public.bank_transfer_settings b
              order by updated_at desc limit 1));
end $$;

create or replace function public.admin_deposit_decide(
  p_id uuid, p_approve boolean, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  t record;
  w record;
  s record;
begin
  perform public.admin_require('deposits.approve');
  perform public.admin_need_reason(p_reason);
  select * into t from public.wallet_topups where id = p_id for update;
  if not found then
    raise exception 'Deposit not found.' using errcode = 'P0002';
  end if;
  if t.status <> 'pending' then
    raise exception 'This deposit was already %.', t.status using errcode = '22023';
  end if;
  select * into s from public.admin_self() limit 1;

  if p_approve then
    select * into w from public.wallets where user_id = t.user_id for update;
    if not found then
      raise exception 'The user has no wallet.' using errcode = 'P0002';
    end if;
    -- Same crediting rule the app used before approval was required.
    update public.wallets
       set balance = balance + (t.amount_schatz / 100.0),
           schatz_balance = schatz_balance + t.amount_schatz,
           updated_at = now()
     where id = w.id;
  end if;

  update public.wallet_topups
     set status = case when p_approve then 'completed' else 'rejected' end,
         decided_by = auth.uid(), decided_name = s.full_name,
         decided_at = now(), decision_note = p_reason
   where id = p_id;

  perform public.admin_log(
    case when p_approve then 'Approved Deposit' else 'Rejected Deposit' end,
    'Deposits',
    'SFZ ' || t.amount_schatz || ' via ' || replace(t.method, '_', ' ') ||
      ' (' || t.reference || ')',
    p_reason,
    case when p_approve then jsonb_build_object('sfz_balance', w.schatz_balance) end,
    case when p_approve then jsonb_build_object('sfz_balance', w.schatz_balance + t.amount_schatz)
         else jsonb_build_object('status', 'rejected') end,
    t.user_id, t.reference);
end $$;

create or replace function public.admin_bank_settings_save(
  p_account_name text, p_bank_name text, p_iban text, p_currency text, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  old jsonb;
begin
  perform public.admin_require('finance.settings');
  perform public.admin_need_reason(p_reason);
  if coalesce(trim(p_account_name), '') = '' or coalesce(trim(p_bank_name), '') = ''
     or coalesce(trim(p_iban), '') = '' or coalesce(trim(p_currency), '') = '' then
    raise exception 'Fill in every field.' using errcode = '22023';
  end if;
  select to_jsonb(b) into old from public.bank_transfer_settings b order by updated_at desc limit 1;
  if old is null then
    insert into public.bank_transfer_settings(account_name, bank_name, iban, currency, updated_at)
    values (trim(p_account_name), trim(p_bank_name), upper(replace(trim(p_iban), ' ', '')),
            upper(trim(p_currency)), now());
  else
    update public.bank_transfer_settings
       set account_name = trim(p_account_name), bank_name = trim(p_bank_name),
           iban = upper(replace(trim(p_iban), ' ', '')), currency = upper(trim(p_currency)),
           updated_at = now()
     where id = (old->>'id')::uuid;
  end if;
  perform public.admin_log('Changed Bank Details', 'Deposits',
    'Bank transfer account shown to users was changed', p_reason,
    old - 'id', jsonb_build_object('account_name', p_account_name, 'bank_name', p_bank_name,
      'iban', p_iban, 'currency', p_currency));
end $$;

-- ---------------------------------------------------------------------------
-- Gift cards
-- ---------------------------------------------------------------------------
create or replace function public.admin_giftcards_list()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('giftcards.view');
  return jsonb_build_object(
    'schatz', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', g.id, 'code_last4', right(g.code, 4), 'value', g.value,
          'currency', g.currency, 'status', g.status, 'delivery', g.delivery_method,
          'recipient_email', g.recipient_email, 'created_at', g.created_at,
          'redeemed_at', g.redeemed_at, 'transaction_id', g.transaction_id,
          'txn_reference', (select reference from public.wallet_transactions where id = g.transaction_id),
          'buyer_id', g.purchased_by_user_id,
          'buyer', (select full_name from public.profiles where id = g.purchased_by_user_id),
          'buyer_sfz', (select schatz_account_number from public.wallets where user_id = g.purchased_by_user_id),
          'recipient_id', g.recipient_user_id,
          'recipient', (select full_name from public.profiles where id = g.recipient_user_id),
          'redeemer_id', g.redeemed_by_user_id,
          'redeemer', (select full_name from public.profiles where id = g.redeemed_by_user_id),
          'redeemer_sfz', (select schatz_account_number from public.wallets where user_id = g.redeemed_by_user_id))
          order by g.created_at desc)
        from public.schatz_giftcards g), '[]'::jsonb),
    'brand', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', g.id, 'brand', g.brand_name, 'value', g.card_value,
          'currency', g.currency, 'status', g.status, 'created_at', g.created_at,
          'redeemed_at', g.redeemed_at, 'sent_at', g.sent_at,
          'provider_ref', g.reloadly_transaction_id,
          'has_code', g.card_number is not null or g.pin_code is not null,
          'buyer_id', g.purchased_by_user_id,
          'buyer', (select full_name from public.profiles where id = g.purchased_by_user_id),
          'owner', (select full_name from public.profiles where id = g.owner_user_id),
          'sent_to', (select full_name from public.profiles where id = g.sent_to_user_id))
          order by g.created_at desc)
        from public.gift_cards g), '[]'::jsonb),
    'stats', jsonb_build_object(
      'schatz_count', (select count(*) from public.schatz_giftcards),
      'schatz_outstanding', (select coalesce(sum(value), 0) from public.schatz_giftcards
                              where status in ('unclaimed', 'sent')),
      'schatz_redeemed', (select count(*) from public.schatz_giftcards where status = 'redeemed'),
      'schatz_redeemed_value', (select coalesce(sum(value), 0) from public.schatz_giftcards
                                 where status = 'redeemed'),
      'brand_count', (select count(*) from public.gift_cards),
      'failed_purchases_30d', (select count(*) from public.wallet_transactions
                                where type = 'giftcard_purchase' and status = 'failed'
                                  and created_at > now() - interval '30 days')));
end $$;

-- Full code of an unredeemed Schatz card (support cases). Logged.
create or replace function public.admin_giftcard_reveal(p_id uuid, p_reason text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  g record;
begin
  perform public.admin_require('giftcards.unloaded');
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

-- Stop an unredeemed Schatz card from being redeemed (lost or stolen code).
create or replace function public.admin_giftcard_void(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  g record;
begin
  perform public.admin_require('giftcards.unloaded');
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
-- Saved cards (no card numbers are stored, only brand and last four)
-- ---------------------------------------------------------------------------
create or replace function public.admin_cards_list()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('cards.view');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', c.id, 'user_id', c.user_id, 'brand', c.card_brand, 'last4', c.card_last_four,
        'billing_name', trim(coalesce(c.billing_first_name, '') || ' ' || coalesce(c.billing_last_name, '')),
        'billing_city', c.billing_city, 'billing_country', c.billing_country,
        'is_default', c.is_default, 'created_at', c.created_at,
        'user', p.full_name, 'email', w.email,
        'account_status', public.user_effective_status(c.user_id))
        order by c.created_at desc)
      from public.saved_cards c
      left join public.profiles p on p.id = c.user_id
      left join public.wallets w on w.user_id = c.user_id), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------------
-- Finance overview (company-wide figures; access is logged)
-- ---------------------------------------------------------------------------
create or replace function public.admin_finance_overview(p_days int default 30)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  since timestamptz := now() - make_interval(days => greatest(p_days, 1));
  res jsonb;
begin
  perform public.admin_require('finance.view');
  select jsonb_build_object(
    'sfz_in_wallets', (select coalesce(sum(schatz_balance), 0) from public.wallets),
    'wallets', (select count(*) from public.wallets),
    'giftcard_liability', (select coalesce(sum(value), 0) from public.schatz_giftcards
                            where status in ('unclaimed', 'sent')),
    'deposits_sfz', (select coalesce(sum(amount_schatz), 0) from public.wallet_topups
                      where status = 'completed' and coalesce(decided_at, created_at) >= since),
    'deposits_count', (select count(*) from public.wallet_topups
                        where status = 'completed' and coalesce(decided_at, created_at) >= since),
    'deposits_pending_sfz', (select coalesce(sum(amount_schatz), 0) from public.wallet_topups
                              where status = 'pending'),
    'fees', (select coalesce(sum(fee_amount), 0) from public.wallet_transactions
              where status = 'success' and created_at >= since),
    'transfers_sfz', (select coalesce(sum(amount), 0) from public.wallet_transactions
                       where type = 'send_money_out' and status = 'success' and created_at >= since),
    'adjust_credit', (select coalesce(sum(amount), 0) from public.admin_wallet_adjustments
                       where status = 'approved' and direction = 'credit' and decided_at >= since),
    'adjust_debit', (select coalesce(sum(amount), 0) from public.admin_wallet_adjustments
                      where status = 'approved' and direction = 'debit' and decided_at >= since),
    'purchases', coalesce((select jsonb_agg(jsonb_build_object('type', type, 'currency', currency,
                   'count', n, 'amount', amt, 'failed', f) order by n desc)
                   from (select type::text, currency, count(*) filter (where status = 'success') n,
                                coalesce(sum(amount) filter (where status = 'success'), 0) amt,
                                count(*) filter (where status = 'failed') f
                           from public.wallet_transactions
                          where created_at >= since
                            and type in ('airtime', 'data', 'giftcard_purchase', 'schatz_purchase')
                          group by 1, 2) x), '[]'::jsonb),
    'daily', coalesce((select jsonb_agg(jsonb_build_object('day', d, 'deposits', dep,
                 'transfers', tr) order by d)
                 from (select g::date d,
                         (select coalesce(sum(amount_schatz), 0) from public.wallet_topups
                           where status = 'completed'
                             and coalesce(decided_at, created_at)::date = g::date) dep,
                         (select coalesce(sum(amount), 0) from public.wallet_transactions
                           where type = 'send_money_out' and status = 'success'
                             and created_at::date = g::date) tr
                         from generate_series(now() - interval '13 days', now(), interval '1 day') g) x),
               '[]'::jsonb))
  into res;
  perform public.admin_log('Viewed Record', 'Finance', 'Viewed finance overview',
    null, null, null, null, null, 'info');
  return res;
end $$;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------
do $$
declare f text;
begin
  foreach f in array array[
    'admin_txn_list(timestamptz, int)', 'admin_txn_stats(int)', 'admin_trace(text, text)',
    'admin_wallets_list()', 'admin_adjust_request(uuid, text, numeric, text, text)',
    'admin_adjust_decide(uuid, boolean, text)', 'admin_deposits_list()',
    'admin_deposit_decide(uuid, boolean, text)',
    'admin_bank_settings_save(text, text, text, text, text)',
    'admin_giftcards_list()', 'admin_giftcard_reveal(uuid, text)',
    'admin_giftcard_void(uuid, text)', 'admin_cards_list()', 'admin_finance_overview(int)']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
