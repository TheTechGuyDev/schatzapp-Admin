import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/ops_repo.dart';
import '../../data/live/users_repo.dart' show Json, asJson, asList;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/file_pick.dart';
import '../../widgets/kit.dart';
import '../../widgets/live_kit.dart';
import '../../widgets/money.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../disputes/disputes_page.dart'
    show CaseDialog, caseCategories, priorityColor;
import '../users/user_widgets.dart' show toast;

/// Support Tickets (live): requests users send from the app's Help screens
/// (Contact Support, Report a Problem). Replies reach the user as in-app
/// notifications.
class SupportPage extends StatefulWidget {
  const SupportPage({super.key});

  @override
  State<SupportPage> createState() => _SupportPageState();
}

const ticketStatuses = {
  'open': 'Open',
  'in_progress': 'In Progress',
  'awaiting_user': 'Awaiting User',
  'resolved': 'Resolved',
  'closed': 'Closed',
};

ChipKind ticketKind(String s) => switch (s) {
  'open' => ChipKind.info,
  'in_progress' => ChipKind.warning,
  'resolved' || 'closed' => ChipKind.success,
  _ => ChipKind.neutral,
};

class _SupportPageState extends State<SupportPage> {
  int _tab = 0;
  int _page = 1;
  String _q = '';
  String _cat = 'All Categories';
  String _prio = 'All Priorities';
  Json _d = {};
  bool _loading = true;
  String? _error;

  static const _tabs = [
    'All',
    'Open',
    'In Progress',
    'Awaiting User',
    'Resolved',
    'Closed',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await OpsRepo.instance.tickets();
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

  List<Json> get _rows {
    final q = _q.toLowerCase();
    final st = [
      null,
      'open',
      'in_progress',
      'awaiting_user',
      'resolved',
      'closed',
    ][_tab];
    return asList(_d['rows']).where((t) {
      if (st != null && t['status'] != st) return false;
      if (_cat != 'All Categories' && t['category'] != _cat) return false;
      if (_prio != 'All Priorities' && t['priority'] != _prio.toLowerCase()) {
        return false;
      }
      if (q.isEmpty) return true;
      return [
        t['ref'],
        t['subject'],
        t['message'],
        t['user_name'],
        t['user_phone'],
        t['assigned_name'],
      ].any((v) => '${v ?? ''}'.toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _open(String id) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => TicketDialog(id: id),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final all = asList(_d['rows']);
    int count(String s) => all.where((t) => t['status'] == s).length;
    final (rows, last, page) = pageOf(_rows, _page, 20);
    final cats = <String>{
      for (final t in all) str(t['category'], 'Other'),
    }.toList()..sort();
    final byPrio = <String, double>{};
    for (final t in all) {
      byPrio['${t['priority']}'] = (byPrio['${t['priority']}'] ?? 0) + 1;
    }
    final avg = _d['avg_first_response_minutes'];
    String v(int x) => _loading ? '—' : groupDigits(x);
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 185,
          maxColumns: 5,
          gap: 18,
          allowedColumns: const [1, 2, 3, 5],
          children: [
            StatCard(
              label: 'Total Tickets',
              value: v(all.length),
              change: 'from the app Help screens',
              icon: Icons.support_agent_rounded,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Open Tickets',
              value: v(count('open')),
              change: 'waiting for a first reply',
              icon: Icons.mark_email_unread_outlined,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
            StatCard(
              label: 'In Progress',
              value: v(count('in_progress') + count('awaiting_user')),
              change: '${count('awaiting_user')} awaiting the user',
              icon: Icons.pending_actions_rounded,
              color: AppColors.warning,
              background: AppColors.warningSoft,
            ),
            StatCard(
              label: 'Resolved',
              value: v(count('resolved')),
              change: avg == null
                  ? 'no replies yet'
                  : 'first reply in ${_mins(n(avg))} on average',
              icon: Icons.task_alt_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Closed',
              value: v(count('closed')),
              change: 'all time',
              icon: Icons.inventory_2_outlined,
              color: AppColors.grey,
              background: AppColors.background,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(
          main: TableCard(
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
                hint: 'Ticket, user, subject or message',
                width: 260,
                onChanged: (q) => setState(() {
                  _q = q.trim();
                  _page = 1;
                }),
              ),
              FilterBox(
                label: 'Category',
                value: _cat,
                options: ['All Categories', ...cats],
                onChanged: (x) => setState(() => _cat = x),
              ),
              FilterBox(
                label: 'Priority',
                value: _prio,
                width: 150,
                options: const [
                  'All Priorities',
                  'Urgent',
                  'High',
                  'Medium',
                  'Low',
                ],
                onChanged: (x) => setState(() => _prio = x),
              ),
            ],
            checkbox: false,
            cols: const [
              Col('Ticket', 12),
              Col('User', 18),
              Col('Subject', 24),
              Col('Category', 13),
              Col('Priority', 9),
              Col('Assigned to', 12),
              Col('Status', 12),
            ],
            onRowTap: (i) => _open('${rows[i]['id']}'),
            rows: [
              for (final t in rows)
                [
                  TwoLine(str(t['ref']), ago(ts(t['created_at']))),
                  Row(
                    children: [
                      Avatar(name: str(t['user_name'], '?'), size: 26),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TwoLine(
                          str(t['user_name']),
                          str(t['user_phone'], ''),
                        ),
                      ),
                    ],
                  ),
                  TwoLine(
                    str(t['subject']),
                    '${t['kind'] == 'problem' ? 'Problem report' : 'Contact'}${n(t['replies']) > 0 ? ' · ${t['replies']} replies' : ''}',
                    bold: false,
                  ),
                  Text(
                    str(t['category']),
                    style: const TextStyle(fontSize: 12),
                  ),
                  TintTag(
                    cap(str(t['priority'])),
                    priorityColor(str(t['priority'])),
                  ),
                  Text(
                    str(t['assigned_name'], 'Unassigned'),
                    style: const TextStyle(fontSize: 12),
                  ),
                  StatusChip(
                    ticketStatuses[t['status']] ?? str(t['status']),
                    kind: ticketKind(str(t['status'])),
                  ),
                ],
            ],
            narrowRow: (i) => NarrowRow(
              leading: TintIcon(
                Icons.support_agent_rounded,
                priorityColor(str(rows[i]['priority'])),
              ),
              title: '${rows[i]['ref']} · ${str(rows[i]['subject'])}',
              subtitle:
                  '${str(rows[i]['user_name'])} · ${ago(ts(rows[i]['created_at']))}',
              trailing: StatusChip(
                ticketStatuses[rows[i]['status']] ?? '',
                kind: ticketKind(str(rows[i]['status'])),
              ),
            ),
            empty: _loading ? 'Loading…' : (_error ?? 'No tickets here.'),
            pageInfo: pageInfo(_rows.length, page, 20, rows.length, 'tickets'),
            lastPage: last,
            page: page,
            perPage: '20 / page',
            onPage: (p) => setState(() => _page = p),
          ),
          side: SideStack(
            children: [
              DonutCard(
                title: 'Tickets Overview',
                centerTop: groupDigits(all.length),
                centerBottom: 'tickets',
                items: [
                  for (final e in ticketStatuses.entries)
                    (
                      e.value,
                      count(e.key).toDouble(),
                      switch (ticketKind(e.key)) {
                        ChipKind.info => AppColors.info,
                        ChipKind.warning => AppColors.warning,
                        ChipKind.success => AppColors.success,
                        _ => AppColors.grey,
                      },
                    ),
                ],
              ),
              const SizedBox(height: 18),
              BarsCard(
                title: 'Tickets by Priority',
                items: [
                  for (final p in const ['urgent', 'high', 'medium', 'low'])
                    (
                      cap(p),
                      all.isEmpty ? 0.0 : (byPrio[p] ?? 0) / all.length,
                      groupDigits(byPrio[p] ?? 0),
                      priorityColor(p),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              ActivityCard(
                title: 'Recent Activities',
                viewAll: false,
                items: [
                  for (final a in asList(_d['activity']))
                    Act(
                      '${a['kind']}' == 'reply'
                          ? Icons.reply_rounded
                          : Icons.support_agent_rounded,
                      AppColors.brand,
                      '${a['ref']} · ${cap(str(a['kind']))}',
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

String _mins(double m) => m < 60
    ? '${m.round()} min'
    : m < 1440
    ? '${(m / 60).toStringAsFixed(1)} h'
    : '${(m / 1440).toStringAsFixed(1)} days';

class TicketDialog extends StatefulWidget {
  const TicketDialog({super.key, required this.id});
  final String id;

  @override
  State<TicketDialog> createState() => _TicketDialogState();
}

class _TicketDialogState extends State<TicketDialog> {
  Json? _t;
  String? _error;
  final _repo = OpsRepo.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final t = await _repo.ticketGet(widget.id);
      if (mounted) setState(() => _t = t);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _run(Future<void> Function() f, String ok) async {
    try {
      await f();
      if (mounted) toast(context, ok);
      await _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _t;
    if (_error != null) {
      return DetailFrame(
        title: 'Ticket',
        children: [EmptyState(_error!, icon: Icons.error_outline)],
      );
    }
    if (t == null) {
      return const DetailFrame(title: 'Ticket', loading: true, children: []);
    }
    final can = AdminSession.instance.can('support.manage');
    final info = asJson(t['app_info']);
    final timeline = asList(t['timeline']);
    final shot = str(t['screenshot_url'], '');
    return DetailFrame(
      title: '${t['ref']} · ${str(t['subject'])}',
      subtitle:
          '${t['kind'] == 'problem' ? 'Problem report' : 'Contact Support'} · ${fmtDateTime(ts(t['created_at']))}',
      chips: [
        StatusChip(
          ticketStatuses[t['status']] ?? '',
          kind: ticketKind(str(t['status'])),
        ),
        TintTag(cap(str(t['priority'])), priorityColor(str(t['priority']))),
        TintTag(str(t['category']), AppColors.brand),
        if (t['case_ref'] != null)
          TintTag('Case ${t['case_ref']}', AppColors.danger),
      ],
      actions: [
        if (can)
          OutlineButtonBox(
            label: 'Priority',
            onTap: () async {
              final p = await pickOption(context, 'Priority', const [
                ('urgent', 'Urgent'),
                ('high', 'High'),
                ('medium', 'Medium'),
                ('low', 'Low'),
              ]);
              if (p != null) {
                _run(
                  () => _repo.ticketUpdate(widget.id, priority: p),
                  'Priority updated',
                );
              }
            },
          ),
        if (can)
          OutlineButtonBox(
            label: 'Assign',
            icon: Icons.person_add_alt_outlined,
            onTap: () async {
              try {
                final admins = await _repo.assignable();
                if (!context.mounted) return;
                final id = await pickAdmin(context, admins);
                if (id != null) {
                  _run(
                    () => _repo.ticketUpdate(widget.id, assign: id),
                    'Ticket assigned',
                  );
                }
              } catch (e) {
                if (context.mounted) toast(context, friendlyError(e));
              }
            },
          ),
        if (can)
          OutlineButtonBox(
            label: 'Status',
            onTap: () async {
              final s = await pickOption(context, 'Status', [
                for (final e in ticketStatuses.entries) (e.key, e.value),
              ]);
              if (s != null) {
                _run(
                  () => _repo.ticketUpdate(widget.id, status: s),
                  'Status updated',
                );
              }
            },
          ),
        if (can &&
            t['case_id'] == null &&
            AdminSession.instance.can('disputes.manage'))
          OutlineButtonBox(
            label: 'Convert to dispute',
            icon: Icons.gavel_rounded,
            onTap: () async {
              final cat = await pickOption(context, 'Case category', [
                for (final c in caseCategories) (c, c),
              ]);
              if (cat == null) return;
              _run(() async {
                await _repo.ticketToCase(
                  widget.id,
                  cat,
                  str(t['priority'], 'medium'),
                );
              }, 'Case opened');
            },
          ),
        if (t['case_id'] != null && AdminSession.instance.can('disputes.view'))
          OutlineButtonBox(
            label: 'Open case',
            onTap: () => showDialog<bool>(
              context: context,
              builder: (_) => CaseDialog(id: '${t['case_id']}'),
            ),
          ),
        if (can && t['status'] != 'resolved' && t['status'] != 'closed')
          PrimaryButton(
            label: 'Mark resolved',
            icon: Icons.task_alt_rounded,
            onTap: () => _run(
              () => _repo.ticketUpdate(widget.id, status: 'resolved'),
              'Ticket resolved',
            ),
          ),
      ],
      children: [
        ResponsiveRow(
          flex: const [1, 1],
          gap: 18,
          breakAt: 640,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PanelSection('User'),
                InfoLine('Name', str(t['user_name'])),
                InfoLine('Phone', str(t['user_phone'])),
                InfoLine('SFZ no.', str(t['user_sfz'])),
                Align(
                  alignment: Alignment.centerRight,
                  child: LinkText(
                    'Open profile',
                    onTap: () {
                      Navigator.pop(context);
                      context.go('/users/${t['user_id']}');
                    },
                  ),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PanelSection('Ticket'),
                InfoLine('Assigned to', str(t['assigned_name'], 'Unassigned')),
                InfoLine(
                  'First reply',
                  t['first_response_at'] == null
                      ? 'Not yet'
                      : fmtDateTime(ts(t['first_response_at'])),
                ),
                for (final e in info.entries.take(4))
                  InfoLine(cap(e.key.replaceAll('_', ' ')), str(e.value)),
              ],
            ),
          ],
        ),
        const PanelSection('Message from the user'),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText(
            str(t['message']),
            style: const TextStyle(fontSize: 13),
          ),
        ),
        if (shot.isNotEmpty) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: LinkText('Open screenshot', onTap: () => openUrl(shot)),
          ),
        ],
        const PanelSection('Conversation and history'),
        if (timeline.isEmpty)
          const Text(
            'No replies yet.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
        for (final (i, e) in timeline.indexed)
          TimelineEntry(
            title: e['kind'] == 'reply'
                ? 'Reply sent: ${str(e['body'])}'
                : '${cap(str(e['kind']))}: ${str(e['body'])}',
            by: str(e['admin_name'], 'System'),
            time: fmtDateTime(ts(e['created_at'])),
            color: e['kind'] == 'reply' ? AppColors.success : AppColors.brand,
            last: i == timeline.length - 1,
          ),
        if (can) ...[
          const SizedBox(height: 10),
          ComposeBox(
            hint:
                'Reply to the user (they get it as a notification in the app)',
            label: 'Send reply',
            onSend: (b) =>
                _run(() => _repo.ticketReply(widget.id, b), 'Reply sent'),
          ),
          const SizedBox(height: 6),
          ComposeBox(
            hint: 'Internal note (not sent to the user)',
            label: 'Add note',
            onSend: (b) => _run(
              () => _repo.ticketUpdate(widget.id, note: b),
              'Note added',
            ),
          ),
        ],
      ],
    );
  }
}
