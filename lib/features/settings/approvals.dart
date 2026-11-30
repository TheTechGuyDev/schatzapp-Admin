import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/ops_repo.dart';
import '../../data/live/users_repo.dart' show Json, asJson, asList;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/kit.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// Asks the signed-in Super Admin for their password and authenticator code
/// again. Returns true when confirmed.
Future<bool> reconfirmDialog(BuildContext context, {String why = ''}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _Reconfirm(why: why),
  );
  return ok == true;
}

class _Reconfirm extends StatefulWidget {
  const _Reconfirm({required this.why});
  final String why;

  @override
  State<_Reconfirm> createState() => _ReconfirmState();
}

class _ReconfirmState extends State<_Reconfirm> {
  final _pw = TextEditingController();
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _hide = true;

  Future<void> _go() async {
    if (_pw.text.isEmpty || _code.text.trim().length != 6) {
      setState(() => _error = 'Enter your password and the 6-digit code.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await AdminSession.instance.reconfirm(_pw.text, _code.text);
    if (!mounted) return;
    if (err == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _busy = false;
        _error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.verified_user_outlined, color: AppColors.brand),
          SizedBox(width: 10),
          Text('Confirm it is you'),
        ],
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.why.isEmpty ? '' : '${widget.why} '}Super Admin approvals need your password and authenticator code, checked within the last 10 minutes.',
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _pw,
              obscureText: _hide,
              decoration: fieldDecoration('Password').copyWith(
                suffixIcon: IconButton(
                  icon: Icon(
                    _hide
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                  onPressed: () => setState(() => _hide = !_hide),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              maxLength: 6,
              onSubmitted: (_) => _go(),
              decoration: fieldDecoration('6-digit authenticator code'),
            ),
            if (_error != null)
              Text(
                _error!,
                style: const TextStyle(fontSize: 12, color: AppColors.danger),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _go,
          child: Text(_busy ? 'Checking…' : 'Confirm'),
        ),
      ],
    );
  }
}

/// Reason, then password + code, then the request. Returns true when sent.
Future<bool> requestApproval(
  BuildContext context, {
  required String kind,
  String? target,
  Map<String, dynamic> payload = const {},
  required String title,
  required String message,
  bool solo = false,
}) async {
  final reason = await askReason(
    context,
    title: title,
    message: solo
        ? '$message\n\nYou are the only Super Admin, so you can add the second one yourself. From the third Super Admin onward, two Super Admins must approve.'
        : '$message\n\nA second Super Admin must approve within 24 hours before anything changes.',
    confirm: 'Continue',
  );
  if (reason == null || !context.mounted) return false;
  if (!await reconfirmDialog(context)) return false;
  try {
    final r = await OpsRepo.instance.approvalRequest(kind, target, payload, reason);
    if (!context.mounted) return false;
    if (r['error'] != null) {
      toast(context, '${r['error']}');
      return false;
    }
    toast(
      context,
      r['executed'] == true
          ? 'Done. The change is applied.'
          : 'Request sent. Waiting for a second Super Admin.',
    );
    return true;
  } catch (e) {
    if (context.mounted) toast(context, friendlyError(e));
    return false;
  }
}

String approvalKindLabel(String k) => switch (k) {
  'promote_super' => 'Promote to Super Admin',
  'remove_super' => 'Remove Super Admin',
  'bank_account' => 'Bank account change',
  'retention_change' => 'Retention change',
  'setting_change' => 'Critical setting',
  _ => cap(k.replaceAll('_', ' ')),
};

ChipKind approvalChip(String s) => switch (s) {
  'pending' => ChipKind.warning,
  'executed' => ChipKind.success,
  'rejected' => ChipKind.danger,
  _ => ChipKind.neutral,
};

/// Table of approval requests with approve / reject / cancel.
class ApprovalsTable extends StatefulWidget {
  const ApprovalsTable({
    super.key,
    this.tabs,
    this.tab = 0,
    this.onTab,
    this.reloadKey,
  });
  final List<String>? tabs;
  final int tab;
  final ValueChanged<int>? onTab;
  final Object? reloadKey;

  @override
  State<ApprovalsTable> createState() => _ApprovalsTableState();
}

class _ApprovalsTableState extends State<ApprovalsTable> {
  Json _d = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ApprovalsTable old) {
    super.didUpdateWidget(old);
    if (old.reloadKey != widget.reloadKey) _load();
  }

  Future<void> _load() async {
    try {
      final d = await OpsRepo.instance.approvals();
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

  Future<void> _approve(Json a) async {
    final r = await askReason(
      context,
      title: 'Approve ${a['ref']}',
      message:
          '${str(a['title'])}\nRequested by ${str(a['requested_name'])}: "${str(a['reason'])}"\n\nApproving applies the change immediately.',
      confirm: 'Continue',
    );
    if (r == null || !mounted) return;
    if (!await reconfirmDialog(context)) return;
    try {
      final err = await OpsRepo.instance.approvalApprove('${a['id']}', r);
      if (mounted) toast(context, err ?? 'Approved and applied');
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
    _load();
  }

  Future<void> _reject(Json a, bool mine) async {
    final r = await askReason(
      context,
      title: mine ? 'Cancel your request' : 'Reject ${a['ref']}',
      confirm: mine ? 'Cancel request' : 'Reject',
      danger: true,
    );
    if (r == null || !mounted) return;
    try {
      await OpsRepo.instance.approvalReject('${a['id']}', r);
      if (mounted) {
        toast(context, mine ? 'Request cancelled' : 'Request rejected');
      }
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
    _load();
  }

  void _open(Json a) {
    final approvals = asList(a['approvals']);
    final payload = asJson(a['payload']);
    final old = asJson(a['old_value']);
    showSidePanel<void>(
      context,
      title: '${a['ref']} · ${approvalKindLabel(str(a['kind']))}',
      subtitle: str(a['title']),
      body: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          StatusChip(
            cap(str(a['status'])),
            kind: approvalChip(str(a['status'])),
          ),
          const PanelSection('Request'),
          InfoLine('Requested by', str(a['requested_name'])),
          InfoLine('Reason', str(a['reason'])),
          InfoLine('Requested', fmtDateTime(ts(a['requested_at']))),
          InfoLine('Expires', fmtDateTime(ts(a['expires_at']))),
          if (a['target_name'] != null)
            InfoLine(
              'Admin',
              '${a['target_name']} · ${str(a['target_email'], '')}',
            ),
          if (payload.isNotEmpty) ...[
            const PanelSection('New value'),
            for (final e in payload.entries)
              InfoLine(cap(e.key.replaceAll('_', ' ')), str(e.value)),
          ],
          if (old.isNotEmpty && a['kind'] != 'setting_change') ...[
            const PanelSection('Current value'),
            for (final e in old.entries.where(
              (e) => e.key != 'updated_at' && e.key != 'sort',
            ))
              InfoLine(cap(e.key.replaceAll('_', ' ')), str(e.value)),
          ],
          const PanelSection('Approvals (2 needed)'),
          for (final (i, x) in approvals.indexed)
            TimelineEntry(
              title: i == 0
                  ? 'Requested (approval 1 of 2)'
                  : 'Approved (2 of 2)',
              by: str(x['name']),
              time: fmtDateTime(ts(x['at'])),
              color: AppColors.success,
              last: i == approvals.length - 1 && a['status'] == 'pending',
            ),
          if (a['status'] != 'pending')
            TimelineEntry(
              title: cap(str(a['status'])),
              by: str(a['closed_name'], 'System'),
              time: fmtDateTime(ts(a['closed_at'])),
              note: a['close_reason'] as String?,
              color: a['status'] == 'executed'
                  ? AppColors.success
                  : AppColors.danger,
              last: true,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = asList(_d['rows']);
    final me = AdminSession.instance.userId;
    final iAmSuper = _d['i_am_super'] == true;
    return TableCard(
      title: widget.tabs == null ? 'Super Admin Approvals' : null,
      subtitle: widget.tabs == null
          ? 'Sensitive changes need two different Super Admins'
          : null,
      tabs: widget.tabs,
      tab: widget.tab,
      onTab: widget.onTab,
      toolbar: [
        OutlineButtonBox(
          label: 'Refresh',
          icon: Icons.refresh_rounded,
          onTap: _load,
        ),
      ],
      checkbox: false,
      cols: const [
        Col('Request', 30),
        Col('Requested by', 18),
        Col('Approvals', 12),
        Col('Status', 14),
        Col('Actions', 16, align: TextAlign.center),
      ],
      onRowTap: (i) => _open(rows[i]),
      rows: [
        for (final a in rows)
          [
            TwoLine(
              '${a['ref']} · ${str(a['title'])}',
              approvalKindLabel(str(a['kind'])),
            ),
            Row(
              children: [
                Avatar(name: str(a['requested_name'], '?'), size: 24),
                const SizedBox(width: 8),
                Expanded(
                  child: TwoLine(
                    str(a['requested_name']),
                    ago(ts(a['requested_at'])),
                    bold: false,
                  ),
                ),
              ],
            ),
            Text(
              '${asList(a['approvals']).length} of 2',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            StatusChip(
              a['status'] == 'pending'
                  ? 'Waiting for 2nd'
                  : cap(str(a['status'])),
              kind: approvalChip(str(a['status'])),
            ),
            if (a['status'] != 'pending' || !iAmSuper)
              const SizedBox()
            else if (a['requested_by'] == me)
              Center(child: LinkText('Cancel', onTap: () => _reject(a, true)))
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SquareIconButton(
                    icon: Icons.check_rounded,
                    tooltip: 'Approve',
                    color: AppColors.success,
                    onTap: () => _approve(a),
                  ),
                  const SizedBox(width: 6),
                  SquareIconButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Reject',
                    color: AppColors.danger,
                    onTap: () => _reject(a, false),
                  ),
                ],
              ),
          ],
      ],
      narrowRow: (i) => NarrowRow(
        leading: const TintIcon(Icons.how_to_reg_outlined, AppColors.brand),
        title: '${rows[i]['ref']} · ${str(rows[i]['title'])}',
        subtitle: str(rows[i]['requested_name']),
        trailing: StatusChip(
          cap(str(rows[i]['status'])),
          kind: approvalChip(str(rows[i]['status'])),
        ),
      ),
      empty: _loading ? 'Loading…' : (_error ?? 'No approval requests yet.'),
      footerNote:
          'There are ${_d['super_count'] ?? '—'} Super Admins. Each request needs the requester and a different Super Admin, '
          'both confirming with password and authenticator. Requests expire after 24 hours. Every attempt is logged.',
    );
  }
}
