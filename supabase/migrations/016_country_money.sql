-- 016: country money analytics.
--  * admin_country_stats()   - every country ranked by active users, with
--    active / inactive / total users and total Schatz balance held there.
--  * admin_country_detail()  - one country: funds in/out by month, week, day,
--    previous-month totals, and the list of users.
--  * admin_money_flow()      - whole SchatzApp: funds in/out by day, week, month.
--
-- "In"  = money received  (send_money_in, giftcard_received).
-- "Out" = money spent/sent (send_money_out, giftcard_purchase, airtime, data).
-- Only status = 'success' transactions are counted.

-- Each non-admin user mapped to a country from their phone number.
create or replace view public.admin_user_geo as
  select p.id as user_id, p.phone_number, p.full_name,
         coalesce((select d.iso_code from public.admin_dial_directory d
                    where ltrim(p.phone_number, '+') like ltrim(d.dial_code, '+') || '%'
                    order by d.supported desc, length(d.dial_code) desc limit 1), 'OTHER') as cc
    from public.profiles p
   where not exists (select 1 from public.admin_users au where au.user_id = p.id);

-- ── Country league table ────────────────────────────────────────────────────
create or replace function public.admin_country_stats()
returns jsonb
language plpgsql security definer set search_path to 'public'
as $fn$
declare res jsonb;
begin
  perform public.admin_require('finance.view');

  drop table if exists _a30;
  create temp table _a30 on commit drop as
    select distinct user_id from public.user_activity_days(now() - interval '30 days');

  select coalesce(jsonb_agg(jsonb_build_object(
      'code', x.cc,
      'name', coalesce(dd.name, 'Other / unknown'),
      'dial', coalesce(dd.dial_code, ''),
      'active', x.act, 'inactive', x.tot - x.act, 'total', x.tot,
      'balance', x.bal) order by x.act desc, x.tot desc), '[]'::jsonb)
    into res
  from (
    select g.cc,
           count(*) tot,
           count(*) filter (where exists (select 1 from _a30 a where a.user_id = g.user_id)) act,
           coalesce(sum(w.schatz_balance), 0) bal
      from public.admin_user_geo g
      left join public.wallets w on w.user_id = g.user_id
     group by g.cc) x
  left join public.admin_dial_directory dd on dd.iso_code = x.cc;

  return res;
end $fn$;

-- ── One country: flows + users ──────────────────────────────────────────────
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

-- ── Whole SchatzApp money flow ──────────────────────────────────────────────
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
            from generate_series(current_date - 29, current_date, interval '1 day') d) q))
    into res;

  return res;
end $fn$;

revoke all on function public.admin_country_stats() from public, anon;
revoke all on function public.admin_country_detail(text) from public, anon;
revoke all on function public.admin_money_flow() from public, anon;
grant execute on function public.admin_country_stats() to authenticated;
grant execute on function public.admin_country_detail(text) to authenticated;
grant execute on function public.admin_money_flow() to authenticated;
