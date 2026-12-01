-- 017: add yearly (per-year) in/out totals to the country detail and the
-- app-wide money flow, so past-year accounting works when a new year starts.

create or replace function public.admin_country_detail(p_code text)
returns jsonb
language plpgsql security definer set search_path to 'public'
as $fn$
declare res jsonb;
begin
  perform public.admin_require('finance.view');

  drop table if exists _tx;
  create temp table _tx on commit drop as
    select t.created_at,
           case when t.type in ('send_money_in','giftcard_received') then t.amount else 0 end amt_in,
           case when t.type in ('send_money_out','giftcard_purchase','airtime','data') then t.amount else 0 end amt_out
      from public.wallet_transactions t
      join public.admin_user_geo g on g.user_id = t.user_id
     where t.status = 'success' and g.cc = p_code;

  select jsonb_build_object(
    'code', p_code,
    'name', coalesce((select name from public.admin_dial_directory where iso_code = p_code), 'Other / unknown'),
    'totals', jsonb_build_object(
      'in',  (select coalesce(sum(amt_in),0)  from _tx),
      'out', (select coalesce(sum(amt_out),0) from _tx),
      'net', (select coalesce(sum(amt_in - amt_out),0) from _tx),
      'balance', (select coalesce(sum(w.schatz_balance),0)
                    from public.wallets w join public.admin_user_geo g on g.user_id = w.user_id
                   where g.cc = p_code),
      'yearly', (select coalesce(jsonb_agg(jsonb_build_object(
        'period', to_char(y, 'YYYY'), 'in', i, 'out', o) order by y), '[]'::jsonb)
      from (select y, (select coalesce(sum(amt_in),0) from _tx where date_trunc('year',created_at)=y) i,
                      (select coalesce(sum(amt_out),0) from _tx where date_trunc('year',created_at)=y) o
            from generate_series(date_trunc('year',now()) - interval '4 years', date_trunc('year',now()), interval '1 year') y) q),
    'users', (select count(*) from public.admin_user_geo where cc = p_code)),
    'prev_month', jsonb_build_object(
      'in',  (select coalesce(sum(amt_in),0)  from _tx where created_at >= date_trunc('month', now()) - interval '1 month' and created_at < date_trunc('month', now())),
      'out', (select coalesce(sum(amt_out),0) from _tx where created_at >= date_trunc('month', now()) - interval '1 month' and created_at < date_trunc('month', now()))),
    'monthly', (select coalesce(jsonb_agg(jsonb_build_object(
        'period', to_char(m, 'Mon YYYY'), 'in', i, 'out', o) order by m), '[]'::jsonb)
      from (select m, (select coalesce(sum(amt_in),0) from _tx where date_trunc('month',created_at)=m) i,
                      (select coalesce(sum(amt_out),0) from _tx where date_trunc('month',created_at)=m) o
            from generate_series(date_trunc('month',now()) - interval '11 months', date_trunc('month',now()), interval '1 month') m) q),
    'weekly', (select coalesce(jsonb_agg(jsonb_build_object(
        'period', to_char(w, 'DD Mon'), 'in', i, 'out', o) order by w), '[]'::jsonb)
      from (select w, (select coalesce(sum(amt_in),0) from _tx where date_trunc('week',created_at)=w) i,
                      (select coalesce(sum(amt_out),0) from _tx where date_trunc('week',created_at)=w) o
            from generate_series(date_trunc('week',now()) - interval '11 weeks', date_trunc('week',now()), interval '1 week') w) q),
    'daily', (select coalesce(jsonb_agg(jsonb_build_object(
        'period', to_char(d, 'DD Mon'), 'in', i, 'out', o) order by d), '[]'::jsonb)
      from (select d, (select coalesce(sum(amt_in),0) from _tx where created_at::date=d) i,
                      (select coalesce(sum(amt_out),0) from _tx where created_at::date=d) o
            from generate_series(current_date - 29, current_date, interval '1 day') d) q),
    'users', (select coalesce(jsonb_agg(jsonb_build_object(
        'user_id', g.user_id, 'name', g.full_name, 'phone', g.phone_number,
        'status', public.user_effective_status(g.user_id),
        'balance', coalesce(w.schatz_balance, 0),
        'active', exists (select 1 from public.user_activity_days(now() - interval '30 days') a where a.user_id = g.user_id))
        order by coalesce(w.schatz_balance,0) desc), '[]'::jsonb)
      from public.admin_user_geo g left join public.wallets w on w.user_id = g.user_id
      where g.cc = p_code))
    into res;

  return res;
end $fn$;

create or replace function public.admin_money_flow()
returns jsonb
language plpgsql security definer set search_path to 'public'
as $fn$
declare res jsonb;
begin
  perform public.admin_require('finance.view');

  drop table if exists _txa;
  create temp table _txa on commit drop as
    select t.created_at,
           case when t.type in ('send_money_in','giftcard_received') then t.amount else 0 end amt_in,
           case when t.type in ('send_money_out','giftcard_purchase','airtime','data') then t.amount else 0 end amt_out
      from public.wallet_transactions t
     where t.status = 'success';

  select jsonb_build_object(
    'totals', jsonb_build_object(
      'in',  (select coalesce(sum(amt_in),0)  from _txa),
      'out', (select coalesce(sum(amt_out),0) from _txa),
      'net', (select coalesce(sum(amt_in - amt_out),0) from _txa),
      'balance', (select coalesce(sum(schatz_balance),0) from public.wallets)),
    'monthly', (select coalesce(jsonb_agg(jsonb_build_object(
        'period', to_char(m, 'Mon YYYY'), 'in', i, 'out', o) order by m), '[]'::jsonb)
      from (select m, (select coalesce(sum(amt_in),0) from _txa where date_trunc('month',created_at)=m) i,
                      (select coalesce(sum(amt_out),0) from _txa where date_trunc('month',created_at)=m) o
            from generate_series(date_trunc('month',now()) - interval '11 months', date_trunc('month',now()), interval '1 month') m) q),
    'weekly', (select coalesce(jsonb_agg(jsonb_build_object(
        'period', to_char(w, 'DD Mon'), 'in', i, 'out', o) order by w), '[]'::jsonb)
      from (select w, (select coalesce(sum(amt_in),0) from _txa where date_trunc('week',created_at)=w) i,
                      (select coalesce(sum(amt_out),0) from _txa where date_trunc('week',created_at)=w) o
            from generate_series(date_trunc('week',now()) - interval '11 weeks', date_trunc('week',now()), interval '1 week') w) q),
    'daily', (select coalesce(jsonb_agg(jsonb_build_object(
        'period', to_char(d, 'DD Mon'), 'in', i, 'out', o) order by d), '[]'::jsonb)
      from (select d, (select coalesce(sum(amt_in),0) from _txa where created_at::date=d) i,
                      (select coalesce(sum(amt_out),0) from _txa where created_at::date=d) o
            from generate_series(current_date - 29, current_date, interval '1 day') d) q),
    'yearly', (select coalesce(jsonb_agg(jsonb_build_object(
        'period', to_char(y, 'YYYY'), 'in', i, 'out', o) order by y), '[]'::jsonb)
      from (select y, (select coalesce(sum(amt_in),0) from _txa where date_trunc('year',created_at)=y) i,
                      (select coalesce(sum(amt_out),0) from _txa where date_trunc('year',created_at)=y) o
            from generate_series(date_trunc('year',now()) - interval '4 years', date_trunc('year',now()), interval '1 year') y) q))
    into res;

  return res;
end $fn$;
