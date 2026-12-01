-- 015: full dialing-code to country directory for the dashboard.
-- Before this, any phone number outside supported_countries (NG, GH, US) was
-- lumped into a single "Other countries" row. Now every number resolves to its
-- real country, so "Users by Country" lists each country on its own.

create table if not exists public.country_dialing (
  iso_code  text primary key,
  name      text not null,
  dial_code text not null
);

insert into public.country_dialing (iso_code, name, dial_code) values
('AD','Andorra','+376'),
  ('AE','United Arab Emirates','+971'),
  ('AF','Afghanistan','+93'),
  ('AG','Antigua and Barbuda','+1268'),
  ('AL','Albania','+355'),
  ('AM','Armenia','+374'),
  ('AO','Angola','+244'),
  ('AR','Argentina','+54'),
  ('AT','Austria','+43'),
  ('AU','Australia','+61'),
  ('AZ','Azerbaijan','+994'),
  ('BA','Bosnia and Herzegovina','+387'),
  ('BB','Barbados','+1246'),
  ('BD','Bangladesh','+880'),
  ('BE','Belgium','+32'),
  ('BF','Burkina Faso','+226'),
  ('BG','Bulgaria','+359'),
  ('BH','Bahrain','+973'),
  ('BI','Burundi','+257'),
  ('BJ','Benin','+229'),
  ('BN','Brunei','+673'),
  ('BO','Bolivia','+591'),
  ('BR','Brazil','+55'),
  ('BS','Bahamas','+1242'),
  ('BT','Bhutan','+975'),
  ('BW','Botswana','+267'),
  ('BY','Belarus','+375'),
  ('BZ','Belize','+501'),
  ('CA','Canada','+1'),
  ('CD','DR Congo','+243'),
  ('CF','Central African Republic','+236'),
  ('CG','Congo','+242'),
  ('CH','Switzerland','+41'),
  ('CI','Cote d''Ivoire','+225'),
  ('CL','Chile','+56'),
  ('CM','Cameroon','+237'),
  ('CN','China','+86'),
  ('CO','Colombia','+57'),
  ('CR','Costa Rica','+506'),
  ('CU','Cuba','+53'),
  ('CV','Cape Verde','+238'),
  ('CY','Cyprus','+357'),
  ('CZ','Czechia','+420'),
  ('DE','Germany','+49'),
  ('DJ','Djibouti','+253'),
  ('DK','Denmark','+45'),
  ('DM','Dominica','+1767'),
  ('DO','Dominican Republic','+1809'),
  ('DZ','Algeria','+213'),
  ('EC','Ecuador','+593'),
  ('EE','Estonia','+372'),
  ('EG','Egypt','+20'),
  ('ER','Eritrea','+291'),
  ('ES','Spain','+34'),
  ('ET','Ethiopia','+251'),
  ('FI','Finland','+358'),
  ('FJ','Fiji','+679'),
  ('FM','Micronesia','+691'),
  ('FR','France','+33'),
  ('GA','Gabon','+241'),
  ('GB','United Kingdom','+44'),
  ('GD','Grenada','+1473'),
  ('GE','Georgia','+995'),
  ('GH','Ghana','+233'),
  ('GM','Gambia','+220'),
  ('GN','Guinea','+224'),
  ('GQ','Equatorial Guinea','+240'),
  ('GR','Greece','+30'),
  ('GT','Guatemala','+502'),
  ('GW','Guinea-Bissau','+245'),
  ('GY','Guyana','+592'),
  ('HK','Hong Kong','+852'),
  ('HN','Honduras','+504'),
  ('HR','Croatia','+385'),
  ('HT','Haiti','+509'),
  ('HU','Hungary','+36'),
  ('ID','Indonesia','+62'),
  ('IE','Ireland','+353'),
  ('IL','Israel','+972'),
  ('IN','India','+91'),
  ('IQ','Iraq','+964'),
  ('IR','Iran','+98'),
  ('IS','Iceland','+354'),
  ('IT','Italy','+39'),
  ('JM','Jamaica','+1876'),
  ('JO','Jordan','+962'),
  ('JP','Japan','+81'),
  ('KE','Kenya','+254'),
  ('KG','Kyrgyzstan','+996'),
  ('KH','Cambodia','+855'),
  ('KI','Kiribati','+686'),
  ('KM','Comoros','+269'),
  ('KN','Saint Kitts and Nevis','+1869'),
  ('KP','North Korea','+850'),
  ('KR','South Korea','+82'),
  ('KW','Kuwait','+965'),
  ('KZ','Kazakhstan','+7'),
  ('LA','Laos','+856'),
  ('LB','Lebanon','+961'),
  ('LC','Saint Lucia','+1758'),
  ('LI','Liechtenstein','+423'),
  ('LK','Sri Lanka','+94'),
  ('LR','Liberia','+231'),
  ('LS','Lesotho','+266'),
  ('LT','Lithuania','+370'),
  ('LU','Luxembourg','+352'),
  ('LV','Latvia','+371'),
  ('LY','Libya','+218'),
  ('MA','Morocco','+212'),
  ('MC','Monaco','+377'),
  ('MD','Moldova','+373'),
  ('ME','Montenegro','+382'),
  ('MG','Madagascar','+261'),
  ('MH','Marshall Islands','+692'),
  ('MK','North Macedonia','+389'),
  ('ML','Mali','+223'),
  ('MM','Myanmar','+95'),
  ('MN','Mongolia','+976'),
  ('MO','Macau','+853'),
  ('MR','Mauritania','+222'),
  ('MT','Malta','+356'),
  ('MU','Mauritius','+230'),
  ('MV','Maldives','+960'),
  ('MW','Malawi','+265'),
  ('MX','Mexico','+52'),
  ('MY','Malaysia','+60'),
  ('MZ','Mozambique','+258'),
  ('NA','Namibia','+264'),
  ('NE','Niger','+227'),
  ('NG','Nigeria','+234'),
  ('NI','Nicaragua','+505'),
  ('NL','Netherlands','+31'),
  ('NO','Norway','+47'),
  ('NP','Nepal','+977'),
  ('NR','Nauru','+674'),
  ('NZ','New Zealand','+64'),
  ('OM','Oman','+968'),
  ('PA','Panama','+507'),
  ('PE','Peru','+51'),
  ('PG','Papua New Guinea','+675'),
  ('PH','Philippines','+63'),
  ('PK','Pakistan','+92'),
  ('PL','Poland','+48'),
  ('PS','Palestine','+970'),
  ('PT','Portugal','+351'),
  ('PW','Palau','+680'),
  ('PY','Paraguay','+595'),
  ('QA','Qatar','+974'),
  ('RO','Romania','+40'),
  ('RS','Serbia','+381'),
  ('RU','Russia','+7'),
  ('RW','Rwanda','+250'),
  ('SA','Saudi Arabia','+966'),
  ('SB','Solomon Islands','+677'),
  ('SC','Seychelles','+248'),
  ('SD','Sudan','+249'),
  ('SE','Sweden','+46'),
  ('SG','Singapore','+65'),
  ('SI','Slovenia','+386'),
  ('SK','Slovakia','+421'),
  ('SL','Sierra Leone','+232'),
  ('SM','San Marino','+378'),
  ('SN','Senegal','+221'),
  ('SO','Somalia','+252'),
  ('SR','Suriname','+597'),
  ('SS','South Sudan','+211'),
  ('ST','Sao Tome and Principe','+239'),
  ('SV','El Salvador','+503'),
  ('SY','Syria','+963'),
  ('SZ','Eswatini','+268'),
  ('TD','Chad','+235'),
  ('TG','Togo','+228'),
  ('TH','Thailand','+66'),
  ('TJ','Tajikistan','+992'),
  ('TL','Timor-Leste','+670'),
  ('TM','Turkmenistan','+993'),
  ('TN','Tunisia','+216'),
  ('TO','Tonga','+676'),
  ('TR','Turkey','+90'),
  ('TT','Trinidad and Tobago','+1868'),
  ('TV','Tuvalu','+688'),
  ('TW','Taiwan','+886'),
  ('TZ','Tanzania','+255'),
  ('UA','Ukraine','+380'),
  ('UG','Uganda','+256'),
  ('US','United States','+1'),
  ('UY','Uruguay','+598'),
  ('UZ','Uzbekistan','+998'),
  ('VC','Saint Vincent','+1784'),
  ('VE','Venezuela','+58'),
  ('VN','Vietnam','+84'),
  ('VU','Vanuatu','+678'),
  ('WS','Samoa','+685'),
  ('YE','Yemen','+967'),
  ('ZA','South Africa','+27'),
  ('ZM','Zambia','+260'),
  ('ZW','Zimbabwe','+263')
on conflict (iso_code) do update
  set name = excluded.name, dial_code = excluded.dial_code;

-- Merged directory: client-curated supported_countries names win, the rest
-- fall back to the full dialing table.
create or replace view public.admin_dial_directory as
  select cd.iso_code,
         coalesce(sc.name, cd.name)           as name,
         coalesce(sc.dial_code, cd.dial_code)  as dial_code,
         (sc.iso_code is not null and coalesce(sc.is_active, true)) as supported
    from public.country_dialing cd
    left join public.supported_countries sc on sc.iso_code = cd.iso_code;

CREATE OR REPLACE FUNCTION public.admin_dashboard()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
         coalesce((select d.iso_code from public.admin_dial_directory d
                    where ltrim(p.phone_number, '+') like ltrim(d.dial_code, '+') || '%'
                    order by d.supported desc, length(d.dial_code) desc limit 1), 'OTHER') cc,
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
        'code', cc, 'name', coalesce(c.name, 'Other / unknown'), 'dial', coalesce(c.dial_code, ''),
        'users', n, 'active', a, 'inactive', n - a, 'restricted', r, 'new_30d', nw) order by n desc)
      from (select cc, count(*) n, count(*) filter (where act30) a,
                   count(*) filter (where st <> 'active') r,
                   count(*) filter (where created_at >= current_date - 29) nw
              from _u group by cc) x
      left join public.admin_dial_directory c on c.iso_code = x.cc), '[]'::jsonb),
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
end $function$

;
