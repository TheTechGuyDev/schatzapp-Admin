-- =============================================================================
-- SchatzApp Admin Panel · Migration 012 · Live badge counts for the side menu
-- Each count is returned only when the admin may open that module.
-- =============================================================================
create or replace function public.admin_nav_counts()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.admin_is_active() then
    raise exception 'Not an active admin.' using errcode = '42501';
  end if;
  return jsonb_strip_nulls(jsonb_build_object(
    'kyc', case when public.admin_has_perm('kyc.view') then
      (select count(*) from public.kyc_submissions where status = 'pending') end,
    'deposits', case when public.admin_has_perm('deposits.view') then
      (select count(*) from public.wallet_topups where status = 'pending') end,
    'support', case when public.admin_has_perm('support.view') then
      (select count(*) from public.support_requests where status = 'open') end,
    'disputes', case when public.admin_has_perm('disputes.view') then
      (select count(*) from public.admin_cases where status in ('new', 'escalated')) end,
    'moderation', case when public.admin_has_perm('moderation.view') then
      (select count(*) from public.message_reports where status = 'pending') end,
    'requests', case when public.admin_has_perm('requests.view') then
      (select count(*) from public.name_change_requests where status = 'pending') end,
    'wallets', case when public.admin_has_perm('wallets.view') then
      (select count(*) from public.admin_wallet_adjustments where status = 'pending') end,
    'settings', case when public.admin_has_perm('settings.view') then
      (select count(*) from public.admin_approvals where status = 'pending' and expires_at > now()) end));
end $$;
revoke all on function public.admin_nav_counts() from public, anon;
grant execute on function public.admin_nav_counts() to authenticated;
