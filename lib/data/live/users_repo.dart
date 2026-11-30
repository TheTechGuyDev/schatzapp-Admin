import 'package:supabase_flutter/supabase_flutter.dart';

import '../user_models.dart';
import 'fmt.dart';

typedef Json = Map<String, dynamic>;

Json asJson(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

List<Json> asList(Object? v) =>
    v is List ? [for (final e in v) asJson(e)] : <Json>[];

AccountStatus accountStatus(String s, DateTime? lastSeen) => switch (s) {
  'restricted' => AccountStatus.restricted,
  'suspended' => AccountStatus.suspended,
  'blocked' => AccountStatus.blocked,
  _ =>
    lastSeen == null ||
            DateTime.now().difference(lastSeen) > const Duration(days: 30)
        ? AccountStatus.inactive
        : AccountStatus.active,
};

String kycLabel(String k) => switch (k) {
  'verified' => 'Verified',
  'pending' => 'Pending',
  'rejected' => 'Rejected',
  'not_started' => 'Not started',
  _ => 'No wallet',
};

AdminUser userFromJson(Json j) {
  final seen = ts(j['last_seen_at']);
  final blocks = [for (final b in (j['wallet_blocks'] as List? ?? [])) '$b'];
  final cc = str(j['country_code'], '');
  return AdminUser(
    id: '${j['id']}',
    name: str(j['name'], 'Unnamed user'),
    username: str(j['username'], ''),
    email: str(j['email'], ''),
    phone: str(j['phone'], ''),
    accountNo: str(j['account_no']),
    sfzNo: str(j['sfz_no']),
    countryCode: cc,
    country: str(j['country'], cc.isEmpty ? '—' : cc),
    status: accountStatus(str(j['status'], 'active'), seen),
    kyc: kycLabel(str(j['kyc'], 'none')),
    joined: fmtDate(ts(j['created_at'])),
    lastActive: j['is_online'] == true ? 'Online now' : ago(seen),
    lastLogin: fmtDateTime(ts(j['last_sign_in_at'])),
    balance: j['has_wallet'] == true ? sfz(n(j['sfz_balance'])) : 'No wallet',
    walletRestricted: blocks.isNotEmpty,
    flagged: j['flagged'] == true,
    walletBlocks: blocks,
    statusUntil: ts(j['status_until']),
    hasWallet: j['has_wallet'] == true,
    avatarUrl: j['avatar_url'] as String?,
    lastSeen: seen,
  );
}

/// Users, investigation and KYC. Every call is checked by the server
/// (permission + MFA); actions need a reason and are audited there.
class UsersRepo {
  UsersRepo._();
  static final instance = UsersRepo._();

  SupabaseClient get _sb => Supabase.instance.client;

  Future<List<AdminUser>> list() async => [
    for (final j in asList(await _sb.rpc('admin_users_list'))) userFromJson(j),
  ];

  /// Quick lookup for pickers (name, phone, username, email, account no.).
  Future<List<AdminUser>> search(String q) async => [
    for (final j in asList(
      await _sb.rpc('admin_users_list', params: {'p_search': q, 'p_limit': 8}),
    ))
      userFromJson(j),
  ];

  Future<Json> stats() async => asJson(await _sb.rpc('admin_users_stats'));

  Future<Json> get(String id) async =>
      asJson(await _sb.rpc('admin_user_get', params: {'p_user': id}));

  Future<void> setStatus(
    String id,
    String status,
    DateTime? until,
    String reason,
  ) => _sb.rpc(
    'admin_user_set_status',
    params: {
      'p_user': id,
      'p_status': status,
      'p_until': until?.toUtc().toIso8601String(),
      'p_reason': reason,
    },
  );

  Future<void> setFlag(String id, bool flag, String reason) => _sb.rpc(
    'admin_user_set_flag',
    params: {'p_user': id, 'p_flag': flag, 'p_reason': reason},
  );

  Future<void> setWalletBlocks(String id, List<String> blocks, String reason) =>
      _sb.rpc(
        'admin_wallet_set_blocks',
        params: {'p_user': id, 'p_blocks': blocks, 'p_reason': reason},
      );

  Future<int> revokeSessions(String id, String reason) async =>
      (await _sb.rpc(
        'admin_user_revoke_sessions',
        params: {'p_user': id, 'p_reason': reason},
      ) as num?)?.toInt() ??
      0;

  Future<void> unlockPin(String id, String reason) => _sb.rpc(
    'admin_wallet_unlock_pin',
    params: {'p_user': id, 'p_reason': reason},
  );

  Future<void> addNote(String id, String body) =>
      _sb.rpc('admin_user_add_note', params: {'p_user': id, 'p_body': body});

  Future<Json> investigate(String id, String reason) async => asJson(
    await _sb.rpc(
      'admin_user_investigate',
      params: {'p_user': id, 'p_reason': reason},
    ),
  );

  // ── KYC ──
  Future<Json> kyc() async => asJson(await _sb.rpc('admin_kyc_list'));

  Future<void> kycDecide(
    String id,
    String decision,
    List<String> reasons,
    String note,
  ) => _sb.rpc(
    'admin_kyc_decide',
    params: {
      'p_id': id,
      'p_decision': decision,
      'p_reasons': reasons,
      'p_reason': note,
    },
  );

  /// Signed links that expire after 5 minutes. Opening is logged.
  Future<Map<String, String?>> kycDocuments(String id) async {
    final paths = asJson(
      await _sb.rpc('admin_kyc_documents', params: {'p_id': id}),
    );
    final out = <String, String?>{};
    for (final k in ['front', 'back', 'selfie']) {
      final p = str(paths[k], '');
      if (p.isEmpty) {
        out[k] = null;
        continue;
      }
      try {
        out[k] = await _sb.storage
            .from('kyc-documents')
            .createSignedUrl(p, 300);
      } catch (_) {
        out[k] = null;
      }
    }
    return out;
  }
}
