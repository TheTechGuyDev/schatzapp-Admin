-- =============================================================================
-- SchatzApp Admin Panel · Migration 009 · Funds flow, Schatz ecosystem and
-- third-party providers (Reports page). finance.view only; access is logged.
--
-- Real money (bank transfer top-ups) is kept apart from Schatz moving inside
-- the app. Transfers between users never count as money coming in.
-- Note: the ledger stores transfer amounts in Schatz with the wallet's local
-- currency label; purchases store the provider amount and, where the app
-- records it, the Schatz charged in metadata.schatzAmount.
-- =============================================================================

create or replace function public.admin_funds_flow(p_days int default 30)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  since timestamptz := case when coalesce(p_days, 0) <= 0 then '2000-01-01'::timestamptz
                            else now() - make_interval(days => p_days) end;
  res jsonb;
begin
  perform public.admin_require('finance.view');

  with tx as (select * from public.wallet_transactions where created_at >= since),
       svc as (select * from tx where type in ('airtime', 'data', 'giftcard_purchase'))
  select jsonb_build_object(
    'period_days', p_days,
    -- Real money coming in
    'money_in', jsonb_build_object(
      'credited_sfz', (select coalesce(sum(amount_schatz), 0) from public.wallet_topups
                        where status = 'completed' and coalesce(decided_at, created_at) >= since),
      'credited_count', (select count(*) from public.wallet_topups
                          where status = 'completed' and coalesce(decided_at, created_at) >= since),
      'pending_sfz', (select coalesce(sum(amount_schatz), 0) from public.wallet_topups where status = 'pending'),
      'pending_count', (select count(*) from public.wallet_topups where status = 'pending'),
      'rejected_count', (select count(*) from public.wallet_topups
                          where status = 'rejected' and decided_at >= since),
      'by_method', coalesce((select jsonb_agg(jsonb_build_object('method', method, 'sfz', s, 'count', c))
                    from (select method, sum(amount_schatz) s, count(*) c from public.wallet_topups
                           where status = 'completed' and coalesce(decided_at, created_at) >= since
                           group by 1) x), '[]'::jsonb)),
    -- Schatz moving between users (not new money)
    'internal', jsonb_build_object(
      'transfers_sfz', (select coalesce(sum(amount), 0) from tx where type = 'send_money_out' and status = 'success'),
      'transfers_count', (select count(*) from tx where type = 'send_money_out' and status = 'success'),
      'fees_sfz', (select coalesce(sum(fee_amount), 0) from tx where status = 'success'),
      'giftcards_sold_sfz', (select coalesce(sum(value), 0) from public.schatz_giftcards where created_at >= since),
      'giftcards_sold_count', (select count(*) from public.schatz_giftcards where created_at >= since),
      'giftcards_loaded_sfz', (select coalesce(sum(value), 0) from public.schatz_giftcards
                                where status = 'redeemed' and redeemed_at >= since),
      'giftcards_loaded_count', (select count(*) from public.schatz_giftcards
                                  where status = 'redeemed' and redeemed_at >= since)),
    -- Money leaving to providers (services)
    'services', jsonb_build_object(
      'success', (select count(*) from svc where status = 'success'),
      'failed', (select count(*) from svc where status = 'failed'),
      'pending', (select count(*) from svc where status = 'pending'),
      'sfz_charged', (select coalesce(sum((metadata->>'schatzAmount')::numeric), 0) from svc
                       where status = 'success' and metadata ? 'schatzAmount'),
      'missing_sfz', (select count(*) from svc where status = 'success' and not (metadata ? 'schatzAmount')),
      'by_currency', coalesce((select jsonb_agg(jsonb_build_object('currency', currency, 'amount', s, 'count', c))
                      from (select currency, sum(amount) s, count(*) c from svc
                             where status = 'success' group by 1) x), '[]'::jsonb)),
    'refunds', jsonb_build_object(
      'auto_refunded', (select count(*) from svc where status = 'failed'),
      'auto_refunded_sfz', (select coalesce(sum((metadata->>'schatzAmount')::numeric), 0) from svc
                             where status = 'failed' and metadata ? 'schatzAmount'),
      'admin_credits_sfz', (select coalesce(sum(amount), 0) from public.admin_wallet_adjustments
                             where status = 'approved' and direction = 'credit' and decided_at >= since),
      'admin_debits_sfz', (select coalesce(sum(amount), 0) from public.admin_wallet_adjustments
                            where status = 'approved' and direction = 'debit' and decided_at >= since),
      'reversed', (select count(*) from tx where status = 'reversed')),
    -- Reconciliation, all time
    'reconciliation', jsonb_build_object(
      'held_in_wallets', (select coalesce(sum(schatz_balance), 0) from public.wallets),
      'unloaded_giftcards', (select coalesce(sum(value), 0) from public.schatz_giftcards
                              where status in ('unclaimed', 'sent')),
      'deposits_all_time', (select coalesce(sum(amount_schatz), 0) from public.wallet_topups where status = 'completed'),
      'admin_net_all_time', (select coalesce(sum(case when direction = 'credit' then amount else -amount end), 0)
                              from public.admin_wallet_adjustments where status = 'approved'),
      'services_charged_all_time', (select coalesce(sum((metadata->>'schatzAmount')::numeric), 0)
                              from public.wallet_transactions
                             where type in ('airtime', 'data', 'giftcard_purchase') and status = 'success'
                               and metadata ? 'schatzAmount'),
      'fees_all_time', (select coalesce(sum(fee_amount), 0) from public.wallet_transactions where status = 'success'),
      'services_missing_sfz', (select count(*) from public.wallet_transactions
                                where type in ('airtime', 'data', 'giftcard_purchase') and status = 'success'
                                  and not (metadata ? 'schatzAmount'))),
    -- Providers
    'providers', jsonb_build_array(
      jsonb_build_object('name', 'Reloadly', 'kind', 'Airtime, data and brand gift cards',
        'success', (select count(*) from svc where status = 'success' and coalesce(provider, 'reloadly') ilike 'reloadly%'),
        'failed', (select count(*) from svc where status = 'failed' and coalesce(provider, 'reloadly') ilike 'reloadly%'),
        'pending', (select count(*) from svc where status = 'pending' and coalesce(provider, 'reloadly') ilike 'reloadly%'),
        'sfz', (select coalesce(sum((metadata->>'schatzAmount')::numeric), 0) from svc
                 where status = 'success' and metadata ? 'schatzAmount'),
        'recent', coalesce((select jsonb_agg(jsonb_build_object('reference', reference,
                    'provider_reference', provider_reference, 'type', type, 'status', status,
                    'amount', amount, 'currency', currency, 'at', created_at,
                    'failure', metadata->>'failureMessage') order by created_at desc)
                    from (select * from svc order by created_at desc limit 15) r), '[]'::jsonb)),
      jsonb_build_object('name', 'Bank transfer', 'kind', 'Wallet top-ups (confirmed by two admins)',
        'success', (select count(*) from public.wallet_topups where status = 'completed'
                     and coalesce(decided_at, created_at) >= since),
        'failed', (select count(*) from public.wallet_topups where status = 'rejected' and decided_at >= since),
        'pending', (select count(*) from public.wallet_topups where status = 'pending'),
        'sfz', (select coalesce(sum(amount_schatz), 0) from public.wallet_topups where status = 'completed'
                 and coalesce(decided_at, created_at) >= since),
        'recent', coalesce((select jsonb_agg(jsonb_build_object('reference', reference,
                    'type', 'topup', 'status', status, 'amount', amount_schatz, 'currency', 'SCHATZ',
                    'at', created_at) order by created_at desc)
                    from (select * from public.wallet_topups order by created_at desc limit 15) r), '[]'::jsonb))),
    'daily', coalesce((select jsonb_agg(jsonb_build_object('day', d::date,
        'in', (select coalesce(sum(amount_schatz), 0) from public.wallet_topups
                where status = 'completed' and coalesce(decided_at, created_at)::date = d::date),
        'internal', (select coalesce(sum(amount), 0) from public.wallet_transactions
                      where type = 'send_money_out' and status = 'success' and created_at::date = d::date),
        'services', (select coalesce(sum((metadata->>'schatzAmount')::numeric), 0) from public.wallet_transactions
                      where type in ('airtime', 'data', 'giftcard_purchase') and status = 'success'
                        and created_at::date = d::date)) order by d)
      from generate_series(now() - interval '13 days', now(), interval '1 day') d), '[]'::jsonb))
  into res;

  perform public.admin_log('Viewed Record', 'Finance', 'Viewed funds flow and providers',
    null, null, null, null, null, 'info');
  return res;
end $$;

revoke all on function public.admin_funds_flow(int) from public, anon;
grant execute on function public.admin_funds_flow(int) to authenticated;
