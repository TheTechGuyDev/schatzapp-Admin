import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/users_repo.dart';
import '../../data/user_models.dart';
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import 'user_widgets.dart';

/// Users: separate lists per account status, search by account number,
/// SFZ number, username, email, phone or user ID.
class UsersPage extends StatefulWidget {
  const UsersPage({super.key});

  @override
  State<UsersPage> createState() => _UsersPageState();
}

const _tabs = <AccountStatus?>[
  null,
  AccountStatus.active,
  AccountStatus.inactive,
  AccountStatus.blocked,
  AccountStatus.restricted,
  AccountStatus.suspended,
  AccountStatus.deleted,
];

const _searchFields = [
  'All fields',
  'SchatzApp account no.',
  'SFZ account no.',
  'Username',
  'Email',
  'Phone number',
  'User ID',
];

class _UsersPageState extends State<UsersPage> {
  int _tab = 0;
  String _q = '';
  final _search = TextEditingController();
  String? _appliedQuery;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The top bar search opens /users?q=...
    final q = GoRouterState.of(context).uri.queryParameters['q'];
    if (q != null && q != _appliedQuery) {
      _appliedQuery = q;
      _q = q;
      _search.text = q;
      _page = 1;
    }
  }
  String _field = _searchFields.first;
  int _page = 1;
  static const _perPage = 20;

  List<AdminUser> _users = [];
  Json _stats = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final r = await Future.wait([
        UsersRepo.instance.list(),
        UsersRepo.instance.stats(),
      ]);
      if (!mounted) return;
      setState(() {
        _users = r[0] as List<AdminUser>;
        _stats = r[1] as Json;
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

  List<AdminUser> get _rows {
    final status = _tabs[_tab];
    return _users.where((u) {
      if (status != null && u.status != status) return false;
      if (_q.isEmpty) return true;
      final q = _q.toLowerCase();
      return switch (_field) {
        'SchatzApp account no.' => u.accountNo.toLowerCase().contains(q),
        'SFZ account no.' => u.sfzNo.toLowerCase().contains(q),
        'Username' => u.username.toLowerCase().contains(q),
        'Email' => u.email.toLowerCase().contains(q),
        'Phone number' =>
          u.phone.replaceAll(' ', '').contains(q.replaceAll(' ', '')),
        'User ID' => u.id.toLowerCase().contains(q),
        _ => u.matches(q),
      };
    }).toList();
  }

  int _count(AccountStatus? s) =>
      s == null ? _users.length : _users.where((u) => u.status == s).length;

  Future<void> _act(AdminUser u, AccountActionKind a) async {
    final ok = await showAccountActionDialog(context, u, a);
    if (ok && mounted) {
      toast(context, '${a.label}: ${u.name}');
      _load();
    }
  }

  Future<void> _wallet(AdminUser u) async {
    final ok = await showWalletRestrictionDialog(context, u);
    if (ok && mounted) {
      toast(context, 'Wallet settings updated for ${u.name}');
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PageBody(
      children: [
        _UserStatCards(_stats),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, c) {
            final table = _tableCard();
            final side = _UsersSide(_stats);
            if (c.maxWidth < 1100) {
              return Column(
                children: [table, const SizedBox(height: 18), side],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 49, child: table),
                const SizedBox(width: 18),
                Expanded(flex: 16, child: side),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _tableCard() {
    final all = _rows;
    final last = (all.length / _perPage).ceil().clamp(1, 1 << 20);
    final page = _page.clamp(1, last);
    final rows = all.skip((page - 1) * _perPage).take(_perPage).toList();
    return AppCard(
      padding: 0,
      child: LayoutBuilder(
        builder: (context, c) {
          final narrow = c.maxWidth < 820;
          final search = SizedBox(
            width: narrow ? c.maxWidth - 36 : 420,
            child: Row(
              children: [
                PopupMenuButton<String>(
                  tooltip: 'Search by',
                  onSelected: (v) => setState(() => _field = v),
                  itemBuilder: (_) => [
                    for (final f in _searchFields)
                      PopupMenuItem(
                        value: f,
                        child: Text(f, style: const TextStyle(fontSize: 13)),
                      ),
                  ],
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      border: Border.all(color: AppColors.border),
                      borderRadius: const BorderRadius.horizontal(
                        left: Radius.circular(8),
                      ),
                    ),
                    child: Row(
                      children: [
                        Text(
                          _field == _searchFields.first
                              ? 'All fields'
                              : _field.split(' ').first,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: SizedBox(
                    height: 38,
                    child: TextField(
                      controller: _search,
                      onChanged: (v) => setState(() {
                        _q = v.trim();
                        _page = 1;
                      }),
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        hintText: _field == _searchFields.first
                            ? 'Name, account no., SFZ, phone, email or ID'
                            : 'Search by $_field',
                        hintStyle: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textMuted,
                        ),
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: AppColors.textSecondary,
                        ),
                        contentPadding: EdgeInsets.zero,
                        enabledBorder: const OutlineInputBorder(
                          borderRadius: BorderRadius.horizontal(
                            right: Radius.circular(8),
                          ),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: const OutlineInputBorder(
                          borderRadius: BorderRadius.horizontal(
                            right: Radius.circular(8),
                          ),
                          borderSide: BorderSide(
                            color: AppColors.brand,
                            width: 1.3,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
          final tools = Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlineButtonBox(
                label: 'Refresh',
                icon: Icons.refresh_rounded,
                onTap: () {
                  setState(() => _loading = true);
                  _load();
                },
              ),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                child: UnderlineTabs(
                  labels: [
                    for (final t in _tabs)
                      '${t == null ? 'All' : t.label} (${_count(t)})',
                  ],
                  selected: _tab,
                  onSelect: (i) => setState(() {
                    _tab = i;
                    _page = 1;
                  }),
                ),
              ),
              const Divider(height: 1, color: AppColors.border),
              Padding(
                padding: const EdgeInsets.all(18),
                child: narrow
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [search, const SizedBox(height: 12), tools],
                      )
                    : Row(children: [search, const Spacer(), tools]),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                EmptyState(_error!, icon: Icons.error_outline_rounded)
              else if (rows.isEmpty)
                const EmptyState(
                  'No users match this list or search.',
                  icon: Icons.person_search_outlined,
                )
              else if (narrow)
                for (final u in rows) _UserTile(u, onOpen: () => _open(u))
              else ...[
                const TableHead(cols: _cols, checkbox: true),
                for (final u in rows)
                  TableLine(
                    cols: _cols,
                    checkbox: true,
                    onTap: () => _open(u),
                    cells: [
                      Row(
                        children: [
                          Avatar(
                            name: u.name,
                            size: 34,
                            online: u.lastActive == 'Online now',
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TwoLine(
                              u.name,
                              u.email.isEmpty ? u.username : u.email,
                            ),
                          ),
                        ],
                      ),
                      TwoLine(u.accountNo, u.sfzNo, bold: false),
                      Text(u.phone, style: const TextStyle(fontSize: 12)),
                      CountryTag(u.countryCode, u.country),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          StatusTag(u.status),
                          if (u.walletRestricted)
                            const Tooltip(
                              message: 'Wallet restricted',
                              child: Icon(
                                Icons.account_balance_wallet_outlined,
                                size: 16,
                                color: AppColors.warning,
                              ),
                            ),
                          if (u.flagged)
                            const Tooltip(
                              message: 'Flagged for investigation',
                              child: Icon(
                                Icons.flag_rounded,
                                size: 16,
                                color: AppColors.danger,
                              ),
                            ),
                        ],
                      ),
                      DotChip(u.kyc, kind: kycKind(u.kyc)),
                      TwoLine(u.lastActive, 'Joined ${u.joined}', bold: false),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SquareIconButton(
                            icon: Icons.visibility_outlined,
                            tooltip: 'View profile',
                            onTap: () => _open(u),
                          ),
                          const SizedBox(width: 6),
                          _ActionsMenu(
                            user: u,
                            onAction: _act,
                            onWallet: _wallet,
                          ),
                        ],
                      ),
                    ],
                  ),
              ],
              PaginationBar(
                info: all.isEmpty
                    ? 'No results'
                    : 'Showing ${(page - 1) * _perPage + 1} to '
                          '${(page - 1) * _perPage + rows.length} of ${all.length} results',
                lastPage: last,
                page: page,
                perPage: '$_perPage / page',
                onPage: (p) => setState(() => _page = p),
              ),
            ],
          );
        },
      ),
    );
  }

  void _open(AdminUser u) => context.go('/users/${u.id}');
}

const _cols = [
  Col('User', 24),
  Col('Account no.', 14),
  Col('Phone', 14),
  Col('Country', 12),
  Col('Status', 12),
  Col('KYC', 10),
  Col('Last active', 12),
  Col('Actions', 9, align: TextAlign.center),
];

class _ActionsMenu extends StatelessWidget {
  const _ActionsMenu({
    required this.user,
    required this.onAction,
    required this.onWallet,
  });

  final AdminUser user;
  final Future<void> Function(AdminUser, AccountActionKind) onAction;
  final Future<void> Function(AdminUser) onWallet;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<Object>(
      tooltip: 'More actions',
      onSelected: (v) {
        if (v is AccountActionKind) onAction(user, v);
        if (v == 'wallet') onWallet(user);
        if (v == 'open') context.go('/users/${user.id}');
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'open',
          child: _MenuRow(Icons.person_outline, 'View profile'),
        ),
        const PopupMenuDivider(),
        for (final a in actionsFor(user))
          PopupMenuItem(
            value: a,
            child: _MenuRow(
              a.icon,
              a.label,
              color: a == AccountActionKind.block ? AppColors.danger : null,
            ),
          ),
        if (user.status != AccountStatus.deleted)
          PopupMenuItem(
            value: 'wallet',
            child: _MenuRow(
              Icons.account_balance_wallet_outlined,
              user.walletRestricted
                  ? 'Lift wallet restriction'
                  : 'Restrict wallet',
            ),
          ),
      ],
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(7),
        ),
        child: const Icon(
          Icons.more_vert_rounded,
          size: 16,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow(this.icon, this.label, {this.color});
  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color ?? AppColors.navText),
        const SizedBox(width: 10),
        Text(
          label,
          style: TextStyle(fontSize: 13, color: color ?? AppColors.text),
        ),
      ],
    );
  }
}

class _UserTile extends StatelessWidget {
  const _UserTile(this.u, {required this.onOpen});
  final AdminUser u;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onOpen,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          children: [
            Avatar(name: u.name, size: 38),
            const SizedBox(width: 10),
            Expanded(child: TwoLine(u.name, '${u.accountNo} · ${u.country}')),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                StatusTag(u.status),
                const SizedBox(height: 4),
                Text(
                  u.lastActive,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _UserStatCards extends StatelessWidget {
  const _UserStatCards(this.s);
  final Json s;

  @override
  Widget build(BuildContext context) {
    int v(String k) => (s[k] as num?)?.toInt() ?? 0;
    String val(String k) => s.isEmpty ? '—' : groupDigits(v(k));
    final prev = v('new_prev_7d');
    final growth = prev == 0
        ? '${v('new_7d')} new this week'
        : '${((v('new_7d') - prev) / prev * 100).toStringAsFixed(1)}% new vs last week';
    return TileGrid(
      minTileWidth: 185,
      maxColumns: 5,
      gap: 18,
      allowedColumns: const [1, 2, 3, 5],
      children: [
        StatCard(
          label: 'Total Users',
          value: val('total'),
          change: growth,
          icon: Icons.people_alt_rounded,
          color: AppColors.brand,
          background: AppColors.brandSoft,
        ),
        StatCard(
          label: 'Active (30d)',
          value: val('active_30d'),
          change: '${val('inactive')} inactive',
          icon: Icons.bolt_rounded,
          color: AppColors.success,
          background: AppColors.successSoft,
        ),
        StatCard(
          label: 'Restricted',
          value: val('restricted'),
          change: '${val('wallet_restricted')} wallets restricted',
          icon: Icons.lock_outline_rounded,
          color: AppColors.warning,
          background: AppColors.warningSoft,
          positive: false,
        ),
        StatCard(
          label: 'Suspended',
          value: val('suspended'),
          change: 'cannot sign in',
          icon: Icons.pause_circle_outline_rounded,
          color: AppColors.pink,
          background: AppColors.pinkSoft,
          positive: false,
        ),
        StatCard(
          label: 'Blocked',
          value: val('blocked'),
          change: '${val('flagged')} flagged for investigation',
          icon: Icons.block_rounded,
          color: AppColors.danger,
          background: AppColors.dangerSoft,
        ),
      ],
    );
  }
}

class _UsersSide extends StatelessWidget {
  const _UsersSide(this.s);
  final Json s;

  @override
  Widget build(BuildContext context) {
    double v(String k) => (s[k] as num?)?.toDouble() ?? 0;
    final data = [
      ('Active', v('active_30d'), AppColors.success),
      ('Inactive', v('inactive'), AppColors.grey),
      ('Restricted', v('restricted'), AppColors.warning),
      ('Suspended', v('suspended'), AppColors.pink),
      ('Blocked', v('blocked'), AppColors.danger),
    ];
    final total = data.fold<double>(0, (a, b) => a + b.$2);
    final recent = asList(s['recent_actions']);
    return SideStack(
      children: [
        AppCard(
          padding: 16,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const CardHeader(title: 'Account Status'),
              const SizedBox(height: 14),
              Center(
                child: DonutChart(
                  values: [for (final d in data) d.$2],
                  colors: [for (final d in data) d.$3],
                  centerTop: total == 0
                      ? '0%'
                      : '${(data.first.$2 / total * 100).round()}%',
                  centerBottom: 'Active',
                  size: 130,
                  stroke: 14,
                  fontSize: 20,
                ),
              ),
              const SizedBox(height: 12),
              for (final d in data)
                LegendRow(color: d.$3, label: d.$1, value: groupDigits(d.$2)),
            ],
          ),
        ),
        const SizedBox(height: 18),
        AppCard(
          padding: 16,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(
                title: 'Recent Account Actions',
                trailing: LinkText(
                  'View All',
                  onTap: () => context.go('/audit-logs'),
                ),
              ),
              const SizedBox(height: 8),
              if (recent.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    'No account actions yet.',
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                ),
              for (final a in [
                for (final r in recent)
                  (
                    switch ('${r['action']}') {
                      'Restricted Account' ||
                      'Restricted Wallet' => Icons.lock_outline_rounded,
                      'Suspended Account' => Icons.pause_circle_outline_rounded,
                      'Blocked Account' => Icons.block_rounded,
                      'Flagged User' => Icons.flag_outlined,
                      _ => Icons.lock_open_rounded,
                    },
                    switch ('${r['action']}') {
                      'Restricted Account' ||
                      'Restricted Wallet' => AppColors.warning,
                      'Suspended Account' => AppColors.pink,
                      'Blocked Account' || 'Flagged User' => AppColors.danger,
                      _ => AppColors.success,
                    },
                    '${r['action']}',
                    ago(ts(r['at'])),
                  ),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Icon(a.$1, size: 18, color: a.$2),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          a.$3,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Text(
                        a.$4,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
