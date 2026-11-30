# Deployment

The panel is a static Flutter Web site. All data and rules live in the SchatzApp Supabase project (the same one the mobile app uses).

## 1. Supabase project

1. **Run the migrations** in `supabase/migrations/` in order (001 to 012), in the Supabase SQL Editor or with the Supabase CLI. Each file is safe to run again.

   | File | Adds |
   |---|---|
   | 001_admin_core | Admin accounts, roles, 55 permissions, 11 roles, audit log, permission helpers |
   | 002_two_initial_super_admins | Lets the first two Super Admins be set up directly |
   | 003_audit_api | Audit log list, stats, integrity check, export |
   | 004_users_security | App-side protections on wallets, ledger, KYC and profiles; account and wallet restrictions; Users, investigation and KYC functions |
   | 005_money | Transactions, Trace, wallets, adjustments, deposits, gift cards, cards, finance overview |
   | 006_kyc_documents | Reviewer access to the private KYC document bucket |
   | 007_deposit_two_approvals | Top-ups credited only after two admins confirm |
   | 008_support_safety | Disputes, support tickets, account requests, notifications, content reports, report exports |
   | 009_finance_reports | Funds flow, Schatz ecosystem and providers |
   | 010_super_admin_protection | Two-Super-Admin approvals, retention, legal hold, settings, countries, system health |
   | 011_dashboard | Live dashboard and deleted-account records |
   | 012_nav_counts | Badge counts in the side menu |

2. **Authentication settings** (Dashboard → Authentication):
   - Multi-factor: enable **TOTP** (authenticator apps).
   - URL configuration: add the panel's address to **Redirect URLs** (for example `https://admin.schatzapp.com/**`). Invite and password reset links land there.

3. **Edge Function `admin-users`** (invites, resending invites, resetting an authenticator):
   ```
   supabase functions deploy admin-users --project-ref <project-ref>
   ```
   Keep "Verify JWT" on. Optional secret: `ADMIN_APP_URL` = the panel's address (where invite links land). `SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY` are provided by Supabase automatically; the service role key stays on the server and is never put in the panel.

## 2. The first two Super Admins

Super Admins can only be created through two-person approval, so the first two are set up directly by the system owner:

1. Create the person's account in Authentication → Users (Invite user, using their work email).
2. In the SQL Editor run:
   ```sql
   select public.admin_bootstrap_super('their@email.com', 'Full Name');
   ```
   This works only while there are fewer than two active Super Admins. It cannot be called from the panel or the app.
3. They open the invite email, set a password and set up their authenticator.

After that, every further Super Admin needs a request by one Super Admin and approval by a second, both confirming with password and authenticator.

## 3. Hosting the panel

### GitHub Pages (current)
Every push to `main` runs `.github/workflows/deploy.yml`, which builds and publishes the site. The base path is the repository name (`/schatzapp-Admin/`).

### Your own domain (for example admin.schatzapp.com)
1. Build with the root base path:
   ```
   flutter build web --wasm --release --no-web-resources-cdn --base-href /
   ```
2. Upload the contents of `build/web/` to any static host (GitHub Pages with a custom domain, Netlify, Vercel, Cloudflare Pages, cPanel).
3. Add the new address to Supabase Redirect URLs and set `ADMIN_APP_URL`.

### Pointing at another Supabase project
The URL and the public anon key are compile-time settings with SchatzApp's values as defaults:
```
flutter build web --wasm --release \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<anon key>
```

## 4. Dependencies

- Flutter 3.50.1 (stable)
- `supabase_flutter` (auth, database, storage, functions)
- `go_router` (navigation), `qr_flutter` (authenticator QR code), `web` (browser APIs)
- Supabase: Postgres with `pgcrypto` (audit hashes), Auth with TOTP, Storage buckets `kyc-documents` and `admin-case-files` (private), Edge Functions (Deno)

Exact versions are in `pubspec.yaml` and `pubspec.lock`.
