import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/money_repo.dart';
import '../../data/live/users_repo.dart' show Json, asJson, asList;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/kit.dart';
import '../../widgets/money.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_widgets.dart' show toast;

/// Gift Cards (live): Schatz Gift Cards (internal value, schatz_giftcards)
/// and brand cards bought through Reloadly (gift_cards). Codes are hidden;
/// revealing or voiding one needs a reason and is logged.
class GiftCardsPage extends StatefulWidget {
  const GiftCardsPage({super.key});

  @override
  State<GiftCardsPage> createState() => _GiftCardsPageState();
}

const _statuses = ['All Status', 'Unclaimed', 'Sent', 'Redeemed', 'Expired'];

class _GiftCardsPageState extends State<GiftCardsPage> {
  int _kind = 0;
  String _status = 'All Status';
  String _q = '';
  int _page = 1;
  static const _perPage = 20;
  Json _d = {};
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
      final d = await MoneyRepo.instance.giftcards();
      if (mounted) {
        setState(() {
          _d = d;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendlyError(e);
          _loading = false;
        });
      }
    }
  }

  List<Json> get _rows {
    final q = _q.toLowerCase();
    return asList(_d[_kind == 0 ? 'schatz' : 'brand']).where((g) {
      if (_status != 'All Status' && g['status'] != _status.toLowerCase()) {
        return false;
      }
      if (q.isEmpty) return true;
      return [
        g['code_last4'],
        g['buyer'],
        g['recipient'],
        g['redeemer'],
        g['recipient_email'],
        g['txn_reference'],
        g['brand'],
        g['provider_ref'],
        g['id'],
      ].any((v) => '${v ?? ''}'.toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _reveal(Json g) async {
    final r = await askReason(
      context,
      title: 'Show full gift card code',
      message: 'Only reveal a code to help the rightful owner. This is recorded in the audit log.',
      confirm: 'Show code',
    );
    if (r == null || !mounted) return;
    try {
      final code = await MoneyRepo.instance.revealGiftcard('${g['id']}', r);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Gift card code'),
          content: SelectableText(
            code,
            style: const TextStyle(
              fontSize: 20,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w700,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                Navigator.pop(ctx);
              },
              child: const Text('Copy and close'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  Future<void> _void(Json g) async {
    final r = await askReason(
      context,
      title: 'Void gift card',
      message:
          'The card ending ${g['code_last4']} (${sfz(n(g['value']))}) can no longer be redeemed. '
          'Use this for lost or stolen codes. To give the buyer their Schatz back, request a wallet adjustment.',
      confirm: 'Void card',
      danger: true,
    );
    if (r == null || !mounted) return;
    try {
      await MoneyRepo.instance.voidGiftcard('${g['id']}', r);
      if (mounted) toast(context, 'Gift card voided');
      _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
  }

  void _open(Json g) {
    final schatz = _kind == 0;
    // Showing or voiding a code: Super Admin only.
    final canCode = AdminSession.instance.isSuper;
    final open = g['status'] == 'unclaimed' || g['status'] == 'sent';
    showSidePanel<void>(
      context,
      title: schatz
          ? 'Schatz Gift Card ••••${g['code_last4']}'
          : str(g['brand']),
      subtitle: fmtDateTime(ts(g['created_at'])),
      body: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          Text(
            amt(n(g['value']), str(g['currency'], '')),
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          StatusChip(cap(str(g['status'])), kind: statusChip(str(g['status']))),
          const PanelSection('Purchase'),
          InfoLine('Bought by', str(g['buyer'])),
          if (schatz) InfoLine('Buyer SFZ no.', str(g['buyer_sfz'])),
          if (schatz) InfoLine('Ledger reference', str(g['txn_reference'])),
          if (!schatz) InfoLine('Reloadly reference', str(g['provider_ref'])),
          if (schatz)
            InfoLine(
              'Delivered',
              '${cap(str(g['delivery']))}${g['recipient_email'] == null ? '' : ' to ${g['recipient_email']}'}',
            ),
          if (schatz) InfoLine('Recipient', str(g['recipient'])),
          if (!schatz) InfoLine('Owner', str(g['owner'])),
          if (!schatz) InfoLine('Sent to', str(g['sent_to'])),
          const PanelSection('Life of the card'),
          TimelineEntry(
            title: 'Purchased',
            by: str(g['buyer']),
            time: fmtDateTime(ts(g['created_at'])),
            last:
                g['redeemed_at'] == null &&
                g['sent_at'] == null &&
                g['status'] != 'expired',
          ),
          if (g['sent_at'] != null)
            TimelineEntry(
              title: 'Sent in chat',
              by: str(g['sent_to']),
              time: fmtDateTime(ts(g['sent_at'])),
              last: g['redeemed_at'] == null,
            ),
          if (g['redeemed_at'] != null)
            TimelineEntry(
              title: schatz ? 'Loaded into wallet' : 'Redeemed',
              by: '${str(g['redeemer'], str(g['owner']))}${g['redeemer_sfz'] == null ? '' : ' · ${g['redeemer_sfz']}'}',
              time: fmtDateTime(ts(g['redeemed_at'])),
              color: AppColors.success,
              last: true,
            ),
          if (g['status'] == 'expired')
            const TimelineEntry(
              title: 'Voided or expired',
              by: 'SchatzApp',
              time: '',
              color: AppColors.danger,
              last: true,
            ),
        ],
      ),
      actions: (ctx) => [
        if (schatz && g['txn_reference'] != null &&
            AdminSession.instance.can('transactions.trace'))
          OutlineButtonBox(
            label: 'Trace',
            icon: Icons.account_tree_outlined,
            onTap: () {
              Navigator.of(ctx).pop();
              context.go(
                '/transactions/trace?ref=${Uri.encodeComponent('${g['txn_reference']}')}',
              );
            },
          ),
        if (schatz && canCode)
          OutlineButtonBox(
            label: 'Show code',
            icon: Icons.visibility_outlined,
            onTap: () {
              Navigator.of(ctx).pop();
              _reveal(g);
            },
          ),
        if (schatz && canCode && open)
          DangerButton(
            label: 'Void card',
            onTap: () {
              Navigator.of(ctx).pop();
              _void(g);
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = asJson(_d['stats']);
    final schatz = asList(_d['schatz']);
    final sold = schatz.fold<double>(0, (a, g) => a + n(g['value']));
    String v(String k) => _d.isEmpty ? '—' : groupDigits(n(s[k]));
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 185,
          maxColumns: 5,
          gap: 18,
          allowedColumns: const [1, 2, 3, 5],
          children: [
            StatCard(
              label: 'Schatz Cards Sold',
              value: v('schatz_count'),
              change: '${sfz(sold)} in value',
              icon: Icons.card_giftcard_rounded,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Not Yet Loaded',
              value: _d.isEmpty ? '—' : sfz(n(s['schatz_outstanding'])),
              change: 'owed to card holders',
              icon: Icons.hourglass_empty_rounded,
              color: AppColors.warning,
              background: AppColors.warningSoft,
            ),
            StatCard(
              label: 'Loaded',
              value: v('schatz_redeemed'),
              change: '${sfz(n(s['schatz_redeemed_value']))} into wallets',
              icon: Icons.verified_rounded,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Brand Cards',
              value: v('brand_count'),
              change: 'bought through Reloadly',
              icon: Icons.storefront_outlined,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
            StatCard(
              label: 'Failed Purchases',
              value: v('failed_purchases_30d'),
              change: 'last 30 days (refunded)',
              icon: Icons.error_outline_rounded,
              color: AppColors.danger,
              background: AppColors.dangerSoft,
              positive: false,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(main: _table(), side: _side()),
      ],
    );
  }

  Widget _table() {
    final all = _rows;
    final last = (all.length / _perPage).ceil().clamp(1, 1 << 20);
    final page = _page.clamp(1, last);
    final rows = all.skip((page - 1) * _perPage).take(_perPage).toList();
    final schatz = _kind == 0;
    return TableCard(
      tabs: const ['Schatz Gift Cards', 'Brand Gift Cards'],
      tab: _kind,
      onTab: (i) => setState(() {
        _kind = i;
        _page = 1;
      }),
      toolbar: [
        OutlineButtonBox(
          label: 'Refresh',
          icon: Icons.refresh_rounded,
          onTap: _load,
        ),
      ],
      filters: [
        SearchBox(
          hint: 'Last 4 of code, buyer, recipient or reference',
          width: 290,
          onChanged: (q) => setState(() {
            _q = q.trim();
            _page = 1;
          }),
        ),
        FilterBox(
          label: 'Status',
          value: _status,
          width: 150,
          options: _statuses,
          onChanged: (x) => setState(() {
            _status = x;
            _page = 1;
          }),
        ),
      ],
      checkbox: false,
      cols: [
        Col(schatz ? 'Card' : 'Brand', 16),
        const Col('Value', 13, align: TextAlign.right),
        const Col('Bought by', 18),
        Col(schatz ? 'Delivered to' : 'Owner', 18),
        Col(schatz ? 'Loaded by' : 'Sent to', 16),
        const Col('Status', 10),
        const Col('Date', 11),
      ],
      onRowTap: (i) => _open(rows[i]),
      rows: [
        for (final g in rows)
          [
            Row(
              children: [
                TintIcon(
                  schatz
                      ? Icons.card_giftcard_rounded
                      : Icons.storefront_outlined,
                  schatz ? AppColors.pink : AppColors.info,
                  size: 30,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    schatz ? '••••${g['code_last4']}' : str(g['brand']),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ],
            ),
            Text(
              amt(n(g['value']), str(g['currency'], '')),
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            Row(
              children: [
                Avatar(name: str(g['buyer'], '?'), size: 26),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    str(g['buyer']),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
            Text(
              schatz
                  ? str(
                      g['recipient'] ?? g['recipient_email'],
                      cap(str(g['delivery'])),
                    )
                  : str(g['owner']),
              style: const TextStyle(fontSize: 12),
            ),
            Text(
              schatz ? str(g['redeemer']) : str(g['sent_to']),
              style: const TextStyle(fontSize: 12),
            ),
            StatusChip(
              cap(str(g['status'])),
              kind: statusChip(str(g['status'])),
            ),
            Text(
              fmtDate(ts(g['created_at'])),
              style: const TextStyle(fontSize: 11.5),
            ),
          ],
      ],
      narrowRow: (i) => NarrowRow(
        leading: TintIcon(
          schatz ? Icons.card_giftcard_rounded : Icons.storefront_outlined,
          schatz ? AppColors.pink : AppColors.info,
        ),
        title:
            '${schatz ? '••••${rows[i]['code_last4']}' : str(rows[i]['brand'])} · ${amt(n(rows[i]['value']), str(rows[i]['currency'], ''))}',
        subtitle:
            '${str(rows[i]['buyer'])} · ${fmtDate(ts(rows[i]['created_at']))}',
        trailing: StatusChip(
          cap(str(rows[i]['status'])),
          kind: statusChip(str(rows[i]['status'])),
        ),
      ),
      empty: _loading
          ? 'Loading…'
          : (_error ??
                (schatz
                    ? 'No Schatz gift cards here.'
                    : 'No brand gift cards yet.')),
      pageInfo: all.isEmpty
          ? 'No results'
          : 'Showing ${(page - 1) * _perPage + 1} to ${(page - 1) * _perPage + rows.length} of ${all.length} cards',
      lastPage: last,
      page: page,
      perPage: '$_perPage / page',
      onPage: (p) => setState(() => _page = p),
    );
  }

  Widget _side() {
    final schatz = asList(_d['schatz']);
    final counts = <String, double>{};
    for (final g in schatz) {
      counts['${g['status']}'] = (counts['${g['status']}'] ?? 0) + 1;
    }
    final total = schatz.length.toDouble();
    final delivery = <String, double>{};
    for (final g in schatz) {
      final k = cap(str(g['delivery'], 'other'));
      delivery[k] = (delivery[k] ?? 0) + 1;
    }
    return SideStack(
      children: [
        DonutCard(
          title: 'Schatz Cards by Status',
          centerTop: groupDigits(total),
          centerBottom: 'cards',
          items: [
            ('Unclaimed', counts['unclaimed'] ?? 0, AppColors.warning),
            ('Sent', counts['sent'] ?? 0, AppColors.info),
            ('Redeemed', counts['redeemed'] ?? 0, AppColors.success),
            ('Expired / voided', counts['expired'] ?? 0, AppColors.danger),
          ],
        ),
        const SizedBox(height: 18),
        BarsCard(
          title: 'How Cards Are Delivered',
          items: [
            for (final e in delivery.entries)
              (
                e.key,
                total == 0 ? 0.0 : e.value / total,
                groupDigits(e.value),
                AppColors.brand,
              ),
          ],
        ),
        const SizedBox(height: 18),
        const HelpCard(
          'Codes are never shown in lists. Revealing a code or voiding a card needs a reason and is recorded in the audit log.',
        ),
      ],
    );
  }
}
