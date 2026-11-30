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
import '../../widgets/live_kit.dart';
import '../../widgets/money.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// Complaints & Disputes (live): cases with reference, user, category,
/// assigned admin, evidence, notes, resolution and full history.
class DisputesPage extends StatefulWidget {
  const DisputesPage({super.key});

  @override
  State<DisputesPage> createState() => _DisputesPageState();
}

const caseCategories = [
  'Payment',
  'Transfer',
  'Deposit',
  'Gift card',
  'Airtime & data',
  'Fraud report',
  'Account access',
  'Report against user',
  'Other',
];

const caseStatuses = {
  'new': 'New',
  'under_review': 'Under Review',
  'investigation': 'Investigation',
  'awaiting_user': 'Awaiting User Response',
  'escalated': 'Escalated',
  'resolved': 'Resolved',
  'closed': 'Closed',
};

ChipKind caseKind(String s) => switch (s) {
  'new' => ChipKind.info,
  'escalated' => ChipKind.danger,
  'resolved' || 'closed' => ChipKind.success,
  'awaiting_user' => ChipKind.neutral,
  _ => ChipKind.warning,
};

Color priorityColor(String p) => switch (p) {
  'urgent' => AppColors.danger,
  'high' => AppColors.warning,
  'low' => AppColors.grey,
  _ => AppColors.info,
};

class _DisputesPageState extends State<DisputesPage> {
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
    'New',
    'In progress',
    'Awaiting user',
    'Escalated',
    'Resolved',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await OpsRepo.instance.cases();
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
    return asList(_d['rows']).where((c) {
      final s = '${c['status']}';
      final ok = switch (_tab) {
        1 => s == 'new',
        2 => s == 'under_review' || s == 'investigation',
        3 => s == 'awaiting_user',
        4 => s == 'escalated',
        5 => s == 'resolved' || s == 'closed',
        _ => true,
      };
      if (!ok) return false;
      if (_cat != 'All Categories' && c['category'] != _cat) return false;
      if (_prio != 'All Priorities' && c['priority'] != _prio.toLowerCase()) {
        return false;
      }
      if (q.isEmpty) return true;
      return [
        c['ref'],
        c['subject'],
        c['user_name'],
        c['user_phone'],
        c['related_ref'],
        c['assigned_name'],
      ].any((v) => '${v ?? ''}'.toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _open(String id) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => CaseDialog(id: id),
    );
    _load();
  }

  Future<void> _create() async {
    final r = await showDialog<String>(
      context: context,
      builder: (_) => const _NewCaseDialog(),
    );
    if (r != null && mounted) {
      toast(context, 'Case opened');
      await _load();
      if (mounted) _open(r);
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = asList(_d['rows']);
    int count(bool Function(Json) f) => all.where(f).length;
    final s = AdminSession.instance;
    final (rows, last, page) = pageOf(_rows, _page, 20);
    final byCat = <String, double>{};
    for (final c in all) {
      byCat['${c['category']}'] = (byCat['${c['category']}'] ?? 0) + 1;
    }
    final byStatus = <String, double>{};
    for (final c in all) {
      byStatus['${c['status']}'] = (byStatus['${c['status']}'] ?? 0) + 1;
    }
    String v(int x) => _loading ? '—' : groupDigits(x);
    const colors = [
      AppColors.brand,
      AppColors.info,
      AppColors.warning,
      AppColors.success,
      AppColors.danger,
      AppColors.pink,
      AppColors.teal,
      AppColors.grey,
    ];
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 185,
          maxColumns: 5,
          gap: 18,
          allowedColumns: const [1, 2, 3, 5],
          children: [
            StatCard(
              label: 'Total Cases',
              value: v(all.length),
              change: 'all time',
              icon: Icons.gavel_rounded,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'New',
              value: v(count((c) => c['status'] == 'new')),
              change: 'not yet picked up',
              icon: Icons.fiber_new_rounded,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
            StatCard(
              label: 'Under Investigation',
              value: v(
                count(
                  (c) => [
                    'under_review',
                    'investigation',
                    'awaiting_user',
                  ].contains(c['status']),
                ),
              ),
              change: 'being worked on',
              icon: Icons.manage_search_rounded,
              color: AppColors.warning,
              background: AppColors.warningSoft,
            ),
            StatCard(
              label: 'Escalated',
              value: v(count((c) => c['status'] == 'escalated')),
              change: 'need senior review',
              icon: Icons.priority_high_rounded,
              color: AppColors.danger,
              background: AppColors.dangerSoft,
              positive: false,
            ),
            StatCard(
              label: 'Resolved',
              value: v(
                count(
                  (c) => c['status'] == 'resolved' || c['status'] == 'closed',
                ),
              ),
              change: 'resolved or closed',
              icon: Icons.task_alt_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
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
              if (s.can('disputes.manage'))
                PrimaryButton(
                  label: 'New Case',
                  icon: Icons.add_rounded,
                  onTap: _create,
                ),
            ],
            filters: [
              SearchBox(
                hint: 'Case ref, user, subject or reference',
                width: 260,
                onChanged: (q) => setState(() {
                  _q = q.trim();
                  _page = 1;
                }),
              ),
              FilterBox(
                label: 'Category',
                value: _cat,
                options: ['All Categories', ...caseCategories],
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
              Col('Case', 13),
              Col('User', 17),
              Col('Subject', 22),
              Col('Category', 12),
              Col('Priority', 9),
              Col('Assigned to', 13),
              Col('Status', 14),
            ],
            onRowTap: (i) => _open('${rows[i]['id']}'),
            rows: [
              for (final c in rows)
                [
                  TwoLine(str(c['ref']), ago(ts(c['created_at']))),
                  Row(
                    children: [
                      Avatar(name: str(c['user_name'], '?'), size: 26),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TwoLine(
                          str(c['user_name'], 'No user'),
                          str(c['user_sfz'], ''),
                        ),
                      ),
                    ],
                  ),
                  TwoLine(
                    str(c['subject']),
                    c['source'] == 'manual'
                        ? ''
                        : 'From ${c['source']} ${str(c['source_ref'], '')}',
                    bold: false,
                  ),
                  Text(
                    str(c['category']),
                    style: const TextStyle(fontSize: 12),
                  ),
                  TintTag(
                    cap(str(c['priority'])),
                    priorityColor(str(c['priority'])),
                  ),
                  Text(
                    str(c['assigned_name'], 'Unassigned'),
                    style: const TextStyle(fontSize: 12),
                  ),
                  StatusChip(
                    caseStatuses[c['status']] ?? str(c['status']),
                    kind: caseKind(str(c['status'])),
                  ),
                ],
            ],
            narrowRow: (i) => NarrowRow(
              leading: TintIcon(
                Icons.gavel_rounded,
                priorityColor(str(rows[i]['priority'])),
              ),
              title: '${rows[i]['ref']} · ${str(rows[i]['subject'])}',
              subtitle:
                  '${str(rows[i]['user_name'], 'No user')} · ${str(rows[i]['category'])}',
              trailing: StatusChip(
                caseStatuses[rows[i]['status']] ?? '',
                kind: caseKind(str(rows[i]['status'])),
              ),
            ),
            empty: _loading ? 'Loading…' : (_error ?? 'No cases here.'),
            pageInfo: pageInfo(_rows.length, page, 20, rows.length, 'cases'),
            lastPage: last,
            page: page,
            perPage: '20 / page',
            onPage: (p) => setState(() => _page = p),
          ),
          side: SideStack(
            children: [
              DonutCard(
                title: 'Cases by Category',
                centerTop: groupDigits(all.length),
                centerBottom: 'cases',
                items: [
                  for (final (i, e) in byCat.entries.indexed)
                    (e.key, e.value, colors[i % colors.length]),
                ],
              ),
              const SizedBox(height: 18),
              BarsCard(
                title: 'Cases by Status',
                items: [
                  for (final e in caseStatuses.entries)
                    if ((byStatus[e.key] ?? 0) > 0)
                      (
                        e.value,
                        all.isEmpty ? 0.0 : byStatus[e.key]! / all.length,
                        groupDigits(byStatus[e.key]!),
                        switch (caseKind(e.key)) {
                          ChipKind.danger => AppColors.danger,
                          ChipKind.success => AppColors.success,
                          ChipKind.info => AppColors.info,
                          _ => AppColors.warning,
                        },
                      ),
                ],
              ),
              const SizedBox(height: 18),
              ActivityCard(
                title: 'Recent Case Activity',
                viewAll: false,
                items: [
                  for (final a in asList(_d['activity']))
                    Act(
                      switch ('${a['kind']}') {
                        'note' => Icons.sticky_note_2_outlined,
                        'assigned' => Icons.person_add_alt_outlined,
                        'resolved' => Icons.task_alt_rounded,
                        'escalated' => Icons.priority_high_rounded,
                        'attachment' => Icons.attach_file_rounded,
                        _ => Icons.gavel_rounded,
                      },
                      '${a['kind']}' == 'escalated'
                          ? AppColors.danger
                          : AppColors.brand,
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

// ── Case window ─────────────────────────────────────────────────────────────

class CaseDialog extends StatefulWidget {
  const CaseDialog({super.key, required this.id});
  final String id;

  @override
  State<CaseDialog> createState() => _CaseDialogState();
}

class _CaseDialogState extends State<CaseDialog> {
  Json? _c;
  String? _error;
  final _repo = OpsRepo.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await _repo.caseGet(widget.id);
      if (mounted) setState(() => _c = c);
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

  Future<void> _status() async {
    final st = await pickOption(context, 'Change status', [
      for (final e in caseStatuses.entries)
        if (e.key != 'resolved' && e.key != 'closed') (e.key, e.value),
    ]);
    if (st == null || !mounted) return;
    final r = await askReason(
      context,
      title: 'Change status to ${caseStatuses[st]}',
      confirm: 'Save',
    );
    if (r == null) return;
    _run(
      () => _repo.caseUpdate(widget.id, status: st, reason: r),
      'Status updated',
    );
  }

  Future<void> _priority() async {
    final p = await pickOption(context, 'Priority', const [
      ('urgent', 'Urgent'),
      ('high', 'High'),
      ('medium', 'Medium'),
      ('low', 'Low'),
    ]);
    if (p == null || !mounted) return;
    final r = await askReason(
      context,
      title: 'Change priority to ${cap(p)}',
      confirm: 'Save',
    );
    if (r == null) return;
    _run(
      () => _repo.caseUpdate(widget.id, priority: p, reason: r),
      'Priority updated',
    );
  }

  Future<void> _assign() async {
    try {
      final admins = await _repo.assignable();
      if (!mounted) return;
      final id = await pickAdmin(context, admins);
      if (id == null || !mounted) return;
      final r = await askReason(
        context,
        title: 'Assign case',
        confirm: 'Assign',
        hint: 'Optional note for the assignee',
      );
      if (r == null) return;
      _run(() => _repo.caseAssign(widget.id, id, r), 'Case assigned');
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  Future<void> _resolve() async {
    final res = await askReason(
      context,
      title: 'Resolve case',
      message:
          'Describe the outcome. It is saved on the case and in the audit log.',
      confirm: 'Resolve',
      hint: 'Resolution, e.g. refund of SFZ 2,000 approved (ADJ-…), user informed',
    );
    if (res == null) return;
    _run(
      () => _repo.caseUpdate(
        widget.id,
        status: 'resolved',
        resolution: res,
        reason: res,
      ),
      'Case resolved',
    );
  }

  Future<void> _close() async {
    final r = await askReason(context, title: 'Close case', confirm: 'Close');
    if (r == null) return;
    _run(
      () => _repo.caseUpdate(widget.id, status: 'closed', reason: r),
      'Case closed',
    );
  }

  Future<void> _attach() async {
    final f = await pickFile();
    if (f == null) return;
    if (f.$2.length > 10 * 1024 * 1024) {
      if (mounted) toast(context, 'Files must be under 10 MB');
      return;
    }
    _run(() => _repo.caseAttach(widget.id, f.$1, f.$2), 'File attached');
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final canManage = AdminSession.instance.can('disputes.manage');
    final open =
        c != null && c['status'] != 'resolved' && c['status'] != 'closed';
    if (_error != null) {
      return DetailFrame(
        title: 'Case',
        children: [EmptyState(_error!, icon: Icons.error_outline)],
      );
    }
    if (c == null) {
      return const DetailFrame(title: 'Case', loading: true, children: []);
    }
    final files = asList(c['files']);
    final timeline = asList(c['timeline']);
    return DetailFrame(
      title: '${c['ref']} · ${str(c['subject'])}',
      subtitle:
          'Opened ${fmtDateTime(ts(c['created_at']))} by ${str(c['created_name'], 'system')}',
      chips: [
        StatusChip(
          caseStatuses[c['status']] ?? '',
          kind: caseKind(str(c['status'])),
        ),
        TintTag(cap(str(c['priority'])), priorityColor(str(c['priority']))),
        TintTag(str(c['category']), AppColors.brand),
      ],
      actions: [
        if (canManage)
          OutlineButtonBox(
            label: 'Attach file',
            icon: Icons.attach_file_rounded,
            onTap: _attach,
          ),
        if (canManage && open)
          OutlineButtonBox(label: 'Priority', onTap: _priority),
        if (AdminSession.instance.can('disputes.assign') && open)
          OutlineButtonBox(
            label: 'Assign',
            icon: Icons.person_add_alt_outlined,
            onTap: _assign,
          ),
        if (canManage && open)
          OutlineButtonBox(label: 'Change status', onTap: _status),
        if (canManage && open)
          PrimaryButton(
            label: 'Resolve',
            icon: Icons.task_alt_rounded,
            onTap: _resolve,
          ),
        if (canManage && c['status'] == 'resolved')
          OutlineButtonBox(label: 'Close case', onTap: _close),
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
                InfoLine('Name', str(c['user_name'], 'No user linked')),
                InfoLine('Phone', str(c['user_phone'])),
                InfoLine('SFZ no.', str(c['user_sfz'])),
                if (c['user_id'] != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: LinkText(
                      'Open profile',
                      onTap: () {
                        Navigator.pop(context);
                        context.go('/users/${c['user_id']}');
                      },
                    ),
                  ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PanelSection('Case'),
                InfoLine('Assigned to', str(c['assigned_name'], 'Unassigned')),
                InfoLine('Related reference', str(c['related_ref'])),
                if (c['amount'] != null)
                  InfoLine('Amount involved', sfz(n(c['amount']))),
                InfoLine(
                  'Source',
                  '${cap(str(c['source']))} ${str(c['source_ref'], '')}',
                ),
                if (c['resolved_at'] != null)
                  InfoLine('Resolved', fmtDateTime(ts(c['resolved_at']))),
              ],
            ),
          ],
        ),
        if (c['description'] != null) ...[
          const PanelSection('Description'),
          SelectableText(
            str(c['description']),
            style: const TextStyle(fontSize: 13),
          ),
        ],
        if (c['resolution'] != null) ...[
          const PanelSection('Resolution'),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.successSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              str(c['resolution']),
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
        const PanelSection('Evidence'),
        if (files.isEmpty)
          const Text(
            'No files attached.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          )
        else
          for (final f in files)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.insert_drive_file_outlined, size: 20),
              title: Text(str(f['name']), style: const TextStyle(fontSize: 13)),
              subtitle: Text(
                '${str(f['uploaded_name'])} · ${fmtDateTime(ts(f['created_at']))}',
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () async {
                try {
                  openUrl(await _repo.fileUrl('${f['path']}'));
                } catch (e) {
                  if (context.mounted) toast(context, friendlyError(e));
                }
              },
            ),
        const PanelSection('History'),
        for (final (i, e) in timeline.indexed)
          TimelineEntry(
            title:
                '${cap(str(e['kind']))}${e['body'] == null ? '' : ': ${e['body']}'}',
            by: str(e['admin_name'], 'System'),
            time: fmtDateTime(ts(e['created_at'])),
            color: switch ('${e['kind']}') {
              'escalated' => AppColors.danger,
              'resolved' => AppColors.success,
              'note' => AppColors.info,
              _ => AppColors.brand,
            },
            last: i == timeline.length - 1,
          ),
        if (canManage) ...[
          const SizedBox(height: 10),
          ComposeBox(
            hint: 'Add an investigation note',
            label: 'Add note',
            onSend: (t) =>
                _run(() => _repo.caseNote(widget.id, t), 'Note added'),
          ),
        ],
      ],
    );
  }
}

class _NewCaseDialog extends StatefulWidget {
  const _NewCaseDialog();

  @override
  State<_NewCaseDialog> createState() => _NewCaseDialogState();
}

class _NewCaseDialogState extends State<_NewCaseDialog> {
  final _subject = TextEditingController();
  final _desc = TextEditingController();
  final _ref = TextEditingController();
  final _amount = TextEditingController();
  String _cat = caseCategories.first;
  String _prio = 'medium';
  String? _userId;
  String? _userName;
  String? _error;
  bool _busy = false;

  Future<void> _save() async {
    if (_subject.text.trim().length < 4) {
      setState(() => _error = 'Give the case a short subject.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await OpsRepo.instance.caseCreate(
        user: _userId,
        category: _cat,
        priority: _prio,
        subject: _subject.text.trim(),
        description: _desc.text.trim(),
        relatedRef: _ref.text.trim(),
        amount: double.tryParse(_amount.text.replaceAll(',', '').trim()),
      );
      if (mounted) Navigator.pop(context, '${r['id']}');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New case'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FieldBlock(
                'User',
                OutlineButtonBox(
                  label: _userName ?? 'Choose user (optional)',
                  icon: Icons.person_search_outlined,
                  onTap: () async {
                    final u = await pickUser(context);
                    if (u != null) {
                      setState(() {
                        _userId = u.id;
                        _userName = '${u.name} · ${u.phone}';
                      });
                    }
                  },
                ),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Category',
                DropdownButtonFormField<String>(
                  initialValue: _cat,
                  decoration: fieldDecoration(''),
                  items: [
                    for (final c in caseCategories)
                      DropdownMenuItem(value: c, child: Text(c)),
                  ],
                  onChanged: (v) => setState(() => _cat = v ?? _cat),
                ),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Priority',
                DropdownButtonFormField<String>(
                  initialValue: _prio,
                  decoration: fieldDecoration(''),
                  items: const [
                    DropdownMenuItem(value: 'urgent', child: Text('Urgent')),
                    DropdownMenuItem(value: 'high', child: Text('High')),
                    DropdownMenuItem(value: 'medium', child: Text('Medium')),
                    DropdownMenuItem(value: 'low', child: Text('Low')),
                  ],
                  onChanged: (v) => setState(() => _prio = v ?? _prio),
                ),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Subject',
                TextField(
                  controller: _subject,
                  decoration: fieldDecoration('Short summary'),
                ),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Description',
                TextField(
                  controller: _desc,
                  maxLines: 4,
                  decoration: fieldDecoration('What happened?'),
                ),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Related reference (optional)',
                TextField(
                  controller: _ref,
                  decoration: fieldDecoration(
                    'Transaction, gift card or ticket reference',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Amount involved in SFZ (optional)',
                TextField(
                  controller: _amount,
                  decoration: fieldDecoration('e.g. 2000'),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(fontSize: 12, color: AppColors.danger),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Saving…' : 'Create case'),
        ),
      ],
    );
  }
}
