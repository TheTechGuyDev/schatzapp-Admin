import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config.dart';
import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/ops_repo.dart';
import '../../data/live/users_repo.dart' show Json, asJson, asList;
import '../../theme/app_colors.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/kit.dart';
import '../../widgets/live_kit.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;
import 'approvals.dart';

/// System Settings (live). Ordinary settings need a reason; critical ones
/// (bank account, retention) need two Super Admins. Everything is audited.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

const _tabs = [
  ('general', 'General', Icons.settings_outlined),
  ('security', 'Security', Icons.shield_outlined),
  ('approvals', 'Super Admin Approvals', Icons.how_to_reg_outlined),
  ('retention', 'Retention & Legal Hold', Icons.gavel_rounded),
  ('payments', 'Payments', Icons.payments_outlined),
  ('countries', 'Countries', Icons.public_rounded),
  ('health', 'System Health', Icons.monitor_heart_outlined),
];

String _bytes(num b) => b < 1024 * 1024
    ? '${(b / 1024).toStringAsFixed(0)} KB'
    : b < 1024 * 1024 * 1024
    ? '${(b / 1024 / 1024).toStringAsFixed(1)} MB'
    : '${(b / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';

class _SettingsPageState extends State<SettingsPage> {
  int _tab = 0;
  String? _tabQuery;
  bool _loaded = false;
  Json _s = {};
  String? _error;
  int _reload = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Follow ?tab= links, also when Settings is already open.
    final want = GoRouterState.of(context).uri.queryParameters['tab'];
    if (want != _tabQuery) {
      _tabQuery = want;
      final i = _tabs.indexWhere((t) => t.$1 == want);
      if (i >= 0) _tab = i;
    }
    if (!_loaded) {
      _loaded = true;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final s = await OpsRepo.instance.settings();
      if (mounted) {
        setState(() {
          _s = s;
          _error = null;
          _reload++;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = _tabs[_tab].$1;
    return PageBody(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < _tabs.length; i++)
                InkWell(
                  onTap: () => setState(() => _tab = i),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
                    margin: const EdgeInsets.only(right: 20),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: i == _tab
                              ? AppColors.brand
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _tabs[i].$3,
                          size: 16,
                          color: i == _tab
                              ? AppColors.brand
                              : AppColors.navText,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _tabs[i].$2,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: i == _tab
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: i == _tab
                                ? AppColors.brand
                                : AppColors.navText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: AppColors.border),
        const SizedBox(height: 18),
        if (_error != null)
          AppCard(child: EmptyState(_error!, icon: Icons.lock_outline_rounded))
        else
          switch (key) {
            'security' => _Security(s: _s),
            'approvals' => ApprovalsTable(reloadKey: _reload),
            'retention' => const _Retention(),
            'payments' => _Payments(s: _s, onChanged: _load),
            'countries' => _Countries(s: _s, onChanged: _load),
            'health' => const _Health(),
            _ => _General(s: _s, onChanged: _load),
          },
      ],
    );
  }
}

// ── General ─────────────────────────────────────────────────────────────────

class _General extends StatelessWidget {
  const _General({required this.s, required this.onChanged});
  final Json s;
  final VoidCallback onChanged;

  Future<void> _edit(BuildContext context, Json x) async {
    final c = TextEditingController(text: '${x['value']}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(str(x['label'])),
        content: SizedBox(
          width: 380,
          child: TextField(
            controller: c,
            autofocus: true,
            decoration: fieldDecoration(''),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Next'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final r = await askReason(
      context,
      title: 'Change ${str(x['label'])}',
      confirm: 'Save',
    );
    if (r == null) return;
    final raw = c.text.trim();
    final Object value = x['value'] is num ? (num.tryParse(raw) ?? raw) : raw;
    try {
      await OpsRepo.instance.settingSave('${x['key']}', value, r);
      if (context.mounted) toast(context, 'Saved');
      onChanged();
    } catch (e) {
      if (context.mounted) toast(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = asList(s['settings'])
        .where((x) => x['grp'] == 'general')
        .toList();
    final can = AdminSession.instance.can('settings.manage');
    return MainSideLayout(
      main: AppCard(
        padding: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const CardHeader(
              title: 'General Settings',
              subtitle: 'Saved on the server; every change is audited',
            ),
            const SizedBox(height: 10),
            for (final x in rows)
              _Row(
                title: str(x['label']),
                subtitle: x['updated_name'] == null
                    ? 'Default'
                    : 'Changed by ${x['updated_name']} · ${ago(ts(x['updated_at']))}',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${x['value']}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (can) ...[
                      const SizedBox(width: 10),
                      SquareIconButton(
                        icon: Icons.edit_outlined,
                        tooltip: 'Change',
                        onTap: () => _edit(context, x),
                      ),
                    ],
                  ],
                ),
              ),
            if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
      side: const SideStack(
        children: [
          HelpCard(
            'Panel preferences. Rules that protect money and accounts are enforced by the server and appear under Security, Payments and Retention.',
          ),
        ],
      ),
    );
  }
}

// ── Security ────────────────────────────────────────────────────────────────

class _Security extends StatelessWidget {
  const _Security({required this.s});
  final Json s;

  @override
  Widget build(BuildContext context) {
    final sec = asJson(s['security']);
    final rules = [
      (
        'Authenticator for every admin',
        'All admins must set up an authenticator app; every page and action requires it.',
        true,
      ),
      (
        'Two Super Admins for sensitive changes',
        'Promotions, Super Admin removal, bank account and retention changes need a second Super Admin.',
        true,
      ),
      (
        'Password and code re-checked for approvals',
        'Super Admin approvals require password and authenticator within the last 10 minutes.',
        true,
      ),
      (
        'Session length',
        'Signed out after ${AppConfig.idleTimeout.inHours} hours without activity; sign in again after ${AppConfig.maxSession.inDays} days.',
        true,
      ),
      (
        'Password policy',
        'At least 12 characters with upper case, lower case and a number.',
        true,
      ),
      (
        'Permissions checked by the server',
        'Every page and action is checked in the database, not only hidden in the panel.',
        true,
      ),
      (
        'Tamper-resistant audit log',
        'Hash-chained entries that nobody, including Super Admins, can edit or delete.',
        true,
      ),
      (
        'Sensitive access logged',
        'Opening profiles, investigations, KYC documents, finance and the report queue is recorded.',
        true,
      ),
    ];
    return MainSideLayout(
      main: AppCard(
        padding: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const CardHeader(
              title: 'Security',
              subtitle: 'Rules enforced by the server (not switchable from the panel)',
            ),
            const SizedBox(height: 10),
            for (final r in rules)
              _Row(
                title: r.$1,
                subtitle: r.$2,
                trailing: const StatusChip('On', kind: ChipKind.success),
              ),
          ],
        ),
      ),
      side: SideStack(
        children: [
          AppCard(
            padding: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CardHeader(title: 'Admin Accounts'),
                const SizedBox(height: 8),
                InfoLine('Active admins', '${sec['admins'] ?? '—'}'),
                InfoLine('With authenticator', '${sec['admins_mfa'] ?? '—'}'),
                InfoLine('Super Admins', '${sec['supers'] ?? '—'}'),
                InfoLine('Sign-ins (7 days)', '${sec['sign_ins_7d'] ?? '—'}'),
                InfoLine(
                  'Sensitive views (7 days)',
                  '${sec['sensitive_views_7d'] ?? '—'}',
                ),
                InfoLine(
                  'Failed actions (7 days)',
                  '${sec['failed_7d'] ?? '—'}',
                  valueWidget: Text(
                    '${sec['failed_7d'] ?? '—'}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: (sec['failed_7d'] ?? 0) == 0
                          ? AppColors.success
                          : AppColors.danger,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: LinkText(
                    'Open audit log',
                    onTap: () => context.go('/audit-logs'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Retention & legal hold ──────────────────────────────────────────────────

class _Retention extends StatefulWidget {
  const _Retention();

  @override
  State<_Retention> createState() => _RetentionState();
}

class _RetentionState extends State<_Retention> {
  Json _d = {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await OpsRepo.instance.retention();
      if (mounted) setState(() => _d = d);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _change(Json p) async {
    final years = TextEditingController(text: '${p['years']}');
    var action = str(p['action']);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Change retention: ${p['label']}'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FieldBlock(
                  'Keep for (years)',
                  TextField(controller: years, decoration: fieldDecoration('')),
                ),
                const SizedBox(height: 10),
                FieldBlock(
                  'Then',
                  DropdownButtonFormField<String>(
                    initialValue: action,
                    decoration: fieldDecoration(''),
                    items: const [
                      DropdownMenuItem(
                        value: 'anonymise',
                        child: Text('Anonymise personal data'),
                      ),
                      DropdownMenuItem(value: 'delete', child: Text('Delete')),
                      DropdownMenuItem(value: 'keep', child: Text('Keep')),
                    ],
                    onChanged: (v) => set(() => action = v ?? action),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Next'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final y = int.tryParse(years.text.trim());
    if (y == null) {
      toast(context, 'Enter a number of years.');
      return;
    }
    await requestApproval(
      context,
      kind: 'retention_change',
      payload: {'record_type': p['record_type'], 'years': y, 'action': action},
      title: 'Request retention change',
      message:
          '${p['label']}: ${p['years']} years, ${p['action']} → $y years, $action.',
    );
    _load();
  }

  Future<void> _place() async {
    final u = await pickUser(context, title: 'Place legal hold on');
    if (u == null || !mounted) return;
    final authority = TextEditingController();
    final ref = TextEditingController();
    var scope = 'all';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Legal hold: ${u.name}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FieldBlock(
                  'Records to preserve',
                  DropdownButtonFormField<String>(
                    initialValue: scope,
                    decoration: fieldDecoration(''),
                    items: const [
                      DropdownMenuItem(
                        value: 'all',
                        child: Text('All records'),
                      ),
                      DropdownMenuItem(
                        value: 'financial',
                        child: Text('Financial records'),
                      ),
                      DropdownMenuItem(
                        value: 'chats',
                        child: Text('Chat records'),
                      ),
                      DropdownMenuItem(
                        value: 'kyc',
                        child: Text('KYC records'),
                      ),
                    ],
                    onChanged: (v) => set(() => scope = v ?? scope),
                  ),
                ),
                const SizedBox(height: 10),
                FieldBlock(
                  'Requesting authority',
                  TextField(
                    controller: authority,
                    decoration: fieldDecoration(
                      'e.g. court, regulator, police',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                FieldBlock(
                  'Their reference',
                  TextField(
                    controller: ref,
                    decoration: fieldDecoration('Order or letter number'),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Next'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final r = await askReason(
      context,
      title: 'Place legal hold',
      message: 'While the hold is active, these records cannot be deleted, even if the user closes their account.',
      confirm: 'Place hold',
    );
    if (r == null) return;
    try {
      final h = await OpsRepo.instance.holdPlace(
        u.id,
        scope,
        authority.text,
        ref.text,
        r,
      );
      if (mounted) toast(context, 'Hold ${h['ref']} placed');
      _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  Future<void> _release(Json h) async {
    final r = await askReason(
      context,
      title: 'Release ${h['ref']}',
      message: 'Normal retention rules apply again to these records.',
      confirm: 'Release',
      danger: true,
    );
    if (r == null) return;
    try {
      await OpsRepo.instance.holdRelease('${h['id']}', r);
      if (mounted) toast(context, 'Hold released');
      _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return AppCard(
        child: EmptyState(_error!, icon: Icons.lock_outline_rounded),
      );
    }
    final pol = asList(_d['policies']);
    final holds = _d['holds'] == null ? null : asList(_d['holds']);
    final isSuper = AdminSession.instance.isSuper;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TableCard(
          title: 'Retention Schedule',
          subtitle: 'How long each kind of record is kept (target, subject to NDPA and financial rules)',
          checkbox: false,
          cols: const [
            Col('Records', 26),
            Col('Kept for', 10),
            Col('Then', 12),
            Col('Basis', 26),
            Col('Past retention', 12),
            Col('', 14, align: TextAlign.right),
          ],
          rows: [
            for (final p in pol)
              [
                Text(
                  str(p['label']),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${p['years']} years',
                  style: const TextStyle(fontSize: 12.5),
                ),
                Text(
                  cap(str(p['action'])),
                  style: const TextStyle(fontSize: 12.5),
                ),
                Text(str(p['basis']), style: const TextStyle(fontSize: 12)),
                Text(
                  groupDigits(n(p['due'])),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: n(p['due']) > 0 ? AppColors.warning : null,
                  ),
                ),
                if (isSuper)
                  Align(
                    alignment: Alignment.centerRight,
                    child: LinkText('Request change', onTap: () => _change(p)),
                  )
                else
                  const SizedBox(),
              ],
          ],
          narrowRow: (i) => NarrowRow(
            leading: const TintIcon(Icons.history_rounded, AppColors.brand),
            title: str(pol[i]['label']),
            subtitle: '${pol[i]['years']} years · ${pol[i]['action']}',
            trailing: const SizedBox(),
          ),
          empty: 'Loading…',
          footerNote: 'Records past retention are counted, not removed automatically: removal needs legal sign-off. Records under legal hold are excluded. Changes need two Super Admins.',
        ),
        const SizedBox(height: 18),
        if (holds != null)
          TableCard(
            title: 'Legal Holds',
            subtitle: 'Records preserved beyond normal retention',
            toolbar: [
              PrimaryButton(
                label: 'Place Hold',
                icon: Icons.add_rounded,
                onTap: _place,
              ),
            ],
            checkbox: false,
            cols: const [
              Col('Hold', 12),
              Col('User', 20),
              Col('Scope', 10),
              Col('Authority', 20),
              Col('Placed', 16),
              Col('Status', 12),
              Col('', 10, align: TextAlign.right),
            ],
            rows: [
              for (final h in holds)
                [
                  Text(
                    str(h['ref']),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TwoLine(str(h['user_name']), str(h['user_phone'], '')),
                  Text(
                    cap(str(h['scope'])),
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  TwoLine(
                    str(h['authority']),
                    str(h['authority_ref'], ''),
                    bold: false,
                  ),
                  TwoLine(
                    str(h['placed_name']),
                    fmtDate(ts(h['placed_at'])),
                    bold: false,
                  ),
                  h['released_at'] == null
                      ? const StatusChip('Active', kind: ChipKind.danger)
                      : const StatusChip('Released', kind: ChipKind.neutral),
                  if (h['released_at'] == null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: LinkText('Release', onTap: () => _release(h)),
                    )
                  else
                    const SizedBox(),
                ],
            ],
            narrowRow: (i) => NarrowRow(
              leading: const TintIcon(Icons.gavel_rounded, AppColors.danger),
              title: '${holds[i]['ref']} · ${str(holds[i]['user_name'])}',
              subtitle: str(holds[i]['authority']),
              trailing: const SizedBox(),
            ),
            empty: 'No legal holds.',
            footerNote: 'While a hold is active, the user\'s records cannot be deleted, including when they close their account.',
          ),
      ],
    );
  }
}

// ── Payments ────────────────────────────────────────────────────────────────

class _Payments extends StatelessWidget {
  const _Payments({required this.s, required this.onChanged});
  final Json s;
  final VoidCallback onChanged;

  Future<void> _bank(BuildContext context, Json b) async {
    final name = TextEditingController(text: str(b['account_name'], ''));
    final bank = TextEditingController(text: str(b['bank_name'], ''));
    final iban = TextEditingController(text: str(b['iban'], ''));
    final cur = TextEditingController(text: str(b['currency'], ''));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New bank account details'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FieldBlock(
                'Account name',
                TextField(controller: name, decoration: fieldDecoration('')),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Bank',
                TextField(controller: bank, decoration: fieldDecoration('')),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Account number / IBAN',
                TextField(controller: iban, decoration: fieldDecoration('')),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Currency',
                TextField(
                  controller: cur,
                  decoration: fieldDecoration('e.g. EUR'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Next'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await requestApproval(
      context,
      kind: 'bank_account',
      payload: {
        'account_name': name.text,
        'bank_name': bank.text,
        'iban': iban.text,
        'currency': cur.text,
      },
      title: 'Request bank account change',
      message:
          'Users will be told to pay into ${bank.text} (${iban.text}) once approved.',
    );
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final b = asJson(s['bank']);
    final iban = str(b['iban'], '');
    final rules = [
      (
        'Top-ups need two admins',
        'A bank transfer top-up is credited only after two different admins confirm the money arrived.',
      ),
      (
        'Wallet adjustments need two admins',
        'Credits and debits are requested by one admin and approved by another.',
      ),
      (
        'Ledger cannot be edited',
        'Transactions are never changed or deleted; corrections are new entries.',
      ),
      (
        'Wallet restrictions enforced by the server',
        'Blocked transfers, top-ups, gift cards or airtime fail even from a modified app.',
      ),
      (
        'Top-up conversion',
        'Each confirmed top-up credits the Schatz amount the user entered (the local figure moves by 1 per 100 SFZ).',
      ),
    ];
    return MainSideLayout(
      main: AppCard(
        padding: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const CardHeader(
              title: 'Money Rules',
              subtitle: 'Enforced by the server',
            ),
            const SizedBox(height: 10),
            for (final r in rules)
              _Row(
                title: r.$1,
                subtitle: r.$2,
                trailing: const StatusChip('On', kind: ChipKind.success),
              ),
            const SizedBox(height: 8),
            const Text(
              'Fees, limits per KYC level and the exchange rate are currently set inside the mobile app. They can move here once the app reads them from the server.',
              style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
      side: SideStack(
        children: [
          AppCard(
            padding: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CardHeader(
                  title: 'Bank Transfer Account',
                  subtitle: 'Shown to users in the app',
                ),
                const SizedBox(height: 8),
                InfoLine('Account name', str(b['account_name'])),
                InfoLine('Bank', str(b['bank_name'])),
                InfoLine(
                  'Account / IBAN',
                  iban.length > 4
                      ? '•••• ${iban.substring(iban.length - 4)}'
                      : str(iban),
                ),
                InfoLine('Currency', str(b['currency'])),
                InfoLine('Last changed', fmtDate(ts(b['updated_at']))),
                const SizedBox(height: 10),
                if (AdminSession.instance.isSuper)
                  OutlineButtonBox(
                    label: 'Request change',
                    icon: Icons.edit_outlined,
                    onTap: () => _bank(context, b),
                  )
                else
                  const Text(
                    'Only Super Admins can request a change.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Countries ───────────────────────────────────────────────────────────────

class _Countries extends StatelessWidget {
  const _Countries({required this.s, required this.onChanged});
  final Json s;
  final VoidCallback onChanged;

  Future<void> _edit(BuildContext context, Json? c) async {
    final iso = TextEditingController(text: str(c?['iso_code'], ''));
    final name = TextEditingController(text: str(c?['name'], ''));
    final dial = TextEditingController(text: str(c?['dial_code'], ''));
    final cur = TextEditingController(text: str(c?['currency_code'], ''));
    var active = c?['is_active'] != false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(c == null ? 'Add country' : 'Edit ${c['name']}'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FieldBlock(
                  'Country code',
                  TextField(
                    controller: iso,
                    enabled: c == null,
                    decoration: fieldDecoration('e.g. KE'),
                  ),
                ),
                const SizedBox(height: 10),
                FieldBlock(
                  'Name',
                  TextField(
                    controller: name,
                    decoration: fieldDecoration('e.g. Kenya'),
                  ),
                ),
                const SizedBox(height: 10),
                FieldBlock(
                  'Dial code',
                  TextField(
                    controller: dial,
                    decoration: fieldDecoration('e.g. +254'),
                  ),
                ),
                const SizedBox(height: 10),
                FieldBlock(
                  'Currency',
                  TextField(
                    controller: cur,
                    decoration: fieldDecoration('e.g. KES'),
                  ),
                ),
                SwitchListTile(
                  value: active,
                  onChanged: (v) => set(() => active = v),
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Allow sign-ups',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Next'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    final r = await askReason(
      context,
      title: 'Save country',
      message: 'This changes who can sign up in the app.',
      confirm: 'Save',
    );
    if (r == null) return;
    try {
      await OpsRepo.instance.countrySave(
        iso.text,
        name.text,
        dial.text,
        cur.text,
        active,
        r,
      );
      if (context.mounted) toast(context, 'Country saved');
      onChanged();
    } catch (e) {
      if (context.mounted) toast(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = asList(s['countries']);
    final can = AdminSession.instance.can('settings.manage');
    return TableCard(
      title: 'Supported Countries',
      subtitle:
          'People can only sign up with a phone number from an active country',
      toolbar: [
        if (can)
          PrimaryButton(
            label: 'Add Country',
            icon: Icons.add_rounded,
            onTap: () => _edit(context, null),
          ),
      ],
      checkbox: false,
      cols: const [
        Col('Country', 26),
        Col('Code', 10),
        Col('Dial code', 12),
        Col('Currency', 12),
        Col('Users', 12),
        Col('Sign-ups', 14),
        Col('', 14, align: TextAlign.right),
      ],
      rows: [
        for (final c in rows)
          [
            Text(
              str(c['name']),
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(str(c['iso_code']), style: const TextStyle(fontSize: 12.5)),
            Text(str(c['dial_code']), style: const TextStyle(fontSize: 12.5)),
            Text(
              str(c['currency_code']),
              style: const TextStyle(fontSize: 12.5),
            ),
            Text(
              groupDigits(n(c['users'])),
              style: const TextStyle(fontSize: 12.5),
            ),
            c['is_active'] == true
                ? const StatusChip('Open', kind: ChipKind.success)
                : const StatusChip('Closed', kind: ChipKind.neutral),
            if (can)
              Align(
                alignment: Alignment.centerRight,
                child: LinkText('Edit', onTap: () => _edit(context, c)),
              )
            else
              const SizedBox(),
          ],
      ],
      narrowRow: (i) => NarrowRow(
        leading: const TintIcon(Icons.public_rounded, AppColors.brand),
        title: str(rows[i]['name']),
        subtitle: '${rows[i]['dial_code']} · ${rows[i]['currency_code']}',
        trailing: Text(groupDigits(n(rows[i]['users']))),
      ),
      empty: 'Loading…',
    );
  }
}

// ── System health ───────────────────────────────────────────────────────────

class _Health extends StatefulWidget {
  const _Health();

  @override
  State<_Health> createState() => _HealthState();
}

class _HealthState extends State<_Health> {
  Json _h = {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final h = await OpsRepo.instance.health();
      if (mounted) setState(() => _h = h);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return AppCard(
        child: EmptyState(_error!, icon: Icons.lock_outline_rounded),
      );
    }
    if (_h.isEmpty) {
      return const AppCard(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    final chain = asJson(_h['audit_chain']);
    final checks = [
      (
        'Audit log chain',
        chain['ok'] == true
            ? 'Unbroken (${chain['checked']} entries)'
            : 'Broken at #${chain['broken_at']}',
        chain['ok'] == true,
      ),
      (
        'Stuck purchases (pending 15+ min)',
        '${_h['stuck_purchases']}',
        n(_h['stuck_purchases']) == 0,
      ),
      (
        'Failed transactions (24h)',
        '${_h['failed_txn_24h']}',
        n(_h['failed_txn_24h']) < 5,
      ),
      (
        'Top-ups waiting for approval',
        '${_h['pending_deposits']}',
        n(_h['pending_deposits']) < 10,
      ),
      (
        'Failed or missed calls (24h)',
        '${_h['failed_calls_24h']} of ${_h['calls_24h']}',
        true,
      ),
    ];
    return MainSideLayout(
      main: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TileGrid(
            minTileWidth: 180,
            maxColumns: 4,
            gap: 18,
            allowedColumns: const [1, 2, 4],
            children: [
              StatCard(
                label: 'Online Now',
                value: groupDigits(n(_h['online_users'])),
                change: 'app users',
                icon: Icons.wifi_tethering_rounded,
                color: AppColors.success,
                background: AppColors.successSoft,
              ),
              StatCard(
                label: 'Messages (24h)',
                value: groupDigits(n(_h['messages_24h'])),
                change: 'sent in chats',
                icon: Icons.chat_bubble_outline_rounded,
                color: AppColors.brand,
                background: AppColors.brandSoft,
              ),
              StatCard(
                label: 'Calls (24h)',
                value: groupDigits(n(_h['calls_24h'])),
                change: 'voice and video',
                icon: Icons.call_outlined,
                color: AppColors.info,
                background: AppColors.infoSoft,
              ),
              StatCard(
                label: 'Web Sessions',
                value: groupDigits(n(_h['active_web_sessions'])),
                change: 'active web devices',
                icon: Icons.laptop_rounded,
                color: AppColors.warning,
                background: AppColors.warningSoft,
              ),
            ],
          ),
          const SizedBox(height: 18),
          AppCard(
            padding: 18,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: CardHeader(
                        title: 'Checks',
                        subtitle:
                            'Checked ${fmtDateTime(ts(_h['checked_at']))}',
                      ),
                    ),
                    OutlineButtonBox(
                      label: 'Run again',
                      icon: Icons.refresh_rounded,
                      onTap: _load,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                for (final c in checks)
                  _Row(
                    title: c.$1,
                    subtitle: c.$2,
                    trailing: StatusChip(
                      c.$3 ? 'OK' : 'Check',
                      kind: c.$3 ? ChipKind.success : ChipKind.warning,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      side: SideStack(
        children: [
          AppCard(
            padding: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CardHeader(
                  title: 'Database',
                  subtitle: 'Total ${_bytes(n(_h['db_size']))}',
                ),
                const SizedBox(height: 8),
                for (final t in asList(_h['tables']))
                  InfoLine(
                    str(t['name']),
                    '${groupDigits(n(t['rows']))} rows · ${_bytes(n(t['size']))}',
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          AppCard(
            padding: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CardHeader(title: 'File Storage'),
                const SizedBox(height: 8),
                for (final b in asList(_h['storage']))
                  InfoLine(
                    str(b['bucket']),
                    '${groupDigits(n(b['files']))} files · ${_bytes(n(b['size']))}',
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    required this.subtitle,
    required this.trailing,
  });
  final String title;
  final String subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          trailing,
        ],
      ),
    );
  }
}
