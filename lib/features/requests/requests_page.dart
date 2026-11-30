import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/ops_repo.dart';
import '../../data/live/users_repo.dart' show Json, asList;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/kit.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// Account Requests (live): name changes users ask for in the app, sign-up
/// attempts from countries SchatzApp does not support yet, and account lock
/// requests made through trusted contacts.
class RequestsPage extends StatefulWidget {
  const RequestsPage({super.key});

  @override
  State<RequestsPage> createState() => _RequestsPageState();
}

class _RequestsPageState extends State<RequestsPage> {
  int _tab = 0;
  Json _d = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await OpsRepo.instance.requests();
      if (mounted) {
        setState(() {
          _d = d;
          _loading = false;
          _error = null;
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

  Future<void> _decide(Json r, bool approve) async {
    final reason = await askReason(
      context,
      title: approve ? 'Approve name change' : 'Reject name change',
      message: approve
          ? '${str(r['current_name'])} will be shown as ${str(r['requested_name'])} in the app. The user is notified.'
          : 'The name stays ${str(r['current_name'])}. The user is told your reason.',
      confirm: approve ? 'Approve' : 'Reject',
      danger: !approve,
    );
    if (reason == null || !mounted) return;
    try {
      await OpsRepo.instance.nameDecide('${r['id']}', approve, reason);
      if (mounted) {
        toast(context, approve ? 'Name changed' : 'Request rejected');
      }
      _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final names = asList(_d['names']);
    final unsupported = asList(_d['unsupported']);
    final recent = asList(_d['unsupported_recent']);
    final locks = asList(_d['lock_requests']);
    final pending = names.where((r) => r['status'] == 'pending').length;
    final attempts = unsupported.fold<double>(0, (a, b) => a + n(b['count']));
    final canDecide = AdminSession.instance.can('requests.decide');
    String v(num x) => _loading ? '—' : groupDigits(x);
    final table = switch (_tab) {
      0 => TableCard(
        tabs: const [
          'Name changes',
          'Unsupported sign-ups',
          'Account lock requests',
        ],
        tab: _tab,
        onTab: (i) => setState(() => _tab = i),
        toolbar: [
          OutlineButtonBox(
            label: 'Refresh',
            icon: Icons.refresh_rounded,
            onTap: _load,
          ),
        ],
        checkbox: false,
        cols: const [
          Col('User', 22),
          Col('Current name', 18),
          Col('Requested name', 18),
          Col('Requested', 12),
          Col('Status', 14),
          Col('Decide', 12, align: TextAlign.center),
        ],
        onRowTap: (i) => context.go('/users/${names[i]['user_id']}'),
        rows: [
          for (final r in names)
            [
              Row(
                children: [
                  Avatar(name: str(r['user_name'], '?'), size: 26),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TwoLine(str(r['user_name']), str(r['phone'], '')),
                  ),
                ],
              ),
              Text(
                str(r['current_name']),
                style: const TextStyle(fontSize: 12.5),
              ),
              Text(
                str(r['requested_name']),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                ago(ts(r['created_at'])),
                style: const TextStyle(fontSize: 12),
              ),
              r['status'] == 'pending'
                  ? const StatusChip('Pending', kind: ChipKind.warning)
                  : Tooltip(
                      message: str(r['admin_note'], ''),
                      child: StatusChip(
                        '${cap(str(r['status']))} · ${str(r['reviewer'], '')}',
                        kind: r['status'] == 'approved'
                            ? ChipKind.success
                            : ChipKind.danger,
                      ),
                    ),
              if (r['status'] == 'pending' && canDecide)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SquareIconButton(
                      icon: Icons.check_rounded,
                      tooltip: 'Approve',
                      color: AppColors.success,
                      onTap: () => _decide(r, true),
                    ),
                    const SizedBox(width: 6),
                    SquareIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Reject',
                      color: AppColors.danger,
                      onTap: () => _decide(r, false),
                    ),
                  ],
                )
              else
                const SizedBox(),
            ],
        ],
        narrowRow: (i) => NarrowRow(
          leading: Avatar(name: str(names[i]['user_name'], '?'), size: 34),
          title:
              '${str(names[i]['current_name'])} → ${str(names[i]['requested_name'])}',
          subtitle: ago(ts(names[i]['created_at'])),
          trailing: StatusChip(
            cap(str(names[i]['status'])),
            kind: names[i]['status'] == 'pending'
                ? ChipKind.warning
                : ChipKind.neutral,
          ),
        ),
        empty: _loading ? 'Loading…' : (_error ?? 'No name change requests.'),
        footerNote: 'Approving changes the name shown in the app straight away. The user is notified either way.',
      ),
      1 => TableCard(
        tabs: const [
          'Name changes',
          'Unsupported sign-ups',
          'Account lock requests',
        ],
        tab: _tab,
        onTab: (i) => setState(() => _tab = i),
        checkbox: false,
        cols: const [
          Col('Dial code', 30),
          Col('Masked number', 40),
          Col('When', 30),
        ],
        rows: [
          for (final r in recent)
            [
              Text(
                str(r['dial_code']),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                str(r['phone']),
                style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace'),
              ),
              Text(
                fmtDateTime(ts(r['at'])),
                style: const TextStyle(fontSize: 12),
              ),
            ],
        ],
        narrowRow: (i) => NarrowRow(
          leading: const TintIcon(Icons.public_off_rounded, AppColors.warning),
          title: str(recent[i]['dial_code']),
          subtitle: fmtDateTime(ts(recent[i]['at'])),
          trailing: const SizedBox(),
        ),
        empty: _loading
            ? 'Loading…'
            : 'No sign-up attempts from unsupported countries.',
        footerNote: 'Numbers are partly hidden. Use this to decide where to launch next (Settings → Countries).',
      ),
      _ => TableCard(
        tabs: const [
          'Name changes',
          'Unsupported sign-ups',
          'Account lock requests',
        ],
        tab: _tab,
        onTab: (i) => setState(() => _tab = i),
        checkbox: false,
        cols: const [
          Col('Account', 26),
          Col('Reason', 30),
          Col('Requested', 16),
          Col('Status', 16),
        ],
        onRowTap: (i) => context.go('/users/${locks[i]['user_id']}'),
        rows: [
          for (final r in locks)
            [
              Text(
                str(r['user_name']),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(str(r['reason']), style: const TextStyle(fontSize: 12)),
              Text(
                fmtDateTime(ts(r['created_at'])),
                style: const TextStyle(fontSize: 12),
              ),
              r['used_at'] != null
                  ? const StatusChip('Used', kind: ChipKind.success)
                  : (ts(r['expires_at'])?.isBefore(DateTime.now()) ?? false)
                  ? const StatusChip('Expired', kind: ChipKind.neutral)
                  : const StatusChip('Active', kind: ChipKind.warning),
            ],
        ],
        narrowRow: (i) => NarrowRow(
          leading: const TintIcon(Icons.lock_person_outlined, AppColors.brand),
          title: str(locks[i]['user_name']),
          subtitle: fmtDateTime(ts(locks[i]['created_at'])),
          trailing: const SizedBox(),
        ),
        empty: _loading ? 'Loading…' : 'No account lock requests.',
        footerNote: 'Created when a user\'s trusted contacts help lock a lost or stolen account.',
      ),
    };
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 200,
          maxColumns: 4,
          gap: 18,
          allowedColumns: const [1, 2, 4],
          children: [
            StatCard(
              label: 'Pending Name Changes',
              value: v(pending),
              change: '${names.length} requests in total',
              icon: Icons.badge_outlined,
              color: AppColors.warning,
              background: AppColors.warningSoft,
              positive: false,
            ),
            StatCard(
              label: 'Unsupported Sign-ups',
              value: v(attempts),
              change: '${unsupported.length} dial codes',
              icon: Icons.public_off_rounded,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
            StatCard(
              label: 'Account Lock Requests',
              value: v(locks.length),
              change: '${locks.where((l) => l['used_at'] != null).length} used',
              icon: Icons.lock_person_outlined,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Approved Names',
              value: v(names.where((r) => r['status'] == 'approved').length),
              change:
                  '${names.where((r) => r['status'] == 'rejected').length} rejected',
              icon: Icons.how_to_reg_outlined,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(
          main: table,
          side: SideStack(
            children: [
              BarsCard(
                title: 'Unsupported Sign-ups by Dial Code',
                subtitle: 'Helps decide where to launch next',
                items: [
                  for (final u in unsupported.take(8))
                    (
                      str(u['dial_code']),
                      attempts == 0 ? 0.0 : n(u['count']) / attempts,
                      groupDigits(n(u['count'])),
                      AppColors.info,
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
