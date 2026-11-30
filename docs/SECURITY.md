# Security

This document describes how the admin panel protects SchatzApp's users, money and records. Every rule here is enforced by the database or Supabase Auth, not only by the panel's interface.

## Admin accounts and sign-in

- Admin accounts are Supabase Auth users that also have a row in `admin_users`. A normal app account has no admin access.
- Admins are invited by email (Edge Function `admin-users`). They set a password (12+ characters with upper case, lower case and a number) and must set up an authenticator app (TOTP) before they can see anything.
- Every admin function checks the session's assurance level (`aal2`, meaning password plus authenticator). Without it, all admin data is refused.
- Sessions: signed out after 24 hours without activity; a new sign-in is required after 7 days.
- The Supabase `service_role` key is never in the Flutter code. Only the public anon (publishable) key is used in the browser. Privileged steps (sending invites, resetting an authenticator) run in the `admin-users` Edge Function, which checks the caller's permission first.

## Permissions on the server

- Admin tables have Row Level Security switched on and only allow reading, and only to admins with the matching permission.
- All changes go through `SECURITY DEFINER` functions that call `admin_require(permission)` and, for actions, `admin_need_reason(reason)` (at least 10 characters).
- Company-wide financial figures require `finance.view`. Viewing one user's transactions for an investigation does not unlock them.

## Super Admin protection (two-person rule)

These need two different Super Admins:

- promoting someone to Super Admin (when there are already two or more);
- removing a Super Admin (at least two must remain);
- changing the bank account users pay into;
- changing a retention rule;
- changing a critical setting.

How it works:

1. The requesting Super Admin re-enters their password and authenticator code. The server reads both from the signed session token (`amr` claim) and accepts them only if they are less than 10 minutes old. The request counts as approval 1 of 2.
2. A different Super Admin, who is not the person being promoted or removed, re-enters their password and code and approves. The change is applied at that moment.
3. Requests expire after 24 hours. Every attempt, including failed ones, is written to the audit log.
4. Super Admin cannot be given through an ordinary role change: a database trigger (`admin_users_guard`) blocks it unless the approval process is running.

The first two Super Admins are created directly in the database by the system owner (see DEPLOYMENT.md).

## Audit log

- Every admin action is recorded with admin, role, action, module, time, IP address, browser, previous and new value, reason, related user and reference.
- Opening sensitive records is also recorded: user profiles, the investigation view, KYC documents, finance views, the content report queue and support tickets.
- Each entry stores a SHA-256 hash of its content plus the previous entry's hash. Changing or removing any entry breaks the chain, which the Audit Logs page can verify at any time.
- Triggers block updates, deletes and truncation of the log for everyone, including Super Admins.

## Money and the ledger

- Ledger entries (`wallet_transactions`) cannot be inserted, edited or deleted by the app or the panel. Only server functions write them, and corrections are new entries.
- The app cannot change balances, wallet status, account numbers, PIN fields or KYC results (trigger `wallets_client_guard`).
- Top-ups are recorded as pending and credited only after two different admins confirm the money arrived.
- Wallet adjustments are requested by one admin and approved by another (maker-checker).
- Wallet restrictions (transfers, top-ups, gift cards, airtime and data, withdrawals) and account restrictions are checked by triggers, so a modified app cannot get around them.
- Suspended and blocked accounts are signed out everywhere and cannot sign in (Supabase Auth ban).

## Users' data

- KYC documents stay in a private storage bucket. Reviewers get links that expire after 5 minutes, and opening them is logged.
- The investigation view shows linked accounts, money counterparties, chat and call activity but never message contents.
- The content report queue shows only the reported message.
- Saved cards store brand and last 4 digits only.
- Gift card codes are never shown in lists or exports. Revealing one needs a reason and is logged.

## Retention and legal hold

- Retention rules per record type (financial records 7 years as a target, subject to the NDPA and financial regulations) are kept in `admin_retention_policies` and changed only with two Super Admins.
- Records past retention are counted on the Retention page; removal or anonymisation needs legal sign-off and is not automatic.
- A legal hold stops a user's records from being deleted, including when the user closes their account (trigger `legal_hold_guard`).
- When an account is deleted, a minimal record (name, phone, dates) is kept in `admin_deleted_accounts`.

## Known limits

- Airtime, data and gift card prices are currently calculated in the mobile app. Moving purchases into a server function is recommended so the price and refund decision cannot be influenced by a modified app.
- Push notifications are not built yet; admin messages are delivered in-app.
- Reloadly's live balance is not connected to the panel.
