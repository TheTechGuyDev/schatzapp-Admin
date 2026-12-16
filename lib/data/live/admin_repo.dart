import 'package:supabase_flutter/supabase_flutter.dart';

/// A permission the server knows about.
class Perm {
  Perm(this.key, this.group, this.label, this.sensitive);
  final String key;
  final String group;
  final String label;
  final bool sensitive;
}

/// An admin role with its permissions.
class AdminRole {
  AdminRole.fromJson(Map<String, dynamic> j)
    : id = '${j['id']}',
      key = '${j['key']}',
      name = '${j['name']}',
      description = '${j['description'] ?? ''}',
      isSystem = j['is_system'] == true,
      isSuper = j['is_super'] == true,
      active = j['active'] == true,
      users = (j['users'] as num?)?.toInt() ?? 0,
      finance = j['finance'] == true,
      permissions = {for (final p in (j['permissions'] as List? ?? [])) '$p'};

  final String id;
  final String key;
  final String name;
  final String description;
  final bool isSystem;
  final bool isSuper;
  final bool active;
  final int users;
  final bool finance;
  final Set<String> permissions;
}

/// An admin account.
class AdminAccount {
  AdminAccount.fromJson(Map<String, dynamic> j)
    : userId = '${j['user_id']}',
      name = '${j['full_name']}',
      email = '${j['email']}',
      status = '${j['status']}',
      roleId = '${j['role_id']}',
      roleName = '${j['role_name']}',
      isSuper = j['is_super'] == true,
      mfa = j['mfa'] == true,
      onboarding = '${j['onboarding'] ?? 'approved'}',
      extraRoleIds = [for (final x in (j['extra_role_ids'] as List? ?? const [])) '$x'],
      lastActive = DateTime.tryParse('${j['last_active_at'] ?? ''}')?.toLocal();

  final String userId;
  final String name;
  final String email;
  final String status;
  final String roleId;
  final String roleName;
  final bool isSuper;
  final bool mfa;

  /// needed | submitted | approved | rejected
  final String onboarding;

  /// Roles besides the main one ([roleId]).
  final List<String> extraRoleIds;
  final DateTime? lastActive;

  List<String> get allRoleIds => [roleId, ...extraRoleIds.where((x) => x != roleId)];
}

/// Admin accounts, roles and permissions. Every call is checked again by the
/// database (permission + MFA); errors come back as readable messages.
class AdminRepo {
  AdminRepo._();
  static final instance = AdminRepo._();

  SupabaseClient get _sb => Supabase.instance.client;

  Future<List<Perm>> permissions() async {
    final r = await _sb.rpc('admin_list_permissions') as List;
    return [
      for (final p in r)
        Perm(
          '${p['key']}',
          '${p['group']}',
          '${p['label']}',
          p['sensitive'] == true,
        ),
    ];
  }

  Future<List<AdminRole>> roles() async {
    final r = await _sb.rpc('admin_list_roles') as List;
    return [
      for (final j in r) AdminRole.fromJson(Map<String, dynamic>.from(j)),
    ];
  }

  Future<List<AdminAccount>> admins() async {
    final r = await _sb.rpc('admin_list_admins') as List;
    return [
      for (final j in r) AdminAccount.fromJson(Map<String, dynamic>.from(j)),
    ];
  }

  Future<void> saveRole({
    String? id,
    required String name,
    required String description,
    required Set<String> permissions,
    required String reason,
  }) => _sb.rpc(
    'admin_save_role',
    params: {
      'p_id': id,
      'p_name': name,
      'p_description': description,
      'p_permissions': permissions.toList(),
      'p_reason': reason,
    },
  );

  Future<void> setRoleActive(String id, bool active, String reason) => _sb.rpc(
    'admin_set_role_active',
    params: {'p_id': id, 'p_active': active, 'p_reason': reason},
  );

  Future<void> deleteRole(String id, String reason) =>
      _sb.rpc('admin_delete_role', params: {'p_id': id, 'p_reason': reason});

  Future<void> changeRole(String userId, String roleId, String reason) =>
      _sb.rpc(
        'admin_change_role',
        params: {'p_user': userId, 'p_role': roleId, 'p_reason': reason},
      );

  /// One or more roles; the first is the main role.
  Future<void> setRoles(String userId, List<String> roleIds, String reason) =>
      _sb.rpc(
        'admin_set_roles',
        params: {'p_user': userId, 'p_roles': roleIds, 'p_reason': reason},
      );

  /// One admin's full profile (details sent at onboarding included).
  Future<Map<String, dynamic>> profile(String userId) async =>
      Map<String, dynamic>.from(
        await _sb.rpc('admin_profile_get', params: {'p_user': userId}) as Map,
      );

  /// Super Admin approves or rejects a new admin's details.
  Future<void> decideOnboarding(String userId, bool approve, String reason) =>
      _sb.rpc(
        'admin_onboarding_decide',
        params: {'p_user': userId, 'p_approve': approve, 'p_reason': reason},
      );

  /// Short-lived link to a private onboarding file (Super Admin only).
  Future<String?> onboardingFileUrl(String? path) async {
    if (path == null || path.isEmpty) return null;
    try {
      return await _sb.storage.from('admin-onboarding').createSignedUrl(path, 600);
    } catch (_) {
      return null;
    }
  }

  Future<void> setStatus(String userId, String status, String reason) =>
      _sb.rpc(
        'admin_set_admin_status',
        params: {'p_user': userId, 'p_status': status, 'p_reason': reason},
      );

  Future<void> invite({
    required String email,
    required String name,
    required String roleId,
    required String reason,
  }) => _fn({
    'action': 'invite',
    'email': email,
    'full_name': name,
    'role_id': roleId,
    'reason': reason,
  });

  Future<void> resendInvite(String userId) =>
      _fn({'action': 'resend', 'user_id': userId});

  Future<void> resetMfa(String userId, String reason) =>
      _fn({'action': 'reset_mfa', 'user_id': userId, 'reason': reason});

  /// Super Admin sets a temporary password for another admin/staff member.
  Future<void> resetPassword(String userId, String tempPassword, String reason) =>
      _sb.rpc(
        'admin_reset_member_password',
        params: {
          'p_user': userId,
          'p_temp': tempPassword,
          'p_reason': reason,
        },
      );

  /// Clears the signed-in member's "must change password" flag.
  Future<void> clearMustChange() => _sb.rpc('admin_clear_must_change');

  Future<void> _fn(Map<String, dynamic> body) async {
    try {
      final r = await _sb.functions.invoke('admin-users', body: body);
      final data = r.data;
      if (data is Map && data['error'] != null) throw '${data['error']}';
    } on FunctionException catch (e) {
      final d = e.details;
      if (d is Map && d['error'] != null) throw '${d['error']}';
      throw 'The admin service is not available. Is the admin-users '
          'function deployed?';
    }
  }
}

/// Turns a server error into a sentence for a snackbar.
String friendlyError(Object e) {
  if (e is PostgrestException) {
    if (e.code == '42501' && e.message.startsWith('Not allowed')) {
      return 'You do not have permission for this.';
    }
    return e.message;
  }
  if (e is String) return e;
  return 'Something went wrong. Try again.';
}
