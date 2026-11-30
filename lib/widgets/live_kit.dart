import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/live/admin_repo.dart' show friendlyError;
import '../data/live/fmt.dart';
import '../data/live/users_repo.dart';
import '../data/user_models.dart';
import '../theme/app_colors.dart';
import 'avatar.dart';
import 'table.dart';
import 'kit.dart';
import 'ui.dart';

/// Search-as-you-type picker for an app user. Returns null when cancelled.
Future<AdminUser?> pickUser(
  BuildContext context, {
  String title = 'Choose user',
}) {
  return showDialog<AdminUser>(
    context: context,
    builder: (_) => _UserPicker(title: title),
  );
}

class _UserPicker extends StatefulWidget {
  const _UserPicker({required this.title});
  final String title;

  @override
  State<_UserPicker> createState() => _UserPickerState();
}

class _UserPickerState extends State<_UserPicker> {
  Timer? _t;
  List<AdminUser> _rows = [];
  bool _busy = false;
  String? _error;

  void _search(String q) {
    _t?.cancel();
    if (q.trim().length < 2) {
      setState(() => _rows = []);
      return;
    }
    _t = Timer(const Duration(milliseconds: 350), () async {
      setState(() => _busy = true);
      try {
        final r = await UsersRepo.instance.search(q.trim());
        if (mounted) setState(() => _rows = r);
      } catch (e) {
        if (mounted) setState(() => _error = friendlyError(e));
      }
      if (mounted) setState(() => _busy = false);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        height: 360,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              onChanged: _search,
              decoration: fieldDecoration(
                'Name, phone, username, email or SFZ no.',
              ),
            ),
            const SizedBox(height: 10),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            if (_error != null)
              Text(
                _error!,
                style: const TextStyle(color: AppColors.danger, fontSize: 12),
              ),
            Expanded(
              child: ListView(
                children: [
                  for (final u in _rows)
                    ListTile(
                      dense: true,
                      leading: Avatar(name: u.name, size: 32),
                      title: Text(
                        u.name,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        [
                          u.phone,
                          if (u.hasWallet) u.sfzNo,
                        ].where((x) => x.isNotEmpty).join(' · '),
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      onTap: () => Navigator.pop(context, u),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

/// Picks one admin from [admins] (id, name, role). Returns the id.
Future<String?> pickAdmin(
  BuildContext context,
  List<Json> admins, {
  String title = 'Assign to',
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(title),
      children: [
        for (final a in admins)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, '${a['id']}'),
            child: Row(
              children: [
                Avatar(name: str(a['name'], '?'), size: 28),
                const SizedBox(width: 10),
                Expanded(child: TwoLine(str(a['name']), str(a['role'], ''))),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Picks one option from a list. Returns the value.
Future<String?> pickOption(
  BuildContext context,
  String title,
  List<(String, String)> options,
) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(title),
      children: [
        for (final o in options)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, o.$1),
            child: Text(o.$2, style: const TextStyle(fontSize: 13.5)),
          ),
      ],
    ),
  );
}

/// Large detail window used by cases, tickets and reports.
class DetailFrame extends StatelessWidget {
  const DetailFrame({
    super.key,
    required this.title,
    this.subtitle,
    this.chips = const [],
    required this.children,
    this.actions = const [],
    this.loading = false,
  });

  final String title;
  final String? subtitle;
  final List<Widget> chips;
  final List<Widget> children;
  final List<Widget> actions;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.all(18),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860, maxHeight: 820),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 10, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            subtitle!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                        if (chips.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(spacing: 8, runSpacing: 6, children: chips),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context, true),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Flexible(
              child: loading
                  ? const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(22, 14, 22, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: children,
                      ),
                    ),
            ),
            if (actions.isNotEmpty) ...[
              const Divider(height: 1, color: AppColors.border),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  runSpacing: 10,
                  children: actions,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Text box with a send button (notes, replies).
class ComposeBox extends StatefulWidget {
  const ComposeBox({
    super.key,
    required this.hint,
    required this.label,
    required this.onSend,
  });
  final String hint;
  final String label;
  final Future<void> Function(String) onSend;

  @override
  State<ComposeBox> createState() => _ComposeBoxState();
}

class _ComposeBoxState extends State<ComposeBox> {
  final _c = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: TextField(
            controller: _c,
            minLines: 1,
            maxLines: 4,
            style: const TextStyle(fontSize: 13),
            decoration: fieldDecoration(widget.hint),
          ),
        ),
        const SizedBox(width: 10),
        PrimaryButton(
          label: _busy ? '…' : widget.label,
          onTap: _busy
              ? null
              : () async {
                  final t = _c.text.trim();
                  if (t.length < 3) return;
                  setState(() => _busy = true);
                  try {
                    await widget.onSend(t);
                    _c.clear();
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
        ),
      ],
    );
  }
}

/// Client-side pagination of an in-memory list.
(List<T>, int, int) pageOf<T>(List<T> all, int page, int per) {
  final last = (all.length / per).ceil().clamp(1, 1 << 20);
  final p = page.clamp(1, last);
  return (all.skip((p - 1) * per).take(per).toList(), last, p);
}

String pageInfo(int total, int page, int per, int shown, String noun) =>
    total == 0
    ? 'No results'
    : 'Showing ${(page - 1) * per + 1} to ${(page - 1) * per + shown} of $total $noun';

/// Builds a CSV string from rows of maps (keys of the first row are the columns).
String toCsv(List<Json> rows) {
  if (rows.isEmpty) return '';
  final cols = rows.first.keys.toList();
  String c(Object? v) => '"${'${v ?? ''}'.replaceAll('"', '""')}"';
  final b = StringBuffer(cols.map(c).join(','))..writeln();
  for (final r in rows) {
    b.writeln(cols.map((k) => c(r[k])).join(','));
  }
  return b.toString();
}
