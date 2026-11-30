import 'package:material_ui/material_ui.dart';

import '../../theme/app_colors.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/ui.dart' show ChipKind;
import '../money_kind.dart' show MoneyKind;

/// Formatting helpers shared by the live screens.

DateTime? ts(Object? v) =>
    v == null ? null : DateTime.tryParse('$v')?.toLocal();

double n(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

String str(Object? v, [String empty = '—']) {
  final s = v == null ? '' : '$v'.trim();
  return s.isEmpty ? empty : s;
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String two(int v) => v.toString().padLeft(2, '0');

String fmtDate(DateTime? d) =>
    d == null ? '—' : '${_months[d.month - 1]} ${two(d.day)}, ${d.year}';

String fmtTime(DateTime? d) {
  if (d == null) return '—';
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
}

String fmtDateTime(DateTime? d) =>
    d == null ? '—' : '${fmtDate(d)} · ${fmtTime(d)}';

String ago(DateTime? d) {
  if (d == null) return 'Never';
  final x = DateTime.now().difference(d);
  if (x.inMinutes < 1) return 'Just now';
  if (x.inMinutes < 60) return '${x.inMinutes}m ago';
  if (x.inHours < 24) return '${x.inHours}h ago';
  if (x.inDays < 30) return '${x.inDays}d ago';
  return fmtDate(d);
}

/// 1234.5 -> 1,234.50
String dec(num v, [int places = 2]) {
  final neg = v < 0;
  final fixed = v.abs().toStringAsFixed(places);
  final parts = fixed.split('.');
  final whole = groupDigits(int.parse(parts[0]));
  return '${neg ? '-' : ''}$whole${places > 0 ? '.${parts[1]}' : ''}';
}

String sfz(num v) => 'SFZ ${dec(v)}';

/// Amount in its own currency. SCHATZ shows as SFZ.
String amt(num v, String? currency) {
  final c = (currency ?? '').toUpperCase();
  return switch (c) {
    'SCHATZ' || 'SFZ' || '' => sfz(v),
    'NGN' => '₦${dec(v)}',
    'USD' => '\$${dec(v)}',
    'EUR' => '€${dec(v)}',
    'GBP' => '£${dec(v)}',
    _ => '$c ${dec(v)}',
  };
}

String cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

String shortRef(String? r) {
  final s = r ?? '';
  if (s.length <= 14) return s.isEmpty ? '—' : s;
  return '${s.substring(0, 8)}…${s.substring(s.length - 4)}';
}

// ── Ledger types ────────────────────────────────────────────────────────────

String txnLabel(String type) => switch (type) {
  'topup' => 'Wallet top-up',
  'airtime' => 'Airtime',
  'data' => 'Data bundle',
  'giftcard_purchase' => 'Gift card purchase',
  'giftcard_received' => 'Gift card redeemed',
  'schatz_purchase' => 'Schatz purchase',
  'schatz_transfer_out' || 'send_money_out' => 'Transfer sent',
  'schatz_transfer_in' || 'send_money_in' => 'Transfer received',
  'refund' => 'Refund',
  'adjustment' => 'Adjustment (debit)',
  _ => cap(type.replaceAll('_', ' ')),
};

bool txnIsOut(String type) => const {
  'airtime',
  'data',
  'giftcard_purchase',
  'schatz_purchase',
  'schatz_transfer_out',
  'send_money_out',
  'adjustment',
}.contains(type);

MoneyKind txnKind(String type) => switch (type) {
  'topup' => MoneyKind.fiatIn,
  'airtime' || 'data' || 'giftcard_purchase' => MoneyKind.service,
  _ => MoneyKind.internal,
};

(IconData, Color) txnLook(String type) => switch (type) {
  'topup' => (Icons.add_card_rounded, AppColors.success),
  'airtime' => (Icons.phone_android_rounded, AppColors.info),
  'data' => (Icons.wifi_rounded, AppColors.info),
  'giftcard_purchase' ||
  'giftcard_received' ||
  'schatz_purchase' => (Icons.card_giftcard_rounded, AppColors.pink),
  'refund' => (Icons.undo_rounded, AppColors.success),
  'adjustment' => (Icons.tune_rounded, AppColors.warning),
  _ when txnIsOut(type) => (Icons.north_east_rounded, AppColors.brand),
  _ => (Icons.south_west_rounded, AppColors.success),
};

ChipKind statusChip(String s) => switch (s) {
  'success' ||
  'completed' ||
  'approved' ||
  'verified' ||
  'redeemed' => ChipKind.success,
  'pending' || 'sent' || 'unclaimed' => ChipKind.warning,
  'failed' || 'rejected' || 'reversed' || 'expired' => ChipKind.danger,
  _ => ChipKind.neutral,
};

const walletBlockLabels = {
  'transfers': 'Schatz transfers',
  'withdrawals': 'Withdrawals',
  'topups': 'Wallet top-ups',
  'giftcards': 'Gift card purchases',
  'airtime': 'Airtime & data purchases',
};

/// Amount of a ledger entry in the right unit. Transfers, refunds and
/// adjustments are Schatz even when the app labels them with the local
/// currency; purchases are in the provider's currency, and failed ones
/// show the Schatz that was charged and refunded.
String txnAmt(Map t) {
  final type = '${t['type']}';
  final a = n(t['amount']);
  final meta = t['metadata'] is Map ? t['metadata'] as Map : const {};
  final schatzType = const {
    'send_money_out',
    'send_money_in',
    'schatz_transfer_out',
    'schatz_transfer_in',
    'refund',
    'adjustment',
    'topup',
    'schatz_purchase',
  }.contains(type);
  if (a == 0 && meta['schatzAmount'] != null) {
    return sfz(n(meta['schatzAmount']));
  }
  if (schatzType || '${t['currency']}'.toUpperCase() == 'SCHATZ') return sfz(a);
  return amt(a, '${t['currency']}');
}
