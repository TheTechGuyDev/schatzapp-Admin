import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/money_repo.dart';
import '../../data/live/users_repo.dart' show Json, asList;
import '../../data/money_kind.dart' show MoneyKind, MoneyKindX;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/kit.dart';
import '../../widgets/money.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_profile_page.dart' show showTxnPanel;

/// Transactions (live): every ledger entry from wallet_transactions.
class TransactionsPage extends StatefulWidget {
  const TransactionsPage({super.key});

  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

const _tabs = [
  ('All', null),
  ('Successful', 'success'),
  ('Pending', 'pending'),
  ('Failed', 'failed'),
  ('Reversed', 'reversed'),
];

const _types = {
  'All Types': <String>[],
  'Transfers': [
    'send_money_out',
    'send_money_in',
    'schatz_transfer_out',
    'schatz_transfer_in',
  ],
  'Airtime & data': ['airtime', 'data'],
  'Gift cards': ['giftcard_purchase', 'giftcard_received', 'schatz_purchase'],
  'Top-ups': ['topup'],
  'Refunds & adjustments': ['refund', 'adjustment'],
};

const _ranges = {
  'Last 7 days': 7,
  'Last 30 days': 30,
  'Last 90 days': 90,
  'All time': 0,
};

class _TransactionsPageState extends State<TransactionsPage> {
  int _tab = 0;
  int _page = 1;
  static const _perPage = 20;
  String _type = 'All Types';
  String _money = 'All Money';
  String _range = 'Last 30 days';
  String _q = '';

  List<Json> _all = [];
  Json _stats = {};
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
      final r = await Future.wait([
        MoneyRepo.instance.txns(),
        MoneyRepo.instance.txnStats(30),
      ]);
      if (!mounted) return;
      setState(() {
        _all = r[0] as List<Json>;
        _stats = r[1] as Json;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(e);
        _loading = false;
      });
    }
  }

  List<Json> get _rows {
    final days = _ranges[_range] ?? 30;
    final since = days == 0
        ? null
        : DateTime.now().subtract(Duration(days: days));
    final types = _types[_type] ?? const [];
    final q = _q.toLowerCase();
    return _all.where((t) {
      final st = _tabs[_tab].$2;
      if (st != null && t['status'] != st) return false;
      if (types.isNotEmpty && !types.contains(t['type'])) return false;
      if (_money != 'All Money' && txnKind('${t['type']}').label != _money) {
        return false;
      }
      if (since != null && !(ts(t['created_at'])?.isAfter(since) ?? false)) {
        return false;
      }
      if (q.isNotEmpty &&
          ![
            t['reference'],
            t['user_name'],
            t['user_email'],
            t['user_sfz'],
            t['counterparty_name'],
            t['provider_reference'],
            t['id'],
          ].any((v) => '${v ?? ''}'.toLowerCase().contains(q))) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    int v(String k) => (_stats[k] as num?)?.toInt() ?? 0;
    final count = v('count');
    final prev = v('count_prev');
    final rate = count == 0 ? 0 : v('success') / count * 100;
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 220,
          maxColumns: 4,
          gap: 18,
          allowedColumns: const [1, 2, 4],
          children: [
            StatCard(
              label: 'Transfer Volume (30d)',
              value: _stats.isEmpty ? '—' : sfz(n(_stats['sfz_moved'])),
              change: 'fees earned ${sfz(n(_stats['fees']))}',
              icon: Icons.account_balance_wallet_outlined,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Transactions (30d)',
              value: _stats.isEmpty ? '—' : groupDigits(count),
              change: prev == 0
                  ? 'no earlier period'
                  : '${((count - prev) / prev * 100).toStringAsFixed(1)}% vs previous 30 days',
              icon: Icons.swap_horiz_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
              positive: count >= prev,
            ),
            StatCard(
              label: 'Successful',
              value: _stats.isEmpty ? '—' : groupDigits(v('success')),
              change: '${rate.toStringAsFixed(1)}% success rate',
              icon: Icons.check_circle_outline_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Failed',
              value: _stats.isEmpty ? '—' : groupDigits(v('failed')),
              change: '${v('pending')} pending now',
              icon: Icons.cancel_outlined,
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
    final all = _rows;
    final last = (all.length / _perPage).ceil().clamp(1, 1 << 20);
    final page = _page.clamp(1, last);
    final rows = all.skip((page - 1) * _perPage).take(_perPage).toList();
    void f(VoidCallback c) => setState(() {
      c();
      _page = 1;
    });
    return TableCard(
      tabs: [for (final t in _tabs) t.$1],
      tab: _tab,
      onTab: (i) => f(() => _tab = i),
      toolbar: [
        OutlineButtonBox(
          label: 'Trace',
          icon: Icons.account_tree_outlined,
          onTap: () => context.go('/transactions/trace'),
        ),
        OutlineButtonBox(
          label: 'Refresh',
          icon: Icons.refresh_rounded,
          onTap: _load,
        ),
      ],
      filters: [
        SearchBox(
          hint: 'Reference, user, SFZ no. or provider ref',
          width: 280,
          onChanged: (q) => f(() => _q = q.trim()),
        ),
        FilterBox(
          label: 'Type',
          value: _type,
          options: _types.keys.toList(),
          onChanged: (x) => f(() => _type = x),
        ),
        FilterBox(
          label: 'Money',
          value: _money,
          options: ['All Money', for (final k in MoneyKind.values) k.label],
          onChanged: (x) => f(() => _money = x),
        ),
        FilterBox(
          label: 'Date Range',
          value: _range,
          options: _ranges.keys.toList(),
          onChanged: (x) => f(() => _range = x),
        ),
      ],
      checkbox: false,
      cols: const [
        Col('Reference', 15),
        Col('User', 18),
        Col('Type', 18),
        Col('Amount', 13, align: TextAlign.right),
        Col('Status', 10),
        Col('Counterparty', 14),
        Col('Date & time', 12),
      ],
      onRowTap: (i) => showTxnPanel(context, rows[i]),
      rows: [
        for (final t in rows)
          [
            Text(
              shortRef('${t['reference']}'),
              style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace'),
            ),
            Row(
              children: [
                Avatar(name: str(t['user_name'], '?'), size: 28),
                const SizedBox(width: 8),
                Expanded(
                  child: TwoLine(str(t['user_name']), str(t['user_sfz'], '')),
                ),
              ],
            ),
            Row(
              children: [
                TintIcon(
                  txnLook('${t['type']}').$1,
                  txnLook('${t['type']}').$2,
                  size: 30,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TwoLine(
                    txnLabel('${t['type']}'),
                    txnKind('${t['type']}').label,
                    bold: true,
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
              str(t['counterparty_name']),
              style: const TextStyle(fontSize: 12),
            ),
            TwoLine(
              fmtDate(ts(t['created_at'])),
              fmtTime(ts(t['created_at'])),
              bold: false,
            ),
          ],
      ],
      narrowRow: (i) => NarrowRow(
        leading: TintIcon(
          txnLook('${rows[i]['type']}').$1,
          txnLook('${rows[i]['type']}').$2,
        ),
        title: '${txnLabel('${rows[i]['type']}')} · ${txnAmt(rows[i])}',
        subtitle:
            '${str(rows[i]['user_name'])} · ${fmtDateTime(ts(rows[i]['created_at']))}',
        trailing: StatusChip(
          cap('${rows[i]['status']}'),
          kind: statusChip('${rows[i]['status']}'),
        ),
      ),
      empty: _loading
          ? 'Loading…'
          : (_error ?? 'No transactions match these filters.'),
      pageInfo: all.isEmpty
          ? 'No results'
          : 'Showing ${(page - 1) * _perPage + 1} to ${(page - 1) * _perPage + rows.length} of ${groupDigits(all.length)} transactions',
      lastPage: last,
      page: page,
      perPage: '$_perPage / page',
      onPage: (p) => setState(() => _page = p),
    );
  }

  Widget _side() {
    final byType = asList(_stats['by_type']);
    final daily = asList(_stats['daily']);
    final total = byType.fold<double>(0, (a, b) => a + n(b['count']));
    final maxDay = daily.fold<double>(
      1,
      (a, b) => n(b['count']) > a ? n(b['count']) : a,
    );
    final colors = [
      AppColors.brand,
      AppColors.success,
      AppColors.info,
      AppColors.warning,
      AppColors.pink,
      AppColors.grey,
    ];
    return SideStack(
      children: [
        DonutCard(
          title: 'By Type (30d)',
          centerTop: groupDigits(total),
          centerBottom: 'entries',
          items: [
            for (final (i, b) in byType.take(6).indexed)
              (
                txnLabel('${b['type']}'),
                n(b['count']),
                colors[i % colors.length],
              ),
          ],
        ),
        const SizedBox(height: 18),
        BarsCard(
          title: 'Last 14 Days',
          subtitle: 'Entries per day (failed in brackets)',
          items: [
            for (final d in daily.reversed.take(7))
              (
                fmtDate(ts(d['day'])).substring(0, 6),
                n(d['count']) / maxDay,
                '${d['count']} (${d['failed']})',
                n(d['failed']) > 0 ? AppColors.warning : AppColors.brand,
              ),
          ],
        ),
        const SizedBox(height: 18),
        ActivityCard(
          title: 'Recent Activity',
          viewAll: false,
          items: [
            for (final t in _all.take(5))
              Act(
                txnLook('${t['type']}').$1,
                txnLook('${t['type']}').$2,
                '${txnLabel('${t['type']}')} · ${txnAmt(t)}',
                ago(ts(t['created_at'])),
                sub: str(t['user_name']),
              ),
          ],
        ),
      ],
    );
  }
}
