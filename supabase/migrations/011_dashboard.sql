-- =============================================================================
-- SchatzApp Admin Panel · Migration 011 · Live dashboard
--
-- Active users are measured by real activity in the app (messages sent,
-- calls, stories posted, wallet activity) or the app being open (last seen),
-- not by registration or a single sign-in.
-- Money figures are only included for admins with finance.view; each block
-- of the dashboard is included only when the admin has the matching
-- permission, so other roles never receive those numbers.
-- Deleted accounts: from now on a minimal record (no content) is kept when an
-- account is deleted, so the count is real going forward.
-- =============================================================================

create table if not exists public.admin_deleted_accounts (
  user_id uuid primary key,
  full_name text,
  phone_number text,
  created_at timestamptz,
  deleted_at timestamptz not null default now()
);
alter table public.admin_deleted_accounts enable row level security;
drop policy if exists admin_deleted_accounts_read on public.admin_deleted_accounts;
create policy admin_deleted_accounts_read on public.admin_deleted_accounts for select to authenticated
  using (public.admin_has_perm('users.view'));

create or replace function public.record_deleted_account()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.admin_deleted_accounts(user_id, full_name, phone_number, created_at)
  values (old.id, old.full_name, old.phone_number, old.created_at)
  on conflict (user_id) do update set deleted_at = now();
  return old;
end $$;
drop trigger if exists zz_record_deleted_account on public.profiles;
create trigger zz_record_deleted_account after delete on public.profiles
  for each row execute function public.record_deleted_account();

-- One row per user per day with any activity in the app.
create or replace function public.user_activity_days(p_since timestamptz)
returns table(user_id uuid, day date)
language sql
stable
security definer
set search_path = public
as $$
  select distinct u, d from (
    select sender_id u, created_at::date d from public.messages where created_at >= p_since
    union all select caller_id, started_at::date from public.calls where started_at >= p_since
    union all select user_id, created_at::date from public.statuses where created_at >= p_since
    union all select user_id, created_at::date from public.wallet_transactions where created_at >= p_since
    union all select user_id, created_at::date from public.status_reactions where created_at >= p_since
    union all select id, last_seen_at::date from public.profiles where last_seen_at >= p_since
  ) x where u is not null;
$$;
revoke all on function public.user_activity_days(timestamptz) from public, anon, authenticated;

create or replace function public.admin_dashboard()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  res jsonb;
  fin boolean := public.admin_has_perm('finance.view');
  txv boolean := public.admin_has_perm('transactions.view');
begin
  perform public.admin_require('dashboard.view');

  drop table if exists _act;
  create temp table _act on commit drop as
    select * from public.user_activity_days(now() - interval '60 days');
  drop table if exists _u;
  create temp table _u on commit drop as
  select p.id, p.created_at, p.phone_number, public.user_effective_status(p.id) st,
         coalesce((select c.iso_code from public.supported_countries c
                    where ltrim(p.phone_number, '+') like ltrim(c.dial_code, '+') || '%'
                    order by length(c.dial_code) desc limit 1), 'OTHER') cc,
         exists (select 1 from _act a where a.user_id = p.id and a.day >= current_date) act1,
         exists (select 1 from _act a where a.user_id = p.id and a.day >= current_date - 6) act7,
         exists (select 1 from _act a where a.user_id = p.id and a.day >= current_date - 29) act30
    from public.profiles p
   where not exists (select 1 from public.admin_users au where au.user_id = p.id);

  select jsonb_build_object(
    'users', (select jsonb_build_object(
        'total', count(*),
        'new_today', count(*) filter (where created_at >= current_date),
        'new_7d', count(*) filter (where created_at >= current_date - 6),
        'new_prev_7d', count(*) filter (where created_at >= current_date - 13 and created_at < current_date - 6),
        'dau', count(*) filter (where act1),
        'wau', count(*) filter (where act7),
        'mau', count(*) filter (where act30),
        'active_30d', count(*) filter (where act30 and st = 'active'),
        'inactive', count(*) filter (where not act30 and st = 'active'),
        'restricted', count(*) filter (where st = 'restricted'),
        'suspended', count(*) filter (where st = 'suspended'),
        'blocked', count(*) filter (where st = 'blocked'),
        'deleted', (select count(*) from public.admin_deleted_accounts),
        'online', (select count(*) from public.profiles where is_online))
      from _u),
    'growth', coalesce((select jsonb_agg(jsonb_build_object('day', d::date,
        'signups', (select count(*) from _u where created_at::date = d::date),
        'active', (select count(distinct a.user_id) from _act a where a.day = d::date))
        order by d) from generate_series(current_date - 29, current_date, interval '1 day') d), '[]'::jsonb),
    'countries', coalesce((select jsonb_agg(jsonb_build_object(
        'code', cc, 'name', coalesce(c.name, 'Other countries'), 'dial', c.dial_code,
        'users', n, 'active', a, 'inactive', n - a, 'restricted', r, 'new_30d', nw) order by n desc)
      from (select cc, count(*) n, count(*) filter (where act30) a,
                   count(*) filter (where st <> 'active') r,
                   count(*) filter (where created_at >= current_date - 29) nw
              from _u group by cc) x
      left join public.supported_countries c on c.iso_code = x.cc), '[]'::jsonb),
    'features', (select jsonb_build_object(
        'active_7d', (select count(distinct user_id) from _act where day >= current_date - 6),
        'messages', (select count(distinct sender_id) from public.messages where created_at >= current_date - 6),
        'calls', (select count(distinct caller_id) from public.calls where started_at >= current_date - 6),
        'stories', (select count(distinct user_id) from public.statuses where created_at >= current_date - 6),
        'wallet', (select count(distinct user_id) from public.wallet_transactions where created_at >= current_date - 6),
        'airtime', (select count(distinct user_id) from public.wallet_transactions
                     where created_at >= current_date - 6 and type in ('airtime', 'data')),
        'giftcards', (select count(distinct user_id) from public.wallet_transactions
                       where created_at >= current_date - 6 and type in ('giftcard_purchase', 'schatz_purchase', 'giftcard_received')))),
    'money', case when fin then jsonb_build_object(
        'sfz_in_wallets', (select coalesce(sum(schatz_balance), 0) from public.wallets),
        'transfers_today_sfz', (select coalesce(sum(amount), 0) from public.wallet_transactions
                                 where type = 'send_money_out' and status = 'success' and created_at >= current_date),
        'deposits_30d_sfz', (select coalesce(sum(amount_schatz), 0) from public.wallet_topups
                              where status = 'completed' and coalesce(decided_at, created_at) >= current_date - 29))
      else null end,
    'transactions', case when txv then jsonb_build_object(
        'today', (select count(*) from public.wallet_transactions where created_at >= current_date),
        'count_30d', (select count(*) from public.wallet_transactions where created_at >= current_date - 29),
        'failed_30d', (select count(*) from public.wallet_transactions
                        where created_at >= current_date - 29 and status = 'failed'),
        'daily', coalesce((select jsonb_agg(jsonb_build_object('day', d::date,
            'count', (select count(*) from public.wallet_transactions where created_at::date = d::date),
            'sfz', (select coalesce(sum(amount), 0) from public.wallet_transactions
                     where created_at::date = d::date and type = 'send_money_out' and status = 'success'))
            order by d) from generate_series(current_date - 13, current_date, interval '1 day') d), '[]'::jsonb),
        'by_category', (select jsonb_build_object(
            'Transfers', count(*) filter (where type in ('send_money_out', 'schatz_transfer_out')),
            'Airtime & data', count(*) filter (where type in ('airtime', 'data')),
            'Gift cards', count(*) filter (where type in ('giftcard_purchase', 'schatz_purchase', 'giftcard_received')),
            'Refunds & adjustments', count(*) filter (where type in ('refund', 'adjustment')))
          from public.wallet_transactions where created_at >= current_date - 29),
        'recent', coalesce((select jsonb_agg(public.admin_txn_json(t) order by t.created_at desc)
            from (select * from public.wallet_transactions order by created_at desc limit 6) t), '[]'::jsonb))
      else null end,
    'attention', jsonb_strip_nulls(jsonb_build_object(
        'kyc', case when public.admin_has_perm('kyc.view') then
          (select count(*) from public.kyc_submissions where status = 'pending') end,
        'deposits', case when public.admin_has_perm('deposits.view') then
          (select count(*) from public.wallet_topups where status = 'pending') end,
        'tickets', case when public.admin_has_perm('support.view') then
          (select count(*) from public.support_requests where status in ('open', 'in_progress')) end,
        'cases', case when public.admin_has_perm('disputes.view') then
          (select count(*) from public.admin_cases where status not in ('resolved', 'closed')) end,
        'reports', case when public.admin_has_perm('moderation.view') then
          (select count(*) from public.message_reports where status = 'pending') end,
        'names', case when public.admin_has_perm('requests.view') then
          (select count(*) from public.name_change_requests where status = 'pending') end,
        'adjustments', case when public.admin_has_perm('wallets.view') then
          (select count(*) from public.admin_wallet_adjustments where status = 'pending') end,
        'approvals', case when public.admin_has_perm('settings.view') then
          (select count(*) from public.admin_approvals where status = 'pending' and expires_at > now()) end,
        'stuck', case when txv then
          (select count(*) from public.wallet_transactions
            where status = 'pending' and created_at < now() - interval '15 minutes') end)),
    'alerts', case when public.admin_has_perm('audit.view') then coalesce((
        select jsonb_agg(jsonb_build_object('action', action, 'module', module, 'description', description,
          'status', status, 'admin', admin_name, 'at', created_at) order by id desc)
        from (select * from public.admin_audit_log
               where status in ('failed', 'pending') or module in ('Security', 'Compliance')
               order by id desc limit 6) l), '[]'::jsonb) else null end)
  into res;
  return res;
end $$;

revoke all on function public.admin_dashboard() from public, anon;
grant execute on function public.admin_dashboard() to authenticated;
