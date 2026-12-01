import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'users_repo.dart' show Json, asJson, asList;

/// Support, disputes, requests, notifications, content & safety, report
/// exports, Super Admin approvals, retention, settings and the dashboard.
/// The server checks permission (and MFA) on every call and audits changes.
class OpsRepo {
  OpsRepo._();
  static final instance = OpsRepo._();

  SupabaseClient get _sb => Supabase.instance.client;

  Future<Json> _j(String fn, [Map<String, dynamic>? p]) async =>
      asJson(await _sb.rpc(fn, params: p ?? const {}));

  // ── Dashboard ──
  Future<Json> dashboard() => _j('admin_dashboard');

  // ── Assignable admins ──
  Future<List<Json>> assignable() async =>
      asList(await _sb.rpc('admin_assignable'));

  // ── Cases ──
  Future<Json> cases() => _j('admin_cases_list');
  Future<Json> caseGet(String id) => _j('admin_case_get', {'p_id': id});
  Future<Json> caseCreate({
    String? user,
    required String category,
    required String priority,
    required String subject,
    String? description,
    String? relatedRef,
    double? amount,
  }) => _j('admin_case_create', {
    'p_user': user,
    'p_category': category,
    'p_priority': priority,
    'p_subject': subject,
    'p_description': description,
    'p_related_ref': relatedRef,
    'p_amount': amount,
  });
  Future<void> caseUpdate(
    String id, {
    String? status,
    String? priority,
    String? resolution,
    required String reason,
  }) => _sb.rpc(
    'admin_case_update',
    params: {
      'p_id': id,
      'p_status': status,
      'p_priority': priority,
      'p_resolution': resolution,
      'p_reason': reason,
    },
  );
  Future<void> caseAssign(String id, String admin, String reason) => _sb.rpc(
    'admin_case_assign',
    params: {'p_id': id, 'p_admin': admin, 'p_reason': reason},
  );
  Future<void> caseNote(String id, String body) =>
      _sb.rpc('admin_case_note', params: {'p_id': id, 'p_body': body});

  /// Uploads evidence to the private bucket and records it on the case.
  Future<void> caseAttach(String id, String name, List<int> bytes) async {
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final path = '$id/${DateTime.now().millisecondsSinceEpoch}_$safe';
    await _sb.storage
        .from('admin-case-files')
        .uploadBinary(path, Uint8List.fromList(bytes));
    await _sb.rpc(
      'admin_case_add_file',
      params: {
        'p_id': id,
        'p_path': path,
        'p_name': name,
        'p_size': bytes.length,
      },
    );
  }

  Future<String> fileUrl(String path) =>
      _sb.storage.from('admin-case-files').createSignedUrl(path, 300);

  // ── Tickets ──
  Future<Json> tickets() => _j('admin_tickets_list');
  Future<Json> ticketGet(String id) => _j('admin_ticket_get', {'p_id': id});
  Future<void> ticketReply(String id, String body) =>
      _sb.rpc('admin_ticket_reply', params: {'p_id': id, 'p_body': body});
  Future<void> ticketUpdate(
    String id, {
    String? status,
    String? priority,
    String? assign,
    String? note,
  }) => _sb.rpc(
    'admin_ticket_update',
    params: {
      'p_id': id,
      'p_status': status,
      'p_priority': priority,
      'p_assign': assign,
      'p_note': note,
    },
  );
  Future<Json> ticketToCase(String id, String category, String priority) => _j(
    'admin_ticket_to_case',
    {'p_id': id, 'p_category': category, 'p_priority': priority},
  );

  // ── Account requests ──
  Future<Json> requests() => _j('admin_requests_list');
  Future<void> nameDecide(String id, bool approve, String reason) => _sb.rpc(
    'admin_name_change_decide',
    params: {'p_id': id, 'p_approve': approve, 'p_reason': reason},
  );

  // ── Notifications ──
  Future<Json> notifications() => _j('admin_notifications_overview');
  Future<Json> notify(
    String title,
    String body,
    String audience,
    String? value,
    String reason,
  ) => _j('admin_notify_send', {
    'p_title': title,
    'p_body': body,
    'p_audience': audience,
    'p_value': value,
    'p_reason': reason,
  });
  Future<void> templateSave(
    String? id,
    String name,
    String title,
    String body,
  ) => _sb.rpc(
    'admin_template_save',
    params: {'p_id': id, 'p_name': name, 'p_title': title, 'p_body': body},
  );
  Future<void> templateDelete(String id) =>
      _sb.rpc('admin_template_delete', params: {'p_id': id});

  // ── Content & Safety ──
  Future<Json> moderation() => _j('admin_moderation_list');
  Future<Json> reportAct(String id, String action, String reason) => _j(
    'admin_report_act',
    {'p_id': id, 'p_action': action, 'p_reason': reason},
  );

  // ── Reports ──
  Future<List<Json>> export(
    String kind,
    DateTime from,
    DateTime to,
    String reason,
  ) async => asList(
    await _sb.rpc(
      'admin_report_export',
      params: {
        'p_kind': kind,
        'p_from': from.toUtc().toIso8601String(),
        'p_to': to.toUtc().toIso8601String(),
        'p_reason': reason,
      },
    ),
  );
  Future<List<Json>> exportHistory() async =>
      asList(await _sb.rpc('admin_report_history'));
  Future<Json> fundsFlow(int days) => _j('admin_funds_flow', {'p_days': days});

  // Country money analytics.
  Future<List<Json>> countryStats() async =>
      asList(await _sb.rpc('admin_country_stats'));
  Future<Json> countryDetail(String code) =>
      _j('admin_country_detail', {'p_code': code});
  Future<Json> moneyFlow() => _j('admin_money_flow');

  // ── Super Admin approvals ──
  Future<Json> approvals() => _j('admin_approvals_list');

  /// {error} on failure, {executed: true} when applied straight away
  /// (second Super Admin), otherwise the waiting request's ref.
  Future<Json> approvalRequest(
    String kind,
    String? target,
    Map<String, dynamic> payload,
    String reason,
  ) => _j('admin_approval_request', {
    'p_kind': kind,
    'p_target': target,
    'p_payload': payload,
    'p_reason': reason,
  });

  Future<String?> approvalApprove(String id, String reason) async {
    final r = await _j('admin_approval_approve', {
      'p_id': id,
      'p_reason': reason,
    });
    return r['error'] as String?;
  }

  Future<void> approvalReject(String id, String reason) => _sb.rpc(
    'admin_approval_reject',
    params: {'p_id': id, 'p_reason': reason},
  );

  // ── Retention & legal hold ──
  Future<Json> retention() => _j('admin_retention_overview');
  Future<Json> holdPlace(
    String user,
    String scope,
    String authority,
    String ref,
    String reason,
  ) => _j('admin_legal_hold_place', {
    'p_user': user,
    'p_scope': scope,
    'p_authority': authority,
    'p_authority_ref': ref,
    'p_reason': reason,
  });
  Future<void> holdRelease(String id, String reason) => _sb.rpc(
    'admin_legal_hold_release',
    params: {'p_id': id, 'p_reason': reason},
  );

  // ── Settings ──
  Future<Json> settings() => _j('admin_settings_get');
  Future<void> settingSave(String key, Object value, String reason) => _sb.rpc(
    'admin_setting_save',
    params: {'p_key': key, 'p_value': value, 'p_reason': reason},
  );
  Future<void> countrySave(
    String iso,
    String name,
    String dial,
    String currency,
    bool active,
    String reason,
  ) => _sb.rpc(
    'admin_country_save',
    params: {
      'p_iso': iso,
      'p_name': name,
      'p_dial': dial,
      'p_currency': currency,
      'p_active': active,
      'p_reason': reason,
    },
  );
  Future<Json> health() => _j('admin_system_health');
}
