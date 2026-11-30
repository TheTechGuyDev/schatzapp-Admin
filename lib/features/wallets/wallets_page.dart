import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/money_repo.dart';
import '../../data/live/users_repo.dart';
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/kit.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_profile_page.dart' show showAdjustmentDialog;
import '../users/user_widgets.dart';

/// Wallets (live): balances, restrictions and the adjustment queue. An
/// adjustment only changes a balance after a second admin approves it.
class WalletsPage extends StatefulWidget {
  const WalletsPage({super.key});

  @override
  State<WalletsPage> createState() => _WalletsPageState();
}

const _tabs = [
  'All',
  'Restricted',
  'KYC pending',
  'PIN locked',
  'Negative local',
];

class _WalletsPageState extends State<WalletsPage> {
  int _tab = 0;
  int _page = 1;
  static const _perPage = 20;
  String _q = '';
  int _adjTab = 0;

  Json _d = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await MoneyRepo.instance.wallets();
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

  List<Json> get _rows {
    final q = _q.toLowerCase();
    return asList(_d['rows']).where((w) {
      final ok = switch (_tab) {
        1 =>
          (w['blocks'] as List? ?? []).isNotEmpty ||
              w['account_status'] != 'active',
        2 => w['kyc'] == 'pending',
        3 => w['pin_blocked'] == true,
        4 => n(w['local_balance']) < 0,
        _ => true,
      };
      if (!ok) return false;
      if (q.isEmpty) return true;
      return [
        w['name'],
        w['email'],
        w['phone'],
        w['sfz_no'],
        w['account_no'],
        w['user_id'],
      ].any((v) => '${v ?? ''}'.toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _decide(Json a, bool approve) async {
    final mine = a['requested_by'] == AdminSession.instance.userId;
    final r = await askReason(
      context,
      title: approve
          ? 'Approve adjustment'
          : mine
          ? 'Cancel your request'
          : 'Reject adjustment',
      message:
          '${cap(str(a['direction']))} of ${sfz(n(a['amount']))} for ${str(a['user_name'])}. '
          'Requested by ${str(a['requested_name'])}: "${str(a['reason'])}".',
      confirm: approve
          ? 'Approve and apply'
          : (mine ? 'Cancel request' : 'Reject'),
      danger: !approve,
    );
    if (r == null || !mounted) return;
    try {
      await MoneyRepo.instance.adjustDecide('${a['id']}', approve, r);
      if (mounted) {
        toast(context, approve ? 'Adjustment applied' : 'Request closed');
      }
      _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  void _open(Json w) {
    final blocks = [for (final b in (w['blocks'] as List? ?? [])) '$b'];
    showSidePanel<void>(
      context,
      title: str(w['name']),
      subtitle:
          '${str(w['sfz_no'])} · ${str(w['country'], str(w['country_code']))}',
      body: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          Text(
            sfz(n(w['sfz_balance'])),
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
          Text(
            'Local figure ${amt(n(w['local_balance']), str(w['currency'], ''))}',
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          const PanelSection('Wallet'),
          InfoLine('SFZ account no.', str(w['sfz_no'])),
          InfoLine('Top-up account no.', str(w['account_no'])),
          InfoLine('Wallet email', str(w['email'])),
          InfoLine('Wallet phone', str(w['phone'])),
          InfoLine('KYC', cap(str(w['kyc']).replaceAll('_', ' '))),
          InfoLine(
            'PIN',
            w['pin_set'] == true
                ? (w['pin_blocked'] == true ? 'Locked' : 'Set')
                : 'Not set',
          ),
          InfoLine('Opened', fmtDateTime(ts(w['created_at']))),
          InfoLine(
            'Last activity',
            w['last_txn_at'] == null
                ? 'None'
                : '${txnLabel(str(w['last_txn_type'], ''))} · ${ago(ts(w['last_txn_at']))}',
          ),
          const PanelSection('Restrictions'),
          InfoLine('Account', cap(str(w['account_status']))),
          InfoLine(
            'Blocked wallet actions',
            blocks.isEmpty
                ? 'None'
                : blocks.map((b) => walletBlockLabels[b] ?? b).join(', '),
          ),
        ],
      ),
      actions: (ctx) => [
        OutlineButtonBox(
          label: 'Open profile',
          icon: Icons.person_outline,
          onTap: () {
            Navigator.of(ctx).pop();
            context.go('/users/${w['user_id']}');
          },
        ),
        if (AdminSession.instance.can('wallets.adjust.request'))
          PrimaryButton(
            label: 'Request adjustment',
            icon: Icons.tune_rounded,
            onTap: () async {
              Navigator.of(ctx).pop();
              final u = userFromJson({
                'id': w['user_id'],
                'name': w['name'],
                'sfz_no': w['sfz_no'],
                'sfz_balance': w['sfz_balance'],
                'has_wallet': true,
                'status': w['account_status'],
              });
              final ok = await showAdjustmentDialog(context, u);
              if (ok && mounted) {
                toast(context, 'Adjustment sent for approval');
                _load();
              }
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = asJson(_d['stats']);
    String v(String k) => _d.isEmpty ? '—' : groupDigits(n(s[k]));
    final pending = asList(_d['adjustments'])
        .where((a) => a['status'] == 'pending')
        .length;
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 200,
          maxColumns: 4,
          gap: 18,
          allowedColumns: const [1, 2, 4],
          children: [
            StatCard(
              label: 'Schatz in Wallets',
              value: _d.isEmpty ? '—' : sfz(n(s['sfz_total'])),
              change: '${v('count')} wallets',
              icon: Icons.account_balance_wallet_outlined,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Restricted Wallets',
              value: v('restricted'),
              change: '${v('pin_blocked')} with PIN locked',
              icon: Icons.lock_outline_rounded,
              color: AppColors.warning,
              background: AppColors.warningSoft,
              positive: false,
            ),
            StatCard(
              label: 'KYC Verified',
              value: v('kyc_verified'),
              change: '${v('kyc_pending')} waiting for review',
              icon: Icons.verified_outlined,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Adjustments Waiting',
              value: _d.isEmpty ? '—' : '$pending',
              change: 'need a second admin',
              icon: Icons.tune_rounded,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(main: _table(), side: _side()),
        const SizedBox(height: 18),
        _adjustments(),
      ],
    );
  }

  Widget _table() {
    final all = _rows;
    final last = (all.length / _perPage).ceil().clamp(1, 1 << 20);
    final page = _page.clamp(1, last);
    final rows = all.skip((page - 1) * _perPage).take(_perPage).toList();
    return TableCard(
      tabs: _tabs,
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
          hint: 'Name, email, phone or account no.',
          width: 300,
          onChanged: (q) => setState(() {
            _q = q.trim();
            _page = 1;
          }),
        ),
      ],
      checkbox: false,
      cols: const [
        Col('User', 22),
        Col('SFZ no.', 14),
        Col('Balance', 15, align: TextAlign.right),
        Col('Local figure', 13, align: TextAlign.right),
        Col('KYC', 10),
        Col('Status', 12),
        Col('Last activity', 14),
      ],
      onRowTap: (i) => _open(rows[i]),
      rows: [
        for (final w in rows)
          [
            Row(
              children: [
                Avatar(name: str(w['name'], '?'), size: 30),
                const SizedBox(width: 8),
                Expanded(child: TwoLine(str(w['name']), str(w['email'], ''))),
              ],
            ),
            Text(
              str(w['sfz_no']),
              style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
            ),
            Text(
              sfz(n(w['sfz_balance'])),
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              amt(n(w['local_balance']), str(w['currency'], '')),
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12,
                color: n(w['local_balance']) < 0
                    ? AppColors.danger
                    : AppColors.textSecondary,
              ),
            ),
            DotChip(
              cap(str(w['kyc']).replaceAll('_', ' ')),
              kind: kycKind(cap(str(w['kyc']))),
            ),
            (w['blocks'] as List? ?? []).isNotEmpty
                ? const StatusChip('Restricted', kind: ChipKind.warning)
                : w['account_status'] != 'active'
                ? StatusChip(
                    cap(str(w['account_status'])),
                    kind: ChipKind.danger,
                  )
                : const StatusChip('Open', kind: ChipKind.success),
            Text(
              w['last_txn_at'] == null
                  ? 'No activity'
                  : ago(ts(w['last_txn_at'])),
              style: const TextStyle(fontSize: 12),
            ),
          ],
      ],
      narrowRow: (i) => NarrowRow(
        leading: Avatar(name: str(rows[i]['name'], '?'), size: 34),
        title: str(rows[i]['name']),
        subtitle:
            '${str(rows[i]['sfz_no'])} · ${sfz(n(rows[i]['sfz_balance']))}',
        trailing: DotChip(
          cap(str(rows[i]['kyc']).replaceAll('_', ' ')),
          kind: kycKind(cap(str(rows[i]['kyc']))),
        ),
      ),
      empty: _loading ? 'Loading…' : (_error ?? 'No wallets match.'),
      pageInfo: all.isEmpty
          ? 'No results'
          : 'Showing ${(page - 1) * _perPage + 1} to ${(page - 1) * _perPage + rows.length} of ${all.length} wallets',
      lastPage: last,
      page: page,
      perPage: '$_perPage / page',
      onPage: (p) => setState(() => _page = p),
    );
  }

  Widget _side() {
    final rows = asList(_d['rows']);
    final total = rows.fold<double>(0, (a, w) => a + n(w['sfz_balance']));
    final top = rows.take(5).toList();
    final rest = rows
        .skip(5)
        .fold<double>(0, (a, w) => a + n(w['sfz_balance']));
    const colors = [
      AppColors.brand,
      AppColors.success,
      AppColors.info,
      AppColors.warning,
      AppColors.pink,
    ];
    final s = asJson(_d['stats']);
    final count = n(s['count']) == 0 ? 1 : n(s['count']);
    return SideStack(
      children: [
        DonutCard(
          title: 'Where the Schatz Is',
          subtitle: 'Largest balances',
          centerTop: sfz(total).replaceAll('.00', ''),
          centerBottom: 'in wallets',
          items: [
            for (final (i, w) in top.indexed)
              (str(w['name']), n(w['sfz_balance']), colors[i % colors.length]),
            if (rest > 0) ('Everyone else', rest, AppColors.grey),
          ],
        ),
        const SizedBox(height: 18),
        BarsCard(
          title: 'KYC Status',
          items: [
            (
              'Verified',
              n(s['kyc_verified']) / count,
              groupDigits(n(s['kyc_verified'])),
              AppColors.success,
            ),
            (
              'Pending',
              n(s['kyc_pending']) / count,
              groupDigits(n(s['kyc_pending'])),
              AppColors.warning,
            ),
            (
              'Not verified',
              (n(s['count']) - n(s['kyc_verified']) - n(s['kyc_pending'])) /
                  count,
              groupDigits(
                n(s['count']) - n(s['kyc_verified']) - n(s['kyc_pending']),
              ),
              AppColors.grey,
            ),
          ],
        ),
        const SizedBox(height: 18),
        const HelpCard(
          'Balances can only change through the app or an approved adjustment. Wallet restrictions are enforced by the server, so the app cannot bypass them.',
        ),
      ],
    );
  }

  Widget _adjustments() {
    const tabs = ['Waiting', 'Approved', 'Rejected / cancelled'];
    final me = AdminSession.instance.userId;
    final canApprove = AdminSession.instance.can('wallets.adjust.approve');
    final rows = asList(_d['adjustments'])
        .where(
          (a) => switch (_adjTab) {
            0 => a['status'] == 'pending',
            1 => a['status'] == 'approved',
            _ => a['status'] == 'rejected' || a['status'] == 'cancelled',
          },
        )
        .toList();
    return TableCard(
      title: 'Adjustment Requests',
      subtitle:
          'Credits and debits wait here until a second admin approves them.',
      tabs: tabs,
      tab: _adjTab,
      onTab: (i) => setState(() => _adjTab = i),
      checkbox: false,
      cols: const [
        Col('User', 18),
        Col('Change', 14, align: TextAlign.right),
        Col('Reason', 24),
        Col('Requested by', 16),
        Col('Decision', 16),
        Col('Actions', 12, align: TextAlign.center),
      ],
      rows: [
        for (final a in rows)
          [
            TwoLine(str(a['user_name']), str(a['sfz_no'], '')),
            Text(
              '${a['direction'] == 'credit' ? '+' : '-'}${sfz(n(a['amount']))}',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: a['direction'] == 'credit'
                    ? AppColors.success
                    : AppColors.danger,
              ),
            ),
            TwoLine(
              str(a['reason']),
              a['related_ref'] == null ? '' : 'Ref ${a['related_ref']}',
              bold: false,
            ),
            TwoLine(
              str(a['requested_name']),
              fmtDateTime(ts(a['requested_at'])),
              bold: false,
            ),
            a['status'] == 'pending'
                ? const StatusChip('Waiting', kind: ChipKind.warning)
                : TwoLine(
                    '${cap(str(a['status']))} by ${str(a['decided_name'])}',
                    str(a['txn_reference'], fmtDateTime(ts(a['decided_at']))),
                    bold: false,
                  ),
            if (a['status'] != 'pending')
              const SizedBox()
            else if (a['requested_by'] == me)
              Center(child: LinkText('Cancel', onTap: () => _decide(a, false)))
            else if (canApprove)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SquareIconButton(
                    icon: Icons.check_rounded,
                    tooltip: 'Approve',
                    color: AppColors.success,
                    onTap: () => _decide(a, true),
                  ),
                  const SizedBox(width: 6),
                  SquareIconButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Reject',
                    color: AppColors.danger,
                    onTap: () => _decide(a, false),
                  ),
                ],
              )
            else
              const Center(
                child: Text('—', style: TextStyle(color: AppColors.textMuted)),
              ),
          ],
      ],
      narrowRow: (i) => NarrowRow(
        leading: TintIcon(
          Icons.tune_rounded,
          rows[i]['direction'] == 'credit'
              ? AppColors.success
              : AppColors.danger,
        ),
        title: '${str(rows[i]['user_name'])} · ${sfz(n(rows[i]['amount']))}',
        subtitle: str(rows[i]['reason']),
        trailing: StatusChip(
          cap(str(rows[i]['status'])),
          kind: statusChip(str(rows[i]['status'])),
        ),
      ),
      empty: _loading ? 'Loading…' : 'Nothing here.',
    );
  }
}
