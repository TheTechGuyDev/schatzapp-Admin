import 'package:material_ui/material_ui.dart';

import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/money_repo.dart';
import '../../data/live/users_repo.dart' show Json, asList;
import '../../theme/app_colors.dart';
import '../../widgets/charts.dart';
import '../../widgets/kit.dart';
import '../../widgets/money.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';

/// Finance Overview (live). Company-wide figures come from
/// admin_finance_overview, which needs finance.view; every view is logged.
class FinanceLive extends StatefulWidget {
  const FinanceLive({super.key});

  @override
  State<FinanceLive> createState() => _FinanceLiveState();
}

const _ranges = {
  'Last 7 days': 7,
  'Last 30 days': 30,
  'Last 90 days': 90,
  'Last 12 months': 365,
};

class _FinanceLiveState extends State<FinanceLive> {
  String _range = 'Last 30 days';
  Json _d = {};
  bool _loading = true;
  String? _error;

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
      final d = await MoneyRepo.instance.finance(_ranges[_range] ?? 30);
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
    final d = _d;
    String m(String k) => d.isEmpty ? '—' : sfz(n(d[k]));
    final period = _range.toLowerCase();
    final daily = asList(d['daily']);
    final purchases = asList(d['purchases']);
    final net = n(d['adjust_credit']) - n(d['adjust_debit']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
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
        ),
        const SizedBox(height: 14),
        TileGrid(
          minTileWidth: 200,
          maxColumns: 4,
          gap: 18,
          allowedColumns: const [1, 2, 4],
          children: [
            StatCard(
              label: 'Schatz Held by Users',
              value: m('sfz_in_wallets'),
              change: '${d['wallets'] ?? '—'} wallets',
              icon: Icons.account_balance_wallet_outlined,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Unloaded Gift Cards',
              value: m('giftcard_liability'),
              change: 'still owed to card holders',
              icon: Icons.card_giftcard_rounded,
              color: AppColors.pink,
              background: AppColors.pinkSoft,
            ),
            StatCard(
              label: 'Deposits Credited',
              value: m('deposits_sfz'),
              change:
                  '${d['deposits_count'] ?? 0} top-ups · ${m('deposits_pending_sfz')} waiting',
              icon: Icons.add_card_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Fees Earned',
              value: m('fees'),
              change: period,
              icon: Icons.savings_outlined,
              color: AppColors.info,
              background: AppColors.infoSoft,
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
                  title: 'Money Flow, Last 14 Days',
                  subtitle:
                      'Deposits credited and Schatz transferred between users',
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 240,
                  child: _loading || daily.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : LineChart(
                          labels: [
                            for (final x in daily)
                              fmtDate(ts(x['day'])).substring(0, 6),
                          ],
                          series: [
                            ChartSeries(
                              name: 'Deposits',
                              values: [for (final x in daily) n(x['deposits'])],
                              color: AppColors.success,
                              fill: true,
                            ),
                            ChartSeries(
                              name: 'Transfers',
                              values: [
                                for (final x in daily) n(x['transfers']),
                              ],
                              color: AppColors.brand,
                            ),
                          ],
                        ),
                ),
                const SizedBox(height: 18),
                const CardHeader(title: 'Purchases'),
                const SizedBox(height: 8),
                if (purchases.isEmpty)
                  const Text(
                    'No purchases in this period.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textMuted,
                    ),
                  )
                else ...[
                  const TableHead(
                    cols: [
                      Col('Type', 30),
                      Col('Currency', 14),
                      Col('Successful', 14, align: TextAlign.right),
                      Col('Value', 22, align: TextAlign.right),
                      Col('Failed', 14, align: TextAlign.right),
                    ],
                  ),
                  for (final p in purchases)
                    TableLine(
                      cols: const [
                        Col('Type', 30),
                        Col('Currency', 14),
                        Col('Successful', 14, align: TextAlign.right),
                        Col('Value', 22, align: TextAlign.right),
                        Col('Failed', 14, align: TextAlign.right),
                      ],
                      cells: [
                        Text(
                          txnLabel('${p['type']}'),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          str(p['currency']),
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          '${p['count']}',
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          txnAmt(p),
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${p['failed']}',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 12,
                            color: n(p['failed']) > 0 ? AppColors.danger : null,
                          ),
                        ),
                      ],
                    ),
                ],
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
                    CardHeader(title: 'In This Period', subtitle: period),
                    const SizedBox(height: 8),
                    InfoLine('Transfers between users', m('transfers_sfz')),
                    InfoLine('Refunds by admins', m('adjust_credit')),
                    InfoLine('Corrections (debits)', m('adjust_debit')),
                    InfoLine('Net admin change', d.isEmpty ? '—' : sfz(net)),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const HelpCard(
                'Schatz held by users plus unloaded gift cards is what SchatzApp owes its users. It should match the money held for them.',
              ),
            ],
          ),
        ),
      ],
    );
  }
}
