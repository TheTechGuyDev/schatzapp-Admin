import 'package:material_ui/material_ui.dart';

import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/money_repo.dart';
import '../../data/live/users_repo.dart' show Json, asJson;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/kit.dart';
import '../../widgets/money.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_profile_page.dart' show showTxnPanel;

/// Airtime & Data (live): orders paid with Schatz and delivered by Reloadly.
class AirtimePage extends StatefulWidget {
  const AirtimePage({super.key});

  @override
  State<AirtimePage> createState() => _AirtimePageState();
}

const _ranges = {
  'Last 7 days': 7,
  'Last 30 days': 30,
  'Last 90 days': 90,
  'All time': 0,
};

class _AirtimePageState extends State<AirtimePage> {
  List<Json> _all = [];
  bool _loading = true;
  String? _error;
  int _tab = 0;
  String _range = 'Last 30 days';
  String _q = '';
  int _page = 1;
  static const _perPage = 20;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final r = await MoneyRepo.instance.txns();
      if (mounted) {
        setState(() {
          _all = r
              .where((t) => t['type'] == 'airtime' || t['type'] == 'data')
              .toList();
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

  List<Json> get _inRange {
    final d = _ranges[_range] ?? 30;
    if (d == 0) return _all;
    final since = DateTime.now().subtract(Duration(days: d));
    return _all
        .where((t) => ts(t['created_at'])?.isAfter(since) ?? false)
        .toList();
  }

  String _network(Json t) =>
      str(asJson(t['metadata'])['operatorName'], 'Unknown network');

  double _schatz(Json t) {
    final m = asJson(t['metadata']);
    return m['schatzAmount'] == null ? 0 : n(m['schatzAmount']);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _inRange;
    double sales(String type) => rows
        .where((t) => t['type'] == type && t['status'] == 'success')
        .fold(0.0, (a, t) => a + _schatz(t));
    final ok = rows.where((t) => t['status'] == 'success').length;
    final failed = rows.where((t) => t['status'] == 'failed').length;
    final period = _range.toLowerCase();
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 185,
          maxColumns: 5,
          gap: 18,
          allowedColumns: const [1, 2, 3, 5],
          children: [
            StatCard(
              label: 'Airtime Sales',
              value: _loading ? '—' : sfz(sales('airtime')),
              change: period,
              icon: Icons.phone_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Data Sales',
              value: _loading ? '—' : sfz(sales('data')),
              change: period,
              icon: Icons.wifi_rounded,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Total Orders',
              value: _loading ? '—' : groupDigits(rows.length),
              change: period,
              icon: Icons.shopping_cart_outlined,
              color: AppColors.warning,
              background: AppColors.warningSoft,
            ),
            StatCard(
              label: 'Successful Orders',
              value: _loading ? '—' : groupDigits(ok),
              change: rows.isEmpty
                  ? '—'
                  : '${(ok / rows.length * 100).toStringAsFixed(1)}% success',
              icon: Icons.verified_rounded,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
            StatCard(
              label: 'Failed Orders',
              value: _loading ? '—' : groupDigits(failed),
              change: 'Schatz refunded automatically',
              icon: Icons.cancel_outlined,
              color: AppColors.danger,
              background: AppColors.dangerSoft,
              positive: false,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(main: _table(rows), side: _side(rows)),
      ],
    );
  }

  Widget _table(List<Json> inRange) {
    final q = _q.toLowerCase();
    final all = inRange.where((t) {
      final ok = switch (_tab) {
        1 => t['type'] == 'airtime',
        2 => t['type'] == 'data',
        3 => t['status'] == 'failed',
        _ => true,
      };
      if (!ok) return false;
      if (q.isEmpty) return true;
      final m = asJson(t['metadata']);
      return [
        t['reference'],
        t['user_name'],
        t['provider_reference'],
        m['recipientPhone'],
        m['operatorName'],
      ].any((v) => '${v ?? ''}'.toLowerCase().contains(q));
    }).toList();
    final last = (all.length / _perPage).ceil().clamp(1, 1 << 20);
    final page = _page.clamp(1, last);
    final rows = all.skip((page - 1) * _perPage).take(_perPage).toList();
    return TableCard(
      tabs: const ['All Orders', 'Airtime', 'Data', 'Failed'],
      tab: _tab,
      onTab: (i) => setState(() {
        _tab = i;
        _page = 1;
      }),
      toolbar: [
        OutlineButtonBox(
          label: 'Refresh',
          icon: Icons.refresh_rounded,
          onTap: _load,
        ),
      ],
      filters: [
        SearchBox(
          hint: 'Phone number, user, network or reference',
          width: 280,
          onChanged: (x) => setState(() {
            _q = x.trim();
            _page = 1;
          }),
        ),
        FilterBox(
          label: 'Date Range',
          value: _range,
          options: _ranges.keys.toList(),
          onChanged: (x) => setState(() {
            _range = x;
            _page = 1;
          }),
        ),
      ],
      checkbox: false,
      cols: const [
        Col('Reference', 14),
        Col('Type', 10),
        Col('Network', 14),
        Col('Phone number', 14),
        Col('Value', 12, align: TextAlign.right),
        Col('Schatz', 11, align: TextAlign.right),
        Col('Status', 10),
        Col('User', 15),
      ],
      onRowTap: (i) => showTxnPanel(context, rows[i]),
      rows: [
        for (final t in rows)
          [
            TwoLine(
              shortRef('${t['reference']}'),
              fmtDateTime(ts(t['created_at'])),
              bold: false,
            ),
            TintTag(
              t['type'] == 'data' ? 'Data' : 'Airtime',
              t['type'] == 'data' ? AppColors.brand : AppColors.success,
            ),
            Text(_network(t), style: const TextStyle(fontSize: 12)),
            Text(
              str(asJson(t['metadata'])['recipientPhone']),
              style: const TextStyle(fontSize: 12),
            ),
            Text(
              txnAmt(t),
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              _schatz(t) == 0 ? '—' : sfz(_schatz(t)),
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 12),
            ),
            StatusChip(
              cap('${t['status']}'),
              kind: statusChip('${t['status']}'),
            ),
            Row(
              children: [
                Avatar(name: str(t['user_name'], '?'), size: 24),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    str(t['user_name']),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ],
      ],
      narrowRow: (i) => NarrowRow(
        leading: TintIcon(
          rows[i]['type'] == 'data'
              ? Icons.wifi_rounded
              : Icons.phone_android_rounded,
          rows[i]['type'] == 'data' ? AppColors.brand : AppColors.success,
        ),
        title: '${_network(rows[i])} · ${txnAmt(rows[i])}',
        subtitle:
            '${str(asJson(rows[i]['metadata'])['recipientPhone'])} · ${str(rows[i]['user_name'])}',
        trailing: StatusChip(
          cap('${rows[i]['status']}'),
          kind: statusChip('${rows[i]['status']}'),
        ),
      ),
      empty: _loading ? 'Loading…' : (_error ?? 'No orders here.'),
      pageInfo: all.isEmpty
          ? 'No results'
          : 'Showing ${(page - 1) * _perPage + 1} to ${(page - 1) * _perPage + rows.length} of ${all.length} orders',
      lastPage: last,
      page: page,
      perPage: '$_perPage / page',
      onPage: (p) => setState(() => _page = p),
    );
  }

  Widget _side(List<Json> rows) {
    final nets = <String, double>{};
    for (final t in rows) {
      nets[_network(t)] = (nets[_network(t)] ?? 0) + 1;
    }
    final sorted = nets.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final fails = rows.where((t) => t['status'] == 'failed').take(5).toList();
    const colors = [
      AppColors.warning,
      AppColors.danger,
      AppColors.success,
      AppColors.info,
      AppColors.brand,
    ];
    return SideStack(
      children: [
        DonutCard(
          title: 'Orders by Network',
          centerTop: groupDigits(rows.length),
          centerBottom: 'orders',
          items: [
            for (final (i, e) in sorted.take(5).indexed)
              (e.key, e.value, colors[i % colors.length]),
          ],
        ),
        const SizedBox(height: 18),
        ActivityCard(
          title: 'Recent Failures',
          viewAll: false,
          items: [
            for (final t in fails)
              Act(
                Icons.error_outline_rounded,
                AppColors.danger,
                '${_network(t)} · ${txnAmt(t)}',
                ago(ts(t['created_at'])),
                sub: str(
                  asJson(t['metadata'])['failureMessage'],
                  str(t['user_name']),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        const HelpCard(
          'Failed orders refund the Schatz automatically. Tap an order to see the provider reference and the reason it failed.',
        ),
      ],
    );
  }
}
