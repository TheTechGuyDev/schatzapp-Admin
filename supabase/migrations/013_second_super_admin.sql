-- =============================================================================
-- SchatzApp Admin Panel · Migration 013 · Second Super Admin from the panel
--
-- While there are fewer than two active Super Admins, a Super Admin can
-- promote an active admin alone (still confirming with password and
-- authenticator, still audited). From the third Super Admin onward the
-- two-Super-Admin approval applies as before.
-- =============================================================================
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
  solo boolean := false;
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
      raise exception 'Choose an active admin (they must have finished setting up their authenticator).'
        using errcode = '22023';
    end if;
    if p_target = auth.uid() then
      raise exception 'You cannot request this for yourself.' using errcode = '42501';
    end if;
  end if;

  if p_kind = 'promote_super' then
    if t.is_super then raise exception 'This admin is already a Super Admin.' using errcode = '22023'; end if;
    solo := public.admin_super_count() < 2;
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

  if solo then
    perform public.admin_log('Promoted Second Super Admin', 'Security',
      r.ref || ' · ' || ttl || ' (allowed alone while there are fewer than two Super Admins)',
      p_reason, null, pl, p_target, r.ref);
    perform public.admin_approval_execute(r.id);
    return jsonb_build_object('id', r.id, 'ref', r.ref, 'executed', true);
  end if;

  perform public.admin_log('Requested Approval', 'Security', r.ref || ' · ' || ttl || ' (1 of 2)',
    p_reason, old, pl, null, r.ref, 'pending');
  return jsonb_build_object('id', r.id, 'ref', r.ref);
end $$;
