import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

import 'config.dart';

/// Where the signed-in person is in the admin sign-in flow.
enum AuthStage {
  /// Checking the saved session at start-up.
  loading,

  /// Not signed in.
  signedOut,

  /// Came from an invite or reset link: must set a password.
  setPassword,

  /// Admin without an authenticator yet: must enrol one.
  enrollMfa,

  /// Password accepted: must enter the 6-digit code.
  verifyMfa,

  /// Signed in with MFA (aal2) as an active admin.
  ready,
}

/// Keeps the admin session in this browser tab only (sessionStorage), so
/// closing the tab signs the admin out.
class TabSessionStorage extends LocalStorage {
  const TabSessionStorage();

  static const _key = 'schatz_admin_auth';

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async =>
      web.window.sessionStorage.getItem(_key) != null;

  @override
  Future<String?> accessToken() async =>
      web.window.sessionStorage.getItem(_key);

  @override
  Future<void> removePersistedSession() async =>
      web.window.sessionStorage.removeItem(_key);

  @override
  Future<void> persistSession(String persistSessionString) async =>
      web.window.sessionStorage.setItem(_key, persistSessionString);
}

/// The signed-in admin: Supabase Auth + authenticator MFA + the admin row
/// (role and permissions) from `admin_me()`. Permissions here only decide
/// which menu items show; the database checks every call again.
class AdminSession extends ChangeNotifier {
  AdminSession._();
  static final instance = AdminSession._();

  SupabaseClient get _sb => Supabase.instance.client;

  AuthStage stage = AuthStage.loading;
  String? message;

  String userId = '';
  String name = '';
  String email = '';
  String role = '';
  bool isSuper = false;
  Set<String> permissions = {};

  bool _needsPassword = false;
  DateTime _lastActive = DateTime.now();
  Timer? _idleTimer;
  StreamSubscription<AuthState>? _sub;

  bool get signedIn => stage == AuthStage.ready;

  /// Connects to Supabase and works out the starting stage. Invite and
  /// password-reset links arrive with "type=invite / type=recovery".
  static Future<void> start() async {
    final frag = Uri.base.fragment;
    final linkType = RegExp(r'type=(\w+)').firstMatch(frag)?.group(1);
    final linkError = RegExp(r'error_description=([^&]+)')
        .firstMatch(frag)
        ?.group(1);

    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseAnonKey,
      authOptions: const FlutterAuthClientOptions(
        // Invite / reset emails sent by the server use the implicit flow.
        authFlowType: AuthFlowType.implicit,
        localStorage: TabSessionStorage(),
      ),
    );

    final s = instance;
    s._needsPassword = linkType == 'invite' || linkType == 'recovery';
    if (linkError != null) {
      s.message = Uri.decodeComponent(linkError.replaceAll('+', ' '))
          .replaceAll('Email link', 'This link');
    }
    s._sub = s._sb.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.passwordRecovery) {
        s._needsPassword = true;
      }
      if (data.event == AuthChangeEvent.signedOut) {
        s._clear(AuthStage.signedOut);
      }
    });
    await s.refresh();
  }

  /// Re-reads the session, MFA level and admin row, then sets [stage].
  Future<void> refresh() async {
    final session = _sb.auth.currentSession;
    if (session == null) {
      _clear(AuthStage.signedOut);
      return;
    }
    Map<String, dynamic> me;
    try {
      me = Map<String, dynamic>.from(await _sb.rpc('admin_me') as Map);
    } catch (_) {
      message = 'Could not reach the server. Check your connection.';
      _clear(AuthStage.signedOut);
      return;
    }
    if (me['is_admin'] != true) {
      message = 'This account does not have admin access.';
      await _sb.auth.signOut();
      _clear(AuthStage.signedOut);
      return;
    }
    userId = '${me['user_id']}';
    name = '${me['full_name'] ?? ''}';
    email = '${me['email'] ?? ''}';
    role = '${me['role_name'] ?? ''}';
    isSuper = me['is_super'] == true;

    if (_needsPassword) {
      _set(AuthStage.setPassword);
      return;
    }
    final aal = _sb.auth.mfa.getAuthenticatorAssuranceLevel();
    if (aal.currentLevel == AuthenticatorAssuranceLevels.aal2 &&
        me['mfa'] == true) {
      permissions = {
        for (final p in (me['permissions'] as List? ?? const [])) '$p',
      };
      _startIdleWatch();
      _set(AuthStage.ready);
      return;
    }
    permissions = {};
    _set(
      aal.nextLevel == AuthenticatorAssuranceLevels.aal2
          ? AuthStage.verifyMfa
          : AuthStage.enrollMfa,
    );
  }

  /// Email + password. Moves on to the code (or enrolment).
  Future<String?> signInWithPassword(String email, String password) async {
    message = null;
    try {
      await _sb.auth.signInWithPassword(
        email: email.trim().toLowerCase(),
        password: password,
      );
    } on AuthException catch (e) {
      final m = e.message.toLowerCase();
      if (m.contains('invalid')) return 'Wrong email or password.';
      if (m.contains('confirm')) return 'Accept your invite email first.';
      return e.message;
    } catch (_) {
      return 'Could not reach the server. Check your connection.';
    }
    await refresh();
    return stage == AuthStage.signedOut ? (message ?? 'Sign-in failed.') : null;
  }

  /// Sets the password after an invite / reset link.
  Future<String?> setPassword(String password) async {
    try {
      await _sb.auth.updateUser(UserAttributes(password: password));
    } on AuthException catch (e) {
      return e.message;
    }
    _needsPassword = false;
    // Remove the token from the address bar.
    web.window.history.replaceState(null, '', web.window.location.pathname);
    await refresh();
    return null;
  }

  /// Starts authenticator enrolment and returns (factorId, uri, secret).
  Future<(String, String, String)> startEnrollment() async {
    // Remove half-finished enrolments from earlier attempts.
    for (final f in _sb.auth.currentUser?.factors ?? const <Factor>[]) {
      if (f.status == FactorStatus.unverified) {
        try {
          await _sb.auth.mfa.unenroll(f.id);
        } catch (_) {}
      }
    }
    final r = await _sb.auth.mfa.enroll(
      factorType: FactorType.totp,
      issuer: 'SchatzApp Admin',
      friendlyName: 'Authenticator ${DateTime.now().millisecondsSinceEpoch}',
    );
    return (r.id, r.totp!.uri, r.totp!.secret);
  }

  /// Checks a 6-digit code for enrolment ([factorId] given) or sign-in.
  Future<String?> verifyCode(String code, {String? factorId}) async {
    try {
      final id =
          factorId ?? (await _sb.auth.mfa.listFactors()).totp.firstOrNull?.id;
      if (id == null) return 'No authenticator found. Contact a Super Admin.';
      await _sb.auth.mfa.challengeAndVerify(factorId: id, code: code);
    } on AuthException catch (_) {
      try {
        await _sb.rpc('admin_record_failed_mfa');
      } catch (_) {}
      return 'That code is not right. Try the newest code in your app.';
    } catch (_) {
      return 'Could not reach the server. Check your connection.';
    }
    await refresh();
    if (stage == AuthStage.ready) {
      try {
        if (factorId != null) {
          await _sb.rpc(
            'admin_record_session',
            params: {'p_event': 'mfa_enrolled'},
          );
        }
        await _sb.rpc('admin_record_session', params: {'p_event': 'signed_in'});
      } catch (_) {}
    }
    return null;
  }

  Future<void> sendReset(String email) async {
    try {
      await _sb.auth.resetPasswordForEmail(
        email.trim().toLowerCase(),
        redirectTo: Uri.base.replace(fragment: '').toString(),
      );
    } catch (_) {}
  }

  Future<void> signOut({String event = 'signed_out'}) async {
    if (stage == AuthStage.ready) {
      try {
        await _sb.rpc('admin_record_session', params: {'p_event': event});
      } catch (_) {}
    }
    try {
      await _sb.auth.signOut();
    } catch (_) {}
    _clear(AuthStage.signedOut);
  }

  /// Any click or key press in the panel counts as activity.
  void touch() => _lastActive = DateTime.now();

  void _startIdleWatch() {
    _lastActive = DateTime.now();
    _idleTimer?.cancel();
    _idleTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (DateTime.now().difference(_lastActive) > AppConfig.idleTimeout) {
        message = 'You were signed out after 30 minutes without activity.';
        signOut(event: 'idle_timeout');
      }
    });
  }

  void _clear(AuthStage s) {
    _idleTimer?.cancel();
    permissions = {};
    isSuper = false;
    _set(s);
  }

  void _set(AuthStage s) {
    stage = s;
    notifyListeners();
  }

  bool can(String permission) => isSuper || permissions.contains(permission);

  String get firstName => name.split(' ').first;
  String get initial => name.isEmpty ? '?' : name[0].toUpperCase();

  @override
  void dispose() {
    _sub?.cancel();
    _idleTimer?.cancel();
    super.dispose();
  }
}
