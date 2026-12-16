import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/ops_repo.dart';
import '../../data/live/users_repo.dart' show Json, asJson, asList;
import '../../theme/app_colors.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/kit.dart';
import '../../widgets/live_kit.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// Notifications (live): messages from SchatzApp to users. They appear in the
/// app's Notifications screen (campaign icon). Push notifications are parked
/// and will reuse these messages once built.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

const _audiences = {
  'all': 'All users',
  'country': 'Users in a country',
  'user': 'One user',
  'wallet': 'Wallet holders',
  'kyc_verified': 'KYC verified users',
  'inactive': 'Inactive 30+ days',
};

String _typeLabel(String t) => switch (t) {
  'admin_message' => 'From SchatzApp',
  'friend_request' => 'Friend requests',
  'friend_accepted' => 'Friend accepted',
  'message_request' => 'Message requests',
  'new_login' => 'New sign-in alerts',
  _ => cap(t.replaceAll('_', ' ')),
};

class _NotificationsPageState extends State<NotificationsPage> {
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
      final d = await OpsRepo.instance.notifications();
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

  Future<void> _compose({Json? template}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _Composer(
        countries: asList(_d['countries']),
        templates: asList(_d['templates']),
        template: template,
      ),
    );
    if (ok == true) _load();
  }

  Future<void> _template([Json? t]) async {
    final name = TextEditingController(text: str(t?['name'], ''));
    final title = TextEditingController(text: str(t?['title'], ''));
    final body = TextEditingController(text: str(t?['body'], ''));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t == null ? 'New template' : 'Edit template'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FieldBlock(
                'Template name',
                TextField(
                  controller: name,
                  decoration: fieldDecoration('e.g. Maintenance notice'),
                ),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Title',
                TextField(
                  controller: title,
                  decoration: fieldDecoration('Shown in bold'),
                ),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Message',
                TextField(
                  controller: body,
                  maxLines: 4,
                  decoration: fieldDecoration(''),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await OpsRepo.instance.templateSave(
        t?['id'] as String?,
        name.text,
        title.text,
        body.text,
      );
      if (mounted) toast(context, 'Template saved');
      _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = asList(_d['broadcasts']);
    final tpl = asList(_d['templates']);
    final totals = asJson(_d['totals']);
    final byType = asList(_d['by_type']);
    final sent = n(totals['sent']);
    final read = n(totals['read']);
    final canSend = AdminSession.instance.can('notifications.send');
    String v(num x) => _loading ? '—' : groupDigits(x);
    final typeTotal = byType.fold<double>(0, (a, x) => a + n(x['count']));
    const colors = [
      AppColors.brand,
      AppColors.success,
      AppColors.info,
      AppColors.warning,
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
              label: 'Messages Delivered',
              value: v(sent),
              change: 'in-app, from SchatzApp',
              icon: Icons.campaign_outlined,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Opened',
              value: v(read),
              change: sent == 0
                  ? '—'
                  : '${(read / sent * 100).toStringAsFixed(1)}% read rate',
              icon: Icons.mark_email_read_outlined,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Broadcasts Sent',
              value: v(b.length),
              change: b.isEmpty
                  ? 'none yet'
                  : 'last ${ago(ts(b.first['created_at']))}',
              icon: Icons.send_outlined,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
            StatCard(
              label: 'Templates',
              value: v(tpl.length),
              change: 'ready to reuse',
              icon: Icons.description_outlined,
              color: AppColors.warning,
              background: AppColors.warningSoft,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(
          main: _tab == 0
              ? TableCard(
                  tabs: const ['Broadcasts', 'Templates'],
                  tab: _tab,
                  onTab: (i) => setState(() => _tab = i),
                  toolbar: [
                    OutlineButtonBox(
                      label: 'Refresh',
                      icon: Icons.refresh_rounded,
                      onTap: _load,
                    ),
                    if (canSend)
                      PrimaryButton(
                        label: 'Send Notification',
                        icon: Icons.send_rounded,
                        onTap: _compose,
                      ),
                  ],
                  checkbox: false,
                  cols: const [
                    Col('Message', 34),
                    Col('Audience', 18),
                    Col('Recipients', 10, align: TextAlign.right),
                    Col('Opened', 12, align: TextAlign.right),
                    Col('Sent by', 14),
                    Col('Sent', 12),
                  ],
                  onRowTap: (i) => showSidePanel<void>(
                    context,
                    title: str(b[i]['title']),
                    subtitle: fmtDateTime(ts(b[i]['created_at'])),
                    body: (_) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 10),
                        SelectableText(
                          str(b[i]['body']),
                          style: const TextStyle(fontSize: 13),
                        ),
                        const PanelSection('Delivery'),
                        InfoLine('Audience', str(b[i]['audience_label'])),
                        InfoLine(
                          'Recipients',
                          groupDigits(n(b[i]['recipients'])),
                        ),
                        InfoLine('Opened', groupDigits(n(b[i]['read']))),
                        InfoLine('Sent by', str(b[i]['sent_name'])),
                      ],
                    ),
                  ),
                  rows: [
                    for (final x in b)
                      [
                        TwoLine(str(x['title']), str(x['body'])),
                        Text(
                          str(x['audience_label']),
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          groupDigits(n(x['recipients'])),
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                        Text(
                          n(x['recipients']) == 0
                              ? '—'
                              : '${groupDigits(n(x['read']))} (${(n(x['read']) / n(x['recipients']) * 100).round()}%)',
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          str(x['sent_name']),
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          ago(ts(x['created_at'])),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                  ],
                  narrowRow: (i) => NarrowRow(
                    leading: const TintIcon(
                      Icons.campaign_outlined,
                      AppColors.brand,
                    ),
                    title: str(b[i]['title']),
                    subtitle:
                        '${str(b[i]['audience_label'])} · ${groupDigits(n(b[i]['recipients']))} users',
                    trailing: Text(
                      ago(ts(b[i]['created_at'])),
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  empty: _loading
                      ? 'Loading…'
                      : (_error ?? 'No notifications sent yet.'),
                )
              : TableCard(
                  tabs: const ['Broadcasts', 'Templates'],
                  tab: _tab,
                  onTab: (i) => setState(() => _tab = i),
                  toolbar: [
                    if (canSend)
                      PrimaryButton(
                        label: 'New Template',
                        icon: Icons.add_rounded,
                        onTap: _template,
                      ),
                  ],
                  checkbox: false,
                  cols: const [
                    Col('Template', 22),
                    Col('Title', 24),
                    Col('Message', 36),
                    Col('', 18, align: TextAlign.right),
                  ],
                  rows: [
                    for (final t in tpl)
                      [
                        Text(
                          str(t['name']),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          str(t['title']),
                          style: const TextStyle(fontSize: 12.5),
                        ),
                        Text(
                          str(t['body']),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                        if (canSend)
                          Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 6,
                            children: [
                              SquareIconButton(
                                icon: Icons.send_rounded,
                                tooltip: 'Use',
                                onTap: () => _compose(template: t),
                              ),
                              SquareIconButton(
                                icon: Icons.edit_outlined,
                                tooltip: 'Edit',
                                onTap: () => _template(t),
                              ),
                              SquareIconButton(
                                icon: Icons.delete_outline_rounded,
                                tooltip: 'Delete',
                                color: AppColors.danger,
                                onTap: () async {
                                  try {
                                    await OpsRepo.instance.templateDelete(
                                      '${t['id']}',
                                    );
                                    _load();
                                  } catch (e) {
                                    if (context.mounted) {
                                      toast(context, friendlyError(e));
                                    }
                                  }
                                },
                              ),
                            ],
                          )
                        else
                          const SizedBox(),
                      ],
                  ],
                  narrowRow: (i) => NarrowRow(
                    leading: const TintIcon(
                      Icons.description_outlined,
                      AppColors.warning,
                    ),
                    title: str(tpl[i]['name']),
                    subtitle: str(tpl[i]['title']),
                    trailing: const SizedBox(),
                  ),
                  empty: 'No templates yet.',
                ),
          side: SideStack(
            children: [
              const HelpCard(
                'Messages arrive in the app\'s Notifications screen with the SchatzApp icon. Push notifications to the lock screen are not built yet; when they are, these messages will also be pushed.',
              ),
              const SizedBox(height: 18),
              DonutCard(
                title: 'All Notifications by Type',
                centerTop: groupDigits(typeTotal),
                centerBottom: 'in the app',
                items: [
                  for (final (i, x) in byType.take(6).indexed)
                    (
                      _typeLabel('${x['type']}'),
                      n(x['count']),
                      colors[i % colors.length],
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

class _Composer extends StatefulWidget {
  const _Composer({
    required this.countries,
    required this.templates,
    this.template,
  });
  final List<Json> countries;
  final List<Json> templates;
  final Json? template;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  late final _title = TextEditingController(
    text: str(widget.template?['title'], ''),
  );
  late final _body = TextEditingController(
    text: str(widget.template?['body'], ''),
  );
  final _reason = TextEditingController();
  String _aud = 'all';
  String? _country;
  String? _userId;
  String? _userName;
  String? _error;
  bool _busy = false;

  Future<void> _send() async {
    final value = switch (_aud) {
      'user' => _userId,
      'country' => _country,
      _ => null,
    };
    if ((_aud == 'user' || _aud == 'country') && value == null) {
      setState(
        () => _error = _aud == 'user'
            ? 'Choose the user.'
            : 'Choose the country.',
      );
      return;
    }
    if (_reason.text.trim().length < 10) {
      setState(
        () => _error =
            'Give a reason of at least 10 characters (kept in the audit log).',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await OpsRepo.instance.notify(
        _title.text,
        _body.text,
        _aud,
        value,
        _reason.text.trim(),
      );
      if (mounted) {
        toast(context, 'Sent to ${groupDigits(n(r['recipients']))} users');
        Navigator.pop(context, true);
      }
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
      title: const Text('Send notification'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.templates.isNotEmpty) ...[
                FieldBlock(
                  'Start from a template (optional)',
                  DropdownButtonFormField<String>(
                    decoration: fieldDecoration('Choose template'),
                    items: [
                      for (final t in widget.templates)
                        DropdownMenuItem(
                          value: '${t['id']}',
                          child: Text(str(t['name'])),
                        ),
                    ],
                    onChanged: (id) {
                      final t = widget.templates.firstWhere(
                        (x) => '${x['id']}' == id,
                      );
                      setState(() {
                        _title.text = str(t['title'], '');
                        _body.text = str(t['body'], '');
                      });
                    },
                  ),
                ),
                const SizedBox(height: 10),
              ],
              FieldBlock(
                'Send to',
                DropdownButtonFormField<String>(
                  initialValue: _aud,
                  decoration: fieldDecoration(''),
                  items: [
                    for (final e in _audiences.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() => _aud = v ?? 'all'),
                ),
              ),
              if (_aud == 'country') ...[
                const SizedBox(height: 10),
                FieldBlock(
                  'Country',
                  DropdownButtonFormField<String>(
                    initialValue: _country,
                    isExpanded: true,
                    decoration: fieldDecoration('Choose country'),
                    items: [
                      for (final c in widget.countries)
                        DropdownMenuItem(
                          value: '${c['code']}',
                          // Users in the country, with those active in the
                          // last 2 months on the right.
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${c['name']} (${c['dial']})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '${groupDigits(n(c['active']))} active',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.success,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                ' / ${groupDigits(n(c['users']))}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => _country = v),
                  ),
                ),
              ],
              if (_aud == 'user') ...[
                const SizedBox(height: 10),
                OutlineButtonBox(
                  label: _userName ?? 'Choose user',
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
              ],
              const SizedBox(height: 10),
              FieldBlock(
                'Title',
                TextField(
                  controller: _title,
                  maxLength: 120,
                  decoration: fieldDecoration('Shown in bold'),
                ),
              ),
              FieldBlock(
                'Message',
                TextField(
                  controller: _body,
                  maxLines: 4,
                  maxLength: 1000,
                  decoration: fieldDecoration('What users will read'),
                ),
              ),
              FieldBlock(
                'Reason (audit log)',
                TextField(
                  controller: _reason,
                  decoration: fieldDecoration('Why this is being sent'),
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
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _send,
          child: Text(_busy ? 'Sending…' : 'Send'),
        ),
      ],
    );
  }
}
