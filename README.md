# SchatzApp Admin Panel

Flutter Web administration system for SchatzApp: user management, financial monitoring, security, investigations and system administration. It connects to the same Supabase project as the mobile app, with separate admin accounts, roles and permissions.

- Live: https://thetechguydev.github.io/schatzapp-Admin/
- Status: all modules use live data from Supabase. No sample data remains.

## Documentation

| File | Contents |
|---|---|
| [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) | Supabase setup, migrations, Edge Function, first Super Admins, hosting |
| [docs/SECURITY.md](docs/SECURITY.md) | Security model: MFA, sessions, permissions, audit log, dual approval, ledger rules |
| [docs/ROLES.md](docs/ROLES.md) | Built-in roles and every permission |
| [docs/DATABASE.md](docs/DATABASE.md) | Migrations, admin tables and server functions per module |
| [docs/OPERATIONS.md](docs/OPERATIONS.md) | Day-to-day use: approvals, deposits, KYC, cases, legal holds |

## Modules

| Section | Module | What it does |
|---|---|---|
| Main | Dashboard | Live user statistics (DAU, WAU, MAU by real activity), countries, growth, feature usage, transactions, items needing attention |
| | Users | All, active, inactive, restricted, suspended, blocked; search by name, phone, email, account no., SFZ no. or ID; profile with devices, transactions, investigation view, notes and admin history |
| | Roles & Permissions | Roles, permissions, admin invitations, Super Admin requests |
| | KYC Verification | Review submissions with ID documents (private, 5-minute links), approve, reject or escalate |
| | Transactions / Trace | Full ledger; Trace follows money from a reference, gift card code, top-up or account number |
| | Wallets | Balances, restrictions, adjustments (requester and approver must differ) |
| | Deposits & Top-ups | Bank transfer top-ups credited only after two admins confirm |
| | Cards, Gift Cards, Airtime & Data | Saved cards (brand and last 4 only), Schatz and brand gift cards, Reloadly orders |
| Support | Disputes | Cases with reference, category, priority, assignee, evidence files, notes, resolution and history |
| | Support Tickets | Requests from the app's Help screens; replies reach users as in-app notifications |
| | Content & Safety | Reported messages: dismiss, warn, remove, open a case; private group audit trail |
| | Account Requests | Name changes, unsupported-country sign-ups, account lock requests |
| | Notifications | In-app messages to one user, a country, wallet holders, KYC verified or inactive users; templates |
| Reports | Reports | CSV exports; Finance Overview, Funds Flow & Reconciliation, Schatz Ecosystem, Third-Party Providers (finance only) |
| | Audit Logs | Hash-chained, tamper-resistant log of every admin action with integrity check and export |
| System | System Settings | General, Security, Super Admin Approvals, Retention & Legal Hold, Payments, Countries, System Health |

## Project structure

```
lib/
  core/        config, session (sign-in, MFA, idle timeout), router, module registry, nav counts
  data/live/   data access, one repository per area (users, money, audit, ops)
  features/    one folder per module
  shell/       responsive shell: side nav (desktop), icon rail (tablet), slide-out menu (phone)
  widgets/     shared cards, tables, charts, dialogs
supabase/
  migrations/  001 to 012, run in order
  functions/   admin-users (invite, resend, reset authenticator)
docs/          handover documentation
```

To add a module later, add one `AdminModule` in `lib/core/modules.dart` (id, label, icon, permission, page). The side nav, routes and permission checks pick it up; no shell changes are needed.

## Build and run

Built with Flutter 3.50.1.

```
flutter pub get
flutter run -d chrome
flutter build web --wasm --release --no-web-resources-cdn --base-href /schatzapp-Admin/
```

Every push to `main` builds and deploys to GitHub Pages (`.github/workflows/deploy.yml`). See docs/DEPLOYMENT.md to host it on your own domain.

## Ownership

The source code, database schema and infrastructure belong to SchatzApp.
