-- =============================================================================
-- SchatzApp Admin Panel · Migration 008 · Support, disputes, requests,
-- notifications, content & safety, report exports
--
-- Sources from the app: support_requests (Contact Support / Report a Problem),
-- message_reports, name_change_requests, unsupported_country_signup_attempts,
-- account_lock_requests. Admin-side work (cases, notes, assignments, replies)
-- lives in admin_* tables. Messages to users are in-app notifications of type
-- 'admin_message', which the app already shows.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Fix: the app's Contact Support, Report a Problem and Report message forms
-- could not save (the app role had no insert grant), so nothing reached
-- SchatzApp. Row Level Security still limits users to their own rows.
-- ---------------------------------------------------------------------------
grant select, insert on public.support_requests to authenticated;
grant select, insert on public.message_reports to authenticated;

-- A report always starts as pending and always names the real sender of the
-- reported message (the app cannot report someone else for it).
create or replace function public.message_report_client_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.status := 'pending';
  new.reported_user_id := coalesce(
    (select sender_id from public.messages where id = new.message_id), new.reported_user_id);
  new.created_at := now();
  return new;
end $$;
drop trigger if exists aa_message_report_guard on public.message_reports;
create trigger aa_message_report_guard before insert on public.message_reports
  for each row execute function public.message_report_client_guard();

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
create or replace function public.admin_name()
returns text
language sql
stable
security definer
set search_path = public
as $$ select full_name from public.admin_users where user_id = auth.uid() $$;
revoke all on function public.admin_name() from public, anon;

alter table public.notifications add column if not exists broadcast_id uuid;

-- Sends an in-app notification to one user (shown in the app's
-- Notifications screen with the campaign icon).
create or replace function public.admin_notify_user(
  p_user uuid, p_title text, p_body text, p_broadcast uuid default null)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.notifications(user_id, type, title, body, status, broadcast_id)
  values (p_user, 'admin_message', left(p_title, 120), left(p_body, 1000), 'none', p_broadcast);
$$;

revoke all on function public.admin_notify_user(uuid, text, text, uuid) from public, anon, authenticated;

-- Admins a case or ticket can be assigned to.
create or replace function public.admin_assignable()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not (public.admin_has_perm('disputes.view') or public.admin_has_perm('support.view')) then
    perform public.admin_require('disputes.view');
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.user_id, 'name', a.full_name,
            'role', r.name) order by a.full_name)
     from public.admin_users a join public.admin_roles r on r.id = a.role_id
    where a.status = 'active'), '[]'::jsonb);
end $$;

-- =============================================================================
-- 1. Disputes and complaints (cases)
-- =============================================================================
create sequence if not exists public.admin_case_seq start 1001;

create table if not exists public.admin_cases (
  id uuid primary key default gen_random_uuid(),
  ref text unique not null default ('CASE-' || nextval('public.admin_case_seq')),
  user_id uuid references auth.users(id) on delete set null,
  category text not null,
  priority text not null default 'medium'
    check (priority in ('low', 'medium', 'high', 'urgent')),
  status text not null default 'new'
    check (status in ('new', 'under_review', 'investigation', 'awaiting_user',
                      'escalated', 'resolved', 'closed')),
  subject text not null,
  description text,
  related_ref text,
  amount numeric,
  source text not null default 'manual' check (source in ('manual', 'ticket', 'report')),
  source_ref text,
  assigned_to uuid,
  assigned_name text,
  resolution text,
  resolved_at timestamptz,
  created_by uuid,
  created_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.admin_case_events (
  id bigserial primary key,
  case_id uuid not null references public.admin_cases(id) on delete cascade,
  kind text not null,
  body text,
  old_value jsonb,
  new_value jsonb,
  admin_id uuid,
  admin_name text,
  created_at timestamptz not null default now()
);
create index if not exists admin_case_events_case on public.admin_case_events(case_id, id);

create table if not exists public.admin_case_files (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references public.admin_cases(id) on delete cascade,
  path text not null,
  name text not null,
  size bigint,
  uploaded_by uuid,
  uploaded_name text,
  created_at timestamptz not null default now()
);

alter table public.admin_cases enable row level security;
alter table public.admin_case_events enable row level security;
alter table public.admin_case_files enable row level security;
drop policy if exists admin_cases_read on public.admin_cases;
create policy admin_cases_read on public.admin_cases for select to authenticated
  using (public.admin_has_perm('disputes.view'));
drop policy if exists admin_case_events_read on public.admin_case_events;
create policy admin_case_events_read on public.admin_case_events for select to authenticated
  using (public.admin_has_perm('disputes.view'));
drop policy if exists admin_case_files_read on public.admin_case_files;
create policy admin_case_files_read on public.admin_case_files for select to authenticated
  using (public.admin_has_perm('disputes.view'));

-- Case evidence files live in a private bucket.
insert into storage.buckets (id, name, public, file_size_limit)
values ('admin-case-files', 'admin-case-files', false, 10485760)
on conflict (id) do nothing;
drop policy if exists admin_case_files_select on storage.objects;
create policy admin_case_files_select on storage.objects for select to authenticated
  using (bucket_id = 'admin-case-files' and public.admin_has_perm('disputes.view'));
drop policy if exists admin_case_files_insert on storage.objects;
create policy admin_case_files_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'admin-case-files' and public.admin_has_perm('disputes.manage'));

create or replace function public.admin_case_event(
  p_case uuid, p_kind text, p_body text, p_old jsonb default null, p_new jsonb default null)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.admin_case_events(case_id, kind, body, old_value, new_value, admin_id, admin_name)
  values (p_case, p_kind, p_body, p_old, p_new, auth.uid(), public.admin_name());
  update public.admin_cases set updated_at = now() where id = p_case;
$$;
revoke all on function public.admin_case_event(uuid, text, text, jsonb, jsonb) from public, anon, authenticated;

create or replace function public.admin_case_json(c public.admin_cases)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select to_jsonb(c) || jsonb_build_object(
    'user_name', (select full_name from public.profiles where id = c.user_id),
    'user_phone', (select phone_number from public.profiles where id = c.user_id),
    'user_sfz', (select schatz_account_number from public.wallets where user_id = c.user_id),
    'events', (select count(*) from public.admin_case_events e where e.case_id = c.id));
$$;
revoke all on function public.admin_case_json(public.admin_cases) from public, anon, authenticated;

create or replace function public.admin_cases_list()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('disputes.view');
  return jsonb_build_object(
    'rows', coalesce((select jsonb_agg(public.admin_case_json(c) order by c.created_at desc)
                        from public.admin_cases c), '[]'::jsonb),
    'activity', coalesce((select jsonb_agg(jsonb_build_object('ref', c.ref, 'kind', e.kind,
                  'body', e.body, 'admin', e.admin_name, 'at', e.created_at) order by e.id desc)
                  from (select * from public.admin_case_events order by id desc limit 8) e
                  join public.admin_cases c on c.id = e.case_id), '[]'::jsonb));
end $$;

create or replace function public.admin_case_get(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.admin_cases;
begin
  perform public.admin_require('disputes.view');
  select * into c from public.admin_cases where id = p_id;
  if not found then raise exception 'Case not found.' using errcode = 'P0002'; end if;
  perform public.admin_log('Viewed Record', 'Disputes', 'Opened case ' || c.ref,
    null, null, null, c.user_id, c.ref, 'info');
  return public.admin_case_json(c) || jsonb_build_object(
    'timeline', coalesce((select jsonb_agg(to_jsonb(e) order by e.id)
                  from public.admin_case_events e where e.case_id = p_id), '[]'::jsonb),
    'files', coalesce((select jsonb_agg(to_jsonb(f) order by f.created_at)
                  from public.admin_case_files f where f.case_id = p_id), '[]'::jsonb));
end $$;

create or replace function public.admin_case_create(
  p_user uuid, p_category text, p_priority text, p_subject text, p_description text,
  p_related_ref text default null, p_amount numeric default null,
  p_source text default 'manual', p_source_ref text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.admin_cases;
begin
  perform public.admin_require('disputes.manage');
  if coalesce(length(trim(p_subject)), 0) < 4 then
    raise exception 'Give the case a short subject.' using errcode = '22023';
  end if;
  insert into public.admin_cases(user_id, category, priority, subject, description,
    related_ref, amount, source, source_ref, created_by, created_name)
  values (p_user, coalesce(nullif(p_category, ''), 'Other'), coalesce(p_priority, 'medium'),
    trim(p_subject), nullif(trim(coalesce(p_description, '')), ''),
    nullif(trim(coalesce(p_related_ref, '')), ''), p_amount,
    coalesce(p_source, 'manual'), p_source_ref, auth.uid(), public.admin_name())
  returning * into c;
  perform public.admin_case_event(c.id, 'created', 'Case opened: ' || c.subject);
  perform public.admin_log('Opened Case', 'Disputes', c.ref || ' · ' || c.category,
    null, null, jsonb_build_object('subject', c.subject, 'priority', c.priority),
    c.user_id, c.ref);
  return jsonb_build_object('id', c.id, 'ref', c.ref);
end $$;

-- Status, priority and resolution. Resolution text is required to resolve.
create or replace function public.admin_case_update(
  p_id uuid, p_status text, p_priority text, p_resolution text, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.admin_cases;
begin
  perform public.admin_require('disputes.manage');
  perform public.admin_need_reason(p_reason);
  select * into c from public.admin_cases where id = p_id for update;
  if not found then raise exception 'Case not found.' using errcode = 'P0002'; end if;
  if p_status in ('resolved', 'closed') and coalesce(length(trim(coalesce(p_resolution, c.resolution, ''))), 0) < 10 then
    raise exception 'Write the resolution (at least 10 characters).' using errcode = '22023';
  end if;
  update public.admin_cases
     set status = coalesce(p_status, status),
         priority = coalesce(p_priority, priority),
         resolution = coalesce(nullif(trim(coalesce(p_resolution, '')), ''), resolution),
         resolved_at = case when p_status in ('resolved', 'closed') then coalesce(resolved_at, now())
                            when p_status is not null then null else resolved_at end,
         updated_at = now()
   where id = p_id;
  perform public.admin_case_event(p_id,
    case when p_status = 'escalated' then 'escalated'
         when p_status in ('resolved', 'closed') then 'resolved' else 'status' end,
    p_reason,
    jsonb_build_object('status', c.status, 'priority', c.priority),
    jsonb_build_object('status', coalesce(p_status, c.status), 'priority', coalesce(p_priority, c.priority),
                       'resolution', p_resolution));
  perform public.admin_log(
    case when p_status = 'escalated' then 'Escalated Case'
         when p_status in ('resolved', 'closed') then 'Resolved Case' else 'Updated Case' end,
    'Disputes', c.ref || ': ' || replace(coalesce(p_status, c.status), '_', ' '), p_reason,
    jsonb_build_object('status', c.status, 'priority', c.priority),
    jsonb_build_object('status', coalesce(p_status, c.status), 'priority', coalesce(p_priority, c.priority)),
    c.user_id, c.ref);
end $$;

create or replace function public.admin_case_assign(p_id uuid, p_admin uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.admin_cases;
  nm text := (select full_name from public.admin_users where user_id = p_admin and status = 'active');
begin
  perform public.admin_require('disputes.assign');
  if nm is null then raise exception 'Choose an active admin.' using errcode = '22023'; end if;
  select * into c from public.admin_cases where id = p_id for update;
  if not found then raise exception 'Case not found.' using errcode = 'P0002'; end if;
  update public.admin_cases
     set assigned_to = p_admin, assigned_name = nm,
         status = case when status = 'new' then 'under_review' else status end,
         updated_at = now()
   where id = p_id;
  perform public.admin_case_event(p_id, 'assigned', coalesce(nullif(trim(p_reason), ''), 'Assigned to ' || nm),
    jsonb_build_object('assigned', c.assigned_name), jsonb_build_object('assigned', nm));
  perform public.admin_log('Assigned Case', 'Disputes', c.ref || ' assigned to ' || nm, p_reason,
    jsonb_build_object('assigned', c.assigned_name), jsonb_build_object('assigned', nm),
    c.user_id, c.ref);
end $$;

create or replace function public.admin_case_note(p_id uuid, p_body text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.admin_cases;
begin
  perform public.admin_require('disputes.manage');
  if coalesce(length(trim(p_body)), 0) < 3 then
    raise exception 'Write the note first.' using errcode = '22023';
  end if;
  select * into c from public.admin_cases where id = p_id;
  if not found then raise exception 'Case not found.' using errcode = 'P0002'; end if;
  perform public.admin_case_event(p_id, 'note', trim(p_body));
  perform public.admin_log('Added Case Note', 'Disputes', c.ref, null, null,
    jsonb_build_object('note', left(trim(p_body), 500)), c.user_id, c.ref);
end $$;

create or replace function public.admin_case_add_file(p_id uuid, p_path text, p_name text, p_size bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.admin_cases;
begin
  perform public.admin_require('disputes.manage');
  select * into c from public.admin_cases where id = p_id;
  if not found then raise exception 'Case not found.' using errcode = 'P0002'; end if;
  if p_path not like p_id::text || '/%' then
    raise exception 'Invalid file path.' using errcode = '22023';
  end if;
  insert into public.admin_case_files(case_id, path, name, size, uploaded_by, uploaded_name)
  values (p_id, p_path, left(p_name, 200), p_size, auth.uid(), public.admin_name());
  perform public.admin_case_event(p_id, 'attachment', 'Attached ' || left(p_name, 200));
  perform public.admin_log('Attached Evidence', 'Disputes', c.ref || ' · ' || left(p_name, 120),
    null, null, null, c.user_id, c.ref);
end $$;

-- =============================================================================
-- 2. Support tickets (support_requests from the app)
-- =============================================================================
create table if not exists public.admin_ticket_meta (
  request_id uuid primary key references public.support_requests(id) on delete cascade,
  priority text not null default 'medium' check (priority in ('low', 'medium', 'high', 'urgent')),
  assigned_to uuid,
  assigned_name text,
  first_response_at timestamptz,
  resolved_at timestamptz,
  case_id uuid references public.admin_cases(id) on delete set null,
  updated_at timestamptz not null default now()
);
create table if not exists public.admin_ticket_events (
  id bigserial primary key,
  request_id uuid not null references public.support_requests(id) on delete cascade,
  kind text not null,
  body text,
  admin_id uuid,
  admin_name text,
  created_at timestamptz not null default now()
);
alter table public.admin_ticket_meta enable row level security;
alter table public.admin_ticket_events enable row level security;
drop policy if exists admin_ticket_meta_read on public.admin_ticket_meta;
create policy admin_ticket_meta_read on public.admin_ticket_meta for select to authenticated
  using (public.admin_has_perm('support.view'));
drop policy if exists admin_ticket_events_read on public.admin_ticket_events;
create policy admin_ticket_events_read on public.admin_ticket_events for select to authenticated
  using (public.admin_has_perm('support.view'));

create or replace function public.admin_ticket_ref(p_id uuid)
returns text
language sql
immutable
as $$ select 'TKT-' || upper(substr(replace(p_id::text, '-', ''), 1, 6)) $$;

create or replace function public.admin_ticket_json(r public.support_requests)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select to_jsonb(r) - 'app_info' || jsonb_build_object(
    'ref', public.admin_ticket_ref(r.id),
    'app_info', r.app_info,
    'user_name', p.full_name, 'user_phone', p.phone_number,
    'user_sfz', (select schatz_account_number from public.wallets where user_id = r.user_id),
    'priority', coalesce(m.priority, 'medium'),
    'assigned_to', m.assigned_to, 'assigned_name', m.assigned_name,
    'first_response_at', m.first_response_at, 'resolved_at', m.resolved_at,
    'case_id', m.case_id,
    'case_ref', (select ref from public.admin_cases where id = m.case_id),
    'replies', (select count(*) from public.admin_ticket_events e
                 where e.request_id = r.id and e.kind = 'reply'))
    from (select 1) x
    left join public.profiles p on p.id = r.user_id
    left join public.admin_ticket_meta m on m.request_id = r.id;
$$;
revoke all on function public.admin_ticket_json(public.support_requests) from public, anon, authenticated;

create or replace function public.admin_tickets_list()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('support.view');
  return jsonb_build_object(
    'rows', coalesce((select jsonb_agg(public.admin_ticket_json(r) order by r.created_at desc)
                        from public.support_requests r), '[]'::jsonb),
    'activity', coalesce((select jsonb_agg(jsonb_build_object(
                  'ref', public.admin_ticket_ref(e.request_id), 'kind', e.kind,
                  'body', e.body, 'admin', e.admin_name, 'at', e.created_at) order by e.id desc)
                  from (select * from public.admin_ticket_events order by id desc limit 8) e), '[]'::jsonb),
    'avg_first_response_minutes', (select round(avg(extract(epoch from (m.first_response_at - r.created_at)) / 60))
                  from public.admin_ticket_meta m join public.support_requests r on r.id = m.request_id
                 where m.first_response_at is not null));
end $$;

create or replace function public.admin_ticket_get(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.support_requests;
begin
  perform public.admin_require('support.view');
  select * into r from public.support_requests where id = p_id;
  if not found then raise exception 'Ticket not found.' using errcode = 'P0002'; end if;
  perform public.admin_log('Viewed Record', 'Support Tickets', 'Opened ' || public.admin_ticket_ref(p_id),
    null, null, null, r.user_id, public.admin_ticket_ref(p_id), 'info');
  return public.admin_ticket_json(r) || jsonb_build_object(
    'timeline', coalesce((select jsonb_agg(to_jsonb(e) order by e.id)
                  from public.admin_ticket_events e where e.request_id = p_id), '[]'::jsonb));
end $$;

create or replace function public.admin_ticket_touch(p_id uuid)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.admin_ticket_meta(request_id) values (p_id) on conflict do nothing;
$$;
revoke all on function public.admin_ticket_touch(uuid) from public, anon, authenticated;

-- Reply: the user receives it as an in-app notification.
create or replace function public.admin_ticket_reply(p_id uuid, p_body text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.support_requests;
begin
  perform public.admin_require('support.manage');
  if coalesce(length(trim(p_body)), 0) < 5 then
    raise exception 'Write a reply first.' using errcode = '22023';
  end if;
  select * into r from public.support_requests where id = p_id for update;
  if not found then raise exception 'Ticket not found.' using errcode = 'P0002'; end if;
  perform public.admin_ticket_touch(p_id);
  perform public.admin_notify_user(r.user_id,
    'SchatzApp Support · ' || left(coalesce(r.subject, 'Your request'), 60), trim(p_body));
  insert into public.admin_ticket_events(request_id, kind, body, admin_id, admin_name)
  values (p_id, 'reply', trim(p_body), auth.uid(), public.admin_name());
  update public.admin_ticket_meta
     set first_response_at = coalesce(first_response_at, now()), updated_at = now()
   where request_id = p_id;
  if r.status = 'open' then
    update public.support_requests set status = 'in_progress' where id = p_id;
  end if;
  perform public.admin_log('Replied to Ticket', 'Support Tickets', public.admin_ticket_ref(p_id),
    null, null, jsonb_build_object('reply', left(trim(p_body), 500)), r.user_id,
    public.admin_ticket_ref(p_id));
end $$;

create or replace function public.admin_ticket_update(
  p_id uuid, p_status text, p_priority text, p_assign uuid, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.support_requests;
  m public.admin_ticket_meta;
  nm text;
begin
  perform public.admin_require('support.manage');
  if p_status is not null and p_status not in ('open', 'in_progress', 'awaiting_user', 'resolved', 'closed') then
    raise exception 'Unknown status.' using errcode = '22023';
  end if;
  select * into r from public.support_requests where id = p_id for update;
  if not found then raise exception 'Ticket not found.' using errcode = 'P0002'; end if;
  perform public.admin_ticket_touch(p_id);
  select * into m from public.admin_ticket_meta where request_id = p_id;
  if p_assign is not null then
    select full_name into nm from public.admin_users where user_id = p_assign and status = 'active';
    if nm is null then raise exception 'Choose an active admin.' using errcode = '22023'; end if;
  end if;
  if p_status is not null and p_status <> r.status then
    update public.support_requests set status = p_status where id = p_id;
  end if;
  update public.admin_ticket_meta
     set priority = coalesce(p_priority, priority),
         assigned_to = coalesce(p_assign, assigned_to),
         assigned_name = coalesce(nm, assigned_name),
         resolved_at = case when p_status in ('resolved', 'closed') then coalesce(resolved_at, now())
                            when p_status is not null then null else resolved_at end,
         updated_at = now()
   where request_id = p_id;
  insert into public.admin_ticket_events(request_id, kind, body, admin_id, admin_name)
  values (p_id, case when p_assign is not null then 'assigned' when p_status is not null then 'status' else 'note' end,
          concat_ws(' · ',
            case when p_status is not null then 'Status: ' || replace(p_status, '_', ' ') end,
            case when p_priority is not null then 'Priority: ' || p_priority end,
            case when nm is not null then 'Assigned to ' || nm end,
            nullif(trim(coalesce(p_note, '')), '')),
          auth.uid(), public.admin_name());
  perform public.admin_log('Updated Ticket', 'Support Tickets', public.admin_ticket_ref(p_id), p_note,
    jsonb_build_object('status', r.status, 'priority', m.priority, 'assigned', m.assigned_name),
    jsonb_build_object('status', coalesce(p_status, r.status), 'priority', coalesce(p_priority, m.priority),
                       'assigned', coalesce(nm, m.assigned_name)),
    r.user_id, public.admin_ticket_ref(p_id));
end $$;

create or replace function public.admin_ticket_to_case(p_id uuid, p_category text, p_priority text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.support_requests;
  res jsonb;
begin
  perform public.admin_require('support.manage');
  select * into r from public.support_requests where id = p_id;
  if not found then raise exception 'Ticket not found.' using errcode = 'P0002'; end if;
  if exists (select 1 from public.admin_ticket_meta where request_id = p_id and case_id is not null) then
    raise exception 'This ticket already has a case.' using errcode = '22023';
  end if;
  res := public.admin_case_create(r.user_id, p_category, p_priority,
    coalesce(nullif(r.subject, ''), 'Support request'), r.message, null, null,
    'ticket', public.admin_ticket_ref(p_id));
  perform public.admin_ticket_touch(p_id);
  update public.admin_ticket_meta set case_id = (res->>'id')::uuid, updated_at = now()
   where request_id = p_id;
  insert into public.admin_ticket_events(request_id, kind, body, admin_id, admin_name)
  values (p_id, 'case', 'Converted to ' || (res->>'ref'), auth.uid(), public.admin_name());
  update public.support_requests set status = 'in_progress' where id = p_id and status = 'open';
  return res;
end $$;

-- =============================================================================
-- 3. Account requests
-- =============================================================================
create or replace function public.admin_requests_list()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('requests.view');
  return jsonb_build_object(
    'names', coalesce((select jsonb_agg(to_jsonb(n) || jsonb_build_object(
                'user_name', p.full_name, 'username', p.username, 'phone', p.phone_number,
                'reviewer', (select full_name from public.admin_users where user_id = n.reviewed_by))
                order by (n.status = 'pending') desc, n.created_at desc)
              from public.name_change_requests n left join public.profiles p on p.id = n.user_id), '[]'::jsonb),
    'unsupported', coalesce((select jsonb_agg(jsonb_build_object('dial_code', d, 'count', c, 'last_at', l)
                order by c desc)
              from (select attempted_dial_code d, count(*) c, max(created_at) l
                      from public.unsupported_country_signup_attempts group by 1) x), '[]'::jsonb),
    'unsupported_recent', coalesce((select jsonb_agg(jsonb_build_object('dial_code', a.attempted_dial_code,
                'phone', left(a.attempted_phone_number, length(a.attempted_phone_number) - 4) || '••••',
                'at', a.created_at) order by a.created_at desc)
              from (select * from public.unsupported_country_signup_attempts
                     order by created_at desc limit 50) a), '[]'::jsonb),
    'lock_requests', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'user_name', p.full_name,
                'user_id', l.target_user, 'reason', l.reason, 'created_at', l.created_at,
                'expires_at', l.expires_at, 'used_at', l.used_at, 'attempts', l.attempts)
                order by l.created_at desc)
              from public.account_lock_requests l left join public.profiles p on p.id = l.target_user), '[]'::jsonb));
end $$;

-- Approving changes the user's display name in the app.
create or replace function public.admin_name_change_decide(p_id uuid, p_approve boolean, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  n public.name_change_requests;
begin
  perform public.admin_require('requests.decide');
  perform public.admin_need_reason(p_reason);
  select * into n from public.name_change_requests where id = p_id for update;
  if not found then raise exception 'Request not found.' using errcode = 'P0002'; end if;
  if n.status <> 'pending' then
    raise exception 'This request was already %.', n.status using errcode = '22023';
  end if;
  update public.name_change_requests
     set status = case when p_approve then 'approved' else 'rejected' end,
         admin_note = p_reason, reviewed_at = now(), reviewed_by = auth.uid()
   where id = p_id;
  if p_approve then
    update public.profiles set full_name = n.requested_name, updated_at = now() where id = n.user_id;
  end if;
  perform public.admin_notify_user(n.user_id,
    case when p_approve then 'Name change approved' else 'Name change not approved' end,
    case when p_approve then 'Your name is now ' || n.requested_name || '.'
         else 'We could not change your name to ' || n.requested_name || '. Reason: ' || p_reason end);
  perform public.admin_log(case when p_approve then 'Approved Name Change' else 'Rejected Name Change' end,
    'Account Requests', n.current_name || ' → ' || n.requested_name, p_reason,
    jsonb_build_object('name', n.current_name),
    jsonb_build_object('name', case when p_approve then n.requested_name else n.current_name end),
    n.user_id, p_id::text);
end $$;

-- =============================================================================
-- 4. Notifications (in-app)
-- =============================================================================
create table if not exists public.admin_broadcasts (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  audience text not null,
  audience_value text,
  audience_label text,
  recipients int not null default 0,
  sent_by uuid,
  sent_name text,
  created_at timestamptz not null default now()
);
create table if not exists public.admin_notification_templates (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  title text not null,
  body text not null,
  created_by uuid,
  created_name text,
  created_at timestamptz not null default now()
);
alter table public.admin_broadcasts enable row level security;
alter table public.admin_notification_templates enable row level security;
drop policy if exists admin_broadcasts_read on public.admin_broadcasts;
create policy admin_broadcasts_read on public.admin_broadcasts for select to authenticated
  using (public.admin_has_perm('notifications.view'));
drop policy if exists admin_templates_read on public.admin_notification_templates;
create policy admin_templates_read on public.admin_notification_templates for select to authenticated
  using (public.admin_has_perm('notifications.view'));

-- p_audience: user | all | country | wallet | kyc_verified | inactive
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
     when 'country' then ltrim(p.phone_number, '+') like (select ltrim(dial_code, '+') from public.supported_countries
                                               where iso_code = p_value) || '%'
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
    when 'country' then coalesce((select name from public.supported_countries where iso_code = p_value), p_value)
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

create or replace function public.admin_notifications_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('notifications.view');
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
    'countries', coalesce((select jsonb_agg(jsonb_build_object('code', iso_code, 'name', name,
          'dial', dial_code) order by name) from public.supported_countries), '[]'::jsonb));
end $$;

create or replace function public.admin_template_save(p_id uuid, p_name text, p_title text, p_body text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.admin_require('notifications.send');
  if coalesce(length(trim(p_name)), 0) < 2 or coalesce(length(trim(p_title)), 0) < 3
     or coalesce(length(trim(p_body)), 0) < 5 then
    raise exception 'Fill in the name, title and message.' using errcode = '22023';
  end if;
  if p_id is null then
    insert into public.admin_notification_templates(name, title, body, created_by, created_name)
    values (trim(p_name), trim(p_title), trim(p_body), auth.uid(), public.admin_name());
  else
    update public.admin_notification_templates
       set name = trim(p_name), title = trim(p_title), body = trim(p_body) where id = p_id;
  end if;
  perform public.admin_log('Saved Template', 'Notifications', trim(p_name), null, null, null);
end $$;

create or replace function public.admin_template_delete(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  nm text;
begin
  perform public.admin_require('notifications.send');
  delete from public.admin_notification_templates where id = p_id returning name into nm;
  perform public.admin_log('Deleted Template', 'Notifications', coalesce(nm, 'Template'), null, null, null);
end $$;

-- =============================================================================
-- 5. Content & Safety (message reports, private group audit)
-- =============================================================================
create or replace function public.admin_moderation_list()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  res jsonb;
begin
  perform public.admin_require('moderation.view');
  select jsonb_build_object(
    'reports', coalesce((select jsonb_agg(jsonb_build_object(
        'id', r.id, 'reason', r.reason, 'status', r.status, 'created_at', r.created_at,
        'reporter_id', r.reporter_id,
        'reporter', (select full_name from public.profiles where id = r.reporter_id),
        'reported_id', r.reported_user_id,
        'reported', (select full_name from public.profiles where id = r.reported_user_id),
        'reported_status', public.user_effective_status(r.reported_user_id),
        'times_reported', (select count(*) from public.message_reports r2
                            where r2.reported_user_id = r.reported_user_id),
        'message_id', r.message_id,
        'message_type', m.message_type, 'content', left(m.content, 1000),
        'media_url', m.media_url, 'message_deleted', m.is_deleted, 'message_at', m.created_at,
        'conversation_type', c.type, 'private', coalesce(c.is_private_group, false))
        order by (r.status = 'pending') desc, r.created_at desc)
      from public.message_reports r
      left join public.messages m on m.id = r.message_id
      left join public.conversations c on c.id = m.conversation_id), '[]'::jsonb),
    'private_audit', coalesce((select jsonb_agg(jsonb_build_object(
        'action', a.action, 'origin', a.origin, 'deleted_messages', a.deleted_messages,
        'at', a.created_at, 'actor', (select full_name from public.profiles where id = a.actor_id),
        'group', (select coalesce(name, 'Private chat') from public.conversations where id = a.conversation_id))
        order by a.created_at desc)
      from (select * from public.private_group_audit order by created_at desc limit 30) a), '[]'::jsonb),
    'recent_actions', coalesce((select jsonb_agg(jsonb_build_object('action', action,
        'description', description, 'admin', admin_name, 'at', created_at) order by id desc)
      from (select * from public.admin_audit_log where module = 'Content & Safety'
              and action <> 'Viewed Record' order by id desc limit 6) l), '[]'::jsonb),
    'blocks_30d', (select count(*) from public.blocked_users where created_at > now() - interval '30 days'))
  into res;
  perform public.admin_log('Viewed Record', 'Content & Safety', 'Opened the report queue',
    null, null, null, null, null, 'info');
  return res;
end $$;

-- p_action: dismiss | warn | remove | escalate
create or replace function public.admin_report_act(p_id uuid, p_action text, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.message_reports;
  res jsonb := '{}'::jsonb;
begin
  perform public.admin_require('moderation.act');
  perform public.admin_need_reason(p_reason);
  select * into r from public.message_reports where id = p_id for update;
  if not found then raise exception 'Report not found.' using errcode = 'P0002'; end if;
  if p_action not in ('dismiss', 'warn', 'remove', 'escalate') then
    raise exception 'Unknown action.' using errcode = '22023';
  end if;
  if p_action = 'warn' then
    perform public.admin_notify_user(r.reported_user_id, 'Community guidelines warning',
      'A message you sent was reported and reviewed by SchatzApp. ' || p_reason ||
      ' Repeated breaches can lead to your account being restricted.');
  elsif p_action = 'remove' then
    update public.messages set is_deleted = true, updated_at = now() where id = r.message_id;
    perform public.admin_notify_user(r.reported_user_id, 'Message removed',
      'A message you sent was removed by SchatzApp for breaking our guidelines. ' || p_reason);
  elsif p_action = 'escalate' then
    if not public.admin_has_perm('disputes.manage') then
      perform public.admin_require('disputes.manage');
    end if;
    res := public.admin_case_create(r.reported_user_id, 'Report against user', 'high',
      'Reported message: ' || r.reason, p_reason, null, null, 'report', p_id::text);
  end if;
  update public.message_reports
     set status = case p_action when 'dismiss' then 'dismissed'
                                when 'escalate' then 'escalated' else 'actioned' end
   where id = p_id;
  perform public.admin_log(
    case p_action when 'dismiss' then 'Dismissed Report' when 'warn' then 'Warned User'
                  when 'remove' then 'Removed Content' else 'Escalated Report' end,
    'Content & Safety', 'Report: ' || r.reason, p_reason,
    jsonb_build_object('status', r.status),
    jsonb_build_object('status', case p_action when 'dismiss' then 'dismissed'
                                 when 'escalate' then 'escalated' else 'actioned' end),
    r.reported_user_id, coalesce(res->>'ref', p_id::text));
  return res;
end $$;

-- =============================================================================
-- 6. Report exports (CSV built in the panel; each export is logged)
-- =============================================================================
-- p_kind: users | transactions | deposits | kyc | cases | tickets | giftcards |
--         adjustments | finance_monthly
create or replace function public.admin_report_export(
  p_kind text, p_from timestamptz, p_to timestamptz, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  f timestamptz := coalesce(p_from, '2000-01-01');
  t timestamptz := coalesce(p_to, now());
  v_rows jsonb;
  perm text := case p_kind
    when 'users' then 'users.view' when 'transactions' then 'transactions.view'
    when 'deposits' then 'deposits.view' when 'kyc' then 'kyc.view'
    when 'cases' then 'disputes.view' when 'tickets' then 'support.view'
    when 'giftcards' then 'giftcards.view' when 'adjustments' then 'wallets.view'
    when 'finance_monthly' then 'finance.view' else null end;
begin
  if perm is null then raise exception 'Unknown report.' using errcode = '22023'; end if;
  perform public.admin_require('reports.export');
  perform public.admin_require(perm);
  perform public.admin_need_reason(p_reason);

  v_rows := case p_kind
  when 'users' then (select jsonb_agg(jsonb_build_object(
      'user_id', p.id, 'name', p.full_name, 'username', p.username, 'phone', p.phone_number,
      'country', w.wallet_country_code, 'status', public.user_effective_status(p.id),
      'kyc', w.kyc_status, 'sfz_no', w.schatz_account_number, 'sfz_balance', w.schatz_balance,
      'joined', p.created_at, 'last_seen', p.last_seen_at) order by p.created_at)
    from public.profiles p left join public.wallets w on w.user_id = p.id
   where p.created_at between f and t)
  when 'transactions' then (select jsonb_agg(jsonb_build_object(
      'reference', x.reference, 'date', x.created_at, 'user', pr.full_name, 'type', x.type,
      'status', x.status, 'amount', x.amount, 'currency', x.currency, 'fee', x.fee_amount,
      'provider', x.provider, 'provider_reference', x.provider_reference) order by x.created_at)
    from public.wallet_transactions x left join public.profiles pr on pr.id = x.user_id
   where x.created_at between f and t)
  when 'deposits' then (select jsonb_agg(jsonb_build_object(
      'reference', d.reference, 'date', d.created_at, 'user', pr.full_name, 'sfz', d.amount_schatz,
      'method', d.method, 'status', d.status, 'first_approver', d.first_approved_name,
      'second_approver', d.decided_name, 'decided_at', d.decided_at) order by d.created_at)
    from public.wallet_topups d left join public.profiles pr on pr.id = d.user_id
   where d.created_at between f and t)
  when 'kyc' then (select jsonb_agg(jsonb_build_object(
      'submitted', k.submitted_at, 'user', pr.full_name, 'id_type', k.id_type, 'country', k.country,
      'status', k.status, 'escalated', k.escalated, 'reviewed_at', k.reviewed_at,
      'reasons', array_to_string(k.rejection_reasons, '; ')) order by k.created_at)
    from public.kyc_submissions k left join public.profiles pr on pr.id = k.user_id
   where k.created_at between f and t)
  when 'cases' then (select jsonb_agg(jsonb_build_object(
      'ref', c.ref, 'opened', c.created_at, 'user', pr.full_name, 'category', c.category,
      'priority', c.priority, 'status', c.status, 'assigned', c.assigned_name,
      'subject', c.subject, 'resolution', c.resolution, 'resolved_at', c.resolved_at) order by c.created_at)
    from public.admin_cases c left join public.profiles pr on pr.id = c.user_id
   where c.created_at between f and t)
  when 'tickets' then (select jsonb_agg(jsonb_build_object(
      'ref', public.admin_ticket_ref(s.id), 'opened', s.created_at, 'user', pr.full_name,
      'kind', s.kind, 'category', s.category, 'subject', s.subject, 'status', s.status,
      'priority', m.priority, 'assigned', m.assigned_name, 'first_response', m.first_response_at,
      'resolved_at', m.resolved_at) order by s.created_at)
    from public.support_requests s left join public.profiles pr on pr.id = s.user_id
    left join public.admin_ticket_meta m on m.request_id = s.id
   where s.created_at between f and t)
  when 'giftcards' then (select jsonb_agg(jsonb_build_object(
      'card', '••••' || right(g.code, 4), 'bought', g.created_at, 'value', g.value,
      'currency', g.currency, 'status', g.status, 'buyer', (select full_name from public.profiles where id = g.purchased_by_user_id),
      'loaded_by', (select full_name from public.profiles where id = g.redeemed_by_user_id),
      'loaded_at', g.redeemed_at) order by g.created_at)
    from public.schatz_giftcards g where g.created_at between f and t)
  when 'adjustments' then (select jsonb_agg(jsonb_build_object(
      'requested', a.requested_at, 'user', (select full_name from public.profiles where id = a.user_id),
      'direction', a.direction, 'sfz', a.amount, 'status', a.status, 'reason', a.reason,
      'requested_by', a.requested_name, 'decided_by', a.decided_name, 'decided_at', a.decided_at,
      'reference', a.txn_reference) order by a.requested_at)
    from public.admin_wallet_adjustments a where a.requested_at between f and t)
  else (select jsonb_agg(jsonb_build_object('month', to_char(mth, 'YYYY-MM'),
      'deposits_sfz', dep, 'deposits_count', depn, 'transfers_sfz', tr, 'fees_sfz', fee,
      'purchases_failed', pf) order by mth)
    from (select date_trunc('month', g) mth,
            (select coalesce(sum(amount_schatz), 0) from public.wallet_topups
              where status = 'completed' and date_trunc('month', coalesce(decided_at, created_at)) = date_trunc('month', g)) dep,
            (select count(*) from public.wallet_topups
              where status = 'completed' and date_trunc('month', coalesce(decided_at, created_at)) = date_trunc('month', g)) depn,
            (select coalesce(sum(amount), 0) from public.wallet_transactions
              where type = 'send_money_out' and status = 'success' and date_trunc('month', created_at) = date_trunc('month', g)) tr,
            (select coalesce(sum(fee_amount), 0) from public.wallet_transactions
              where status = 'success' and date_trunc('month', created_at) = date_trunc('month', g)) fee,
            (select count(*) from public.wallet_transactions
              where status = 'failed' and type in ('airtime', 'data', 'giftcard_purchase')
                and date_trunc('month', created_at) = date_trunc('month', g)) pf
          from generate_series(date_trunc('month', f), date_trunc('month', t), interval '1 month') g) x)
  end;

  perform public.admin_log('Exported Report', 'Reports',
    initcap(replace(p_kind, '_', ' ')) || ' report, ' || to_char(f, 'YYYY-MM-DD') || ' to ' ||
    to_char(t, 'YYYY-MM-DD') || ' (' || coalesce(jsonb_array_length(v_rows), 0) || ' rows)',
    p_reason, null, jsonb_build_object('kind', p_kind, 'rows', coalesce(jsonb_array_length(v_rows), 0)));
  return coalesce(v_rows, '[]'::jsonb);
end $$;

create or replace function public.admin_report_history()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.admin_require('reports.view');
  return coalesce((select jsonb_agg(jsonb_build_object('description', description, 'reason', reason,
      'admin', admin_name, 'at', created_at, 'kind', new_value->>'kind', 'rows', new_value->>'rows')
      order by id desc)
    from (select * from public.admin_audit_log where action = 'Exported Report'
           order by id desc limit 50) l), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------
do $$
declare f text;
begin
  foreach f in array array[
    'admin_assignable()', 'admin_cases_list()', 'admin_case_get(uuid)',
    'admin_case_create(uuid, text, text, text, text, text, numeric, text, text)',
    'admin_case_update(uuid, text, text, text, text)', 'admin_case_assign(uuid, uuid, text)',
    'admin_case_note(uuid, text)', 'admin_case_add_file(uuid, text, text, bigint)',
    'admin_tickets_list()', 'admin_ticket_get(uuid)', 'admin_ticket_reply(uuid, text)',
    'admin_ticket_update(uuid, text, text, uuid, text)', 'admin_ticket_to_case(uuid, text, text)',
    'admin_requests_list()', 'admin_name_change_decide(uuid, boolean, text)',
    'admin_notify_send(text, text, text, text, text)', 'admin_notifications_overview()',
    'admin_template_save(uuid, text, text, text)', 'admin_template_delete(uuid)',
    'admin_moderation_list()', 'admin_report_act(uuid, text, text)',
    'admin_report_export(text, timestamptz, timestamptz, text)', 'admin_report_history()']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
