import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/ops_repo.dart';
import '../../data/live/users_repo.dart' show Json, asJson, asList;
import '../../theme/app_colors.dart';
import '../../widgets/charts.dart';
import '../../widgets/file_pick.dart';
import '../../widgets/kit.dart';
import '../../widgets/live_kit.dart';
import '../../widgets/money.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;
import 'finance_live.dart';

/// Reports (live): downloadable reports plus the Super Admin / Finance views
/// (Finance Overview, Funds Flow & Reconciliation, Schatz Ecosystem,
/// Third-Party Providers). Company-wide figures are refused by the server for
/// other roles, and every view and export is logged.
class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  int _view = 0;
  static const _views = [
    'Reports',
    'Finance Overview',
    'Funds Flow & Reconciliation',
    'Schatz Ecosystem',
    'Third-Party Providers',
  ];

  @override
  Widget build(BuildContext context) {
    final fin = AdminSession.instance.can('finance.view');
    return PageBody(
      children: [
        UnderlineTabs(
          labels: fin ? _views : _views.take(1).toList(),
          selected: _view,
          onSelect: (i) => setState(() => _view = i),
        ),
        const SizedBox(height: 6),
        if (_view > 0) ...[
          const _RestrictedBanner(),
          const SizedBox(height: 14),
        ] else
          const SizedBox(height: 12),
        switch (_view) {
          1 => const FinanceLive(),
          2 || 3 || 4 => _FlowViews(view: _view),
          _ => const _Builder(),
        },
      ],
    );
  }
}

class _RestrictedBanner extends StatelessWidget {
  const _RestrictedBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Row(
        children: [
          Icon(Icons.lock_outline_rounded, size: 16, color: Color(0xFFB45309)),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Super Admin and Finance only. Company-wide figures are hidden from other roles by the server, and every view is logged.',
              style: TextStyle(fontSize: 12, color: Color(0xFF92400E)),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Report builder ──────────────────────────────────────────────────────────

const _reports = [
  (
    'users',
    'Users',
    'Every account with status, KYC, country and Schatz balance',
    Icons.people_alt_outlined,
    'users.view',
  ),
  (
    'transactions',
    'Transactions',
    'Ledger entries with type, status, amounts and provider references',
    Icons.swap_horiz_rounded,
    'transactions.view',
  ),
  (
    'deposits',
    'Deposits',
    'Bank transfer top-ups with both approvers',
    Icons.add_card_rounded,
    'deposits.view',
  ),
  (
    'kyc',
    'KYC reviews',
    'Submissions, decisions and rejection reasons',
    Icons.verified_user_outlined,
    'kyc.view',
  ),
  (
    'cases',
    'Complaints & disputes',
    'Cases with category, assignee and resolution',
    Icons.gavel_rounded,
    'disputes.view',
  ),
  (
    'tickets',
    'Support tickets',
    'Tickets with status, priority and response times',
    Icons.support_agent_rounded,
    'support.view',
  ),
  (
    'giftcards',
    'Schatz gift cards',
    'Cards sold and loaded (codes are never exported)',
    Icons.card_giftcard_rounded,
    'giftcards.view',
  ),
  (
    'adjustments',
    'Wallet adjustments',
    'Credits and debits with requester and approver',
    Icons.tune_rounded,
    'wallets.view',
  ),
  (
    'finance_monthly',
    'Monthly finance',
    'Deposits, transfers, fees and failures per month',
    Icons.insert_chart_outlined_rounded,
    'finance.view',
  ),
];

class _Builder extends StatefulWidget {
  const _Builder();

  @override
  State<_Builder> createState() => _BuilderState();
}

class _BuilderState extends State<_Builder> {
  String _range = 'Last 30 days';
  List<Json> _history = [];
  bool _busy = false;

  static const _ranges = {
    'Last 7 days': 7,
    'Last 30 days': 30,
    'Last 90 days': 90,
    'Last 12 months': 365,
    'All time': 0,
  };

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    try {
      final h = await OpsRepo.instance.exportHistory();
      if (mounted) setState(() => _history = h);
    } catch (_) {}
  }

  Future<void> _export(String kind, String label) async {
    if (!AdminSession.instance.can('reports.export')) {
      toast(context, 'Your role cannot export reports.');
      return;
    }
    final reason = await askReason(
      context,
      title: 'Export $label',
      message:
          'Downloads a CSV file for ${_range.toLowerCase()}. The export is recorded in the audit log.',
      confirm: 'Download',
    );
    if (reason == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final days = _ranges[_range] ?? 30;
      final to = DateTime.now();
      final from = days == 0
          ? DateTime(2000)
          : to.subtract(Duration(days: days));
      final rows = await OpsRepo.instance.export(kind, from, to, reason);
      if (rows.isEmpty) {
        if (mounted) toast(context, 'No records in this period');
      } else {
        downloadText(
          'schatzapp-$kind-${to.toIso8601String().substring(0, 10)}.csv',
          toCsv(rows),
        );
        if (mounted) toast(context, 'Downloaded ${rows.length} rows');
      }
      _loadHistory();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = AdminSession.instance;
    final allowed = [
      for (final r in _reports)
        if (s.can(r.$5)) r,
    ];
    return MainSideLayout(
      main: AppCard(
        padding: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: CardHeader(
                    title: 'Download a report',
                    subtitle: 'CSV files that open in Excel or Google Sheets',
                  ),
                ),
                FilterBox(
                  label: 'Period',
                  value: _range,
                  options: _ranges.keys.toList(),
                  onChanged: (x) => setState(() => _range = x),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            TileGrid(
              minTileWidth: 240,
              maxColumns: 3,
              gap: 14,
              children: [
                for (final r in allowed)
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _busy ? null : () => _export(r.$1, r.$2),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TintIcon(r.$4, AppColors.brand, size: 36),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  r.$2,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  r.$3,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.file_download_outlined,
                            size: 18,
                            color: AppColors.brand,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            if (allowed.isEmpty)
              const EmptyState(
                'Your role has no reports to download.',
                icon: Icons.lock_outline_rounded,
              ),
          ],
        ),
      ),
      side: SideStack(
        children: [
          ActivityCard(
            title: 'Recent Exports',
            viewAll: false,
            items: [
              for (final h in _history.take(8))
                Act(
                  Icons.file_download_outlined,
                  AppColors.brand,
                  str(h['description']),
                  ago(ts(h['at'])),
                  sub: str(h['admin'], ''),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Funds flow, ecosystem, providers ────────────────────────────────────────

class _FlowViews extends StatefulWidget {
  const _FlowViews({required this.view});
  final int view;

  @override
  State<_FlowViews> createState() => _FlowViewsState();
}

class _FlowViewsState extends State<_FlowViews> {
  String _range = 'Last 30 days';
  Json _d = {};
  bool _loading = true;
  String? _error;

  static const _ranges = {
    'Last 7 days': 7,
    'Last 30 days': 30,
    'Last 90 days': 90,
    'Last 12 months': 365,
    'All time': 0,
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await OpsRepo.instance.fundsFlow(_ranges[_range] ?? 30);
      if (mounted) {
        setState(() {
          _d = d;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendlyError(e);
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return AppCard(
        child: EmptyState(_error!, icon: Icons.lock_outline_rounded),
      );
    }
    final header = Row(
      children: [
        const Spacer(),
        FilterBox(
          label: 'Period',
          value: _range,
          options: _ranges.keys.toList(),
          onChanged: (x) {
            setState(() => _range = x);
            _load();
          },
        ),
        const SizedBox(width: 10),
        OutlineButtonBox(
          label: 'Refresh',
          icon: Icons.refresh_rounded,
          onTap: _load,
        ),
      ],
    );
    if (_loading && _d.isEmpty) {
      return const AppCard(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        const SizedBox(height: 14),
        switch (widget.view) {
          2 => _flow(),
          3 => _ecosystem(),
          _ => _providers(),
        },
      ],
    );
  }

  Widget _flow() {
    final mi = asJson(_d['money_in']);
    final it = asJson(_d['internal']);
    final sv = asJson(_d['services']);
    final rf = asJson(_d['refunds']);
    final rc = asJson(_d['reconciliation']);
    final daily = asList(_d['daily']);
    final issued = n(rc['deposits_all_time']) + n(rc['admin_net_all_time']);
    final held = n(rc['held_in_wallets']) + n(rc['unloaded_giftcards']);
    final spent = n(rc['services_charged_all_time']) + n(rc['fees_all_time']);
    final gap = issued - held - spent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TileGrid(
          minTileWidth: 200,
          maxColumns: 4,
          gap: 18,
          allowedColumns: const [1, 2, 4],
          children: [
            StatCard(
              label: 'Real Money In',
              value: sfz(n(mi['credited_sfz'])),
              change: '${mi['credited_count']} confirmed top-ups',
              icon: Icons.south_west_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Moved Between Users',
              value: sfz(n(it['transfers_sfz'])),
              change: 'not new money · ${it['transfers_count']} transfers',
              icon: Icons.swap_horiz_rounded,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Paid to Providers',
              value: sfz(n(sv['sfz_charged'])),
              change: '${sv['success']} successful purchases',
              icon: Icons.north_east_rounded,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
            StatCard(
              label: 'Refunds & Failures',
              value: '${n(rf['auto_refunded']).toInt()}',
              change:
                  '${sfz(n(rf['auto_refunded_sfz']))} refunded automatically',
              icon: Icons.undo_rounded,
              color: AppColors.danger,
              background: AppColors.dangerSoft,
              positive: false,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(
          main: AppCard(
            padding: 18,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CardHeader(
                  title: 'Last 14 Days',
                  subtitle: 'Money in, Schatz moved between users and Schatz spent on services',
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 240,
                  child: LineChart(
                    labels: [
                      for (final x in daily)
                        fmtDate(ts(x['day'])).substring(0, 6),
                    ],
                    series: [
                      ChartSeries(
                        name: 'Money in',
                        values: [for (final x in daily) n(x['in'])],
                        color: AppColors.success,
                        fill: true,
                      ),
                      ChartSeries(
                        name: 'Between users',
                        values: [for (final x in daily) n(x['internal'])],
                        color: AppColors.brand,
                      ),
                      ChartSeries(
                        name: 'Services',
                        values: [for (final x in daily) n(x['services'])],
                        color: AppColors.info,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                const CardHeader(
                  title: 'Reconciliation (all time)',
                  subtitle: 'Schatz issued should equal Schatz still held plus Schatz spent',
                ),
                const SizedBox(height: 8),
                InfoLine(
                  'Issued: confirmed deposits',
                  sfz(n(rc['deposits_all_time'])),
                ),
                InfoLine(
                  'Issued: admin adjustments (net)',
                  sfz(n(rc['admin_net_all_time'])),
                ),
                InfoLine('Held: user wallets', sfz(n(rc['held_in_wallets']))),
                InfoLine(
                  'Held: unloaded gift cards',
                  sfz(n(rc['unloaded_giftcards'])),
                ),
                InfoLine(
                  'Spent: services (recorded)',
                  sfz(n(rc['services_charged_all_time'])),
                ),
                InfoLine('Spent: transfer fees', sfz(n(rc['fees_all_time']))),
                InfoLine(
                  'Difference',
                  sfz(gap),
                  valueWidget: Text(
                    sfz(gap),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: gap.abs() < 1
                          ? AppColors.success
                          : AppColors.danger,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  [
                    'A difference means Schatz entered or left wallets without a matching record.',
                    if (n(rc['services_missing_sfz']) > 0)
                      '${rc['services_missing_sfz']} successful purchases did not record their Schatz cost, so services are under-counted.',
                    'Top-ups credited before admin approval existed are included as deposits.',
                  ].join(' '),
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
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
                    CardHeader(
                      title: 'In This Period',
                      subtitle: _range.toLowerCase(),
                    ),
                    const SizedBox(height: 8),
                    InfoLine(
                      'Top-ups waiting',
                      '${mi['pending_count']} · ${sfz(n(mi['pending_sfz']))}',
                    ),
                    InfoLine('Top-ups rejected', '${mi['rejected_count']}'),
                    InfoLine('Transfer fees earned', sfz(n(it['fees_sfz']))),
                    InfoLine('Failed purchases', '${sv['failed']}'),
                    InfoLine('Pending purchases', '${sv['pending']}'),
                    InfoLine('Admin refunds', sfz(n(rf['admin_credits_sfz']))),
                    InfoLine(
                      'Admin corrections',
                      sfz(n(rf['admin_debits_sfz'])),
                    ),
                    InfoLine('Reversed entries', '${rf['reversed']}'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _ecosystem() {
    final mi = asJson(_d['money_in']);
    final it = asJson(_d['internal']);
    final sv = asJson(_d['services']);
    final rc = asJson(_d['reconciliation']);
    final steps = [
      (
        'Issued',
        'Schatz created from confirmed deposits',
        n(mi['credited_sfz']),
        AppColors.success,
        Icons.add_circle_outline,
      ),
      (
        'Gift cards sold',
        '${it['giftcards_sold_count']} Schatz gift cards bought',
        n(it['giftcards_sold_sfz']),
        AppColors.pink,
        Icons.card_giftcard_rounded,
      ),
      (
        'Gift cards loaded',
        '${it['giftcards_loaded_count']} cards loaded into wallets',
        n(it['giftcards_loaded_sfz']),
        AppColors.pink,
        Icons.redeem_rounded,
      ),
      (
        'Transferred',
        '${it['transfers_count']} transfers between users',
        n(it['transfers_sfz']),
        AppColors.brand,
        Icons.swap_horiz_rounded,
      ),
      (
        'Spent on services',
        '${sv['success']} airtime, data and gift card purchases',
        n(sv['sfz_charged']),
        AppColors.info,
        Icons.shopping_bag_outlined,
      ),
      (
        'Fees',
        'Kept by SchatzApp from transfers',
        n(it['fees_sfz']),
        AppColors.warning,
        Icons.savings_outlined,
      ),
    ];
    return MainSideLayout(
      main: AppCard(
        padding: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CardHeader(
              title: 'How Schatz Moved',
              subtitle: _range.toLowerCase(),
            ),
            const SizedBox(height: 12),
            for (final s in steps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    TintIcon(s.$5, s.$4, size: 38),
                    const SizedBox(width: 12),
                    Expanded(child: TwoLine(s.$1, s.$2)),
                    Text(
                      sfz(s.$3),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      side: SideStack(
        children: [
          DonutCard(
            title: 'Where Schatz Is Now',
            centerTop: compactNumber(
              n(rc['held_in_wallets']) + n(rc['unloaded_giftcards']),
            ),
            centerBottom: 'SFZ',
            items: [
              ('User wallets', n(rc['held_in_wallets']), AppColors.brand),
              (
                'Unloaded gift cards',
                n(rc['unloaded_giftcards']),
                AppColors.pink,
              ),
            ],
          ),
          const SizedBox(height: 18),
          const HelpCard(
            'Schatz is SchatzApp\'s internal currency. Only confirmed deposits bring in real money; transfers and gift cards only move Schatz between users.',
          ),
        ],
      ),
    );
  }

  Widget _providers() {
    final providers = asList(_d['providers']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in providers) ...[
          AppCard(
            padding: 18,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CardHeader(title: str(p['name']), subtitle: str(p['kind'])),
                const SizedBox(height: 12),
                TileGrid(
                  minTileWidth: 150,
                  maxColumns: 5,
                  gap: 12,
                  children: [
                    _Mini('Successful', '${p['success']}', AppColors.success),
                    _Mini('Failed', '${p['failed']}', AppColors.danger),
                    _Mini('Pending', '${p['pending']}', AppColors.warning),
                    _Mini('Schatz value', sfz(n(p['sfz'])), AppColors.brand),
                    _Mini(
                      'Provider balance',
                      p['name'] == 'Reloadly'
                          ? 'Not connected'
                          : 'Bank statement',
                      AppColors.grey,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const TableHead(
                  cols: [
                    Col('Reference', 24),
                    Col('Provider ref', 20),
                    Col('Type', 14),
                    Col('Amount', 14, align: TextAlign.right),
                    Col('Status', 12),
                    Col('When', 16),
                  ],
                ),
                for (final r in asList(p['recent']))
                  TableLine(
                    cols: const [
                      Col('Reference', 24),
                      Col('Provider ref', 20),
                      Col('Type', 14),
                      Col('Amount', 14, align: TextAlign.right),
                      Col('Status', 12),
                      Col('When', 16),
                    ],
                    cells: [
                      Text(
                        shortRef(str(r['reference'], '')),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                        ),
                      ),
                      Text(
                        str(r['provider_reference']),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                        ),
                      ),
                      Text(
                        txnLabel(str(r['type'], '')),
                        style: const TextStyle(fontSize: 12),
                      ),
                      Text(
                        amt(n(r['amount']), str(r['currency'], '')),
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 12),
                      ),
                      Tooltip(
                        message: str(r['failure'], ''),
                        child: StatusChip(
                          cap(str(r['status'])),
                          kind: statusChip(str(r['status'])),
                        ),
                      ),
                      Text(
                        ago(ts(r['at'])),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        const HelpCard(
          'Compare these references with the provider\'s own records to find discrepancies. Reloadly\'s live balance is not connected to the panel yet.',
        ),
      ],
    );
  }
}

class _Mini extends StatelessWidget {
  const _Mini(this.label, this.value, this.color);
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
