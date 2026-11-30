# Admin Roles and Permissions

SchatzApp uses role-based access. Every permission is checked by the database on every request (Row Level Security and `SECURITY DEFINER` functions that call `admin_require`). Hiding a button in the panel is only a convenience; the server refuses anything a role is not allowed to do.

## The two levels

- **Super Administrator**: every permission. Can only be given or removed through two-Super-Admin approval (see SECURITY.md). Never assigned through an ordinary role change.
- **Administrator and specialised roles**: only the permissions listed for the role. Super Admins can create new roles and change permissions on the Roles & Permissions page; every change needs a reason and is audited.

Company-wide financial figures (Finance Overview, Funds Flow, Schatz Ecosystem, Providers, money on the dashboard) need `finance.view`. Viewing one user's transactions for an investigation does not give access to company-wide figures.

## Built-in roles

| Role | Description | Permissions |
|---|---|---|
| Super Administrator | Full control. Changes to Super Admins need two approvals. | All permissions |
| Administrator | Only the sections assigned by a Super Admin | View dashboard; View and search users; Open user profiles; Add investigation notes; View complaints and disputes; Handle complaints and disputes; View support tickets; Reply to and resolve tickets; View reports |
| Compliance | Compliance cases, legal holds and retention | View dashboard; View and search users; Open user profiles; Open investigation records and notes; View complaints and disputes; View reports; View audit logs; View system settings; Manage retention and legal holds |
| Customer Support | Complaints, tickets and status updates | View dashboard; View and search users; Open user profiles; View account requests; View complaints and disputes; Handle complaints and disputes; View support tickets; Reply to and resolve tickets; View reported content |
| Finance | Financial reports, providers and reconciliation | View dashboard; View individual user transactions; View wallets; Approve wallet adjustments; View deposits and top-ups; Confirm bank deposits; View company-wide finances; Run reconciliation; View third-party providers; Record provider funding; View reports; Export reports |
| Gift Card | Gift card purchases, loading and complaints | View dashboard; View and search users; View individual user transactions; View gift cards; View purchased but unloaded gift cards; View complaints and disputes |
| Investigation | User transactions, devices, tracing and notes | View dashboard; View and search users; Open user profiles; View devices and logins; Open investigation records and notes; Add investigation notes; Flag accounts for investigation; View individual user transactions; Use Transaction Trace; View wallets; View gift cards; View complaints and disputes; View reports |
| KYC & Verification | Review, approve or reject verifications | View dashboard; View and search users; Open user profiles; View KYC submissions; Approve / reject KYC |
| Read-Only | Views permitted sections only, changes nothing | View dashboard; View and search users; View reports |
| Technical | System health, API connections and errors | View dashboard; View audit logs; View system settings; View system health and errors |
| User Management | Users, search, account info and restrictions | View dashboard; View and search users; Open user profiles; Restrict / restore accounts; Suspend / reactivate accounts; Flag accounts for investigation; View KYC submissions; View account requests; Approve / reject account requests |

## All permissions

Sensitive permissions are marked with ●.

| Key | Group | What it allows |
|---|---|---|
| `disputes.view` | Content Management | View complaints and disputes |
| `disputes.manage` | Content Management | Handle complaints and disputes |
| `disputes.assign` | Content Management | Assign cases to other admins |
| `support.view` | Content Management | View support tickets |
| `support.manage` | Content Management | Reply to and resolve tickets |
| `moderation.view` | Content Management | View reported content |
| `moderation.act` | Content Management | Remove content and warn users |
| `notifications.view` | Content Management | View notifications |
| `notifications.send` | Content Management | Send notifications |
| `finance.view` | Financial | View company-wide finances ● |
| `finance.reconcile` | Financial | Run reconciliation ● |
| `providers.view` | Financial | View third-party providers ● |
| `providers.fund` | Financial | Record provider funding ● |
| `finance.settings` | Financial | Change fees and limits ● |
| `dashboard.view` | Reports & Analytics | View dashboard |
| `reports.view` | Reports & Analytics | View reports |
| `reports.export` | Reports & Analytics | Export reports ● |
| `audit.view` | Reports & Analytics | View audit logs ● |
| `audit.export` | Reports & Analytics | Export audit logs ● |
| `roles.view` | System Settings | View roles and admins |
| `roles.manage` | System Settings | Create and edit roles ● |
| `admins.view` | System Settings | View admin accounts |
| `admins.create` | System Settings | Invite administrators ● |
| `admins.manage` | System Settings | Change admin roles and status ● |
| `settings.view` | System Settings | View system settings |
| `settings.manage` | System Settings | Change general settings |
| `settings.critical` | System Settings | Request critical setting changes ● |
| `compliance.retention` | System Settings | Manage retention and legal holds ● |
| `system.health` | System Settings | View system health and errors |
| `transactions.view` | Transactions | View individual user transactions ● |
| `transactions.trace` | Transactions | Use Transaction Trace ● |
| `wallets.view` | Transactions | View wallets |
| `wallets.restrict` | Transactions | Restrict / restore wallets |
| `wallets.adjust.request` | Transactions | Request wallet adjustments ● |
| `wallets.adjust.approve` | Transactions | Approve wallet adjustments ● |
| `deposits.view` | Transactions | View deposits and top-ups |
| `deposits.approve` | Transactions | Confirm bank deposits ● |
| `cards.view` | Transactions | View saved cards |
| `giftcards.view` | Transactions | View gift cards |
| `giftcards.unloaded` | Transactions | View purchased but unloaded gift cards ● |
| `airtime.view` | Transactions | View airtime and data |
| `users.view` | User Management | View and search users |
| `users.profile` | User Management | Open user profiles |
| `users.devices` | User Management | View devices and logins ● |
| `users.investigate` | User Management | Open investigation records and notes ● |
| `users.notes` | User Management | Add investigation notes |
| `users.restrict` | User Management | Restrict / restore accounts |
| `users.suspend` | User Management | Suspend / reactivate accounts |
| `users.block` | User Management | Permanently block accounts ● |
| `users.flag` | User Management | Flag accounts for investigation |
| `users.export` | User Management | Export user lists ● |
| `kyc.view` | User Management | View KYC submissions ● |
| `kyc.decide` | User Management | Approve / reject KYC |
| `requests.view` | User Management | View account requests |
| `requests.decide` | User Management | Approve / reject account requests |
