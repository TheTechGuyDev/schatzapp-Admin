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
import '../../widgets/file_pick.dart';
import '../../widgets/kit.dart';
import '../../widgets/money.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// Content & Safety (live): messages users report in the app, actions on
/// them, and the private group audit trail (metadata only). Opening the
/// queue is logged because it shows the reported message.
class ModerationPage extends StatefulWidget {
  const ModerationPage({super.key});

  @override
  State<ModerationPage> createState() => _ModerationPageState();
}

ChipKind _kind(String s) => switch (s) {
  'pending' => ChipKind.warning,
  'actioned' => ChipKind.success,
  'escalated' => ChipKind.danger,
  _ => ChipKind.neutral,
};

class _ModerationPageState extends State<ModerationPage> {
  int _tab = 0;
  String _reason = 'All Reasons';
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
      final d = await OpsRepo.instance.moderation();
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

  Future<void> _act(Json r, String action) async {
    final (title, msg, confirm) = switch (action) {
      'dismiss' => (
        'Dismiss report',
        'No action is taken against the user.',
        'Dismiss',
      ),
      'warn' => (
        'Warn user',
        '${str(r['reported'])} receives a guidelines warning in the app. Your reason is included.',
        'Send warning',
      ),
      'remove' => (
        'Remove message',
        'The message is deleted for everyone in that chat and the sender is told why.',
        'Remove',
      ),
      _ => (
        'Open a case',
        'A high-priority case is opened against ${str(r['reported'])}.',
        'Open case',
      ),
    };
    final reason = await askReason(
      context,
      title: title,
      message: msg,
      confirm: confirm,
      danger: action == 'remove',
    );
    if (reason == null || !mounted) return;
    try {
      final res = await OpsRepo.instance.reportAct(
        '${r['id']}',
        action,
        reason,
      );
      if (mounted) {
        toast(
          context,
          res['ref'] != null ? 'Case ${res['ref']} opened' : 'Done',
        );
      }
      _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  void _open(Json r) {
    final can =
        AdminSession.instance.can('moderation.act') && r['status'] == 'pending';
    final media = str(r['media_url'], '');
    showSidePanel<void>(
      context,
      title: 'Report: ${str(r['reason'])}',
      subtitle: fmtDateTime(ts(r['created_at'])),
      body: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          StatusChip(cap(str(r['status'])), kind: _kind(str(r['status']))),
          const PanelSection('Reported message'),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              r['message_deleted'] == true
                  ? 'This message was deleted.'
                  : str(
                      r['content'],
                      '(${str(r['message_type'], 'media')} message)',
                    ),
              style: const TextStyle(fontSize: 13),
            ),
          ),
          if (media.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: LinkText(
                'Open attached media',
                onTap: () => openUrl(media),
              ),
            ),
          InfoLine('Sent', fmtDateTime(ts(r['message_at']))),
          InfoLine(
            'Chat',
            r['private'] == true
                ? 'Private group'
                : cap(str(r['conversation_type'])),
          ),
          const PanelSection('People'),
          InfoLine('Reported user', str(r['reported'])),
          InfoLine('Their account', cap(str(r['reported_status']))),
          InfoLine('Times reported', '${r['times_reported']}'),
          InfoLine('Reported by', str(r['reporter'])),
        ],
      ),
      actions: (ctx) => [
        OutlineButtonBox(
          label: 'Open profile',
          onTap: () {
            Navigator.of(ctx).pop();
            context.go('/users/${r['reported_id']}');
          },
        ),
        if (can) ...[
          OutlineButtonBox(
            label: 'Dismiss',
            onTap: () {
              Navigator.of(ctx).pop();
              _act(r, 'dismiss');
            },
          ),
          OutlineButtonBox(
            label: 'Warn user',
            onTap: () {
              Navigator.of(ctx).pop();
              _act(r, 'warn');
            },
          ),
          OutlineButtonBox(
            label: 'Open case',
            onTap: () {
              Navigator.of(ctx).pop();
              _act(r, 'escalate');
            },
          ),
          DangerButton(
            label: 'Remove message',
            onTap: () {
              Navigator.of(ctx).pop();
              _act(r, 'remove');
            },
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = asList(_d['reports']);
    final reasons = <String>{for (final r in all) str(r['reason'])}.toList()
      ..sort();
    final st = [null, 'pending', 'actioned', 'dismissed', 'escalated'][_tab];
    final rows = all.where((r) {
      if (st != null && r['status'] != st) return false;
      if (_reason != 'All Reasons' && r['reason'] != _reason) return false;
      return true;
    }).toList();
    final byReason = <String, double>{};
    for (final r in all) {
      byReason[str(r['reason'])] = (byReason[str(r['reason'])] ?? 0) + 1;
    }
    final audit = asList(_d['private_audit']);
    final actioned = <String>{
      for (final r in all)
        if (r['status'] == 'actioned') '${r['reported_id']}',
    };
    String v(num x) => _loading ? '—' : groupDigits(x);
    const colors = [
      AppColors.danger,
      AppColors.warning,
      AppColors.brand,
      AppColors.info,
      AppColors.pink,
      AppColors.grey,
    ];
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 200,
          maxColumns: 4,
          gap: 18,
          allowedColumns: const [1, 2, 4],
          children: [
            StatCard(
              label: 'Open Reports',
              value: v(all.where((r) => r['status'] == 'pending').length),
              change: 'waiting for review',
              icon: Icons.flag_outlined,
              color: AppColors.warning,
              background: AppColors.warningSoft,
              positive: false,
            ),
            StatCard(
              label: 'Reported Messages',
              value: v(all.length),
              change: 'all time',
              icon: Icons.chat_bubble_outline_rounded,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Accounts Actioned',
              value: v(actioned.length),
              change: 'warned or content removed',
              icon: Icons.gpp_maybe_outlined,
              color: AppColors.danger,
              background: AppColors.dangerSoft,
            ),
            StatCard(
              label: 'Blocks (30d)',
              value: v(n(_d['blocks_30d'])),
              change: 'users blocking users',
              icon: Icons.block_rounded,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(
          main: TableCard(
            tabs: const ['All', 'Open', 'Actioned', 'Dismissed', 'Escalated'],
            tab: _tab,
            onTab: (i) => setState(() => _tab = i),
            toolbar: [
              OutlineButtonBox(
                label: 'Refresh',
                icon: Icons.refresh_rounded,
                onTap: _load,
              ),
            ],
            filters: [
              FilterBox(
                label: 'Reason',
                value: _reason,
                options: ['All Reasons', ...reasons],
                onChanged: (x) => setState(() => _reason = x),
              ),
            ],
            checkbox: false,
            cols: const [
              Col('Reported user', 20),
              Col('Message', 30),
              Col('Reason', 14),
              Col('Reported by', 14),
              Col('When', 10),
              Col('Status', 12),
            ],
            onRowTap: (i) => _open(rows[i]),
            rows: [
              for (final r in rows)
                [
                  Row(
                    children: [
                      Avatar(name: str(r['reported'], '?'), size: 26),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TwoLine(
                          str(r['reported']),
                          '${r['times_reported']} reports',
                        ),
                      ),
                    ],
                  ),
                  Text(
                    r['message_deleted'] == true
                        ? '(deleted)'
                        : str(
                            r['content'],
                            '(${str(r['message_type'], 'media')})',
                          ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                  TintTag(str(r['reason']), AppColors.danger),
                  Text(
                    str(r['reporter']),
                    style: const TextStyle(fontSize: 12),
                  ),
                  Text(
                    ago(ts(r['created_at'])),
                    style: const TextStyle(fontSize: 12),
                  ),
                  StatusChip(
                    cap(str(r['status'])),
                    kind: _kind(str(r['status'])),
                  ),
                ],
            ],
            narrowRow: (i) => NarrowRow(
              leading: const TintIcon(Icons.flag_outlined, AppColors.danger),
              title: '${str(rows[i]['reported'])} · ${str(rows[i]['reason'])}',
              subtitle: str(rows[i]['content'], ''),
              trailing: StatusChip(
                cap(str(rows[i]['status'])),
                kind: _kind(str(rows[i]['status'])),
              ),
            ),
            empty: _loading ? 'Loading…' : (_error ?? 'No reports here.'),
            footerNote: 'Opening this queue is recorded in the audit log because it shows reported messages.',
          ),
          side: SideStack(
            children: [
              DonutCard(
                title: 'Reports by Reason',
                centerTop: groupDigits(all.length),
                centerBottom: 'reports',
                items: [
                  for (final (i, e) in byReason.entries.indexed)
                    (e.key, e.value, colors[i % colors.length]),
                ],
              ),
              const SizedBox(height: 18),
              ActivityCard(
                title: 'Private Groups (metadata only)',
                viewAll: false,
                items: [
                  for (final a in audit.take(6))
                    Act(
                      Icons.lock_outline_rounded,
                      AppColors.brand,
                      '${str(a['group'])} · ${str(a['action']).replaceAll('_', ' ')}',
                      ago(ts(a['at'])),
                      sub:
                          '${str(a['actor'])}${n(a['deleted_messages']) > 0 ? ' · ${a['deleted_messages']} messages removed' : ''}',
                    ),
                ],
              ),
              const SizedBox(height: 18),
              ActivityCard(
                title: 'Recent Actions',
                viewAll: false,
                items: [
                  for (final a in asList(_d['recent_actions']))
                    Act(
                      Icons.gpp_good_outlined,
                      AppColors.success,
                      str(a['action']),
                      ago(ts(a['at'])),
                      sub: str(a['admin'], ''),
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
