import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/auth/login_page.dart';
import '../features/transactions/trace_page.dart';
import '../features/users/user_profile_page.dart';
import '../shell/admin_shell.dart';
import 'modules.dart';
import 'session.dart';

/// The first menu page this admin may open.
String firstAllowedPath() {
  for (final m in adminModules) {
    if (AdminSession.instance.can(m.permission)) return m.path;
  }
  return '/dashboard';
}

final appRouter = GoRouter(
  initialLocation: '/dashboard',
  refreshListenable: AdminSession.instance,
  redirect: (context, state) {
    final s = AdminSession.instance;
    final loc = state.uri.toString();
    // Invite / reset links put the token in the address bar.
    if (loc.contains('access_token') || loc.contains('error_description')) {
      return '/login';
    }
    final atLogin = state.uri.path == '/login';
    if (!s.signedIn) return atLogin ? null : '/login';
    if (atLogin) return firstAllowedPath();
    return null;
  },
  routes: [
    GoRoute(path: '/', redirect: (_, _) => '/dashboard'),
    GoRoute(
      path: '/login',
      pageBuilder: (context, state) =>
          NoTransitionPage(key: state.pageKey, child: const LoginPage()),
    ),
    ShellRoute(
      builder: (context, state, child) =>
          AdminShell(location: state.uri.path, child: child),
      routes: [
        for (final m in adminModules)
          GoRoute(
            path: m.path,
            redirect: (_, _) {
              if (AdminSession.instance.can(m.permission)) return null;
              final first = firstAllowedPath();
              return first == m.path ? null : first;
            },
            pageBuilder: (context, state) =>
                NoTransitionPage(key: state.pageKey, child: m.builder(context)),
            routes: [
              if (m.id == 'transactions')
                GoRoute(
                  path: 'trace',
                  pageBuilder: (context, state) => NoTransitionPage(
                    key: state.pageKey,
                    child: TracePage(
                      initialRef: state.uri.queryParameters['ref'],
                    ),
                  ),
                ),
              if (m.id == 'users')
                GoRoute(
                  path: ':id',
                  pageBuilder: (context, state) => NoTransitionPage(
                    key: state.pageKey,
                    child: UserProfilePage(userId: state.pathParameters['id']!),
                  ),
                ),
            ],
          ),
      ],
    ),
  ],
  errorBuilder: (context, state) =>
      const Scaffold(body: Center(child: Text('Page not found'))),
);
