import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/money_repo.dart';
import '../../data/money_kind.dart' show MoneyKindX;
import '../../data/live/users_repo.dart';
import '../../data/user_models.dart';
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/kit.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import 'user_widgets.dart';

/// Administrative profile of one user (live). Opening it is logged on the
/// server; the investigation view needs its own permission and a reason.
class UserProfilePage extends StatefulWidget {
  const UserProfilePage({super.key, required this.userId});
  final String userId;

  @override
  State<UserProfilePage> createState() => _UserProfilePageState();
}

const _tabLabels = [
  'Overview',
  'Devices & Logins',
  'Transactions',
  'Investigation',
  'Admin History',
];

/// Builds the shared user model from the profile response so the same
/// action dialogs work here and on the Users list.
AdminUser _userFrom(Json d) {
  final p = asJson(d['profile']);
  final a = asJson(d['auth']);
  final w = asJson(d['wallet']);
  final st = asJson(d['state']);
  return userFromJson({
    'id': p['id'],
    'name': p['name'],
    'username': p['username'],
    'avatar_url': p['avatar_url'],
    'email': w['email'] ?? a['email'],
    'phone': p['phone'] ?? a['phone'],
    'account_no': w['account_no'],
    'sfz_no': w['sfz_no'],
    'country_code': w['country_code'],
    'country': w['country'],
    'status': st['status'],
    'status_until': st['until'],
    'wallet_blocks': st['wallet_blocks'],
    'flagged': st['flagged'],
    'kyc': w.isEmpty ? 'none' : w['kyc'],
    'has_wallet': w.isNotEmpty,
    'sfz_balance': w['sfz_balance'],
    'created_at': p['created_at'],
    'last_seen_at': p['last_seen_at'] ?? a['last_sign_in_at'],
    'last_sign_in_at': a['last_sign_in_at'],
    'is_online': p['is_online'],
  });
}

class _UserProfilePageState extends State<UserProfilePage> {
  int _tab = 0;
  Json? _d;
  AdminUser? _u;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await UsersRepo.instance.get(widget.userId);
      if (!mounted) return;
      setState(() {
        _d = d;
        _u = _userFrom(d);
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = _u;
    final d = _d;
    return PageBody(
      children: [
        Row(
          children: [
            InkWell(
              onTap: () => context.go('/users'),
              borderRadius: BorderRadius.circular(6),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.arrow_back_rounded,
                      size: 16,
                      color: AppColors.brand,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'Users',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.brand,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Text(
              '  /  User Profile',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: AppColors.infoSoft,
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Row(
            children: [
              Icon(Icons.visibility_outlined, size: 16, color: AppColors.info),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Opening this profile was recorded in the audit log. Sensitive records are only shown to authorised roles.',
                  style: TextStyle(fontSize: 12, color: AppColors.info),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_error != null)
          AppCard(
            child: Column(
              children: [
                EmptyState(_error!, icon: Icons.person_off_outlined),
                OutlineButtonBox(
                  label: 'Back to Users',
                  onTap: () => context.go('/users'),
                ),
                const SizedBox(height: 16),
              ],
            ),
          )
        else if (u == null || d == null)
          const AppCard(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else ...[
          _Header(user: u, data: d, onChanged: _load),
          const SizedBox(height: 18),
          AppCard(
            padding: 0,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                  child: UnderlineTabs(
                    labels: _tabLabels,
                    selected: _tab,
                    onSelect: (i) => setState(() => _tab = i),
                  ),
                ),
                const Divider(height: 1, color: AppColors.border),
                switch (_tab) {
                  0 => _Overview(user: u, d: d, onChanged: _load),
                  1 => _Devices(user: u, d: d, onChanged: _load),
                  2 => _Transactions(d: d),
                  3 => _Investigation(user: u, d: d, onChanged: _load),
                  _ => _History(d: d),
                },
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ── Header ──────────────────────────────────────────────────────────────────

class _Header extends StatelessWidget {
  const _Header({
    required this.user,
    required this.data,
    required this.onChanged,
  });
  final AdminUser user;
  final Json data;
  final VoidCallback onChanged;

  Future<void> _act(BuildContext context, AccountActionKind a) async {
    final ok = await showAccountActionDialog(context, user, a);
    if (ok && context.mounted) {
      toast(context, '${a.label}: ${user.name}');
      onChanged();
    }
  }

  Future<void> _wallet(BuildContext context) async {
    final ok = await showWalletRestrictionDialog(context, user);
    if (ok && context.mounted) {
      toast(context, 'Wallet settings updated for ${user.name}');
      onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = user;
    final s = AdminSession.instance;
    final until = u.statusUntil;
    final ids = Wrap(
      spacing: 18,
      runSpacing: 6,
      children: [
        _CopyField('User ID', u.id),
        if (u.hasWallet) _CopyField('Account no.', u.accountNo),
        if (u.hasWallet) _CopyField('SFZ no.', u.sfzNo),
      ],
    );
    final buttons = Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        if (u.hasWallet && s.can('wallets.adjust.request'))
          OutlineButtonBox(
            label: 'Request Adjustment',
            icon: Icons.tune_rounded,
            onTap: () async {
              final ok = await showAdjustmentDialog(context, u);
              if (ok && context.mounted) {
                toast(context, 'Adjustment sent for approval');
                onChanged();
              }
            },
          ),
        if (u.hasWallet && s.can('wallets.restrict'))
          OutlineButtonBox(
            label: u.walletRestricted
                ? 'Wallet Restriction'
                : 'Restrict Wallet',
            icon: Icons.account_balance_wallet_outlined,
            onTap: () => _wallet(context),
          ),
        PopupMenuButton<AccountActionKind>(
          tooltip: 'Account actions',
          onSelected: (a) => _act(context, a),
          itemBuilder: (_) => [
            for (final a in actionsFor(u))
              PopupMenuItem(
                value: a,
                child: Row(
                  children: [
                    Icon(
                      a.icon,
                      size: 18,
                      color: a == AccountActionKind.block
                          ? AppColors.danger
                          : AppColors.navText,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      a.label,
                      style: TextStyle(
                        fontSize: 13,
                        color: a == AccountActionKind.block
                            ? AppColors.danger
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          child: Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: AppColors.brand,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.manage_accounts_outlined,
                  size: 17,
                  color: Colors.white,
                ),
                SizedBox(width: 8),
                Text(
                  'Account Actions',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(width: 4),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: Colors.white,
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final avatar = u.avatarUrl == null || u.avatarUrl!.isEmpty
        ? Avatar(name: u.name, size: 64)
        : ClipOval(
            child: Image.network(
              u.avatarUrl!,
              width: 64,
              height: 64,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Avatar(name: u.name, size: 64),
            ),
          );
    return AppCard(
      padding: 20,
      child: LayoutBuilder(
        builder: (context, c) {
          final narrow = c.maxWidth < 860;
          final info = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              avatar,
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          u.name,
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        StatusTag(u.status),
                        DotChip('KYC ${u.kyc}', kind: kycKind(u.kyc)),
                        if (u.walletRestricted)
                          const DotChip(
                            'Wallet restricted',
                            kind: ChipKind.warning,
                          ),
                        if (u.flagged)
                          const DotChip(
                            'Under investigation',
                            kind: ChipKind.danger,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (u.username.isNotEmpty) '@${u.username}',
                        if (u.phone.isNotEmpty) u.phone,
                        if (u.email.isNotEmpty) u.email,
                      ].join(' · '),
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    if (u.status == AccountStatus.suspended && until != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Suspended until ${fmtDateTime(until)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.pink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    ids,
                  ],
                ),
              ),
            ],
          );
          return narrow
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [info, const SizedBox(height: 16), buttons],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: info),
                    const SizedBox(width: 16),
                    buttons,
                  ],
                );
        },
      ),
    );
  }
}

class _CopyField extends StatelessWidget {
  const _CopyField(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () {
        Clipboard.setData(ClipboardData(text: value));
        toast(context, '$label copied');
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: const TextStyle(
              fontSize: 11.5,
              color: AppColors.textSecondary,
            ),
          ),
          Text(
            value.length > 18 ? '${value.substring(0, 18)}…' : value,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 4),
          const Icon(Icons.copy_rounded, size: 13, color: AppColors.textMuted),
        ],
      ),
    );
  }
}

// ── Overview ────────────────────────────────────────────────────────────────

class _Overview extends StatelessWidget {
  const _Overview({
    required this.user,
    required this.d,
    required this.onChanged,
  });
  final AdminUser user;
  final Json d;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final u = user;
    final p = asJson(d['profile']);
    final a = asJson(d['auth']);
    final w = asJson(d['wallet']);
    final st = asJson(d['state']);
    final c = asJson(d['counts']);
    final kyc = asJson(d['kyc']);
    final txns = asList(d['transactions']);
    final since = DateTime.now().subtract(const Duration(days: 30));
    double sum(bool out) => txns
        .where(
          (t) =>
              t['status'] == 'success' &&
              txnIsOut('${t['type']}') == out &&
              (ts(t['created_at'])?.isAfter(since) ?? false),
        )
        .fold(0.0, (x, t) => x + n(t['amount']));
    final failed = txns
        .where(
          (t) =>
              (t['status'] == 'failed' || t['status'] == 'reversed') &&
              (ts(t['created_at'])?.isAfter(since) ?? false),
        )
        .length;
    final fields = [
      ('User ID', u.id),
      ('Full name', u.name),
      ('Username', u.username.isEmpty ? '—' : '@${u.username}'),
      ('Phone number', str(p['phone'] ?? a['phone'])),
      ('Sign-in email', str(a['email'], 'Not provided')),
      ('Wallet email', str(w['email'], '—')),
      ('Country', u.country),
      ('Registration date', fmtDateTime(ts(p['created_at']))),
      ('Account status', u.status.label),
      ('Verification status', u.kyc),
      ('Last login', u.lastLogin),
      ('Last active', u.lastActive),
      ('Number visible to', str(p['number_visibility'])),
      ('Who can message', str(p['message_policy'])),
      (
        'Private chat password',
        p['app_password_set'] == true ? 'Set' : 'Not set',
      ),
    ];
    final personal = _Section(
      title: 'Personal Account Information',
      child: TileGrid(
        minTileWidth: 220,
        maxColumns: 3,
        gap: 14,
        children: [
          for (final f in fields)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  f.$1,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                SelectableText(
                  f.$2,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
    final blocks = [for (final b in (st['wallet_blocks'] as List? ?? [])) '$b'];
    final pinBlocked =
        ts(w['pin_blocked_until'])?.isAfter(DateTime.now()) ?? false;
    final wallet = _Section(
      title: 'Wallet Summary',
      child: w.isEmpty
          ? const Text(
              'This user has not opened a wallet yet.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  sfz(n(w['sfz_balance'])),
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  'Schatz balance · local figure ${amt(n(w['local_balance']), str(w['currency'], ''))}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                _kv(
                  'Wallet status',
                  blocks.isEmpty ? 'Open' : 'Restricted',
                  color: blocks.isEmpty ? AppColors.success : AppColors.warning,
                ),
                if (blocks.isNotEmpty)
                  _kv(
                    'Blocked',
                    blocks.map((b) => walletBlockLabels[b] ?? b).join(', '),
                  ),
                _kv('Money in (30d)', sfz(sum(false))),
                _kv('Money out (30d)', sfz(sum(true))),
                _kv('Failed / reversed (30d)', '$failed'),
                _kv(
                  'Wallet PIN',
                  w['pin_set'] != true
                      ? 'Not set'
                      : pinBlocked
                      ? 'Locked (${w['pin_attempts']} failed tries)'
                      : 'Set',
                  color: pinBlocked ? AppColors.danger : null,
                ),
                if (pinBlocked && AdminSession.instance.can('wallets.restrict'))
                  Align(
                    alignment: Alignment.centerRight,
                    child: LinkText(
                      'Unlock PIN',
                      onTap: () async {
                        final r = await askReason(
                          context,
                          title: 'Unlock wallet PIN',
                          message:
                              'Clears the failed PIN attempts so ${u.name} can try again. Only do this after confirming their identity.',
                          confirm: 'Unlock',
                        );
                        if (r == null || !context.mounted) return;
                        try {
                          await UsersRepo.instance.unlockPin(u.id, r);
                          if (context.mounted) toast(context, 'PIN unlocked');
                          onChanged();
                        } catch (e) {
                          if (context.mounted) toast(context, friendlyError(e));
                        }
                      },
                    ),
                  ),
              ],
            ),
    );
    final activity = _Section(
      title: 'Activity',
      child: Column(
        children: [
          _kv('Active chats', '${c['conversations'] ?? 0}'),
          _kv('Messages sent', groupDigitsSafe(c['messages'])),
          _kv('Calls', '${c['calls'] ?? 0}'),
          _kv('Contacts', '${c['contacts'] ?? 0}'),
          _kv(
            'Reports against user',
            '${c['reports_against'] ?? 0}',
            color: (c['reports_against'] ?? 0) == 0 ? null : AppColors.danger,
          ),
          _kv('Blocked by others', '${c['blocked_by'] ?? 0}'),
        ],
      ),
    );
    final kycBox = _Section(
      title: 'Latest KYC Submission',
      trailing: LinkText('Open KYC', onTap: () => context.go('/kyc')),
      child: kyc.isEmpty
          ? const Text(
              'No documents submitted.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            )
          : Column(
              children: [
                _kv('Status', cap(str(kyc['status']))),
                _kv(
                  'Name on ID',
                  '${str(kyc['first_name'], '')} ${str(kyc['last_name'], '')}'
                      .trim(),
                ),
                _kv('Date of birth', str(kyc['date_of_birth'])),
                _kv('ID type', str(kyc['id_type'])),
                _kv('Country', str(kyc['country'])),
                _kv(
                  'Submitted',
                  fmtDateTime(ts(kyc['submitted_at'] ?? kyc['created_at'])),
                ),
                if (kyc['rejection_reason'] != null)
                  _kv('Rejection reason', str(kyc['rejection_reason'])),
              ],
            ),
    );
    final reasons = <Widget>[
      if (st['reason'] != null)
        _Notice('Account ${st['status']}: ${st['reason']}', AppColors.pink),
      if (st['wallet_reason'] != null)
        _Notice('Wallet restricted: ${st['wallet_reason']}', AppColors.warning),
      if (st['flag_reason'] != null)
        _Notice('Flagged: ${st['flag_reason']}', AppColors.danger),
    ];
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...reasons,
          ResponsiveRow(
            flex: const [2, 1],
            gap: 18,
            breakAt: 900,
            children: [personal, wallet],
          ),
          const SizedBox(height: 18),
          ResponsiveRow(
            flex: const [1, 1],
            gap: 18,
            breakAt: 900,
            children: [activity, kycBox],
          ),
        ],
      ),
    );
  }
}

String groupDigitsSafe(Object? v) => dec(n(v), 0);

class _Notice extends StatelessWidget {
  const _Notice(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 12.5, color: color)),
          ),
        ],
      ),
    );
  }
}

Widget _kv(String k, String v, {Color? color}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 6),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Text(
          k,
          style: const TextStyle(fontSize: 12.5, color: AppColors.navText),
        ),
      ),
      const SizedBox(width: 12),
      Flexible(
        child: Text(
          v,
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: color ?? AppColors.text,
          ),
        ),
      ),
    ],
  ),
);

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardHeader(title: title, trailing: trailing),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

// ── Devices & logins ────────────────────────────────────────────────────────

class _Devices extends StatelessWidget {
  const _Devices({
    required this.user,
    required this.d,
    required this.onChanged,
  });
  final AdminUser user;
  final Json d;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final web = asList(d['web_devices']);
    final app = asList(d['app_devices']);
    final a = asJson(d['auth']);
    const webCols = [
      Col('Device', 24),
      Col('Browser / OS', 18),
      Col('IP / Location', 18),
      Col('Signed in', 14),
      Col('Last active', 14),
      Col('Status', 12),
    ];
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Last sign-in ${fmtDateTime(ts(a['last_sign_in_at']))}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              if (AdminSession.instance.can('users.devices'))
                OutlineButtonBox(
                  label: 'Sign out all devices',
                  icon: Icons.logout_rounded,
                  onTap: () async {
                    final r = await askReason(
                      context,
                      title: 'Sign out all devices',
                      message:
                          'Ends every session for ${user.name} on phones and web. They can sign in again unless the account is suspended or blocked.',
                      confirm: 'Sign out',
                      danger: true,
                    );
                    if (r == null || !context.mounted) return;
                    try {
                      final count = await UsersRepo.instance.revokeSessions(
                        user.id,
                        r,
                      );
                      if (context.mounted) {
                        toast(context, 'Signed out ($count web devices)');
                      }
                      onChanged();
                    } catch (e) {
                      if (context.mounted) toast(context, friendlyError(e));
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 14),
          _Section(
            title: 'Phones (push notifications)',
            child: app.isEmpty
                ? const Text(
                    'No phone registered for notifications.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  )
                : Column(
                    children: [
                      for (final x in app)
                        _kv(
                          '${str(x['name'], 'Phone')} · ${str(x['type'], '')}',
                          'Last active ${ago(ts(x['last_active_at']))}',
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 18),
          const CardHeader(title: 'Web sign-ins'),
          const SizedBox(height: 10),
          if (web.isEmpty)
            const EmptyState(
              'No web sign-ins.',
              icon: Icons.devices_other_rounded,
            )
          else ...[
            const TableHead(cols: webCols),
            for (final x in web)
              TableLine(
                cols: webCols,
                cells: [
                  TwoLine(
                    str(x['name'], 'Browser'),
                    'via ${str(x['method'], '—').replaceAll('_', ' ')}',
                  ),
                  TwoLine(str(x['browser']), str(x['os']), bold: false),
                  TwoLine(str(x['ip']), str(x['location']), bold: false),
                  Text(
                    fmtDateTime(ts(x['created_at'])),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  Text(
                    ago(ts(x['last_active_at'])),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  x['revoked_at'] == null
                      ? const StatusChip('Active', kind: ChipKind.success)
                      : Tooltip(
                          message: str(x['revoked_reason'], 'Signed out'),
                          child: const StatusChip(
                            'Signed out',
                            kind: ChipKind.neutral,
                          ),
                        ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

// ── Transactions ────────────────────────────────────────────────────────────

class _Transactions extends StatefulWidget {
  const _Transactions({required this.d});
  final Json d;

  @override
  State<_Transactions> createState() => _TransactionsState();
}

class _TransactionsState extends State<_Transactions> {
  String _dir = 'All';
  String _status = 'All Status';

  @override
  Widget build(BuildContext context) {
    final all = asList(widget.d['transactions']);
    final rows = all.where((t) {
      final out = txnIsOut('${t['type']}');
      if (_dir == 'Money in' && out) return false;
      if (_dir == 'Money out' && !out) return false;
      if (_status != 'All Status' && t['status'] != _status.toLowerCase()) {
        return false;
      }
      return true;
    }).toList();
    const cols = [
      Col('Date', 14),
      Col('Type', 22),
      Col('Reference', 16),
      Col('Counterparty', 18),
      Col('Amount', 14, align: TextAlign.right),
      Col('Status', 10),
    ];
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              DropFilter(
                value: _dir,
                options: const ['All', 'Money in', 'Money out'],
                onChanged: (v) => setState(() => _dir = v),
              ),
              DropFilter(
                value: _status,
                options: const [
                  'All Status',
                  'Success',
                  'Pending',
                  'Failed',
                  'Reversed',
                ],
                onChanged: (v) => setState(() => _status = v),
              ),
              Text(
                'Latest ${all.length} entries',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (rows.isEmpty)
            const EmptyState(
              'No transactions.',
              icon: Icons.receipt_long_outlined,
            )
          else ...[
            const TableHead(cols: cols),
            for (final t in rows)
              TableLine(
                cols: cols,
                onTap: () => showTxnPanel(context, t),
                cells: [
                  TwoLine(
                    fmtDate(ts(t['created_at'])),
                    fmtTime(ts(t['created_at'])),
                    bold: false,
                  ),
                  Row(
                    children: [
                      TintIcon(
                        txnLook('${t['type']}').$1,
                        txnLook('${t['type']}').$2,
                        size: 30,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          txnLabel('${t['type']}'),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    shortRef('${t['reference']}'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                  Text(
                    str(t['counterparty_name']),
                    style: const TextStyle(fontSize: 12),
                  ),
                  Text(
                    '${txnIsOut('${t['type']}') ? '-' : '+'}${txnAmt(t)}',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: txnIsOut('${t['type']}')
                          ? AppColors.text
                          : AppColors.success,
                    ),
                  ),
                  StatusChip(
                    cap('${t['status']}'),
                    kind: statusChip('${t['status']}'),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

/// Small dropdown used inside profile tabs.
class DropFilter extends StatelessWidget {
  const DropFilter({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final String value;
  final List<String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final o in options)
          PopupMenuItem(
            value: o,
            height: 36,
            child: Text(o, style: const TextStyle(fontSize: 13)),
          ),
      ],
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(value, style: const TextStyle(fontSize: 12.5)),
            const SizedBox(width: 4),
            const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
          ],
        ),
      ),
    );
  }
}

/// Side panel with every detail of one ledger entry.
void showTxnPanel(BuildContext context, Json t) {
  final type = '${t['type']}';
  final meta = asJson(t['metadata']);
  showSidePanel<void>(
    context,
    title: txnLabel(type),
    subtitle: fmtDateTime(ts(t['created_at'])),
    body: (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        Text(
          '${txnIsOut(type) ? '-' : '+'}${txnAmt(t)}',
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            StatusChip(
              cap('${t['status']}'),
              kind: statusChip('${t['status']}'),
            ),
            MoneyKindTagSafe(type),
          ],
        ),
        const PanelSection('Parties'),
        InfoLine('Account holder', str(t['user_name'])),
        InfoLine('SFZ no.', str(t['user_sfz'])),
        if (t['counterparty_name'] != null)
          InfoLine(
            txnIsOut(type) ? 'Sent to' : 'Received from',
            str(t['counterparty_name']),
          ),
        if (meta['recipientHandle'] != null)
          InfoLine('Recipient handle', str(meta['recipientHandle'])),
        if (meta['recipientPhone'] != null)
          InfoLine('Recipient phone', str(meta['recipientPhone'])),
        if (meta['recipientEmail'] != null)
          InfoLine('Recipient email', str(meta['recipientEmail'])),
        const PanelSection('Details'),
        InfoLine('Reference', str(t['reference'])),
        InfoLine('Fee', sfz(n(t['fee']))),
        if (t['balance_after'] != null)
          InfoLine('Balance after (local)', dec(n(t['balance_after']))),
        InfoLine('Provider', str(t['provider'])),
        InfoLine('Provider reference', str(t['provider_reference'])),
        if (meta['operatorName'] != null)
          InfoLine('Operator / brand', str(meta['operatorName'])),
        if (meta['schatzAmount'] != null)
          InfoLine('Schatz charged', sfz(n(meta['schatzAmount']))),
        if (meta['note'] != null) InfoLine('Note', str(meta['note'])),
        if (meta['failureMessage'] != null)
          InfoLine('Failure', str(meta['failureMessage'])),
        if (meta['adminAdjustment'] == true)
          const InfoLine(
            'Origin',
            'Admin adjustment (approved by a second admin)',
          ),
        const SizedBox(height: 14),
        if (AdminSession.instance.can('transactions.trace'))
          OutlineButtonBox(
            label: 'Trace this transaction',
            icon: Icons.account_tree_outlined,
            onTap: () {
              Navigator.of(ctx).pop();
              context.go(
                '/transactions/trace?ref=${Uri.encodeComponent('${t['reference']}')}',
              );
            },
          ),
      ],
    ),
  );
}

class MoneyKindTagSafe extends StatelessWidget {
  const MoneyKindTagSafe(this.type, {super.key});
  final String type;

  @override
  Widget build(BuildContext context) {
    final look = txnLook(type);
    return TintTag(txnKind(type).label, look.$2);
  }
}

// ── Investigation ───────────────────────────────────────────────────────────

class _Investigation extends StatefulWidget {
  const _Investigation({
    required this.user,
    required this.d,
    required this.onChanged,
  });
  final AdminUser user;
  final Json d;
  final VoidCallback onChanged;

  @override
  State<_Investigation> createState() => _InvestigationState();
}

class _InvestigationState extends State<_Investigation> {
  Json? _inv;
  bool _busy = false;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final r = await askReason(
      context,
      title: 'Open investigation view',
      message:
          'Shows linked accounts, money counterparties, chat and call activity for ${widget.user.name}. Message contents are not shown. Your reason is recorded.',
      confirm: 'Open',
    );
    if (r == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final inv = await UsersRepo.instance.investigate(widget.user.id, r);
      if (mounted) setState(() => _inv = inv);
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _addNote() async {
    final t = _note.text.trim();
    if (t.length < 3) return;
    try {
      await UsersRepo.instance.addNote(widget.user.id, t);
      _note.clear();
      widget.onChanged();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AdminSession.instance;
    final reports = asList(widget.d['reports']);
    final names = asList(widget.d['name_requests']);
    final notes = widget.d['notes'] == null ? null : asList(widget.d['notes']);
    final inv = _inv;
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!s.can('users.investigate'))
            const _Notice(
              'Your role cannot open the investigation view.',
              AppColors.textSecondary,
            )
          else if (inv == null)
            _Section(
              title: 'Investigation view',
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Linked accounts (same IP, phone or wallet email), people this user sends money to, chats and calls. Opening it needs a reason and is logged.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  PrimaryButton(
                    label: _busy ? 'Opening…' : 'Open',
                    icon: Icons.manage_search_rounded,
                    onTap: _busy ? null : _open,
                  ),
                ],
              ),
            )
          else ...[
            ResponsiveRow(
              flex: const [1, 1],
              gap: 18,
              breakAt: 900,
              children: [
                _Section(
                  title: 'Linked accounts',
                  child: _list(
                    asList(inv['linked']),
                    'No linked accounts found.',
                    (x) => _LinkRow(
                      title: str(x['name']),
                      sub: str(x['why']),
                      trailing: cap(str(x['status'])),
                      onTap: () => context.go('/users/${x['id']}'),
                    ),
                  ),
                ),
                _Section(
                  title: 'Money counterparties',
                  child: _list(
                    asList(inv['counterparties']),
                    'No transfers with other users.',
                    (x) => _LinkRow(
                      title: str(x['name'], 'Unknown'),
                      sub:
                          'Sent ${sfz(n(x['sent']))} · received ${sfz(n(x['received']))}',
                      trailing: '${x['count']}×',
                      onTap: x['id'] == null
                          ? null
                          : () => context.go('/users/${x['id']}'),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            ResponsiveRow(
              flex: const [1, 1],
              gap: 18,
              breakAt: 900,
              children: [
                _Section(
                  title: 'Chats (no message contents)',
                  child: _list(
                    asList(inv['conversations']),
                    'No chats.',
                    (x) => _LinkRow(
                      title:
                          '${str(x['name'], 'Chat')}${x['locked'] == true ? ' · Private' : ''}',
                      sub:
                          '${x['type'] == 'group' ? 'Group · ${x['members']} members · ' : ''}${x['sent']} of ${x['total']} messages by user',
                      trailing: ago(ts(x['last_at'])),
                    ),
                  ),
                ),
                _Section(
                  title: 'Recent calls',
                  child: _list(
                    asList(inv['calls']),
                    'No calls.',
                    (x) => _LinkRow(
                      title:
                          '${x['outgoing'] == true ? 'To' : 'From'} ${str(x['peer'], x['group'] == true ? 'group' : 'unknown')}',
                      sub:
                          '${cap(str(x['type']))} · ${str(x['status'])} · ${x['duration'] ?? 0}s',
                      trailing: fmtDate(ts(x['started_at'])),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _Section(
              title: 'Blocks',
              child: _list(
                asList(inv['blocked']),
                'No blocks.',
                (x) => _LinkRow(
                  title: x['by_user'] == true
                      ? 'Blocked ${str(x['name'])}'
                      : 'Blocked by ${str(x['name'])}',
                  sub: fmtDateTime(ts(x['at'])),
                  trailing: '',
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          ResponsiveRow(
            flex: const [1, 1],
            gap: 18,
            breakAt: 900,
            children: [
              _Section(
                title: 'Reports against this user',
                child: _list(
                  reports,
                  'No reports.',
                  (x) => _LinkRow(
                    title: str(x['reason']),
                    sub:
                        'By ${str(x['reporter'], 'unknown')} · ${fmtDate(ts(x['created_at']))}',
                    trailing: cap(str(x['status'])),
                  ),
                ),
              ),
              _Section(
                title: 'Name change requests',
                child: _list(
                  names,
                  'No requests.',
                  (x) => _LinkRow(
                    title:
                        '${str(x['current_name'])} → ${str(x['requested_name'])}',
                    sub: fmtDate(ts(x['created_at'])),
                    trailing: cap(str(x['status'])),
                  ),
                ),
              ),
            ],
          ),
          if (notes != null) ...[
            const SizedBox(height: 18),
            _Section(
              title: 'Investigation notes',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _note,
                          minLines: 1,
                          maxLines: 3,
                          style: const TextStyle(fontSize: 13),
                          decoration: fieldDecoration(
                            'Add a note for other investigators',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      PrimaryButton(label: 'Add', onTap: _addNote),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (notes.isEmpty)
                    const Text(
                      'No notes yet.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                  for (final (i, x) in notes.indexed)
                    TimelineEntry(
                      title: str(x['body']),
                      by: str(x['admin']),
                      time: fmtDateTime(ts(x['at'])),
                      last: i == notes.length - 1,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _list(List<Json> items, String empty, Widget Function(Json) row) {
    if (items.isEmpty) {
      return Text(
        empty,
        style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
      );
    }
    return Column(children: [for (final x in items.take(30)) row(x)]);
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.title,
    required this.sub,
    required this.trailing,
    this.onTap,
  });
  final String title;
  final String sub;
  final String trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Expanded(child: TwoLine(title, sub)),
            const SizedBox(width: 8),
            Text(
              trailing,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppColors.textSecondary,
              ),
            ),
            if (onTap != null)
              const Icon(
                Icons.chevron_right_rounded,
                size: 16,
                color: AppColors.textMuted,
              ),
          ],
        ),
      ),
    );
  }
}

// ── Admin history ───────────────────────────────────────────────────────────

class _History extends StatelessWidget {
  const _History({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context) {
    final h = asList(d['history']);
    if (h.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(18),
        child: EmptyState(
          'No admin actions on this account yet.',
          icon: Icons.history_rounded,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, x) in h.indexed)
            TimelineEntry(
              title: '${x['action']} · ${str(x['description'], '')}',
              by: '${str(x['admin'], 'System')} (${str(x['role'], '—')})',
              time: fmtDateTime(ts(x['at'])),
              note: x['reason'] == null ? null : 'Reason: ${x['reason']}',
              color: x['status'] == 'pending'
                  ? AppColors.warning
                  : x['status'] == 'failed'
                  ? AppColors.danger
                  : AppColors.brand,
              last: i == h.length - 1,
            ),
        ],
      ),
    );
  }
}

// ── Adjustment request ──────────────────────────────────────────────────────

/// Asks for a credit or debit. It only takes effect after a second admin
/// with approval rights approves it on the Wallets page.
Future<bool> showAdjustmentDialog(BuildContext context, AdminUser u) async {
  final amount = TextEditingController();
  final ref = TextEditingController();
  final reason = TextEditingController();
  var dir = 'credit';
  String? error;
  var busy = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Request wallet adjustment'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${u.name} · ${u.sfzNo} · ${u.balance}',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'credit',
                    label: Text('Credit (refund)'),
                  ),
                  ButtonSegment(
                    value: 'debit',
                    label: Text('Debit (correction)'),
                  ),
                ],
                selected: {dir},
                onSelectionChanged: (v) => set(() => dir = v.first),
              ),
              const SizedBox(height: 12),
              FieldBlock(
                'Amount (SFZ)',
                TextField(
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: fieldDecoration('e.g. 2000'),
                ),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Related reference (optional)',
                TextField(
                  controller: ref,
                  decoration: fieldDecoration(
                    'Transaction, dispute or ticket reference',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              FieldBlock(
                'Reason (required)',
                TextField(
                  controller: reason,
                  maxLines: 3,
                  decoration: fieldDecoration('Why is this adjustment needed?'),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Nothing changes until another admin with approval rights approves it.',
                style: TextStyle(fontSize: 11.5, color: AppColors.info),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: const TextStyle(fontSize: 12, color: AppColors.danger),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    final a = double.tryParse(
                      amount.text.replaceAll(',', '').trim(),
                    );
                    if (a == null || a <= 0) {
                      set(() => error = 'Enter an amount above zero.');
                      return;
                    }
                    if (reason.text.trim().length < 10) {
                      set(
                        () =>
                            error = 'Give a reason of at least 10 characters.',
                      );
                      return;
                    }
                    set(() {
                      busy = true;
                      error = null;
                    });
                    try {
                      await MoneyRepo.instance.adjustRequest(
                        u.id,
                        dir,
                        a,
                        ref.text.trim().isEmpty ? null : ref.text.trim(),
                        reason.text.trim(),
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      set(() {
                        busy = false;
                        error = friendlyError(e);
                      });
                    }
                  },
            child: Text(busy ? 'Sending…' : 'Send for approval'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}
