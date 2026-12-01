import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/ops_repo.dart';
import '../../data/live/users_repo.dart' show Json, asJson, asList;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart';
import '../../widgets/kit.dart';
import '../../widgets/live_kit.dart' show DetailFrame;
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_profile_page.dart' show showTxnPanel;

/// Dashboard (live). Every block comes from admin_dashboard, which only
/// returns the parts the signed-in admin's role may see (money figures need
/// finance.view). Active users are measured by real activity in the app.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  Json _d = {};
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final d = await OpsRepo.instance.dashboard();
      if (mounted) {
        setState(() {
          _d = d;
          _error = null;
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
      return PageBody(
        children: [
          AppCard(
            child: Column(
              children: [
                EmptyState(_error!, icon: Icons.cloud_off_rounded),
                OutlineButtonBox(
                  label: 'Try again',
                  icon: Icons.refresh_rounded,
                  onTap: _load,
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ],
      );
    }
    if (_d.isEmpty) {
      return const PageBody(
        children: [
          AppCard(
            child: Padding(
              padding: EdgeInsets.all(60),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
        ],
      );
    }
    final hasTx = _d['transactions'] != null;
    return PageBody(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Live figures · updated ${fmtTime(DateTime.now())}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            OutlineButtonBox(
              label: _loading ? 'Refreshing…' : 'Refresh',
              icon: Icons.refresh_rounded,
              onTap: _loading ? null : _load,
            ),
          ],
        ),
        const SizedBox(height: 12),
        _Headline(d: _d),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, c) {
            final main = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasTx) ...[
                  ResponsiveRow(
                    flex: const [7, 4],
                    gap: 18,
                    breakAt: 900,
                    children: [
                      _TxChart(d: _d),
                      _Categories(d: _d),
                    ],
                  ),
                  const SizedBox(height: 18),
                  _Recent(d: _d),
                ] else
                  _Growth(d: _d),
              ],
            );
            final side = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _QuickActions(),
                const SizedBox(height: 18),
                _TopCountries(d: _d),
                const SizedBox(height: 18),
                _UsersRing(d: _d),
              ],
            );
            if (c.maxWidth < 960) {
              return Column(children: [main, const SizedBox(height: 18), side]);
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 49, child: main),
                const SizedBox(width: 18),
                Expanded(flex: 16, child: side),
              ],
            );
          },
        ),
        const SizedBox(height: 18),
        _UserStatistics(d: _d),
        const SizedBox(height: 18),
        ResponsiveRow(
          flex: const [5, 3, 4],
          breakAt: 960,
          gap: 18,
          children: [
            if (hasTx) _Growth(d: _d) else const SizedBox(),
            _Features(d: _d),
            _Attention(d: _d),
          ],
        ),
        const SizedBox(height: 18),
        if (AdminSession.instance.can('finance.view')) ...[
          const _MoneyFlow(),
          const SizedBox(height: 18),
        ],
        ResponsiveRow(
          flex: const [8, 4],
          gap: 18,
          breakAt: 960,
          children: [
            if (AdminSession.instance.can('finance.view'))
              const _Countries()
            else
              _CountriesBasic(d: _d),
            _Alerts(d: _d),
          ],
        ),
      ],
    );
  }
}

// ── Headline ────────────────────────────────────────────────────────────────

class _Headline extends StatelessWidget {
  const _Headline({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final u = asJson(d['users']);
    final t = d['transactions'] == null ? null : asJson(d['transactions']);
    final m = d['money'] == null ? null : asJson(d['money']);
    final a = asJson(d['attention']);
    final prev = n(u['new_prev_7d']);
    final growth = prev == 0
        ? '${groupDigits(n(u['new_7d']))} new this week'
        : '${((n(u['new_7d']) - prev) / prev * 100).toStringAsFixed(0)}% new vs last week';
    return TileGrid(
      minTileWidth: 185,
      maxColumns: 5,
      gap: 18,
      allowedColumns: const [1, 2, 3, 5],
      children: [
        StatCard(
          label: 'Total Users',
          value: groupDigits(n(u['total'])),
          change: growth,
          icon: Icons.people_alt_rounded,
          color: AppColors.brand,
          background: AppColors.brandSoft,
        ),
        StatCard(
          label: 'Active Today',
          value: groupDigits(n(u['dau'])),
          change:
              '${groupDigits(n(u['wau']))} this week · ${groupDigits(n(u['mau']))} this month',
          icon: Icons.bolt_rounded,
          color: AppColors.success,
          background: AppColors.successSoft,
        ),
        StatCard(
          label: 'Transactions Today',
          value: t == null ? '—' : groupDigits(n(t['today'])),
          change: t == null
              ? 'needs transactions access'
              : '${groupDigits(n(t['count_30d']))} in 30 days',
          icon: Icons.swap_horiz_rounded,
          color: AppColors.info,
          background: AppColors.infoSoft,
        ),
        StatCard(
          label: 'Schatz in Wallets',
          value: m == null ? '—' : sfz(n(m['sfz_in_wallets'])),
          change: m == null
              ? 'Finance only'
              : '${sfz(n(m['deposits_30d_sfz']))} deposited (30d)',
          icon: Icons.account_balance_wallet_outlined,
          color: AppColors.warning,
          background: AppColors.warningSoft,
        ),
        StatCard(
          label: 'Open Disputes',
          value: a['cases'] == null ? '—' : groupDigits(n(a['cases'])),
          change: a['tickets'] == null
              ? ''
              : '${groupDigits(n(a['tickets']))} open support tickets',
          icon: Icons.gavel_rounded,
          color: AppColors.danger,
          background: AppColors.dangerSoft,
          positive: false,
        ),
      ],
    );
  }
}

// ── Transactions ────────────────────────────────────────────────────────────

class _TxChart extends StatelessWidget {
  const _TxChart({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final daily = asList(asJson(d['transactions'])['daily']);
    return AppCard(
      padding: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CardHeader(
            title: 'Transaction Overview',
            subtitle:
                'Ledger entries per day and Schatz transferred, last 14 days',
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 230,
            child: LineChart(
              labels: [
                for (final x in daily) fmtDate(ts(x['day'])).substring(0, 6),
              ],
              series: [
                ChartSeries(
                  name: 'Transactions',
                  values: [for (final x in daily) n(x['count'])],
                  color: AppColors.brand,
                  fill: true,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Schatz transferred: ${sfz(daily.fold<double>(0, (a, x) => a + n(x['sfz'])))} in 14 days',
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _Categories extends StatelessWidget {
  const _Categories({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final c = asJson(asJson(d['transactions'])['by_category']);
    final total = c.values.fold<double>(0, (a, v) => a + n(v));
    const colors = [
      AppColors.brand,
      AppColors.info,
      AppColors.pink,
      AppColors.warning,
    ];
    return DonutCard(
      title: 'Volume by Category',
      subtitle: 'Last 30 days',
      centerTop: groupDigits(total),
      centerBottom: 'entries',
      items: [
        for (final (i, e) in c.entries.indexed)
          (e.key, n(e.value), colors[i % colors.length]),
      ],
    );
  }
}

class _Recent extends StatelessWidget {
  const _Recent({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final rows = asList(asJson(d['transactions'])['recent']);
    const cols = [
      Col('Reference', 16),
      Col('User', 22),
      Col('Type', 20),
      Col('Amount', 16, align: TextAlign.right),
      Col('Status', 12),
      Col('When', 14),
    ];
    return AppCard(
      padding: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardHeader(
            title: 'Recent Transactions',
            trailing: LinkText(
              'View all',
              onTap: () => context.go('/transactions'),
            ),
          ),
          const SizedBox(height: 12),
          if (rows.isEmpty)
            const EmptyState(
              'No transactions yet.',
              icon: Icons.receipt_long_outlined,
            )
          else ...[
            const TableHead(cols: cols),
            for (final t in rows)
              TableLine(
                cols: cols,
                onTap: () => showTxnPanel(context, t),
                cells: [
                  Text(
                    shortRef('${t['reference']}'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                  Row(
                    children: [
                      Avatar(name: str(t['user_name'], '?'), size: 24),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          str(t['user_name']),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      TintIcon(
                        txnLook('${t['type']}').$1,
                        txnLook('${t['type']}').$2,
                        size: 26,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          txnLabel('${t['type']}'),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${txnIsOut('${t['type']}') ? '-' : '+'}${txnAmt(t)}',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: txnIsOut('${t['type']}')
                          ? AppColors.text
                          : AppColors.success,
                    ),
                  ),
                  StatusChip(
                    cap('${t['status']}'),
                    kind: statusChip('${t['status']}'),
                  ),
                  Text(
                    ago(ts(t['created_at'])),
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

// ── Side column ─────────────────────────────────────────────────────────────

class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    final s = AdminSession.instance;
    final actions = [
      (
        Icons.verified_user_rounded,
        'Review KYC',
        AppColors.success,
        AppColors.successSoft,
        '/kyc',
        'kyc.view',
      ),
      (
        Icons.add_card_rounded,
        'Deposits',
        AppColors.info,
        AppColors.infoSoft,
        '/deposits',
        'deposits.view',
      ),
      (
        Icons.support_agent_rounded,
        'Tickets',
        AppColors.brand,
        AppColors.brandSoft,
        '/support',
        'support.view',
      ),
      (
        Icons.campaign_rounded,
        'Notify',
        AppColors.warning,
        AppColors.warningSoft,
        '/notifications',
        'notifications.view',
      ),
      (
        Icons.upload_rounded,
        'Reports',
        AppColors.info,
        AppColors.infoSoft,
        '/reports',
        'reports.view',
      ),
      (
        Icons.description_rounded,
        'Audit Logs',
        AppColors.brand,
        AppColors.brandSoft,
        '/audit-logs',
        'audit.view',
      ),
    ].where((a) => s.can(a.$6)).toList();
    return AppCard(
      padding: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CardHeader(title: 'Quick Actions'),
          const SizedBox(height: 14),
          TileGrid(
            minTileWidth: 60,
            maxColumns: 3,
            gap: 8,
            children: [
              for (final a in actions)
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => context.go(a.$5),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: a.$4,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(a.$1, size: 20, color: a.$3),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          a.$2,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TopCountries extends StatelessWidget {
  const _TopCountries({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final c = asList(d['countries']);
    final total = c.fold<double>(0, (a, x) => a + n(x['users']));
    return BarsCard(
      title: 'Top Countries',
      subtitle: 'By phone number',
      items: [
        for (final x in c.take(5))
          (
            str(x['name']),
            total == 0 ? 0.0 : n(x['users']) / total,
            groupDigits(n(x['users'])),
            AppColors.brand,
          ),
      ],
    );
  }
}

class _UsersRing extends StatelessWidget {
  const _UsersRing({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final u = asJson(d['users']);
    final total = n(u['total']);
    return DonutCard(
      title: 'Users Overview',
      centerTop: total == 0
          ? '0%'
          : '${(n(u['active_30d']) / total * 100).round()}%',
      centerBottom: 'active (30d)',
      items: [
        ('Active', n(u['active_30d']), AppColors.success),
        ('Inactive', n(u['inactive']), AppColors.grey),
        ('Restricted', n(u['restricted']), AppColors.warning),
        ('Suspended', n(u['suspended']), AppColors.pink),
        ('Blocked', n(u['blocked']), AppColors.danger),
      ],
    );
  }
}

// ── User statistics ─────────────────────────────────────────────────────────

class _UserStatistics extends StatelessWidget {
  const _UserStatistics({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final u = asJson(d['users']);
    final items = [
      ('Registered', u['total'], Icons.people_alt_outlined, AppColors.brand),
      ('Active (30d)', u['active_30d'], Icons.bolt_rounded, AppColors.success),
      ('Daily active', u['dau'], Icons.today_rounded, AppColors.success),
      ('Weekly active', u['wau'], Icons.date_range_rounded, AppColors.info),
      (
        'Monthly active',
        u['mau'],
        Icons.calendar_month_rounded,
        AppColors.info,
      ),
      ('Inactive', u['inactive'], Icons.bedtime_outlined, AppColors.grey),
      (
        'Suspended',
        u['suspended'],
        Icons.pause_circle_outline_rounded,
        AppColors.pink,
      ),
      (
        'Restricted',
        u['restricted'],
        Icons.lock_outline_rounded,
        AppColors.warning,
      ),
      ('Blocked', u['blocked'], Icons.block_rounded, AppColors.danger),
      (
        'Deleted',
        u['deleted'],
        Icons.person_remove_outlined,
        AppColors.textSecondary,
      ),
    ];
    return AppCard(
      padding: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CardHeader(
            title: 'User Statistics',
            subtitle: 'Active = used the app (messages, calls, stories, wallet or app open), not just registered',
          ),
          const SizedBox(height: 14),
          TileGrid(
            minTileWidth: 150,
            maxColumns: 5,
            gap: 12,
            children: [
              for (final i in items)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      TintIcon(i.$3, i.$4, size: 34),
                      const SizedBox(width: 10),
                      Expanded(child: TwoLine(groupDigits(n(i.$2)), i.$1)),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Growth extends StatelessWidget {
  const _Growth({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final g = asList(d['growth']);
    return AppCard(
      padding: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CardHeader(
            title: 'User Growth & Activity',
            subtitle: 'Last 30 days',
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 250,
            child: LineChart(
              labels: [
                for (final x in g) fmtDate(ts(x['day'])).substring(0, 6),
              ],
              series: [
                ChartSeries(
                  name: 'Daily active users',
                  values: [for (final x in g) n(x['active'])],
                  color: AppColors.brand,
                  fill: true,
                ),
                ChartSeries(
                  name: 'New sign-ups',
                  values: [for (final x in g) n(x['signups'])],
                  color: AppColors.success,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Features extends StatelessWidget {
  const _Features({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final f = asJson(d['features']);
    final base = n(f['active_7d']) == 0 ? 1 : n(f['active_7d']);
    final items = [
      ('Chats', f['messages'], AppColors.brand),
      ('Stories', f['stories'], AppColors.pink),
      ('Calls', f['calls'], AppColors.info),
      ('Wallet', f['wallet'], AppColors.warning),
      ('Gift cards', f['giftcards'], AppColors.success),
      ('Airtime & data', f['airtime'], AppColors.teal),
    ];
    return BarsCard(
      title: 'Feature Usage',
      subtitle:
          'Share of ${groupDigits(n(f['active_7d']))} active users, last 7 days',
      items: [
        for (final i in items)
          (
            (i.$1),
            (n(i.$2) / base).clamp(0.0, 1.0),
            '${(n(i.$2) / base * 100).round()}%',
            i.$3,
          ),
      ],
    );
  }
}

class _Attention extends StatelessWidget {
  const _Attention({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final a = asJson(d['attention']);
    final items = [
      (
        'kyc',
        'KYC submissions to review',
        Icons.verified_user_outlined,
        '/kyc',
        AppColors.success,
      ),
      (
        'deposits',
        'Top-ups waiting for approval',
        Icons.add_card_rounded,
        '/deposits',
        AppColors.info,
      ),
      (
        'approvals',
        'Super Admin approvals',
        Icons.how_to_reg_outlined,
        '/settings?tab=approvals',
        AppColors.danger,
      ),
      (
        'adjustments',
        'Wallet adjustments to approve',
        Icons.tune_rounded,
        '/wallets',
        AppColors.warning,
      ),
      (
        'cases',
        'Open disputes',
        Icons.gavel_rounded,
        '/disputes',
        AppColors.danger,
      ),
      (
        'tickets',
        'Open support tickets',
        Icons.support_agent_rounded,
        '/support',
        AppColors.brand,
      ),
      (
        'reports',
        'Reported messages',
        Icons.flag_outlined,
        '/moderation',
        AppColors.danger,
      ),
      (
        'names',
        'Name change requests',
        Icons.badge_outlined,
        '/requests',
        AppColors.warning,
      ),
      (
        'stuck',
        'Purchases stuck in pending',
        Icons.hourglass_bottom_rounded,
        '/transactions',
        AppColors.danger,
      ),
    ].where((i) => a.containsKey(i.$1)).toList();
    final open = items.where((i) => n(a[i.$1]) > 0).toList();
    return AppCard(
      padding: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CardHeader(
            title: 'Needs Attention',
            subtitle: 'Items waiting for an admin',
          ),
          const SizedBox(height: 10),
          if (open.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Column(
                  children: [
                    Icon(
                      Icons.task_alt_rounded,
                      color: AppColors.success,
                      size: 32,
                    ),
                    SizedBox(height: 8),
                    Text(
                      'All clear',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          for (final i in open)
            InkWell(
              onTap: () => context.go(i.$4),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    TintIcon(i.$3, i.$5, size: 32),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(i.$2, style: const TextStyle(fontSize: 12.5)),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: i.$5.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        groupDigits(n(a[i.$1])),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: i.$5,
                        ),
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// Compact Schatz amount, e.g. "SFZ 1.2M", "SFZ 328.1K".
String _sfzShort(num v) {
  final a = v.abs();
  String body;
  if (a >= 1000000000) {
    body = '${(v / 1000000000).toStringAsFixed(1)}B';
  } else if (a >= 1000000) {
    body = '${(v / 1000000).toStringAsFixed(1)}M';
  } else if (a >= 1000) {
    body = '${(v / 1000).toStringAsFixed(1)}K';
  } else {
    body = dec(v, 0);
  }
  return 'SFZ $body';
}

class _Countries extends StatefulWidget {
  const _Countries();

  @override
  State<_Countries> createState() => _CountriesState();
}

class _CountriesState extends State<_Countries> {
  String _q = '';
  bool _all = false;
  bool _loading = true;
  List<Json> _data = const [];
  static const _collapsed = 8;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await OpsRepo.instance.countryStats();
      if (mounted) setState(() { _data = d; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _open(Json c) {
    showDialog<void>(
      context: context,
      builder: (_) => _CountryDetail(code: str(c['code']), name: str(c['name'])),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = _data
        .where(
          (c) =>
              _q.isEmpty ||
              str(c['name']).toLowerCase().contains(_q.toLowerCase()),
        )
        .toList();
    final searching = _q.isNotEmpty;
    final rows = (searching || _all) ? all : all.take(_collapsed).toList();
    final hidden = all.length - rows.length;
    const cols = [
      Col('Country', 26),
      Col('Active', 13, align: TextAlign.right),
      Col('Inactive', 13, align: TextAlign.right),
      Col('Total', 12, align: TextAlign.right),
      Col('Balance', 24, align: TextAlign.right),
      Col('', 4, align: TextAlign.right),
    ];
    return AppCard(
      padding: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: CardHeader(
                  title: 'Users by Country',
                  subtitle: 'Ranked by active users · tap a country for details',
                ),
              ),
              SearchBox(
                hint: 'Search country',
                width: 200,
                onChanged: (q) => setState(() => _q = q.trim()),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            const TableHead(cols: cols),
            for (final c in rows)
              InkWell(
                onTap: () => _open(c),
                borderRadius: BorderRadius.circular(8),
                child: TableLine(
                  cols: cols,
                  cells: [
                    TwoLine(str(c['name']), str(c['dial'], '')),
                    Text(
                      groupDigits(n(c['active'])),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.success,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      groupDigits(n(c['inactive'])),
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    Text(
                      groupDigits(n(c['total'])),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      _sfzShort(n(c['balance'])),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.brand,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: AppColors.textSecondary,
                    ),
                  ],
                ),
              ),
            if (rows.isEmpty)
              const EmptyState(
                'No country matches.',
                icon: Icons.public_off_rounded,
              ),
            if (!searching && (hidden > 0 || _all)) ...[
              const SizedBox(height: 6),
              InkWell(
                onTap: () => setState(() => _all = !_all),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        _all ? 'Show less' : 'See more ($hidden)',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.brand,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        _all
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: AppColors.brand,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

// ── One country: funds flow + users ─────────────────────────────────────────
class _CountryDetail extends StatefulWidget {
  const _CountryDetail({required this.code, required this.name});
  final String code;
  final String name;

  @override
  State<_CountryDetail> createState() => _CountryDetailState();
}

class _CountryDetailState extends State<_CountryDetail> {
  bool _loading = true;
  Json _d = {};
  int _period = 0; // 0 month, 1 week, 2 day, 3 year
  String _uq = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await OpsRepo.instance.countryDetail(widget.code);
      if (mounted) setState(() { _d = d; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totals = asJson(_d['totals']);
    final prev = asJson(_d['prev_month']);
    final series = asList(
      _d[const ['monthly', 'weekly', 'daily', 'yearly'][_period]],
    );
    final allUsers = asList(_d['users']);
    final users = allUsers.where((u) {
      if (_uq.isEmpty) return true;
      final q = _uq.toLowerCase();
      return str(u['name']).toLowerCase().contains(q) ||
          str(u['phone']).toLowerCase().contains(q);
    }).toList();
    return DetailFrame(
      title: widget.name,
      subtitle: 'Funds flow and users',
      loading: _loading,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _tile('Balance held', _sfzShort(n(totals['balance'])), AppColors.brand),
            _tile('Total in', _sfzShort(n(totals['in'])), AppColors.success),
            _tile('Total out', _sfzShort(n(totals['out'])), AppColors.danger),
            _tile('Net', _sfzShort(n(totals['net'])), AppColors.text),
            _tile('Users', groupDigits(n(totals['users'])), AppColors.textSecondary),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Last month: in ${_sfzShort(n(prev['in']))} · out ${_sfzShort(n(prev['out']))}',
          style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Money in and out',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
            _seg('Month', 0),
            _seg('Week', 1),
            _seg('Day', 2),
          ],
        ),
        const SizedBox(height: 10),
        const TableHead(
          cols: [
            Col('Period', 40),
            Col('In', 30, align: TextAlign.right),
            Col('Out', 30, align: TextAlign.right),
          ],
        ),
        for (final s in series)
          if (n(s['in']) != 0 || n(s['out']) != 0)
            TableLine(
              cols: const [
                Col('Period', 40),
                Col('In', 30, align: TextAlign.right),
                Col('Out', 30, align: TextAlign.right),
              ],
              cells: [
                Text(str(s['period']), style: const TextStyle(fontSize: 12.5)),
                Text(
                  _sfzShort(n(s['in'])),
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 12.5, color: AppColors.success),
                ),
                Text(
                  _sfzShort(n(s['out'])),
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 12.5, color: AppColors.danger),
                ),
              ],
            ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: Text(
                'Users (${users.length})',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
            SearchBox(
              hint: 'Search name or phone',
              width: 220,
              onChanged: (q) => setState(() => _uq = q.trim()),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (final u in users)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Avatar(name: str(u['name'], '?'), size: 32),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        str(u['name'], 'Unnamed'),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        str(u['phone'], ''),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                TintTag(
                  u['active'] == true ? 'Active' : 'Inactive',
                  u['active'] == true
                      ? AppColors.success
                      : AppColors.grey,
                ),
                const SizedBox(width: 10),
                Text(
                  _sfzShort(n(u['balance'])),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.brand,
                  ),
                ),
              ],
            ),
          ),
        if (users.isEmpty && !_loading)
          EmptyState(
            _uq.isEmpty ? 'No users yet.' : 'No matching users.',
            icon: Icons.person_off_rounded,
          ),
      ],
    );
  }

  Widget _tile(String label, String value, Color color) => Container(
    width: 150,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.hover,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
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

  Widget _seg(String label, int i) {
    final on = _period == i;
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: InkWell(
        onTap: () => setState(() => _period = i),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: on ? AppColors.brand : AppColors.hover,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: on ? Colors.white : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

// ── Whole SchatzApp money flow ──────────────────────────────────────────────
class _MoneyFlow extends StatefulWidget {
  const _MoneyFlow();

  @override
  State<_MoneyFlow> createState() => _MoneyFlowState();
}

class _MoneyFlowState extends State<_MoneyFlow> {
  bool _loading = true;
  Json _d = {};
  int _period = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await OpsRepo.instance.moneyFlow();
      if (mounted) setState(() { _d = d; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totals = asJson(_d['totals']);
    final series = asList(
      _d[const ['monthly', 'weekly', 'daily', 'yearly'][_period]],
    );
    return AppCard(
      padding: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CardHeader(
            title: 'SchatzApp Money Flow',
            subtitle: 'All funds in and out across the app',
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _tile('Total in', _sfzShort(n(totals['in'])), AppColors.success),
                _tile('Total out', _sfzShort(n(totals['out'])), AppColors.danger),
                _tile('Net', _sfzShort(n(totals['net'])), AppColors.text),
                _tile('Held balance', _sfzShort(n(totals['balance'])), AppColors.brand),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'In and out over time',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                ),
                _seg('Month', 0),
                _seg('Week', 1),
                _seg('Day', 2),
                _seg('Year', 3),
              ],
            ),
            const SizedBox(height: 10),
            const TableHead(
              cols: [
                Col('Period', 40),
                Col('In', 30, align: TextAlign.right),
                Col('Out', 30, align: TextAlign.right),
              ],
            ),
            for (final s in series)
              if (n(s['in']) != 0 || n(s['out']) != 0)
                TableLine(
                  cols: const [
                    Col('Period', 40),
                    Col('In', 30, align: TextAlign.right),
                    Col('Out', 30, align: TextAlign.right),
                  ],
                  cells: [
                    Text(str(s['period']), style: const TextStyle(fontSize: 12.5)),
                    Text(
                      _sfzShort(n(s['in'])),
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12.5, color: AppColors.success),
                    ),
                    Text(
                      _sfzShort(n(s['out'])),
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12.5, color: AppColors.danger),
                    ),
                  ],
                ),
          ],
        ],
      ),
    );
  }

  Widget _tile(String label, String value, Color color) => Container(
    width: 160,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.hover,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: color),
        ),
      ],
    ),
  );

  Widget _seg(String label, int i) {
    final on = _period == i;
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: InkWell(
        onTap: () => setState(() => _period = i),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: on ? AppColors.brand : AppColors.hover,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: on ? Colors.white : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
// Country table for roles without finance.view: counts only, no balances.
class _CountriesBasic extends StatefulWidget {
  const _CountriesBasic({required this.d});
  final Json d;

  @override
  State<_CountriesBasic> createState() => _CountriesBasicState();
}

class _CountriesBasicState extends State<_CountriesBasic> {
  String _q = '';
  bool _all = false;
  static const _collapsed = 8;

  @override
  Widget build(BuildContext context) {
    final all = asList(widget.d['countries'])
        .where(
          (c) =>
              _q.isEmpty ||
              str(c['name']).toLowerCase().contains(_q.toLowerCase()),
        )
        .toList();
    final searching = _q.isNotEmpty;
    final rows = (searching || _all) ? all : all.take(_collapsed).toList();
    final hidden = all.length - rows.length;
    const cols = [
      Col('Country', 28),
      Col('Users', 14, align: TextAlign.right),
      Col('Active', 14, align: TextAlign.right),
      Col('Inactive', 14, align: TextAlign.right),
      Col('Restricted', 14, align: TextAlign.right),
      Col('New (30d)', 16, align: TextAlign.right),
    ];
    return AppCard(
      padding: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: CardHeader(
                  title: 'Users by Country',
                  subtitle: 'Matched from phone numbers',
                ),
              ),
              SearchBox(
                hint: 'Search country',
                width: 200,
                onChanged: (q) => setState(() => _q = q.trim()),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const TableHead(cols: cols),
          for (final c in rows)
            TableLine(
              cols: cols,
              cells: [
                TwoLine(str(c['name']), str(c['dial'], '')),
                Text(
                  groupDigits(n(c['users'])),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  groupDigits(n(c['active'])),
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 12.5, color: AppColors.success),
                ),
                Text(
                  groupDigits(n(c['inactive'])),
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 12.5),
                ),
                Text(
                  groupDigits(n(c['restricted'])),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: n(c['restricted']) > 0 ? AppColors.warning : null,
                  ),
                ),
                Text(
                  groupDigits(n(c['new_30d'])),
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ],
            ),
          if (rows.isEmpty)
            const EmptyState(
              'No country matches.',
              icon: Icons.public_off_rounded,
            ),
          if (!searching && (hidden > 0 || _all)) ...[
            const SizedBox(height: 6),
            InkWell(
              onTap: () => setState(() => _all = !_all),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _all ? 'Show less' : 'See more ($hidden)',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.brand,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _all
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: AppColors.brand,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Alerts extends StatelessWidget {
  const _Alerts({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    if (d['alerts'] == null) {
      return const HelpCard(
        'Security alerts are shown to roles that can view the audit log.',
      );
    }
    final a = asList(d['alerts']);
    return ActivityCard(
      title: 'Recent Alerts',
      viewAll: false,
      items: [
        for (final x in a)
          Act(
            x['status'] == 'failed'
                ? Icons.error_outline_rounded
                : Icons.shield_outlined,
            x['status'] == 'failed' ? AppColors.danger : AppColors.warning,
            str(x['action']),
            ago(ts(x['at'])),
            sub: '${str(x['admin'], 'System')} · ${str(x['description'], '')}',
          ),
      ],
    );
  }
}
