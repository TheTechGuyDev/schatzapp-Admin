import 'package:supabase_flutter/supabase_flutter.dart';

import 'users_repo.dart' show Json, asJson, asList;

/// Ledger, wallets, deposits, gift cards, cards and finance figures.
/// The server checks permission and MFA on every call and audits changes.
class MoneyRepo {
  MoneyRepo._();
  static final instance = MoneyRepo._();

  SupabaseClient get _sb => Supabase.instance.client;

  Future<List<Json>> txns({DateTime? from}) async => asList(
    await _sb.rpc(
      'admin_txn_list',
      params: {'p_from': from?.toUtc().toIso8601String(), 'p_limit': 3000},
    ),
  );

  Future<Json> txnStats(int days) async =>
      asJson(await _sb.rpc('admin_txn_stats', params: {'p_days': days}));

  Future<Json> trace(String q, String reason) async => asJson(
    await _sb.rpc('admin_trace', params: {'p_query': q, 'p_reason': reason}),
  );

  Future<Json> wallets() async => asJson(await _sb.rpc('admin_wallets_list'));

  Future<void> adjustRequest(
    String user,
    String direction,
    double amount,
    String? relatedRef,
    String reason,
  ) => _sb.rpc(
    'admin_adjust_request',
    params: {
      'p_user': user,
      'p_direction': direction,
      'p_amount': amount,
      'p_related_ref': relatedRef,
      'p_reason': reason,
    },
  );

  Future<void> adjustDecide(String id, bool approve, String reason) => _sb.rpc(
    'admin_adjust_decide',
    params: {'p_id': id, 'p_approve': approve, 'p_reason': reason},
  );

  Future<Json> deposits() async => asJson(await _sb.rpc('admin_deposits_list'));

  Future<void> depositDecide(String id, bool approve, String reason) => _sb.rpc(
    'admin_deposit_decide',
    params: {'p_id': id, 'p_approve': approve, 'p_reason': reason},
  );

  Future<void> saveBank(
    String name,
    String bank,
    String iban,
    String currency,
    String reason,
  ) => _sb.rpc(
    'admin_bank_settings_save',
    params: {
      'p_account_name': name,
      'p_bank_name': bank,
      'p_iban': iban,
      'p_currency': currency,
      'p_reason': reason,
    },
  );

  Future<Json> giftcards() async => asJson(await _sb.rpc('admin_giftcards_list'));

  Future<String> revealGiftcard(String id, String reason) async =>
      '${await _sb.rpc('admin_giftcard_reveal', params: {'p_id': id, 'p_reason': reason})}';

  Future<void> voidGiftcard(String id, String reason) => _sb.rpc(
    'admin_giftcard_void',
    params: {'p_id': id, 'p_reason': reason},
  );

  Future<List<Json>> cards() async => asList(await _sb.rpc('admin_cards_list'));

  Future<Json> finance(int days) async =>
      asJson(await _sb.rpc('admin_finance_overview', params: {'p_days': days}));
}
