import 'dart:math';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/approvals.dart';

import '../../core/nav_counts.dart';
import '../../core/session.dart';
import '../../data/live/fmt.dart' show cap;
import '../../widgets/file_pick.dart' show openUrl;
import '../../data/live/admin_repo.dart';
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/kit.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// Roles & Permissions (live): roles and their permissions, admin accounts
/// (invite, change role, disable, reset authenticator) and the Super Admin
/// requests tab. Every change needs a reason and is written to the audit
/// log by the server; the server also re-checks every permission.
class RolesPage extends StatefulWidget {
  const RolesPage({super.key});

  @override
  State<RolesPage> createState() => _RolesPageState();
}

(IconData, Color) _roleLook(String key) => switch (key) {
  'super_admin' => (Icons.shield_rounded, AppColors.brand),
  'administrator' => (Icons.admin_panel_settings_outlined, AppColors.info),
  'user_management' => (Icons.manage_accounts_outlined, AppColors.teal),
  'customer_support' => (Icons.headset_mic_outlined, AppColors.warning),
  'investigation' => (Icons.manage_search_rounded, const Color(0xFF7C3AED)),
  'finance' => (Icons.account_balance_outlined, AppColors.success),
  'gift_card' => (Icons.card_giftcard_rounded, AppColors.pink),
  'kyc' => (Icons.verified_user_outlined, AppColors.danger),
  'technical' => (Icons.dns_outlined, AppColors.info),
  'compliance' => (Icons.gavel_rounded, AppColors.warning),
  'read_only' => (Icons.visibility_outlined, AppColors.grey),
  _ => (Icons.badge_outlined, AppColors.brand),
};

Color _groupColor(String g) => switch (g) {
  'User Management' => AppColors.brand,
  'Transactions' => AppColors.info,
  'Financial' => AppColors.success,
  'Content Management' => AppColors.warning,
  'System Settings' => AppColors.pink,
  _ => AppColors.teal,
};

String _ago(DateTime? t) {
  if (t == null) return 'Never';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 5) return 'Online';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  if (d.inDays == 1) return 'Yesterday';
  return '${d.inDays}d ago';
}

class _RolesPageState extends State<RolesPage> {
  final _repo = AdminRepo.instance;
  AdminSession get _me => AdminSession.instance;

  int _tab = 0;
  String _q = '';
  bool _loading = true;
  String? _error;
  List<AdminRole> _roles = [];
  List<Perm> _perms = [];
  List<AdminAccount> _admins = [];

  static const _tabs = ['Roles', 'Admin Accounts', 'Super Admin Requests'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final roles = await _repo.roles();
      final perms = await _repo.permissions();
      final admins = _me.can('admins.view')
          ? await _repo.admins()
          : <AdminAccount>[];
      if (!mounted) return;
      setState(() {
        _roles = roles;
        _perms = perms;
        _admins = admins;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(e);
        _loading = false;
      });
    }
  }

  Future<void> _do(Future<void> Function() job, String done) async {
    try {
      await job();
      if (!mounted) return;
      toast(context, done);
      _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  // ── Role editor ────────────────────────────────────────────────────────────

  Future<void> _editRole(AdminRole? role) async {
    final canEdit = _me.can('roles.manage') && role?.isSuper != true;
    final name = TextEditingController(text: role?.name ?? '');
    final desc = TextEditingController(text: role?.description ?? '');
    final reason = TextEditingController();
    final selected = <String>{...?role?.permissions};
    final groups = <String, List<Perm>>{};
    for (final p in _perms) {
      groups.putIfAbsent(p.group, () => []).add(p);
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final valid =
              name.text.trim().length >= 3 && reason.text.trim().length >= 10;
          return AlertDialog(
            title: Text(
              role == null
                  ? 'Create role'
                  : (canEdit ? 'Edit ${role.name}' : role.name),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            content: SizedBox(
              width: 660,
              height: 560,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: FieldBlock(
                          'Role name',
                          TextField(
                            controller: name,
                            enabled: canEdit && role?.isSystem != true,
                            onChanged: (_) => set(() {}),
                            style: const TextStyle(fontSize: 13),
                            decoration: fieldDecoration('e.g. Night Support'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FieldBlock(
                          'Description',
                          TextField(
                            controller: desc,
                            enabled: canEdit,
                            style: const TextStyle(fontSize: 13),
                            decoration: fieldDecoration('What this role does'),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (role?.isSuper == true)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: InfoNote(
                        'Super Administrators have every permission. Changes '
                        'to Super Admins go through dual approval.',
                      ),
                    )
                  else if (!_me.isSuper)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: InfoNote(
                        'Only a Super Admin can grant company finances or '
                        'admin-management permissions.',
                      ),
                    ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final g in groups.entries) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 4),
                            child: Row(
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: _groupColor(g.key),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  g.key,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${g.value.where((p) => selected.contains(p.key)).length}/${g.value.length}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Wrap(
                            spacing: 6,
                            children: [
                              for (final p in g.value)
                                SizedBox(
                                  width: 300,
                                  child: CheckboxListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    controlAffinity:
                                        ListTileControlAffinity.leading,
                                    activeColor: AppColors.brand,
                                    value:
                                        role?.isSuper == true ||
                                        selected.contains(p.key),
                                    onChanged: canEdit
                                        ? (v) => set(
                                            () => v == true
                                                ? selected.add(p.key)
                                                : selected.remove(p.key),
                                          )
                                        : null,
                                    title: Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            p.label,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                            ),
                                          ),
                                        ),
                                        if (p.sensitive) ...[
                                          const SizedBox(width: 4),
                                          const Tooltip(
                                            message: 'Sensitive',
                                            child: Icon(
                                              Icons.lock_outline_rounded,
                                              size: 12,
                                              color: AppColors.warning,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (canEdit) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: reason,
                      onChanged: (_) => set(() {}),
                      style: const TextStyle(fontSize: 13),
                      decoration: fieldDecoration(
                        'Reason for this change (required, 10+ characters)',
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              OutlineButtonBox(
                label: canEdit ? 'Cancel' : 'Close',
                onTap: () => Navigator.pop(ctx, false),
              ),
              if (canEdit)
                Opacity(
                  opacity: valid ? 1 : 0.5,
                  child: PrimaryButton(
                    label: role == null ? 'Create role' : 'Save changes',
                    onTap: valid ? () => Navigator.pop(ctx, true) : null,
                  ),
                ),
            ],
          );
        },
      ),
    );
    if (ok != true) return;
    await _do(
      () => _repo.saveRole(
        id: role?.id,
        name: name.text.trim(),
        description: desc.text.trim(),
        permissions: selected,
        reason: reason.text.trim(),
      ),
      role == null ? 'Role created' : 'Permissions updated',
    );
  }

  // ── Admin accounts ─────────────────────────────────────────────────────────

  Widget _roleDropdown(
    List<AdminRole> options,
    String value,
    ValueChanged<String> onChanged,
  ) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isDense: true,
      decoration: fieldDecoration(''),
      style: const TextStyle(fontSize: 13, color: AppColors.text),
      items: [
        for (final r in options)
          DropdownMenuItem(value: r.id, child: Text(r.name)),
      ],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }

  Future<void> _invite() async {
    final name = TextEditingController();
    final email = TextEditingController();
    final options = _roles.where((r) => !r.isSuper && r.active).toList();
    if (options.isEmpty) return;
    var roleId = options.first.id;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text(
            'Invite administrator',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FieldBlock(
                  'Full name',
                  TextField(
                    controller: name,
                    style: const TextStyle(fontSize: 13),
                    decoration: fieldDecoration('Full name'),
                  ),
                ),
                FieldBlock(
                  'Work email',
                  TextField(
                    controller: email,
                    style: const TextStyle(fontSize: 13),
                    decoration: fieldDecoration('name@schatzapp.com'),
                  ),
                ),
                FieldBlock(
                  'Role',
                  _roleDropdown(options, roleId, (v) => set(() => roleId = v)),
                ),
                const InfoNote(
                  'They get an email to set a password, then must set up an '
                  'authenticator app at their first sign-in. Use a work email '
                  'that is not already a SchatzApp user account. Super Admin '
                  'is never given here.',
                ),
              ],
            ),
          ),
          actions: [
            OutlineButtonBox(
              label: 'Cancel',
              onTap: () => Navigator.pop(ctx, false),
            ),
            PrimaryButton(
              label: 'Continue',
              onTap: () {
                if (name.text.trim().length >= 3 && email.text.contains('@')) {
                  Navigator.pop(ctx, true);
                }
              },
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final reason = await askReason(
      context,
      title: 'Why does ${name.text.trim()} need admin access?',
      message: 'This is saved with the invite in the audit log.',
      confirm: 'Send invite',
    );
    if (reason == null) return;
    await _do(
      () => _repo.invite(
        email: email.text.trim(),
        name: name.text.trim(),
        roleId: roleId,
        reason: reason,
      ),
      'Invite sent to ${email.text.trim()}',
    );
  }

  /// Builds a strong, easy-to-read temporary password.
  String _genTempPassword() {
    const letters = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz';
    const digits = '23456789';
    const symbols = '!@#\$%&*?';
    final all = letters + digits + symbols;
    final r = Random.secure();
    final chars = <String>[
      letters[r.nextInt(letters.length)],
      digits[r.nextInt(digits.length)],
      symbols[r.nextInt(symbols.length)],
      for (var i = 0; i < 11; i++) all[r.nextInt(all.length)],
    ]..shuffle(r);
    return chars.join();
  }

  Future<void> _resetPassword(AdminAccount a) async {
    final temp = _genTempPassword();
    final reason = await askReason(
      context,
      title: 'Reset password',
      message:
          '${a.name} will sign in with this temporary password, then be asked '
          'to set a new one. Share it with them over a trusted channel.',
      confirm: 'Set temporary password',
      extra: [
        FieldBlock('Temporary password', _TempPasswordField(value: temp)),
      ],
    );
    if (reason == null) return;
    await _do(
      () => _repo.resetPassword(a.userId, temp, reason),
      'Temporary password set for ${a.name}',
    );
  }

  /// Details panel for one admin. Super Admins also see the ID card,
  /// selfie and signature sent at onboarding, and approve or reject them.
  Future<void> _profile(AdminAccount a) async {
    Map<String, dynamic> p;
    try {
      p = await _repo.profile(a.userId);
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
      return;
    }
    final urls = await Future.wait([
      _repo.onboardingFileUrl(p['id_card_path'] as String?),
      _repo.onboardingFileUrl(p['selfie_path'] as String?),
      _repo.onboardingFileUrl(p['signature_path'] as String?),
    ]);
    if (!mounted) return;
    String t(Object? v) => v == null || '$v'.isEmpty ? '—' : '$v';
    String d(Object? v) {
      final x = DateTime.tryParse('${v ?? ''}')?.toLocal();
      return x == null ? '—' : '${x.day}/${x.month}/${x.year} ${x.hour.toString().padLeft(2, '0')}:${x.minute.toString().padLeft(2, '0')}';
    }

    final ob = '${p['onboarding_status'] ?? 'approved'}';
    final canDecide = _me.isSuper && ob == 'submitted';
    Widget pic(String label, String? url) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.navText)),
            const SizedBox(height: 6),
            if (url == null)
              const Text('Not sent', style: TextStyle(fontSize: 12.5, color: AppColors.textMuted))
            else
              InkWell(
                onTap: () => openUrl(url),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    color: AppColors.background,
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: Image.network(
                      url,
                      fit: BoxFit.contain,
                      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                      errorBuilder: (_, _, _) => const Padding(
                        padding: EdgeInsets.all(14),
                        child: Text('Open file', style: TextStyle(color: AppColors.brand, decoration: TextDecoration.underline)),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        );
    final decided = await showSidePanel<bool>(
      context,
      title: '${p['full_name']}',
      subtitle: '${p['email']}',
      body: (_) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const PanelSection('Account'),
        InfoLine('Roles', t(p['roles'])),
        InfoLine('Status', cap('${p['status']}')),
        InfoLine('Authenticator', p['mfa'] == true ? 'Set up' : 'Not set up'),
        InfoLine('Invited by', t(p['invited_by'])),
        InfoLine('Added', d(p['created_at'])),
        InfoLine('Last active', d(p['last_active_at'])),
        const PanelSection('Onboarding'),
        InfoLine(
          'Approval',
          switch (ob) {
            'needed' => 'Details not sent yet',
            'submitted' => 'Waiting for a Super Admin',
            'rejected' => 'Rejected: ${t(p['onboarding_note'])}',
            _ => 'Approved',
          },
        ),
        InfoLine('Legal name', t(p['legal_name'])),
        InfoLine('Phone number', t(p['phone'])),
        InfoLine('Address', t(p['address'])),
        InfoLine('Sent', d(p['submitted_at'])),
        if (p['reviewed_by'] != null) InfoLine('Reviewed', '${p['reviewed_by']} · ${d(p['reviewed_at'])}'),
        if (_me.isSuper) ...[
          const PanelSection('Documents'),
          pic('ID card', urls[0]),
          pic('Selfie', urls[1]),
          pic('Signature', urls[2]),
        ],
      ]),
      actions: canDecide
          ? (ctx) => [
                DangerButton(label: 'Reject', onTap: () => Navigator.pop(ctx, false)),
                PrimaryButton(label: 'Approve', icon: Icons.verified_user_outlined, onTap: () => Navigator.pop(ctx, true)),
              ]
          : null,
    );
    if (decided == null || !mounted) return;
    final reason = await askReason(
      context,
      title: decided ? 'Approve ${a.name}' : 'Reject ${a.name}\'s details',
      message: decided
          ? '${a.name} gets access to their roles at once.'
          : '${a.name} sees your reason and can send their details again.',
      confirm: decided ? 'Approve' : 'Reject',
      danger: !decided,
    );
    if (reason == null) return;
    await _do(() => _repo.decideOnboarding(a.userId, decided, reason), decided ? 'Admin approved' : 'Details rejected');
    NavCounts.instance.refresh();
  }

  Future<void> _adminAction(AdminAccount a, String v) async {
    switch (v) {
      case 'role':
        final options = _roles.where((r) => !r.isSuper && r.active).toList();
        if (options.isEmpty) return;
        final picked = <String>[
          ...a.allRoleIds.where((id) => options.any((o) => o.id == id)),
        ];
        final r = await askReason(
          context,
          title: 'Roles for ${a.name}',
          message:
              'Tick one or more roles. ${a.name} gets every page and action '
              'of all ticked roles. The first one ticked is the main role.',
          confirm: 'Save roles',
          extra: [
            StatefulBuilder(
              builder: (ctx, set) => SizedBox(
                height: 300,
                child: ListView(
                  children: [
                    for (final o in options)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: AppColors.brand,
                        value: picked.contains(o.id),
                        title: Text(
                          o.name,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        subtitle: o.description.isEmpty
                            ? null
                            : Text(o.description, style: const TextStyle(fontSize: 11.5)),
                        onChanged: (v) => set(() {
                          if (v == true) {
                            if (!picked.contains(o.id)) picked.add(o.id);
                          } else {
                            picked.remove(o.id);
                          }
                        }),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
        );
        if (r != null) {
          if (picked.isEmpty) {
            if (mounted) toast(context, 'Pick at least one role');
            return;
          }
          await _do(() => _repo.setRoles(a.userId, picked, r), 'Roles saved');
        }
      case 'profile' || 'review':
        await _profile(a);
      case 'disable' || 'enable':
        final r = await askReason(
          context,
          title: v == 'disable' ? 'Disable admin account' : 'Enable account',
          message: v == 'disable'
              ? '${a.name} will not be able to use the admin panel.'
              : '${a.name} can sign in again.',
          confirm: v == 'disable' ? 'Disable' : 'Enable',
          danger: v == 'disable',
        );
        if (r != null) {
          await _do(
            () => _repo.setStatus(
              a.userId,
              v == 'disable' ? 'disabled' : 'active',
              r,
            ),
            v == 'disable' ? 'Account disabled' : 'Account enabled',
          );
        }
      case 'reset':
        final r = await askReason(
          context,
          title: 'Reset authenticator',
          message:
              '${a.name} must set up a new authenticator at the next '
              'sign-in. Only do this after confirming who they are.',
          confirm: 'Reset',
          danger: true,
        );
        if (r != null) {
          await _do(() => _repo.resetMfa(a.userId, r), 'Authenticator reset');
        }
      case 'reset_pw':
        await _resetPassword(a);
      case 'resend':
        await _do(() => _repo.resendInvite(a.userId), 'Invite sent again');
      case 'promote':
        if (await requestApproval(
          context,
          kind: 'promote_super',
          target: a.userId,
          solo: _admins.where((x) => x.isSuper && x.status == 'active').length < 2,
          title: 'Promote ${a.name} to Super Admin',
          message:
              '${a.name} (${a.email}) would get full control of the admin '
              'panel. Check who this person is before continuing.',
        )) {
          await _load();
        }
      case 'demote':
        if (await requestApproval(
          context,
          kind: 'remove_super',
          target: a.userId,
          title: 'Remove Super Admin from ${a.name}',
          message:
              '${a.name} would become an Administrator. At least two Super '
              'Admins must remain.',
        )) {
          setState(() => _tab = _tabs.length - 1);
        }
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final supers = _admins.where((a) => a.isSuper).length;
    final groups = <String>{for (final p in _perms) p.group};
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 220,
          maxColumns: 4,
          gap: 18,
          allowedColumns: const [1, 2, 4],
          children: [
            StatCard(
              label: 'Total Roles',
              value: _loading ? '—' : '${_roles.length}',
              change: '${_roles.where((r) => r.isSystem).length} system roles',
              icon: Icons.shield_outlined,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Active Roles',
              value: _loading ? '—' : '${_roles.where((r) => r.active).length}',
              change: 'currently active',
              icon: Icons.person_outline_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Total Permissions',
              value: _loading ? '—' : '${_perms.length}',
              change: 'system permissions',
              icon: Icons.key_outlined,
              color: AppColors.warning,
              background: AppColors.warningSoft,
            ),
            StatCard(
              label: 'Admin Accounts',
              value: _loading ? '—' : '${_admins.length}',
              change: '$supers Super Admins',
              icon: Icons.badge_outlined,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(
          main: _loading
              ? const AppCard(
                  child: SizedBox(
                    height: 260,
                    child: Center(
                      child: CircularProgressIndicator(color: AppColors.brand),
                    ),
                  ),
                )
              : _error != null
              ? AppCard(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppColors.danger),
                        ),
                        const SizedBox(height: 12),
                        OutlineButtonBox(
                          label: 'Try again',
                          icon: Icons.refresh_rounded,
                          onTap: _load,
                        ),
                      ],
                    ),
                  ),
                )
              : switch (_tab) {
                  1 => _adminsTable(),
                  2 => _requests(),
                  _ => _rolesTable(),
                },
          side: SideStack(
            children: [
              DonutCard(
                title: 'Permissions Overview',
                subtitle: 'System permission categories',
                centerTop: '${_perms.length}',
                centerBottom: 'Total',
                items: [
                  for (final g in groups)
                    (
                      g,
                      _perms.where((p) => p.group == g).length.toDouble(),
                      _groupColor(g),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              AppCard(
                padding: 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CardHeader(
                      title: 'How access works',
                      subtitle: 'Enforced by the server, not the menu',
                    ),
                    const SizedBox(height: 8),
                    for (final t in const [
                      'Every admin signs in with a password and an '
                          'authenticator code.',
                      'Company finances are hidden unless a Super Admin '
                          'grants them.',
                      'Super Admin is only given through dual approval.',
                      'Every change needs a reason and is written to the '
                          'audit log.',
                    ])
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.check_circle_outline_rounded,
                              size: 15,
                              color: AppColors.success,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                t,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_me.can('audit.view')) ...[
                      const SizedBox(height: 10),
                      OutlineButtonBox(
                        label: 'View Audit Logs',
                        icon: Icons.assignment_outlined,
                        onTap: () => context.go('/audit-logs'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _rolesTable() {
    final rows = _roles
        .where((r) => _q.isEmpty || r.name.toLowerCase().contains(_q))
        .toList();
    final manage = _me.can('roles.manage');
    return TableCard(
      tabs: _tabs,
      tab: _tab,
      onTab: (i) => setState(() => _tab = i),
      toolbar: [
        if (manage)
          PrimaryButton(
            label: 'Create Role',
            icon: Icons.add,
            onTap: () => _editRole(null),
          ),
      ],
      filters: [
        SearchBox(
          hint: 'Search roles...',
          width: 260,
          onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
        ),
      ],
      checkbox: false,
      cols: const [
        Col('Role Name', 24),
        Col('Description', 24),
        Col('Admins', 7),
        Col('Permissions', 9),
        Col('Company finances', 11),
        Col('Status', 9),
        Col('Actions', 9, align: TextAlign.center),
      ],
      onRowTap: (i) => _editRole(rows[i]),
      rows: [
        for (final r in rows)
          [
            Row(
              children: [
                TintIcon(_roleLook(r.key).$1, _roleLook(r.key).$2, size: 34),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    r.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                TintTag(
                  r.isSystem ? 'System' : 'Custom',
                  r.isSystem ? AppColors.brand : AppColors.warning,
                ),
              ],
            ),
            Text(
              r.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5),
            ),
            Text('${r.users}', style: const TextStyle(fontSize: 12)),
            Text(
              r.isSuper ? 'All' : '${r.permissions.length}',
              style: const TextStyle(fontSize: 12),
            ),
            r.finance
                ? const TintTag('Allowed', AppColors.success)
                : const TintTag('Hidden', AppColors.grey),
            StatusChip(
              r.active ? 'Active' : 'Inactive',
              kind: r.active ? ChipKind.success : ChipKind.neutral,
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SquareIconButton(
                  icon: manage && !r.isSuper
                      ? Icons.edit_outlined
                      : Icons.visibility_outlined,
                  tooltip: 'Permissions',
                  onTap: () => _editRole(r),
                ),
                if (manage && !r.isSuper) ...[
                  const SizedBox(width: 6),
                  RowMenu(
                    items: [
                      (
                        'toggle',
                        r.active ? 'Deactivate' : 'Activate',
                        r.active,
                      ),
                      if (!r.isSystem && r.users == 0)
                        ('delete', 'Delete role', true),
                    ],
                    onSelected: (v) => _roleAction(r, v),
                  ),
                ],
              ],
            ),
          ],
      ],
      narrowRow: (i) => NarrowRow(
        leading: TintIcon(_roleLook(rows[i].key).$1, _roleLook(rows[i].key).$2),
        title: rows[i].name,
        subtitle: '${rows[i].users} admins',
        trailing: StatusChip(
          rows[i].active ? 'Active' : 'Inactive',
          kind: rows[i].active ? ChipKind.success : ChipKind.neutral,
        ),
      ),
      footerNote:
          'Permissions are enforced by the server. Hiding a menu item is '
          'never the only protection.',
    );
  }

  Future<void> _roleAction(AdminRole r, String v) async {
    final delete = v == 'delete';
    final reason = await askReason(
      context,
      title: delete
          ? 'Delete ${r.name}'
          : '${r.active ? 'Deactivate' : 'Activate'} ${r.name}',
      message: delete
          ? 'The role is removed. This cannot be undone.'
          : r.active
          ? 'Admins with this role lose access until it is activated again.'
          : 'Admins with this role get their access back.',
      danger: delete || r.active,
    );
    if (reason == null) return;
    await _do(
      () => delete
          ? _repo.deleteRole(r.id, reason)
          : _repo.setRoleActive(r.id, !r.active, reason),
      'Role updated',
    );
  }

  Widget _adminsTable() {
    final rows = _admins;
    final manage = _me.can('admins.manage');
    return TableCard(
      tabs: _tabs,
      tab: _tab,
      onTab: (i) => setState(() => _tab = i),
      toolbar: [
        if (_me.can('admins.create'))
          PrimaryButton(
            label: 'Invite Admin',
            icon: Icons.person_add_alt_1_outlined,
            onTap: _invite,
          ),
      ],
      checkbox: false,
      cols: const [
        Col('Administrator', 24),
        Col('Role', 16),
        Col('Status', 10),
        Col('Last active', 10),
        Col('Authenticator', 12),
        Col('', 6, align: TextAlign.center),
      ],
      empty: _me.can('admins.view')
          ? 'No admin accounts yet.'
          : 'You do not have permission to see admin accounts.',
      rows: [
        for (final a in rows)
          [
            Row(
              children: [
                Avatar(name: a.name, size: 30),
                const SizedBox(width: 8),
                Expanded(child: TwoLine(a.name, a.email)),
              ],
            ),
            TintTag(a.roleName, a.isSuper ? AppColors.brand : AppColors.info),
            a.onboarding != 'approved' && a.status != 'disabled'
                ? StatusChip(
                    switch (a.onboarding) {
                      'submitted' => 'Awaiting approval',
                      'rejected' => 'Rejected',
                      _ => a.status == 'invited' ? 'Invited' : 'Details needed',
                    },
                    kind: a.onboarding == 'rejected' ? ChipKind.danger : ChipKind.warning,
                  )
                : StatusChip(
                    a.status[0].toUpperCase() + a.status.substring(1),
                    kind: switch (a.status) {
                      'active' => ChipKind.success,
                      'invited' => ChipKind.warning,
                      _ => ChipKind.danger,
                    },
                  ),
            Text(_ago(a.lastActive), style: const TextStyle(fontSize: 12)),
            Row(
              children: [
                Icon(
                  a.mfa ? Icons.verified_user_outlined : Icons.gpp_bad_outlined,
                  size: 15,
                  color: a.mfa ? AppColors.success : AppColors.danger,
                ),
                const SizedBox(width: 6),
                Text(
                  a.mfa ? 'Set up' : 'Not set up',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ],
            ),
            a.userId == _me.userId || !manage
                ? const SizedBox()
                : RowMenu(
                    items: [
                      ('profile', 'View details', false),
                      if (_me.isSuper && a.onboarding == 'submitted')
                        ('review', 'Review and approve', false),
                      if (!a.isSuper) ('role', 'Change roles', false),
                      if (a.status == 'invited')
                        ('resend', 'Resend invite', false),
                      if (!a.isSuper && a.mfa)
                        ('reset', 'Reset authenticator', false),
                      if (_me.isSuper && a.status != 'invited')
                        ('reset_pw', 'Reset password', false),
                      if (!a.isSuper && _me.isSuper && a.status == 'active')
                        (
                          'promote',
                          _admins.where((x) => x.isSuper && x.status == 'active').length < 2
                              ? 'Make Super Admin'
                              : 'Request Super Admin promotion',
                          false,
                        ),
                      if (a.isSuper && _me.isSuper)
                        ('demote', 'Request Super Admin removal', true),
                      if (!a.isSuper && a.status != 'disabled')
                        ('disable', 'Disable account', true),
                      if (a.status == 'disabled')
                        ('enable', 'Enable account', false),
                    ],
                    onSelected: (v) => _adminAction(a, v),
                  ),
          ],
      ],
      onRowTap: (i) => _profile(rows[i]),
      narrowRow: (i) => NarrowRow(
        leading: Avatar(name: rows[i].name, size: 36),
        title: rows[i].name,
        subtitle: rows[i].roleName,
        trailing: Text(
          _ago(rows[i].lastActive),
          style: const TextStyle(fontSize: 11),
        ),
      ),
      footerNote:
          'Super Admin accounts are only changed through two-Super-Admin '
          'approval (see the Super Admin Requests tab).',
    );
  }

  Widget _requests() {
    return ApprovalsTable(
      tabs: _tabs,
      tab: _tab,
      onTab: (i) => setState(() => _tab = i),
    );
  }
}

/// Read-only temporary password with a copy button, shown in the reset dialog.
class _TempPasswordField extends StatefulWidget {
  const _TempPasswordField({required this.value});

  final String value;

  @override
  State<_TempPasswordField> createState() => _TempPasswordFieldState();
}

class _TempPasswordFieldState extends State<_TempPasswordField> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              widget.value,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.value));
              if (mounted) setState(() => _copied = true);
            },
            icon: Icon(
              _copied ? Icons.check_rounded : Icons.copy_rounded,
              size: 16,
            ),
            label: Text(_copied ? 'Copied' : 'Copy'),
          ),
        ],
      ),
    );
  }
}
