-- =============================================================================
-- SchatzApp Admin Panel · Migration 007 · Deposits need two admins
--
-- A bank-transfer top-up is credited only after two different admins with
-- deposits.approve confirm it. The first confirmation is recorded; the second
-- credits the wallet. Either admin can reject while it is pending.
-- =============================================================================
alter table public.wallet_topups
  add column if not exists first_approved_by uuid,
  add column if not exists first_approved_name text,
  add column if not exists first_approved_at timestamptz,
  add column if not exists first_approval_note text;

drop function if exists public.admin_deposit_decide(uuid, boolean, text);
create or replace function public.admin_deposit_decide(
  p_id uuid, p_approve boolean, p_reason text)
returns jsonb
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

  if not p_approve then
    update public.wallet_topups
       set status = 'rejected', decided_by = auth.uid(), decided_name = s.full_name,
           decided_at = now(), decision_note = p_reason
     where id = p_id;
    perform public.admin_log('Rejected Deposit', 'Deposits',
      'SFZ ' || t.amount_schatz || ' (' || t.reference || ') rejected', p_reason,
      null, jsonb_build_object('status', 'rejected'), t.user_id, t.reference);
    return jsonb_build_object('status', 'rejected');
  end if;

  -- First confirmation
  if t.first_approved_by is null then
    update public.wallet_topups
       set first_approved_by = auth.uid(), first_approved_name = s.full_name,
           first_approved_at = now(), first_approval_note = p_reason
     where id = p_id;
    perform public.admin_log('Confirmed Deposit (1 of 2)', 'Deposits',
      'SFZ ' || t.amount_schatz || ' (' || t.reference || ') waiting for a second admin',
      p_reason, null, null, t.user_id, t.reference, 'pending');
    return jsonb_build_object('status', 'pending', 'approvals', 1);
  end if;

  if t.first_approved_by = auth.uid() then
    raise exception 'A different admin must give the second confirmation.'
      using errcode = '42501';
  end if;

  -- Second confirmation credits the wallet
  select * into w from public.wallets where user_id = t.user_id for update;
  if not found then
    raise exception 'The user has no wallet.' using errcode = 'P0002';
  end if;
  update public.wallets
     set balance = balance + (t.amount_schatz / 100.0),
         schatz_balance = schatz_balance + t.amount_schatz,
         updated_at = now()
   where id = w.id;
  update public.wallet_topups
     set status = 'completed', decided_by = auth.uid(), decided_name = s.full_name,
         decided_at = now(), decision_note = p_reason
   where id = p_id;
  perform public.admin_log('Approved Deposit', 'Deposits',
    'SFZ ' || t.amount_schatz || ' credited (' || t.reference || '), first confirmed by ' ||
      coalesce(t.first_approved_name, 'another admin'),
    p_reason, jsonb_build_object('sfz_balance', w.schatz_balance),
    jsonb_build_object('sfz_balance', w.schatz_balance + t.amount_schatz),
    t.user_id, t.reference);
  return jsonb_build_object('status', 'completed', 'approvals', 2);
end $$;

revoke all on function public.admin_deposit_decide(uuid, boolean, text) from public, anon;
grant execute on function public.admin_deposit_decide(uuid, boolean, text) to authenticated;

-- Changing the bank account users pay into is a critical setting. It stays
-- locked until the two-Super-Admin approval flow (Phase 6) is in place.
revoke execute on function public.admin_bank_settings_save(text, text, text, text, text) from authenticated;
