# Day-to-day operations

Every action below needs a reason and is recorded in the audit log. The bell at the top and the badges in the side menu show what is waiting for you.

## Deposits (bank transfer top-ups)
1. A user pays into the bank account shown in the app and submits the top-up. It appears under **Deposits & Top-ups → Awaiting Confirmation**.
2. The first admin checks the bank statement and clicks **Confirm money received**.
3. A different admin gives the **second approval**; the Schatz is credited at that moment.
4. If the money did not arrive, **Reject** it. Nothing is credited.

## Wallet adjustments (refunds and corrections)
1. Open the user's profile → **Request Adjustment** (credit or debit, amount, related reference, reason).
2. A different admin with approval rights approves it on **Wallets → Adjustment Requests**. The balance changes and a ledger entry is added.

## KYC
Open **KYC Verification**, click a submission, **Open documents** (links last 5 minutes), then **Approve**, **Reject** (choose what the user must fix) or **Escalate** for a second opinion.

## Accounts
From **Users** or a profile → **Account Actions**:
- **Restrict**: can sign in and read, but cannot message, call or use the wallet.
- **Suspend**: signed out everywhere and cannot sign in until the chosen date.
- **Block**: signed out and cannot sign in again.
- **Flag for investigation**: marks the account; no effect for the user.
- **Restrict Wallet**: block only selected wallet actions; chats and support still work.

## Investigations
Profile → **Investigation** → **Open** (reason required). Shows linked accounts (same IP, phone or wallet email), money counterparties, chats and calls (no message contents), blocks, reports and name changes. Add notes for other investigators. To follow money, use **Trace** with a transaction reference, gift card code, top-up reference or account number.

## Support and disputes
- **Support Tickets** come from the app's Help screens. **Send reply** delivers it to the user's Notifications screen. Use **Convert to dispute** for anything involving money or fraud.
- **Disputes**: assign, set status (New → Under Review → Investigation → Awaiting User → Escalated → Resolved → Closed), attach evidence (images or PDF up to 10 MB), add notes, and write the resolution when resolving.

## Content & Safety
Click a reported message: **Dismiss**, **Warn user** (they get a guidelines notice), **Remove message** (deleted for everyone in that chat) or **Open case**.

## Notifications
**Send Notification** to one user, a country, wallet holders, KYC verified users, inactive users or everyone. Save frequent messages as templates. Messages appear in the app's Notifications screen.

## Super Admin approvals
Promotions, Super Admin removal, the bank account users pay into, and retention changes need two Super Admins. The requester confirms with password and authenticator; a second Super Admin approves on **Settings → Super Admin Approvals** (or **Roles → Super Admin Requests**), also with password and authenticator. Requests expire after 24 hours.

## Legal hold
**Settings → Retention & Legal Hold → Place Hold**: choose the user, scope, requesting authority and their reference. While active, the user's records cannot be deleted, even if they close their account. **Release** it when the authority confirms.

## Reports
**Reports → Download a report** for CSV files (users, transactions, deposits, KYC, cases, tickets, gift cards, adjustments, monthly finance). Finance views are visible only to Super Admins and Finance.
