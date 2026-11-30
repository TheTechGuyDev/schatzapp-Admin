# Database

All admin data lives in the `public` schema of the SchatzApp Supabase project, next to the app's own tables. Admin tables start with `admin_`. Row Level Security is on for every admin table and allows reading only (to admins with the matching permission); every change goes through a server function that checks the permission, requires a reason and writes the audit log.

The panel never writes to app tables directly. App tables it reads include `profiles`, `wallets`, `wallet_transactions`, `wallet_topups`, `kyc_submissions`, `schatz_giftcards`, `gift_cards`, `saved_cards`, `support_requests`, `message_reports`, `name_change_requests`, `notifications`, `web_devices`, `user_devices`, `messages` and `calls` (metadata only).

## 001 · Admin accounts, roles, permissions

Tables: `admin_audit_log`, `admin_permissions`, `admin_role_permissions`, `admin_roles`, `admin_users`

Functions: `admin_audit_chain`, `admin_audit_immutable`, `admin_request_meta`, `admin_aal2`, `admin_self`, `admin_is_active`, `admin_is_super`, `admin_has_perm`, `admin_require`, `admin_log`, `admin_need_reason`, `admin_users_guard`, `admin_me`, `admin_record_session`, `admin_record_failed_mfa`, `admin_list_permissions`, `admin_list_roles`, `admin_save_role`, `admin_set_role_active`, `admin_delete_role`, `admin_list_admins`, `admin_change_role`, `admin_set_admin_status`, `admin_register_invite`, `admin_log_as`, `admin_bootstrap_super`

Triggers: `trg_admin_audit_chain`, `trg_admin_audit_immutable`, `trg_admin_audit_no_truncate`, `trg_admin_users_guard`

## 002 · Up to two initial Super Admins

Functions: `admin_bootstrap_super`

## 003 · Audit log API

Functions: `admin_audit_list`, `admin_audit_get`, `admin_audit_stats`, `admin_audit_verify`, `admin_audit_export`, `admin_log_access`

## 004 · Users, investigation, KYC

Tables: `admin_user_notes`, `admin_user_state`

Functions: `from_client`, `wallets_client_guard`, `kyc_client_guard`, `profiles_client_guard`, `name_change_client_guard`, `credit_wallet_topup`, `user_effective_status`, `account_guard`, `guard_message_sender`, `guard_call_caller`, `guard_wallet_txn`, `guard_wallet_topup`, `admin_users_list`, `admin_users_stats`, `admin_user_get`, `admin_txn_json`, `admin_user_set_status`, `admin_user_set_flag`, `admin_wallet_set_blocks`, `admin_user_revoke_sessions`, `admin_wallet_unlock_pin`, `admin_user_add_note`, `admin_user_investigate`, `admin_kyc_list`, `admin_kyc_decide`, `admin_kyc_documents`

Triggers: `aa_guard_call_caller`, `aa_guard_message_sender`, `aa_guard_wallet_topup`, `aa_guard_wallet_txn`, `aa_kyc_client_guard`, `aa_name_change_client_guard`, `aa_profiles_client_guard`, `aa_wallets_client_guard`

## 005 · Money

Tables: `admin_wallet_adjustments`

Functions: `admin_txn_list`, `admin_txn_stats`, `admin_trace`, `admin_wallets_list`, `admin_adjust_request`, `admin_adjust_decide`, `admin_deposits_list`, `admin_deposit_decide`, `admin_bank_settings_save`, `admin_giftcards_list`, `admin_giftcard_reveal`, `admin_giftcard_void`, `admin_cards_list`, `admin_finance_overview`

## 006 · KYC documents for reviewers

## 007 · Deposits need two admins

Functions: `admin_deposit_decide`

## 008 · Support, disputes, requests,

Tables: `admin_broadcasts`, `admin_case_events`, `admin_case_files`, `admin_cases`, `admin_notification_templates`, `admin_ticket_events`, `admin_ticket_meta`

Functions: `message_report_client_guard`, `admin_name`, `admin_notify_user`, `admin_assignable`, `admin_case_event`, `admin_case_json`, `admin_cases_list`, `admin_case_get`, `admin_case_create`, `admin_case_update`, `admin_case_assign`, `admin_case_note`, `admin_case_add_file`, `admin_ticket_ref`, `admin_ticket_json`, `admin_tickets_list`, `admin_ticket_get`, `admin_ticket_touch`, `admin_ticket_reply`, `admin_ticket_update`, `admin_ticket_to_case`, `admin_requests_list`, `admin_name_change_decide`, `admin_notify_send`, `admin_notifications_overview`, `admin_template_save`, `admin_template_delete`, `admin_moderation_list`, `admin_report_act`, `admin_report_export`, `admin_report_history`

Triggers: `aa_message_report_guard`

## 009 · Funds flow, Schatz ecosystem and

Functions: `admin_funds_flow`

## 010 · Super Admin protection, retention,

Tables: `admin_approvals`, `admin_legal_holds`, `admin_retention_policies`, `admin_settings`

Functions: `admin_fresh_auth`, `legal_hold_guard`, `admin_need_fresh_auth`, `admin_super_count`, `admin_approval_execute`, `admin_approval_request`, `admin_approval_approve`, `admin_approval_reject`, `admin_approvals_list`, `admin_retention_overview`, `admin_legal_hold_place`, `admin_legal_hold_release`, `admin_settings_get`, `admin_setting_save`, `admin_country_save`, `admin_system_health`

Triggers: `aa_legal_hold_guard`

## 011 · Live dashboard

Tables: `admin_deleted_accounts`

Functions: `record_deleted_account`, `user_activity_days`, `admin_dashboard`

Triggers: `zz_record_deleted_account`

## 012 · Live badge counts for the side menu

Functions: `admin_nav_counts`

## Edge Function

`supabase/functions/admin-users`: `invite` (creates the Auth user and sends the invite email), `resend` (invite or password reset), `reset_mfa` (removes a non-Super-Admin's authenticator so they set it up again). The caller's permission is checked with their own session before the service key is used.
