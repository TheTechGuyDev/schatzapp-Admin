import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/audit_repo.dart';
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/kit.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/money.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// Audit Logs (live): every admin action with who, role, what, when, IP,
/// device, previous and new value, reason and related records. The log is
/// append-only and hash-chained; this page can only read it.
class AuditLogsPage extends StatefulWidget {
  const AuditLogsPage({super.key});

  @override
  State<AuditLogsPage> createState() => _AuditLogsPageState();
}

(IconData, Color) _look(AuditEntry l) {
  if (l.status == 'failed') return (Icons.gpp_bad_outlined, AppColors.danger);
  return switch (l.module) {
    'Security' => (Icons.shield_outlined, AppColors.info),
    'Roles & Permissions' => (
      Icons.admin_panel_settings_outlined,
      AppColors.brand,
    ),
    'Users' => (Icons.manage_accounts_outlined, AppColors.teal),
    'KYC Verification' => (Icons.verified_outlined, AppColors.success),
    'Wallets' || 'Transactions' || 'Deposits' => (
      Icons.account_balance_wallet_outlined,
      AppColors.warning,
    ),
    'Reports' || 'Finance' || 'Audit Logs' => (
      Icons.insert_chart_outlined_rounded,
      AppColors.info,
    ),
    'System' => (Icons.dns_outlined, AppColors.textSecondary),
    _ => (Icons.assignment_outlined, AppColors.brand),
  };
}

Color _moduleColor(int i) => const [
  AppColors.brand,
  AppColors.success,
  AppColors.info,
  AppColors.warning,
  AppColors.danger,
  AppColors.grey,
][i % 6];

ChipKind _statusKind(String s) => switch (s) {
  'success' => ChipKind.success,
  'pending' => ChipKind.warning,
  'info' => ChipKind.info,
  _ => ChipKind.danger,
};

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

const _monthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _stamp(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_monthNames[t.month - 1]} ${t.day}, ${t.year}\n'
      '$h:${two(t.minute)}:${two(t.second)} ${t.hour < 12 ? 'AM' : 'PM'}';
}

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  return '${d.inDays}d ago';
}

String _pretty(Object? v) {
  if (v == null) return '—';
  if (v is Map || v is List) {
    return const JsonEncoder.withIndent('  ').convert(v);
  }
  return '$v';
}

String _short(String? h) => h == null || h.length < 16
    ? (h ?? '—')
    : '${h.substring(0, 10)}…${h.substring(h.length - 8)}';

class _AuditLogsPageState extends State<AuditLogsPage> {
  final _repo = AuditRepo.instance;

  int _tab = 0;
  String _range = 'Last 30 days';
  String _module = 'All Modules';
  String _status = 'All Status';
  String _adminId = '';
  String _q = '';
  int _page = 1;
  static const _perPage = 20;
  Timer? _debounce;
  int _seq = 0;

  bool _loading = true;
  String? _error;
  AuditPage? _data;
  AuditStats? _stats;
  (bool, int, int?)? _chain;
  bool _verifying = false;

  static const _tabs = [
    ('all', 'All Logs'),
    ('admin', 'Admin Activities'),
    ('users', 'User Management'),
    ('money', 'Transactions'),
    ('security', 'Security'),
    ('system', 'System'),
  ];

  static const _ranges = {
    'Last 24 hours': 1,
    'Last 7 days': 7,
    'Last 30 days': 30,
    'Last 12 months': 365,
    'All time': 0,
  };

  int get _days => _ranges[_range] ?? 30;

  @override
  void initState() {
    super.initState();
    _load(stats: true);
    _verify();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<AuditPage> _fetch({int limit = _perPage, int offset = 0}) =>
      _repo.list(
        scope: _tabs[_tab].$1,
        module: _module == 'All Modules' ? null : _module,
        status: _status == 'All Status' ? null : _status.toLowerCase(),
        adminId: _adminId.isEmpty ? null : _adminId,
        from: _days == 0 ? null : DateTime.now().subtract(Duration(days: _days)),
        search: _q,
        limit: limit,
        offset: offset,
      );

  Future<void> _load({bool stats = false}) async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _fetch(offset: (_page - 1) * _perPage);
      final s = stats || _stats == null
          ? await _repo.stats(_days == 0 ? 36500 : _days)
          : _stats;
      if (!mounted || seq != _seq) return;
      setState(() {
        _data = page;
        _stats = s;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = friendlyError(e);
        _loading = false;
      });
    }
  }

  void _filter(VoidCallback change, {bool stats = false}) {
    setState(() {
      change();
      _page = 1;
    });
    _load(stats: stats);
  }

  void _reset() => _filter(() {
    _range = 'Last 30 days';
    _module = 'All Modules';
    _status = 'All Status';
    _adminId = '';
  }, stats: true);

  Future<void> _verify() async {
    setState(() => _verifying = true);
    try {
      final r = await _repo.verify();
      if (mounted) setState(() => _chain = r);
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
    if (mounted) setState(() => _verifying = false);
  }

  Future<void> _export() async {
    if (!AdminSession.instance.can('audit.export')) {
      toast(context, 'You do not have permission to export audit logs.');
      return;
    }
    final reason = await askReason(
      context,
      title: 'Export audit log',
      message:
          'Up to 1,000 entries matching the current filters are downloaded '
          'as a CSV file. The export itself is recorded in the log.',
      confirm: 'Export',
    );
    if (reason == null || !mounted) return;
    try {
      final first = await _fetch(limit: 200);
      final rows = [...first.rows];
      for (var off = 200; off < first.total && off < 1000; off += 200) {
        rows.addAll((await _fetch(limit: 200, offset: off)).rows);
      }
      String c(Object? v) => '"${'${v ?? ''}'.replaceAll('"', '""')}"';
      final csv = StringBuffer(
        'id,time_utc,admin,role,action,module,status,description,reason,'
        'old_value,new_value,target_user,target_ref,ip,device,hash\n',
      );
      for (final l in rows) {
        csv.writeln(
          [
            l.id,
            l.at.toUtc().toIso8601String(),
            l.adminName,
            l.adminRole,
            l.action,
            l.module,
            l.status,
            l.description,
            l.reason,
            l.oldValue == null ? '' : jsonEncode(l.oldValue),
            l.newValue == null ? '' : jsonEncode(l.newValue),
            l.targetUser,
            l.targetRef,
            l.ip,
            l.device,
            l.hash,
          ].map(c).join(','),
        );
      }
      await _repo.recordExport(
        '${_tabs[_tab].$2}; $_range; $_module; $_status; '
        'search="$_q"; reason: $reason',
        rows.length,
      );
      final blob = web.Blob(
        [csv.toString().toJS].toJS,
        web.BlobPropertyBag(type: 'text/csv'),
      );
      final url = web.URL.createObjectURL(blob);
      (web.HTMLAnchorElement()
            ..href = url
            ..download =
                'schatzapp-audit-'
                '${DateTime.now().toIso8601String().substring(0, 10)}.csv')
          .click();
      web.URL.revokeObjectURL(url);
      if (mounted) toast(context, 'Exported ${rows.length} entries');
      _load(stats: true);
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  Future<void> _open(AuditEntry row) async {
    var l = row;
    try {
      l = await _repo.get(row.id);
    } catch (_) {}
    if (!mounted) return;
    showSidePanel<void>(
      context,
      title: l.action,
      subtitle: _stamp(l.at).replaceAll('\n', ' · '),
      body: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              StatusChip(_cap(l.status), kind: _statusKind(l.status)),
              TintTag(l.module, _look(l).$2),
              const TintTag('Read-only record', AppColors.grey),
            ],
          ),
          const PanelSection('Who'),
          InfoLine('Administrator', l.adminName),
          InfoLine('Role', l.adminRole.isEmpty ? '—' : l.adminRole),
          InfoLine('IP address', l.ip.isEmpty ? '—' : l.ip),
          InfoLine('Device', l.device),
          const PanelSection('What'),
          InfoLine('Action', l.description.isEmpty ? l.action : l.description),
          InfoLine('Entry number', '#${l.id}'),
          if (l.reason != null && l.reason!.isNotEmpty)
            InfoLine('Reason', l.reason!),
          if (l.targetUser != null) InfoLine('Related account', l.targetUser!),
          if (l.targetRef != null) InfoLine('Related reference', l.targetRef!),
          if (l.oldValue != null || l.newValue != null) ...[
            const PanelSection('Change'),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _ValueBox(
                    'Previous value',
                    _pretty(l.oldValue),
                    AppColors.dangerSoft,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _ValueBox(
                    'New value',
                    _pretty(l.newValue),
                    AppColors.successSoft,
                  ),
                ),
              ],
            ),
          ],
          const PanelSection('Integrity'),
          InfoLine('Entry hash', _short(l.hash)),
          InfoLine('Previous hash', _short(l.prevHash)),
          const SizedBox(height: 6),
          const Text(
            'Each entry contains the hash of the one before it, so any edit '
            'or deletion breaks the chain. Nobody, including Super Admins, '
            'can change or delete audit entries.',
            style: TextStyle(fontSize: 11, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _stats;
    final change = s == null || s.periodPrev == 0
        ? 'in this period'
        : '${((s.period - s.periodPrev) / s.periodPrev * 100).abs().toStringAsFixed(1)}% '
              '${s.period >= s.periodPrev ? 'up' : 'down'} on previous';
    final period = _range.toLowerCase();
    String v(int? n) => n == null ? '—' : groupDigits(n);
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 200,
          maxColumns: 5,
          gap: 18,
          children: [
            StatCard(
              label: 'Total Logs',
              value: v(s?.total),
              change: '${v(s?.period)} $change',
              icon: Icons.assignment_outlined,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Admin Actions',
              value: v(s?.adminActions),
              change: period,
              icon: Icons.person_outline_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'User Changes',
              value: v(s?.userChanges),
              change: period,
              icon: Icons.manage_accounts_outlined,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
            StatCard(
              label: 'Security Events',
              value: v(s?.security),
              change: period,
              icon: Icons.shield_outlined,
              color: AppColors.warning,
              background: AppColors.warningSoft,
            ),
            StatCard(
              label: 'Failed Actions',
              value: v(s?.failed),
              change: period,
              icon: Icons.highlight_off_rounded,
              color: AppColors.danger,
              background: AppColors.dangerSoft,
              positive: false,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(main: _table(), side: _side()),
      ],
    );
  }

  Widget _table() {
    final rows = _loading ? const <AuditEntry>[] : (_data?.rows ?? []);
    final total = _data?.total ?? 0;
    final last = (total / _perPage).ceil().clamp(1, 1 << 30);
    final admins = _stats?.admins ?? const <(String, String)>[];
    final adminLabel = _adminId.isEmpty
        ? 'All Admins'
        : admins
                  .where((a) => a.$1 == _adminId)
                  .map((a) => a.$2)
                  .firstOrNull ??
              'All Admins';
    final from = (_page - 1) * _perPage;
    return TableCard(
      tabs: [for (final t in _tabs) t.$2],
      tab: _tab,
      onTab: (i) => _filter(() => _tab = i),
      toolbar: [
        OutlineButtonBox(
          label: 'Export',
          icon: Icons.file_download_outlined,
          onTap: _export,
        ),
        OutlineButtonBox(
          label: 'Refresh',
          icon: Icons.refresh_rounded,
          onTap: () => _load(stats: true),
        ),
      ],
      filters: [
        SearchBox(
          hint: 'Search action, admin, IP or reference',
          width: 260,
          onChanged: (q) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 400), () {
              if (mounted) _filter(() => _q = q.trim());
            });
          },
        ),
        FilterBox(
          label: 'Date Range',
          value: _range,
          options: _ranges.keys.toList(),
          onChanged: (x) => _filter(() => _range = x, stats: true),
        ),
        FilterBox(
          label: 'Admin',
          value: adminLabel,
          options: ['All Admins', for (final a in admins) a.$2],
          onChanged: (x) => _filter(
            () => _adminId =
                admins.where((a) => a.$2 == x).map((a) => a.$1).firstOrNull ??
                '',
          ),
        ),
        FilterBox(
          label: 'Module',
          value: _module,
          options: ['All Modules', ...?_stats?.modules],
          onChanged: (x) => _filter(() => _module = x),
        ),
        FilterBox(
          label: 'Status',
          value: _status,
          width: 140,
          options: const ['All Status', 'Success', 'Failed', 'Pending', 'Info'],
          onChanged: (x) => _filter(() => _status = x),
        ),
        OutlineButtonBox(
          label: 'Reset',
          icon: Icons.restart_alt_rounded,
          onTap: _reset,
        ),
      ],
      checkbox: false,
      cols: const [
        Col('Timestamp', 13),
        Col('Admin', 16),
        Col('Action', 17),
        Col('Module', 12),
        Col('Description', 20),
        Col('IP / Device', 12),
        Col('Status', 8),
      ],
      onRowTap: (i) => _open(rows[i]),
      rows: [
        for (final l in rows)
          [
            Text(_stamp(l.at), style: const TextStyle(fontSize: 11.5)),
            Row(
              children: [
                Avatar(name: l.adminName, size: 28),
                const SizedBox(width: 8),
                Expanded(
                  child: TwoLine(
                    l.adminName,
                    l.adminRole.isEmpty ? '—' : l.adminRole,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                TintIcon(_look(l).$1, _look(l).$2, size: 30),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l.action,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            TintTag(l.module, _look(l).$2),
            TwoLine(
              l.description.isEmpty ? '—' : l.description,
              l.reason == null || l.reason!.isEmpty ? '' : 'Reason: ${l.reason}',
              bold: false,
            ),
            TwoLine(l.ip.isEmpty ? '—' : l.ip, l.device, bold: false),
            StatusChip(_cap(l.status), kind: _statusKind(l.status)),
          ],
      ],
      narrowRow: (i) => NarrowRow(
        leading: TintIcon(_look(rows[i]).$1, _look(rows[i]).$2),
        title: rows[i].action,
        subtitle:
            '${rows[i].adminName} · ${_stamp(rows[i].at).replaceAll('\n', ' ')}',
        trailing: StatusChip(
          _cap(rows[i].status),
          kind: _statusKind(rows[i].status),
        ),
      ),
      empty: _loading
          ? 'Loading…'
          : (_error ?? 'No audit entries match these filters.'),
      footerNote:
          'Append-only and hash-chained. No one can edit or delete audit '
          'entries, including their own.',
      pageInfo: total == 0
          ? 'No entries'
          : 'Showing ${from + 1} to ${from + rows.length} of '
                '${groupDigits(total)} entries',
      lastPage: last,
      page: _page,
      perPage: '$_perPage / page',
      onPage: (p) {
        setState(() => _page = p);
        _load();
      },
    );
  }

  Widget _side() {
    final s = _stats;
    final statusTotal = (s?.byStatus ?? const <(String, int)>[]).fold<int>(
      0,
      (a, b) => a + b.$2,
    );
    final chain = _chain;
    final mods = s?.byModule ?? const <(String, int)>[];
    final top = mods.take(5).toList();
    final rest = mods.skip(5).fold<int>(0, (a, b) => a + b.$2);
    return SideStack(
      children: [
        AppCard(
          padding: 16,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const CardHeader(
                title: 'Log Integrity',
                subtitle: 'Recomputes every hash in the chain',
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TintIcon(
                    chain == null
                        ? Icons.link_rounded
                        : chain.$1
                        ? Icons.verified_rounded
                        : Icons.link_off_rounded,
                    chain == null
                        ? AppColors.brand
                        : chain.$1
                        ? AppColors.success
                        : AppColors.danger,
                    size: 40,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TwoLine(
                      _verifying
                          ? 'Checking…'
                          : chain == null
                          ? 'Not checked yet'
                          : chain.$1
                          ? 'Chain unbroken'
                          : 'Chain broken at entry #${chain.$3}',
                      chain == null
                          ? 'Confirms no entry was altered or removed'
                          : '${groupDigits(chain.$2)} entries checked',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              OutlineButtonBox(
                label: _verifying ? 'Checking…' : 'Verify now',
                icon: Icons.fact_check_outlined,
                onTap: _verifying ? null : _verify,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        DonutCard(
          title: 'Logs by Module',
          centerTop: groupDigits(s?.period ?? 0),
          centerBottom: _range.replaceAll('Last ', ''),
          items: [
            for (final (i, m) in top.indexed)
              (m.$1, m.$2.toDouble(), _moduleColor(i)),
            if (rest > 0) ('Others', rest.toDouble(), AppColors.grey),
          ],
        ),
        const SizedBox(height: 18),
        BarsCard(
          title: 'Logs by Status',
          items: [
            for (final b in s?.byStatus ?? const <(String, int)>[])
              (
                _cap(b.$1),
                statusTotal == 0 ? 0.0 : b.$2 / statusTotal,
                '${groupDigits(b.$2)} '
                    '(${statusTotal == 0 ? 0 : (b.$2 / statusTotal * 100).toStringAsFixed(1)}%)',
                switch (b.$1) {
                  'success' => AppColors.success,
                  'failed' => AppColors.danger,
                  'pending' => AppColors.warning,
                  _ => AppColors.info,
                },
              ),
          ],
        ),
        const SizedBox(height: 18),
        ActivityCard(
          title: 'Recent Critical Activities',
          viewAll: false,
          items: [
            for (final c in s?.critical ?? const <AuditEntry>[])
              Act(
                c.status == 'failed'
                    ? Icons.warning_amber_rounded
                    : Icons.shield_outlined,
                c.status == 'failed' ? AppColors.danger : AppColors.warning,
                c.action,
                _ago(c.at),
                sub: c.adminName,
              ),
          ],
        ),
      ],
    );
  }
}

class _ValueBox extends StatelessWidget {
  const _ValueBox(this.label, this.value, this.bg);

  final String label;
  final String value;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          SelectableText(
            value,
            style: const TextStyle(
              fontSize: 11.5,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
