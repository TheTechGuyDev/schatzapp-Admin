import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/money_repo.dart';
import '../../data/live/users_repo.dart' show Json, asJson, asList;
import '../../data/money_kind.dart' show MoneyKind;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/kit.dart';
import '../../widgets/money.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// Deposits & Top-ups (live, wallet_topups). A top-up is credited only after
/// two different admins confirm the money arrived; the server enforces this.
class DepositsPage extends StatefulWidget {
  const DepositsPage({super.key});

  @override
  State<DepositsPage> createState() => _DepositsPageState();
}

String _label(Json t) => switch ('${t['status']}') {
  'pending' =>
    t['first_approved_by'] == null
        ? 'Awaiting confirmation'
        : 'Awaiting 2nd approval',
  'completed' => 'Successful',
  'rejected' => 'Rejected',
  _ => cap('${t['status']}'),
};

ChipKind _kind(String s) => switch (s) {
  'Successful' => ChipKind.success,
  'Rejected' => ChipKind.danger,
  'Awaiting 2nd approval' => ChipKind.brand,
  _ => ChipKind.warning,
};

class _DepositsPageState extends State<DepositsPage> {
  int _tab = 0;
  int _page = 1;
  static const _perPage = 20;
  String _q = '';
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
      final d = await MoneyRepo.instance.deposits();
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

  List<Json> get _list {
    final q = _q.toLowerCase();
    return asList(_d['rows']).where((t) {
      final ok = switch (_tab) {
        1 => t['status'] == 'pending',
        2 => t['status'] == 'completed',
        3 => t['status'] == 'rejected',
        _ => true,
      };
      if (!ok) return false;
      if (q.isEmpty) return true;
      return [
        t['reference'],
        t['user_name'],
        t['email'],
        t['sfz_no'],
        t['account_no'],
        t['phone'],
      ].any((v) => '${v ?? ''}'.toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _decide(Json t, bool approve) async {
    final first = t['first_approved_by'] == null;
    final amount = sfz(n(t['amount_schatz']));
    final r = await askReason(
      context,
      title: approve
          ? (first ? 'Confirm money received' : 'Give 2nd approval and credit')
          : 'Reject top-up',
      message: approve
          ? (first
                ? 'Confirm the payment for $amount arrived in the bank account. A second admin must also approve before anything is credited.'
                : 'Second approval: $amount will be credited to ${str(t['user_name'])} now. You cannot give both approvals yourself.')
          : 'No Schatz will be credited for ${t['reference']}.',
      confirm: approve ? (first ? 'Confirm' : 'Approve and credit') : 'Reject',
      danger: !approve,
      hint: approve
          ? 'What you checked, e.g. "Seen on bank statement 29 Nov, sender J Okafor"'
          : 'Why it is rejected',
    );
    if (r == null || !mounted) return;
    try {
      await MoneyRepo.instance.depositDecide('${t['id']}', approve, r);
      if (mounted) {
        toast(
          context,
          !approve
              ? 'Top-up rejected'
              : first
              ? 'First approval recorded'
              : '$amount credited',
        );
      }
      _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  void _open(Json t) {
    final label = _label(t);
    final me = AdminSession.instance.userId;
    final canAct =
        t['status'] == 'pending' &&
        AdminSession.instance.can('deposits.approve');
    final iConfirmed = t['first_approved_by'] == me;
    showSidePanel<void>(
      context,
      title: str(t['reference']),
      subtitle:
          '${cap(str(t['method']).replaceAll('_', ' '))} top-up by ${str(t['user_name'])}',
      body: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              StatusChip(label, kind: _kind(label)),
              const MoneyKindTag(MoneyKind.fiatIn),
            ],
          ),
          const PanelSection('Payment'),
          InfoLine('Schatz to credit', sfz(n(t['amount_schatz']))),
          InfoLine('Method', cap(str(t['method']).replaceAll('_', ' '))),
          InfoLine('Reference (bank narration)', str(t['reference'])),
          InfoLine('Submitted', fmtDateTime(ts(t['created_at']))),
          if (n(t['same_amount_24h']) > 0)
            InfoLine(
              'Other top-ups within 24h',
              '${t['same_amount_24h']}',
              valueWidget: Text(
                '${t['same_amount_24h']} (check for duplicates)',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.warning,
                ),
              ),
            ),
          const PanelSection('User'),
          InfoLine('Name', str(t['user_name'])),
          InfoLine('SFZ no.', str(t['sfz_no'])),
          InfoLine('Top-up account no.', str(t['account_no'])),
          InfoLine('Email', str(t['email'])),
          InfoLine('Phone', str(t['phone'])),
          InfoLine('KYC', cap(str(t['kyc']).replaceAll('_', ' '))),
          InfoLine('Account', cap(str(t['account_status']))),
          const PanelSection('Approvals'),
          TimelineEntry(
            title: 'Top-up submitted in the app',
            by: str(t['user_name']),
            time: fmtDateTime(ts(t['created_at'])),
          ),
          if (t['first_approved_by'] != null)
            TimelineEntry(
              title: 'First approval: money seen in bank account',
              by: str(t['first_approved_name']),
              time: fmtDateTime(ts(t['first_approved_at'])),
              note: str(t['first_approval_note'], ''),
              color: AppColors.success,
              last: t['status'] == 'pending',
            ),
          if (t['status'] == 'pending')
            TimelineEntry(
              title: t['first_approved_by'] == null
                  ? 'Waiting for the first approval'
                  : 'Waiting for a second admin',
              by: 'Finance',
              time: 'now',
              color: AppColors.warning,
              last: true,
            )
          else
            TimelineEntry(
              title: t['status'] == 'completed'
                  ? 'Second approval: Schatz credited'
                  : 'Rejected',
              by: str(t['decided_name'], 'Before approvals were required'),
              time: fmtDateTime(ts(t['decided_at'] ?? t['created_at'])),
              note: t['decision_note'] as String?,
              color: t['status'] == 'completed'
                  ? AppColors.success
                  : AppColors.danger,
              last: true,
            ),
          if (canAct && iConfirmed) ...[
            const SizedBox(height: 10),
            const Text(
              'You gave the first approval, so a different admin must give the second.',
              style: TextStyle(fontSize: 12, color: AppColors.info),
            ),
          ],
        ],
      ),
      actions: canAct
          ? (ctx) => [
              OutlineButtonBox(
                label: 'Open profile',
                onTap: () {
                  Navigator.of(ctx).pop();
                  context.go('/users/${t['user_id']}');
                },
              ),
              OutlineButtonBox(
                label: 'Reject',
                onTap: () {
                  Navigator.of(ctx).pop();
                  _decide(t, false);
                },
              ),
              if (!iConfirmed)
                PrimaryButton(
                  label: t['first_approved_by'] == null
                      ? 'Confirm money received'
                      : 'Give 2nd approval and credit',
                  icon: Icons.check_rounded,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _decide(t, true);
                  },
                ),
            ]
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = asJson(_d['stats']);
    final bank = asJson(_d['bank']);
    final all = _list;
    final last = (all.length / _perPage).ceil().clamp(1, 1 << 20);
    final page = _page.clamp(1, last);
    final rows = all.skip((page - 1) * _perPage).take(_perPage).toList();
    final byMethod = <String, double>{};
    for (final t in asList(_d['rows'])) {
      if (t['status'] != 'completed') continue;
      final m = cap(str(t['method']).replaceAll('_', ' '));
      byMethod[m] = (byMethod[m] ?? 0) + n(t['amount_schatz']);
    }
    String v(String k) => _d.isEmpty ? '—' : groupDigits(n(s[k]));
    final iban = str(bank['iban'], '');
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 200,
          maxColumns: 4,
          gap: 18,
          allowedColumns: const [1, 2, 4],
          children: [
            StatCard(
              label: 'Awaiting Confirmation',
              value: v('pending'),
              change: '${sfz(n(s['pending_sfz']))} pending',
              icon: Icons.hourglass_top_rounded,
              color: AppColors.warning,
              background: AppColors.warningSoft,
              positive: false,
            ),
            StatCard(
              label: 'Credited Today',
              value: v('approved_today'),
              change: 'top-ups approved',
              icon: Icons.add_card_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Credited (30d)',
              value: _d.isEmpty ? '—' : sfz(n(s['approved_30d_sfz'])),
              change: '${v('total')} top-ups in total',
              icon: Icons.account_balance_outlined,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Rejected (30d)',
              value: v('rejected_30d'),
              change: 'no Schatz credited',
              icon: Icons.money_off_rounded,
              color: AppColors.danger,
              background: AppColors.dangerSoft,
              positive: false,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(
          main: TableCard(
            tabs: [
              'All Top-ups',
              'Awaiting Confirmation (${n(s['pending']).toInt()})',
              'Successful',
              'Rejected',
            ],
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
                hint: 'Search reference, user or account no.',
                width: 280,
                onChanged: (q) => setState(() {
                  _q = q.trim();
                  _page = 1;
                }),
              ),
            ],
            checkbox: false,
            cols: const [
              Col('Reference', 15),
              Col('User', 19),
              Col('Method', 13),
              Col('Schatz', 13),
              Col('Status', 17),
              Col('Submitted', 13),
            ],
            onRowTap: (i) => _open(rows[i]),
            rows: [
              for (final t in rows)
                [
                  Text(
                    str(t['reference']),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.brand,
                    ),
                  ),
                  Row(
                    children: [
                      Avatar(name: str(t['user_name'], '?'), size: 26),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TwoLine(
                          str(t['user_name']),
                          str(t['sfz_no'], ''),
                        ),
                      ),
                    ],
                  ),
                  TintTag(
                    cap(str(t['method']).replaceAll('_', ' ')),
                    t['method'] == 'bank_transfer'
                        ? AppColors.info
                        : AppColors.brand,
                  ),
                  Text(
                    sfz(n(t['amount_schatz'])),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.success,
                    ),
                  ),
                  StatusChip(_label(t), kind: _kind(_label(t))),
                  Text(
                    ago(ts(t['created_at'])),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ],
            ],
            narrowRow: (i) => NarrowRow(
              leading: Avatar(name: str(rows[i]['user_name'], '?'), size: 36),
              title:
                  '${str(rows[i]['user_name'])} · ${sfz(n(rows[i]['amount_schatz']))}',
              subtitle:
                  '${cap(str(rows[i]['method']).replaceAll('_', ' '))} · ${rows[i]['reference']}',
              trailing: StatusChip(
                _label(rows[i]),
                kind: _kind(_label(rows[i])),
              ),
            ),
            empty: _loading ? 'Loading…' : (_error ?? 'No top-ups here.'),
            footerNote:
                'Two different admins are needed: one confirms the money arrived, '
                'a second approves the credit. Top-ups made before approvals were '
                'required show as successful without approvers.',
            pageInfo: all.isEmpty
                ? 'No results'
                : 'Showing ${(page - 1) * _perPage + 1} to ${(page - 1) * _perPage + rows.length} of ${all.length} top-ups',
            lastPage: last,
            page: page,
            perPage: '$_perPage / page',
            onPage: (p) => setState(() => _page = p),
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
                    InfoLine('Account name', str(bank['account_name'])),
                    InfoLine('Bank', str(bank['bank_name'])),
                    InfoLine(
                      'Account / IBAN',
                      iban.length > 4
                          ? '•••• ${iban.substring(iban.length - 4)}'
                          : str(iban),
                    ),
                    InfoLine('Currency', str(bank['currency'])),
                    InfoLine('Last changed', fmtDate(ts(bank['updated_at']))),
                    const SizedBox(height: 6),
                    const Text(
                      'Changing this account needs two Super Admins. That approval flow arrives with Phase 6.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              DonutCard(
                title: 'Credited by Method',
                centerTop: sfz(byMethod.values.fold<double>(0, (a, b) => a + b))
                    .replaceAll('.00', ''),
                centerBottom: 'all time',
                items: [
                  for (final (i, e) in byMethod.entries.indexed)
                    (
                      e.key,
                      e.value,
                      [AppColors.info, AppColors.brand, AppColors.pink][i % 3],
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
