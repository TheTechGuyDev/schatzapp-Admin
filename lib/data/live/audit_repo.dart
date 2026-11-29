import 'package:supabase_flutter/supabase_flutter.dart';

/// One audit log entry.
class AuditEntry {
  AuditEntry.fromJson(Map<String, dynamic> j)
    : id = (j['id'] as num).toInt(),
      at = DateTime.tryParse('${j['created_at']}')?.toLocal() ?? DateTime.now(),
      adminId = j['admin_id'] as String?,
      adminName = (j['admin_name'] as String?) ?? 'System',
      adminRole = (j['admin_role'] as String?) ?? '',
      action = '${j['action']}',
      module = '${j['module']}',
      status = '${j['status']}',
      description = (j['description'] as String?) ?? '',
      reason = j['reason'] as String?,
      oldValue = j['old_value'],
      newValue = j['new_value'],
      targetUser = j['target_user'] as String?,
      targetRef = j['target_ref'] as String?,
      ip = (j['ip'] as String?) ?? '',
      userAgent = (j['user_agent'] as String?) ?? '',
      hash = j['hash'] as String?,
      prevHash = j['prev_hash'] as String?;

  final int id;
  final DateTime at;
  final String? adminId;
  final String adminName;
  final String adminRole;
  final String action;
  final String module;
  final String status;
  final String description;
  final String? reason;
  final Object? oldValue;
  final Object? newValue;
  final String? targetUser;
  final String? targetRef;
  final String ip;
  final String userAgent;
  final String? hash;
  final String? prevHash;

  /// "Chrome · Windows" style summary of the browser string.
  String get device {
    final u = userAgent;
    if (u.isEmpty) return '—';
    final browser = u.contains('Edg/')
        ? 'Edge'
        : u.contains('Chrome/')
        ? 'Chrome'
        : u.contains('Firefox/')
        ? 'Firefox'
        : u.contains('Safari/')
        ? 'Safari'
        : 'Browser';
    final os = u.contains('iPhone')
        ? 'iPhone'
        : u.contains('Android')
        ? 'Android'
        : u.contains('Windows')
        ? 'Windows'
        : u.contains('Mac OS')
        ? 'macOS'
        : u.contains('Linux')
        ? 'Linux'
        : '';
    return os.isEmpty ? browser : '$browser · $os';
  }
}

class AuditPage {
  AuditPage(this.total, this.rows);
  final int total;
  final List<AuditEntry> rows;
}

class AuditStats {
  AuditStats.fromJson(Map<String, dynamic> j)
    : total = _i(j['total']),
      period = _i(j['period']),
      periodPrev = _i(j['period_prev']),
      adminActions = _i(j['admin_actions']),
      userChanges = _i(j['user_changes']),
      security = _i(j['security']),
      failed = _i(j['failed']),
      byModule = [
        for (final m in (j['by_module'] as List? ?? []))
          ('${m['module']}', _i(m['count'])),
      ],
      byStatus = [
        for (final m in (j['by_status'] as List? ?? []))
          ('${m['status']}', _i(m['count'])),
      ],
      critical = [
        for (final m in (j['critical'] as List? ?? []))
          AuditEntry.fromJson(Map<String, dynamic>.from(m)),
      ],
      admins = [
        for (final m in (j['admins'] as List? ?? []))
          ('${m['id']}', '${m['name'] ?? 'Unknown'}'),
      ],
      modules = [for (final m in (j['modules'] as List? ?? [])) '$m'];

  static int _i(Object? v) => (v as num?)?.toInt() ?? 0;

  final int total;
  final int period;
  final int periodPrev;
  final int adminActions;
  final int userChanges;
  final int security;
  final int failed;
  final List<(String, int)> byModule;
  final List<(String, int)> byStatus;
  final List<AuditEntry> critical;
  final List<(String, String)> admins;
  final List<String> modules;
}

/// Reads the audit log. There is no way to change or delete entries.
class AuditRepo {
  AuditRepo._();
  static final instance = AuditRepo._();

  SupabaseClient get _sb => Supabase.instance.client;

  Future<AuditPage> list({
    String scope = 'all',
    String? module,
    String? status,
    String? adminId,
    DateTime? from,
    String? search,
    int limit = 20,
    int offset = 0,
  }) async {
    final r = Map<String, dynamic>.from(
      await _sb.rpc(
            'admin_audit_list',
            params: {
              'p_scope': scope,
              'p_module': module,
              'p_status': status,
              'p_admin': adminId,
              'p_from': from?.toUtc().toIso8601String(),
              'p_to': null,
              'p_search': search,
              'p_limit': limit,
              'p_offset': offset,
            },
          )
          as Map,
    );
    return AuditPage((r['total'] as num).toInt(), [
      for (final j in (r['rows'] as List))
        AuditEntry.fromJson(Map<String, dynamic>.from(j)),
    ]);
  }

  Future<AuditEntry> get(int id) async => AuditEntry.fromJson(
    Map<String, dynamic>.from(
      await _sb.rpc('admin_audit_get', params: {'p_id': id}) as Map,
    ),
  );

  Future<AuditStats> stats(int days) async => AuditStats.fromJson(
    Map<String, dynamic>.from(
      await _sb.rpc('admin_audit_stats', params: {'p_days': days}) as Map,
    ),
  );

  /// (ok, checked, brokenAt)
  Future<(bool, int, int?)> verify() async {
    final r = Map<String, dynamic>.from(
      await _sb.rpc('admin_audit_verify') as Map,
    );
    return (
      r['ok'] == true,
      (r['checked'] as num?)?.toInt() ?? 0,
      (r['broken_at'] as num?)?.toInt(),
    );
  }

  Future<void> recordExport(String filters, int rows) => _sb.rpc(
    'admin_audit_export',
    params: {'p_filters': filters, 'p_rows': rows},
  );

  /// Records that the signed-in admin viewed something sensitive.
  Future<void> logAccess(
    String module,
    String description, {
    String? targetUser,
    String? ref,
  }) async {
    try {
      await _sb.rpc(
        'admin_log_access',
        params: {
          'p_module': module,
          'p_description': description,
          'p_target_user': targetUser,
          'p_ref': ref,
        },
      );
    } catch (_) {}
  }
}
