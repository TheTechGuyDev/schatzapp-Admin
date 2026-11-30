import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/users_repo.dart';
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/kit.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// KYC Verification (live): submissions from the app, reviewed against the
/// ID documents in private storage. Decisions update the wallet and are
/// recorded in the audit log.
class KycPage extends StatefulWidget {
  const KycPage({super.key});

  @override
  State<KycPage> createState() => _KycPageState();
}

/// Rejection codes the app understands (wallet_verify_fail screen).
const rejectionReasons = {
  'id_reupload': 'ID document unclear or invalid, upload again',
  'proof_of_address': 'Proof of address needed',
  'age_mismatch': 'Age or date of birth does not match',
};

String _status(Json k) => k['status'] == 'pending' && k['escalated'] == true
    ? 'escalated'
    : '${k['status']}';

ChipKind _kind(String s) => switch (s) {
  'verified' => ChipKind.success,
  'rejected' => ChipKind.danger,
  'escalated' => ChipKind.brand,
  _ => ChipKind.warning,
};

class _KycPageState extends State<KycPage> {
  int _tab = 1;
  String _q = '';
  Json _d = {};
  bool _loading = true;
  String? _error;

  static const _tabs = ['All', 'Pending', 'Verified', 'Rejected', 'Escalated'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await UsersRepo.instance.kyc();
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
    return asList(_d['rows']).where((k) {
      final st = _status(k);
      final ok = switch (_tab) {
        1 => st == 'pending',
        2 => st == 'verified',
        3 => st == 'rejected',
        4 => st == 'escalated',
        _ => true,
      };
      if (!ok) return false;
      if (q.isEmpty) return true;
      return [
        k['user_name'],
        k['first_name'],
        k['last_name'],
        k['email'],
        k['phone'],
        k['sfz_no'],
        k['id'],
      ].any((v) => '${v ?? ''}'.toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _review(Json k) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _ReviewDialog(sub: k),
    );
    if (ok == true && mounted) {
      toast(context, 'Decision saved');
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = asJson(_d['stats']);
    String v(String k) => _d.isEmpty ? '—' : groupDigits(n(s[k]));
    final total = n(s['total']) == 0 ? 1 : n(s['total']);
    final rows = _rows;
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 200,
          maxColumns: 4,
          gap: 18,
          allowedColumns: const [1, 2, 4],
          children: [
            StatCard(
              label: 'Waiting for Review',
              value: v('pending'),
              change: '${v('escalated')} escalated',
              icon: Icons.hourglass_top_rounded,
              color: AppColors.warning,
              background: AppColors.warningSoft,
              positive: false,
            ),
            StatCard(
              label: 'Verified',
              value: v('verified'),
              change:
                  '${(n(s['verified']) / total * 100).toStringAsFixed(0)}% of submissions',
              icon: Icons.verified_outlined,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Rejected',
              value: v('rejected'),
              change: 'asked to resubmit',
              icon: Icons.cancel_outlined,
              color: AppColors.danger,
              background: AppColors.dangerSoft,
              positive: false,
            ),
            StatCard(
              label: 'Decided Today',
              value: v('today'),
              change: '${v('total')} submissions in total',
              icon: Icons.task_alt_rounded,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(
          main: TableCard(
            tabs: _tabs,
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
              SearchBox(
                hint: 'Name, email, phone or SFZ no.',
                width: 280,
                onChanged: (q) => setState(() => _q = q.trim()),
              ),
            ],
            checkbox: false,
            cols: const [
              Col('Applicant', 24),
              Col('Name on ID', 18),
              Col('Document', 14),
              Col('Country', 10),
              Col('Submitted', 14),
              Col('Status', 12),
              Col('Review', 8, align: TextAlign.center),
            ],
            onRowTap: (i) => _review(rows[i]),
            rows: [
              for (final k in rows)
                [
                  Row(
                    children: [
                      Avatar(name: str(k['user_name'], '?'), size: 30),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TwoLine(
                          str(k['user_name']),
                          str(k['email'] ?? k['phone'], ''),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${str(k['first_name'], '')} ${str(k['last_name'], '')}'
                        .trim(),
                    style: const TextStyle(fontSize: 12),
                  ),
                  Text(
                    cap(str(k['id_type']).replaceAll('_', ' ')),
                    style: const TextStyle(fontSize: 12),
                  ),
                  Text(str(k['country']), style: const TextStyle(fontSize: 12)),
                  TwoLine(
                    fmtDate(ts(k['submitted_at'] ?? k['created_at'])),
                    ago(ts(k['submitted_at'] ?? k['created_at'])),
                    bold: false,
                  ),
                  DotChip(cap(_status(k)), kind: _kind(_status(k))),
                  Center(
                    child: SquareIconButton(
                      icon: Icons.fact_check_outlined,
                      tooltip: 'Review',
                      onTap: () => _review(k),
                    ),
                  ),
                ],
            ],
            narrowRow: (i) => NarrowRow(
              leading: Avatar(name: str(rows[i]['user_name'], '?'), size: 34),
              title: str(rows[i]['user_name']),
              subtitle:
                  '${cap(str(rows[i]['id_type']).replaceAll('_', ' '))} · ${ago(ts(rows[i]['submitted_at'] ?? rows[i]['created_at']))}',
              trailing: DotChip(
                cap(_status(rows[i])),
                kind: _kind(_status(rows[i])),
              ),
            ),
            empty: _loading ? 'Loading…' : (_error ?? 'Nothing in this list.'),
            footerNote: 'Documents open through links that expire after 5 minutes. Opening them and every decision are recorded.',
          ),
          side: SideStack(
            children: [
              DonutCard(
                title: 'Submissions',
                centerTop: v('total'),
                centerBottom: 'total',
                items: [
                  (
                    'Pending',
                    n(s['pending']) - n(s['escalated']),
                    AppColors.warning,
                  ),
                  ('Escalated', n(s['escalated']), AppColors.brand),
                  ('Verified', n(s['verified']), AppColors.success),
                  ('Rejected', n(s['rejected']), AppColors.danger),
                ],
              ),
              const SizedBox(height: 18),
              const HelpCard(
                'Approving sets the wallet to verified straight away. Rejecting tells the user in the app which part to fix. Escalate when you need a second opinion.',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog({required this.sub});
  final Json sub;

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  final _note = TextEditingController();
  final _reasons = <String>{};
  Map<String, String?>? _docs;
  bool _loadingDocs = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _openDocs() async {
    setState(() => _loadingDocs = true);
    try {
      final d = await UsersRepo.instance.kycDocuments('${widget.sub['id']}');
      if (mounted) setState(() => _docs = d);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
    if (mounted) setState(() => _loadingDocs = false);
  }

  Future<void> _decide(String decision) async {
    final note = _note.text.trim();
    if (note.length < 10) {
      setState(() => _error = 'Add a review note of at least 10 characters.');
      return;
    }
    if (decision == 'rejected' && _reasons.isEmpty) {
      setState(() => _error = 'Choose what the user needs to fix.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await UsersRepo.instance.kycDecide(
        '${widget.sub['id']}',
        decision,
        _reasons.toList(),
        note,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  Widget _doc(String label, String? url) {
    return Container(
      height: 170,
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: url == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.image_not_supported_outlined,
                    color: AppColors.grey,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$label not uploaded',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                InkWell(
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (_) => Dialog(
                      child: InteractiveViewer(child: Image.network(url)),
                    ),
                  ),
                  child: Image.network(
                    url,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const Center(
                      child: Text(
                        'Could not load',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      label,
                      style: const TextStyle(fontSize: 11, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.sub;
    final st = _status(s);
    final open = s['status'] == 'pending';
    final canDecide = AdminSession.instance.can('kyc.decide');
    final details = [
      (
        'Name on ID',
        '${str(s['first_name'], '')} ${str(s['last_name'], '')}'.trim(),
      ),
      ('Account name', str(s['user_name'])),
      ('Date of birth', str(s['date_of_birth'])),
      ('Gender', cap(str(s['gender']))),
      ('Document', cap(str(s['id_type']).replaceAll('_', ' '))),
      ('Country', str(s['country'])),
      (
        'Address',
        [
          s['street_address'],
          s['city'],
          s['state'],
          s['postcode'],
        ].where((x) => x != null && '$x'.isNotEmpty).join(', '),
      ),
      ('Email', str(s['email'])),
      ('Phone', str(s['phone'])),
      ('Submitted', fmtDateTime(ts(s['submitted_at'] ?? s['created_at']))),
    ];
    final docs = _docs;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Avatar(name: str(s['user_name'], '?'), size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TwoLine(
                      str(s['user_name']),
                      '${str(s['sfz_no'], '')} · ${str(s['country'], '')}',
                    ),
                  ),
                  DotChip(cap(st), kind: _kind(st)),
                  const SizedBox(width: 6),
                  IconButton(
                    onPressed: () => Navigator.pop(context, false),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Documents',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (docs == null)
                    OutlineButtonBox(
                      label: _loadingDocs ? 'Opening…' : 'Open documents',
                      icon: Icons.lock_open_rounded,
                      onTap: _loadingDocs ? null : _openDocs,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (docs == null)
                const Text(
                  'Documents are private. Opening them is recorded in the audit log.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                )
              else
                TileGrid(
                  minTileWidth: 200,
                  maxColumns: 3,
                  gap: 12,
                  children: [
                    _doc('ID front', docs['front']),
                    _doc('ID back', docs['back']),
                    _doc('Selfie', docs['selfie']),
                  ],
                ),
              const SizedBox(height: 18),
              TileGrid(
                minTileWidth: 220,
                maxColumns: 3,
                gap: 12,
                children: [
                  for (final d in details)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          d.$1,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        SelectableText(
                          d.$2.isEmpty ? '—' : d.$2,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              if (s['escalation_note'] != null ||
                  s['rejection_reason'] != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    s['status'] == 'rejected'
                        ? 'Rejected by ${str(s['reviewer'])}: ${(s['rejection_reasons'] as List? ?? []).map((r) => rejectionReasons[r] ?? r).join('; ')}'
                        : 'Escalated: ${str(s['escalation_note'])}',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
              if (open && canDecide) ...[
                const SizedBox(height: 18),
                const Text(
                  'If rejecting, what must the user fix?',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                for (final r in rejectionReasons.entries)
                  CheckboxListTile(
                    value: _reasons.contains(r.key),
                    onChanged: (v) => setState(
                      () => v == true
                          ? _reasons.add(r.key)
                          : _reasons.remove(r.key),
                    ),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(r.value, style: const TextStyle(fontSize: 13)),
                  ),
                const SizedBox(height: 8),
                const Text(
                  'Review note (required)',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _note,
                  maxLines: 3,
                  style: const TextStyle(fontSize: 13),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: fieldDecoration(
                    'What you checked, e.g. name and face match the ID, document in date',
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(fontSize: 12, color: AppColors.danger),
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlineButtonBox(
                    label: 'Open profile',
                    icon: Icons.person_outline,
                    onTap: () {
                      Navigator.pop(context, false);
                      context.go('/users/${s['user_id']}');
                    },
                  ),
                  if (open && canDecide) ...[
                    if (s['escalated'] != true)
                      OutlineButtonBox(
                        label: 'Escalate',
                        icon: Icons.outlined_flag_rounded,
                        onTap: _busy ? null : () => _decide('escalated'),
                      ),
                    DangerButton(
                      label: 'Reject',
                      onTap: _busy ? null : () => _decide('rejected'),
                    ),
                    PrimaryButton(
                      label: _busy ? 'Saving…' : 'Approve',
                      icon: Icons.check_rounded,
                      onTap: _busy ? null : () => _decide('verified'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
