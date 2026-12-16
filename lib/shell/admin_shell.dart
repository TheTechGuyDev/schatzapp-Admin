import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/nav_counts.dart';

import '../core/breakpoints.dart';
import '../core/modules.dart';
import '../core/session.dart';
import '../theme/app_colors.dart';
import '../widgets/avatar.dart';
import 'side_nav.dart';

/// Responsive frame: full side nav on desktop, icon rail on tablet,
/// slide-out menu on phone. The top bar shows the current module's title.
class AdminShell extends StatefulWidget {
  const AdminShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    NavCounts.instance.start();
  }

  @override
  void didUpdateWidget(AdminShell old) {
    super.didUpdateWidget(old);
    // Counts change as admins work, so refresh on every page change.
    if (old.location != widget.location) NavCounts.instance.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final size = Breakpoints.of(context);
    final module = moduleFor(widget.location);
    final content = Column(
      children: [
        TopBar(
          module: module,
          size: size,
          onMenu: () => _scaffoldKey.currentState?.openDrawer(),
        ),
        Expanded(child: widget.child),
      ],
    );

    // Every pointer or key event counts as activity for the idle timeout.
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => AdminSession.instance.touch(),
      onPointerSignal: (_) => AdminSession.instance.touch(),
      child: _frame(size, content),
    );
  }

  Widget _frame(ScreenSize size, Widget content) {
    if (size == ScreenSize.phone) {
      return Scaffold(
        key: _scaffoldKey,
        drawer: Drawer(
          width: 260,
          backgroundColor: AppColors.sidebar,
          shape: const RoundedRectangleBorder(),
          child: SideNav(
            location: widget.location,
            expanded: true,
            onNavigate: () => _scaffoldKey.currentState?.closeDrawer(),
          ),
        ),
        body: content,
      );
    }

    return Scaffold(
      body: Row(
        children: [
          SideNav(
            location: widget.location,
            expanded: size == ScreenSize.desktop,
          ),
          Expanded(child: content),
        ],
      ),
    );
  }
}

class TopBar extends StatelessWidget {
  const TopBar({
    super.key,
    required this.module,
    required this.size,
    required this.onMenu,
  });

  final AdminModule module;
  final ScreenSize size;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final s = AdminSession.instance;
    final phone = size == ScreenSize.phone;
    final desktop = size == ScreenSize.desktop;
    final title = module.label;

    return Container(
      decoration: const BoxDecoration(color: Colors.white),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            phone ? 6 : 26,
            phone ? 8 : 14,
            phone ? 10 : 26,
            phone ? 8 : 14,
          ),
          child: Row(
            children: [
              if (phone)
                IconButton(
                  tooltip: 'Menu',
                  onPressed: onMenu,
                  icon: const Icon(Icons.menu_rounded, color: AppColors.text),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: phone ? 18 : 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    if (!phone) ...[
                      const SizedBox(height: 3),
                      Text(
                        module.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              if (!phone) _SearchField(width: desktop ? 330 : 220),
              if (phone)
                IconButton(
                  tooltip: 'Search',
                  onPressed: () => _phoneSearch(context),
                  icon: const Icon(Icons.search_rounded, color: AppColors.text),
                ),
              SizedBox(width: phone ? 2 : 16),
              ValueListenableBuilder<Map<String, int>>(
                valueListenable: NavCounts.instance.counts,
                builder: (context, c, _) => _BellButton(counts: c),
              ),
              if (!phone) ...[
                const SizedBox(width: 18),
                AccountMenu(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Avatar(name: s.name, size: 40),
                      if (desktop) ...[
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.name,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              s.role,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 8),
                        const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: AppColors.textSecondary,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.width});
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: 42,
      child: TextField(
        style: const TextStyle(fontSize: 13.5),
        textInputAction: TextInputAction.search,
        onSubmitted: (q) => globalSearch(context, q),
        decoration: InputDecoration(
          hintText: 'Search by user, transaction ID...',
          hintStyle: const TextStyle(
            fontSize: 13.5,
            color: AppColors.textMuted,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            size: 20,
            color: AppColors.textSecondary,
          ),
          suffixIcon: SizedBox(
            width: 50,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'Ctrl K',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
          filled: true,
          fillColor: Colors.white,
          contentPadding: EdgeInsets.zero,
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppColors.brand, width: 1.3),
          ),
        ),
      ),
    );
  }
}

/// Top bar search: references and account numbers open Trace, anything
/// else searches users.
void globalSearch(BuildContext context, String q) {
  final t = q.trim();
  if (t.isEmpty) return;
  final looksLikeRef = RegExp(r'^[0-9a-fA-F-]{20,}$').hasMatch(t) ||
      RegExp(r'^(SFZ|ADJ-|TKT-|CASE-|QA-|GC)', caseSensitive: false).hasMatch(t) ||
      RegExp(r'^[0-9]{10,12}$').hasMatch(t);
  if (looksLikeRef && AdminSession.instance.can('transactions.trace')) {
    context.go('/transactions/trace?ref=${Uri.encodeComponent(t)}');
  } else {
    context.go('/users?q=${Uri.encodeComponent(t)}');
  }
}

Future<void> _phoneSearch(BuildContext context) async {
  final c = TextEditingController();
  final q = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Search'),
      content: TextField(
        controller: c,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onSubmitted: (v) => Navigator.pop(ctx, v),
        decoration: const InputDecoration(hintText: 'User, phone, SFZ no. or reference'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Search')),
      ],
    ),
  );
  if (q != null && context.mounted) globalSearch(context, q);
}

const _waitingLabels = {
  'kyc': ('KYC submissions to review', '/kyc'),
  'deposits': ('Top-ups waiting for approval', '/deposits'),
  'settings': ('Super Admin approvals', '/settings?tab=approvals'),
  'wallets': ('Wallet adjustments to approve', '/wallets'),
  'disputes': ('New or escalated disputes', '/disputes'),
  'support': ('Open support tickets', '/support'),
  'moderation': ('Reported messages', '/moderation'),
  'chats': ('Support chats waiting', '/chats'),
  'roles': ('New admins to approve', '/roles'),
};

/// Bell: total of items waiting for an admin, with a menu to jump to them.
class _BellButton extends StatelessWidget {
  const _BellButton({required this.counts});
  final Map<String, int> counts;

  @override
  Widget build(BuildContext context) {
    final count = counts.values.fold<int>(0, (a, b) => a + b);
    return PopupMenuButton<String>(
      tooltip: 'Waiting for you',
      offset: const Offset(0, 48),
      onSelected: (path) => context.go(path),
      itemBuilder: (_) => counts.isEmpty
          ? [
              const PopupMenuItem<String>(
                enabled: false,
                child: Text('Nothing waiting. All clear.', style: TextStyle(fontSize: 13)),
              ),
            ]
          : [
              for (final e in _waitingLabels.entries)
                if ((counts[e.key] ?? 0) > 0)
                  PopupMenuItem<String>(
                    value: e.value.$2,
                    child: Row(
                      children: [
                        Expanded(child: Text(e.value.$1, style: const TextStyle(fontSize: 13))),
                        const SizedBox(width: 12),
                        Text('${counts[e.key]}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.brand)),
                      ],
                    ),
                  ),
            ],
      child: _bell(count),
    );
  }

  Widget _bell(int count) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.border),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          const Center(
            child: Icon(Icons.notifications_none_rounded, size: 21, color: AppColors.text),
          ),
          if (count > 0)
            Positioned(
              right: -3,
              top: -3,
              child: Container(
                constraints: const BoxConstraints(minWidth: 19),
                height: 19,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.brand,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
