import 'package:material_ui/material_ui.dart';

import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart' show walletBlockLabels;
import '../../data/live/users_repo.dart';
import '../../data/user_models.dart';
import '../../theme/app_colors.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';

ChipKind statusKind(AccountStatus s) => switch (s) {
  AccountStatus.active => ChipKind.success,
  AccountStatus.inactive => ChipKind.neutral,
  AccountStatus.restricted => ChipKind.warning,
  AccountStatus.suspended => ChipKind.brand,
  AccountStatus.blocked => ChipKind.danger,
  AccountStatus.deleted => ChipKind.neutral,
};

ChipKind kycKind(String kyc) => switch (kyc) {
  'Verified' => ChipKind.success,
  'Pending' => ChipKind.warning,
  'Rejected' => ChipKind.danger,
  _ => ChipKind.neutral,
};

class StatusTag extends StatelessWidget {
  const StatusTag(this.status, {super.key});
  final AccountStatus status;

  @override
  Widget build(BuildContext context) =>
      StatusChip(status.label, kind: statusKind(status));
}

/// The account actions an admin can take, with their resulting status.
enum AccountActionKind {
  restrict(
    'Restrict account',
    Icons.lock_outline_rounded,
    AccountStatus.restricted,
  ),
  suspend(
    'Suspend temporarily',
    Icons.pause_circle_outline_rounded,
    AccountStatus.suspended,
  ),
  block('Block permanently', Icons.block_rounded, AccountStatus.blocked),
  restore('Restore account', Icons.lock_open_rounded, AccountStatus.active),
  reactivate(
    'Reactivate account',
    Icons.play_circle_outline_rounded,
    AccountStatus.active,
  ),
  unblock(
    'Lift block',
    Icons.settings_backup_restore_rounded,
    AccountStatus.active,
  ),
  flag('Flag for investigation', Icons.flag_outlined, null),
  unflag('Remove investigation flag', Icons.outlined_flag_rounded, null);

  const AccountActionKind(this.label, this.icon, this.result);
  final String label;
  final IconData icon;
  final AccountStatus? result;

  bool get dangerous => this == block || this == suspend || this == restrict;
}

/// Actions that make sense for the user's current state.
List<AccountActionKind> actionsFor(AdminUser u) {
  final s = u.status;
  return [
    if (s == AccountStatus.active || s == AccountStatus.inactive)
      AccountActionKind.restrict,
    if (s == AccountStatus.active ||
        s == AccountStatus.inactive ||
        s == AccountStatus.restricted)
      AccountActionKind.suspend,
    if (s != AccountStatus.blocked && s != AccountStatus.deleted)
      AccountActionKind.block,
    if (s == AccountStatus.restricted) AccountActionKind.restore,
    if (s == AccountStatus.suspended) AccountActionKind.reactivate,
    if (s == AccountStatus.blocked) AccountActionKind.unblock,
    u.flagged ? AccountActionKind.unflag : AccountActionKind.flag,
  ];
}

/// Account action dialog: reason required, shows previous and new status.
/// Returns true when the action was applied.
Future<bool> showAccountActionDialog(
  BuildContext context,
  AdminUser user,
  AccountActionKind action,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _ActionDialog(user: user, action: action),
  );
  return ok == true;
}

class _ActionDialog extends StatefulWidget {
  const _ActionDialog({required this.user, required this.action});
  final AdminUser user;
  final AccountActionKind action;

  @override
  State<_ActionDialog> createState() => _ActionDialogState();
}

class _ActionDialogState extends State<_ActionDialog> {
  final _reason = TextEditingController();
  String _duration = '7 days';
  bool _confirmed = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool _busy = false;

  Duration get _period => switch (_duration) {
    '24 hours' => const Duration(hours: 24),
    '14 days' => const Duration(days: 14),
    '30 days' => const Duration(days: 30),
    _ => const Duration(days: 7),
  };

  Future<void> _submit() async {
    final reason = _reason.text.trim();
    if (reason.length < 10) {
      setState(
        () => _error = 'Please give a clear reason (at least 10 characters).',
      );
      return;
    }
    if (widget.action == AccountActionKind.block && !_confirmed) {
      setState(() => _error = 'Tick the box to confirm a permanent block.');
      return;
    }
    final u = widget.user;
    final a = widget.action;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repo = UsersRepo.instance;
      if (a == AccountActionKind.flag || a == AccountActionKind.unflag) {
        await repo.setFlag(u.id, a == AccountActionKind.flag, reason);
        u.flagged = a == AccountActionKind.flag;
      } else {
        final status = switch (a) {
          AccountActionKind.restrict => 'restricted',
          AccountActionKind.suspend => 'suspended',
          AccountActionKind.block => 'blocked',
          _ => 'active',
        };
        final until = a == AccountActionKind.suspend
            ? DateTime.now().add(_period)
            : null;
        await repo.setStatus(u.id, status, until, reason);
        if (a.result != null) u.status = a.result!;
        u.statusUntil = until;
      }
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

  @override
  Widget build(BuildContext context) {
    final u = widget.user;
    final a = widget.action;
    final newStatus = a.result ?? u.status;
    final danger = a.dangerous;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconCircle(
                    icon: a.icon,
                    color: danger ? AppColors.danger : AppColors.brand,
                    background: danger
                        ? AppColors.dangerSoft
                        : AppColors.brandSoft,
                    size: 40,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      a.label,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context, false),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TwoLine(u.name, '${u.accountNo} · ${u.phone}'),
                    ),
                    if (a.result != null) ...[
                      StatusTag(u.status),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      StatusTag(newStatus),
                    ],
                  ],
                ),
              ),
              if (a.result != null && a.result != AccountStatus.active) ...[
                const SizedBox(height: 10),
                Text(
                  switch (a) {
                    AccountActionKind.restrict =>
                      'The user can still sign in and read, but cannot send messages, start calls or use the wallet.',
                    AccountActionKind.suspend =>
                      'The user is signed out on every device and cannot sign in until the period ends.',
                    _ =>
                      'The user is signed out on every device and cannot sign in again.',
                  },
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
              if (a == AccountActionKind.suspend) ...[
                const SizedBox(height: 16),
                const Text(
                  'Suspension period',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final d in [
                      '24 hours',
                      '7 days',
                      '14 days',
                      '30 days',
                    ])
                      ChoiceChip(
                        label: Text(d, style: const TextStyle(fontSize: 12)),
                        selected: _duration == d,
                        onSelected: (_) => setState(() => _duration = d),
                        selectedColor: AppColors.brandSoft,
                        showCheckmark: false,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'Reason (required)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _reason,
                maxLines: 3,
                style: const TextStyle(fontSize: 13),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                decoration: InputDecoration(
                  hintText: 'Explain why this action is being taken',
                  hintStyle: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textMuted,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: AppColors.border),
                  ),
                ),
              ),
              if (a == AccountActionKind.block) ...[
                const SizedBox(height: 10),
                CheckboxListTile(
                  value: _confirmed,
                  onChanged: (v) => setState(() => _confirmed = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'I understand this permanently blocks the account. Records are kept.',
                    style: TextStyle(fontSize: 12.5),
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
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.infoSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.history_rounded,
                      size: 16,
                      color: AppColors.info,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Applied on the server straight away and recorded in the audit log with your name, role, time, previous and new status.',
                        style: TextStyle(fontSize: 11.5, color: AppColors.info),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlineButtonBox(
                    label: 'Cancel',
                    onTap: () => Navigator.pop(context, false),
                  ),
                  const SizedBox(width: 10),
                  Material(
                    color: danger ? AppColors.danger : AppColors.brand,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _busy ? null : _submit,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 11,
                        ),
                        child: Text(
                          _busy ? 'Saving…' : 'Confirm',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Financial restriction dialog, separate from account restrictions: the user
/// keeps access to chat and support while selected wallet actions are blocked.
Future<bool> showWalletRestrictionDialog(
  BuildContext context,
  AdminUser user,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _WalletDialog(user: user),
  );
  return ok == true;
}

class _WalletDialog extends StatefulWidget {
  const _WalletDialog({required this.user});
  final AdminUser user;

  @override
  State<_WalletDialog> createState() => _WalletDialogState();
}

class _WalletDialogState extends State<_WalletDialog> {
  final _reason = TextEditingController();
  late final Set<String> _blocked = {...widget.user.walletBlocks};
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (_blocked.isEmpty) _blocked.addAll(['transfers', 'withdrawals']);
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit({bool lift = false}) async {
    if (_reason.text.trim().length < 10) {
      setState(
        () => _error = 'Please give a clear reason (at least 10 characters).',
      );
      return;
    }
    if (!lift && _blocked.isEmpty) {
      setState(() => _error = 'Choose at least one wallet action to restrict.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final blocks = lift ? <String>[] : _blocked.toList();
      await UsersRepo.instance.setWalletBlocks(
        widget.user.id,
        blocks,
        _reason.text.trim(),
      );
      widget.user.walletBlocks = blocks;
      widget.user.walletRestricted = blocks.isNotEmpty;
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

  @override
  Widget build(BuildContext context) {
    final lifting = widget.user.walletRestricted;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconCircle(
                    icon: Icons.account_balance_wallet_outlined,
                    color: lifting ? AppColors.success : AppColors.warning,
                    background: lifting
                        ? AppColors.successSoft
                        : AppColors.warningSoft,
                    size: 40,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      lifting ? 'Wallet restriction' : 'Restrict wallet',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context, false),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                lifting
                    ? 'Change which wallet actions are blocked for ${widget.user.name}, or lift the restriction completely.'
                    : '${widget.user.name} keeps access to chats, calls and support. Only the selected wallet actions are blocked.',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              for (final o in walletBlockLabels.entries)
                CheckboxListTile(
                  value: _blocked.contains(o.key),
                  onChanged: (v) => setState(() {
                    v == true ? _blocked.add(o.key) : _blocked.remove(o.key);
                  }),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(o.value, style: const TextStyle(fontSize: 13)),
                ),
              const SizedBox(height: 12),
              const Text(
                'Reason (required)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _reason,
                maxLines: 3,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Explain why',
                  hintStyle: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textMuted,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: AppColors.border),
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(fontSize: 12, color: AppColors.danger),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlineButtonBox(
                    label: 'Cancel',
                    onTap: () => Navigator.pop(context, false),
                  ),
                  if (lifting) ...[
                    const SizedBox(width: 10),
                    OutlineButtonBox(
                      label: 'Lift all',
                      onTap: _busy ? null : () => _submit(lift: true),
                    ),
                  ],
                  const SizedBox(width: 10),
                  PrimaryButton(
                    label: _busy ? 'Saving…' : (lifting ? 'Update' : 'Confirm'),
                    onTap: _busy ? null : _submit,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}
