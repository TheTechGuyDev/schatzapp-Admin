-- =============================================================================
-- SchatzApp Admin Panel · Migration 003 · Audit log API
--
-- Listing, stats, integrity check and export logging for the Audit Logs page,
-- plus admin_log_access() so the panel can record who viewed sensitive
-- records (investigation profiles, company finances, retained records).
-- All functions require MFA and the right permission. Read-only for audit
-- data: nothing here can change or delete an entry.
-- =============================================================================

-- Filtered, paged list. p_scope: all | admin | users | money | security | system
create or replace function public.admin_audit_list(
  p_scope text default 'all',
  p_module text default null,
  p_status text default null,
  p_admin uuid default null,
  p_from timestamptz default null,
  p_to timestamptz default null,
  p_search text default null,
  p_limit int default 20,
  p_offset int default 0)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  q text := nullif(trim(coalesce(p_search, '')), '');
  total bigint;
  rows jsonb;
begin
  perform public.admin_require('audit.view');
  with f as (
    select * from public.admin_audit_log l
     where (p_from is null or l.created_at >= p_from)
       and (p_to is null or l.created_at < p_to)
       and (p_module is null or l.module = p_module)
       and (p_status is null or l.status = p_status)
       and (p_admin is null or l.admin_id = p_admin)
       and (case coalesce(p_scope, 'all')
              when 'admin' then l.admin_id is not null and l.module <> 'Security'
              when 'users' then l.module in ('Users', 'KYC Verification',
                                             'Account Requests')
              when 'money' then l.module in ('Transactions', 'Wallets',
                'Deposits', 'Gift Cards', 'Reports', 'Finance')
              when 'security' then l.module in ('Security',
                                                'Roles & Permissions')
              when 'system' then l.module in ('System', 'Settings')
              else true end)
       and (q is null or l.action ilike '%' || q || '%'
            or l.description ilike '%' || q || '%'
            or l.admin_name ilike '%' || q || '%'
            or l.target_ref ilike '%' || q || '%'
            or l.ip ilike '%' || q || '%'
            or l.target_user::text = q)
  )
  select (select count(*) from f),
         coalesce((select jsonb_agg(to_jsonb(x) - 'prev_hash' order by x.id desc)
                     from (select * from f order by id desc
                            limit least(greatest(p_limit, 1), 200)
                            offset greatest(p_offset, 0)) x), '[]')
    into total, rows;
  return jsonb_build_object('total', total, 'rows', rows);
end $$;

-- One entry with both hashes (detail panel).
create or replace function public.admin_audit_get(p_id bigint)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('audit.view');
  return (select to_jsonb(l) from public.admin_audit_log l where l.id = p_id);
end $$;

-- Totals for the stat cards and side charts.
create or replace function public.admin_audit_stats(p_days int default 30)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  since timestamptz := now() - make_interval(days => greatest(p_days, 1));
  prev  timestamptz := now() - make_interval(days => greatest(p_days, 1) * 2);
begin
  perform public.admin_require('audit.view');
  return jsonb_build_object(
    'total', (select count(*) from public.admin_audit_log),
    'period', (select count(*) from public.admin_audit_log where created_at >= since),
    'period_prev', (select count(*) from public.admin_audit_log
                     where created_at >= prev and created_at < since),
    'admin_actions', (select count(*) from public.admin_audit_log
                       where created_at >= since and admin_id is not null
                         and module <> 'Security'),
    'user_changes', (select count(*) from public.admin_audit_log
                      where created_at >= since and module in
                        ('Users', 'KYC Verification', 'Account Requests')),
    'security', (select count(*) from public.admin_audit_log
                  where created_at >= since and module = 'Security'),
    'failed', (select count(*) from public.admin_audit_log
                where created_at >= since and status = 'failed'),
    'by_module', coalesce((
      select jsonb_agg(jsonb_build_object('module', module, 'count', c)
                       order by c desc)
        from (select module, count(*) c from public.admin_audit_log
               where created_at >= since group by module) m), '[]'),
    'by_status', coalesce((
      select jsonb_agg(jsonb_build_object('status', status, 'count', c)
                       order by c desc)
        from (select status, count(*) c from public.admin_audit_log
               where created_at >= since group by status) s), '[]'),
    'critical', coalesce((
      select jsonb_agg(to_jsonb(x) - 'prev_hash' - 'hash' order by x.id desc)
        from (select * from public.admin_audit_log
               where status = 'failed'
                  or action in ('Reset Authenticator', 'Disabled Admin',
                                'Bootstrapped Super Admin', 'Set Up Super Admin',
                                'Changed Admin Role', 'Updated Permissions')
               order by id desc limit 5) x), '[]'),
    'admins', coalesce((
      select jsonb_agg(jsonb_build_object('id', admin_id, 'name', admin_name))
        from (select distinct admin_id, admin_name from public.admin_audit_log
               where admin_id is not null) a), '[]'),
    'modules', coalesce((
      select jsonb_agg(module order by module)
        from (select distinct module from public.admin_audit_log) m), '[]'));
end $$;

-- Recomputes every hash. Any edit made outside the app (for example directly
-- by the database owner) shows up as a broken link.
create or replace function public.admin_audit_verify()
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
set timezone to 'UTC'
as $$
declare
  r record;
  expected_prev text := 'GENESIS';
  h text;
  n bigint := 0;
begin
  perform public.admin_require('audit.view');
  for r in select * from public.admin_audit_log order by id loop
    h := encode(extensions.digest(
      r.prev_hash || '|' || r.created_at::text || '|' ||
      coalesce(r.admin_id::text, '') || '|' || r.action || '|' ||
      r.module || '|' || r.status || '|' ||
      coalesce(r.description, '') || '|' || coalesce(r.reason, '') || '|' ||
      coalesce(r.old_value::text, '') || '|' ||
      coalesce(r.new_value::text, '') || '|' ||
      coalesce(r.target_user::text, '') || '|' ||
      coalesce(r.target_ref, ''), 'sha256'), 'hex');
    if r.prev_hash is distinct from expected_prev or r.hash is distinct from h then
      return jsonb_build_object('ok', false, 'checked', n, 'broken_at', r.id,
                                'checked_at', now());
    end if;
    expected_prev := r.hash;
    n := n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'checked', n, 'checked_at', now());
end $$;

-- Records an export of the audit log (the file itself is built in the
-- browser from rows this admin is allowed to read).
create or replace function public.admin_audit_export(p_filters text, p_rows int)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.admin_require('audit.export');
  perform public.admin_log('Exported Audit Log', 'Security',
    'Exported ' || p_rows || ' audit entries', null, null,
    jsonb_build_object('filters', p_filters), null, null);
end $$;

-- Records that an admin viewed something sensitive (any active admin may
-- call it; it can only ever add an entry about themselves).
create or replace function public.admin_log_access(
  p_module text, p_description text, p_target_user uuid default null,
  p_ref text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.admin_is_active() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  perform public.admin_log('Viewed Record', left(coalesce(p_module, 'Other'), 60),
    left(coalesce(p_description, ''), 300), null, null, null,
    p_target_user, left(p_ref, 120), 'info');
end $$;

-- Hashes always use UTC timestamps, whatever the session time zone.
alter function public.admin_audit_chain() set timezone to 'UTC';

do $$
declare
  f text;
begin
  foreach f in array array[
    'admin_audit_list(text, text, text, uuid, timestamptz, timestamptz, text, int, int)',
    'admin_audit_get(bigint)', 'admin_audit_stats(int)', 'admin_audit_verify()',
    'admin_audit_export(text, int)',
    'admin_log_access(text, text, uuid, text)']
  loop
    execute format('revoke execute on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

select 'ok' as result;
