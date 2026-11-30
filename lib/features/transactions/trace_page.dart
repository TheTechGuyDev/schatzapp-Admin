import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/money_repo.dart';
import '../../data/live/users_repo.dart' show Json, asJson, asList;
import '../../data/money_kind.dart' show MoneyKind;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/kit.dart';
import '../../widgets/money.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';
import '../users/user_profile_page.dart' show showTxnPanel;
import '../users/user_widgets.dart' show toast;

/// Transaction Trace (live): follows money from a ledger reference, a Schatz
/// gift card code, a top-up reference or an account number. Each trace needs
/// a reason and is recorded in the audit log.
class TracePage extends StatefulWidget {
  const TracePage({super.key, this.initialRef});
  final String? initialRef;

  @override
  State<TracePage> createState() => _TracePageState();
}

class _Hop {
  const _Hop({
    required this.title,
    required this.kind,
    required this.from,
    required this.to,
    required this.amount,
    required this.ref,
    required this.provider,
    required this.when,
    required this.icon,
    required this.color,
    this.status,
    this.note,
    this.onTap,
  });

  final String title;
  final MoneyKind kind;
  final String from;
  final String to;
  final String amount;
  final String ref;
  final String provider;
  final String when;
  final IconData icon;
  final Color color;
  final String? status;
  final String? note;
  final VoidCallback? onTap;
}

class _TracePageState extends State<TracePage> {
  late final _search = TextEditingController(text: widget.initialRef ?? '');
  bool _forward = true;
  bool _busy = false;
  String? _reason;
  Json? _res;

  @override
  void initState() {
    super.initState();
    if ((widget.initialRef ?? '').isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _trace());
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _trace() async {
    final q = _search.text.trim();
    if (q.length < 4) {
      toast(context, 'Enter a reference, gift card code or account number.');
      return;
    }
    // One reason covers every trace on this visit; each trace is logged.
    _reason ??= await askReason(
      context,
      title: 'Why are you tracing this?',
      message: 'Tracing shows money moving between accounts. Your reason is saved with every trace you run on this page.',
      confirm: 'Trace',
    );
    if (_reason == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await MoneyRepo.instance.trace(q, _reason!);
      if (mounted) setState(() => _res = r);
    } catch (e) {
      if (mounted) toast(context, friendlyError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  _Hop _fromTxn(Json t) {
    final type = '${t['type']}';
    final meta = asJson(t['metadata']);
    final me = '${str(t['user_name'])} · ${str(t['user_sfz'], '')}';
    final other = str(
      t['counterparty_name'] ??
          meta['recipientHandle'] ??
          meta['recipientPhone'] ??
          meta['recipientEmail'] ??
          meta['operatorName'],
      switch (type) {
        'giftcard_purchase' || 'schatz_purchase' => 'Gift card',
        'giftcard_received' => 'Gift card',
        'refund' || 'adjustment' => 'SchatzApp',
        _ => 'Provider',
      },
    );
    final out = txnIsOut(type);
    final look = txnLook(type);
    return _Hop(
      title: txnLabel(type),
      kind: txnKind(type),
      from: out ? me : other,
      to: out ? other : me,
      amount:
          '${txnAmt(t)}${n(t['fee']) > 0 ? ' (fee ${sfz(n(t['fee']))})' : ''}',
      ref: shortRef('${t['reference']}'),
      provider: str(t['provider'], 'SchatzApp ledger'),
      when: fmtDateTime(ts(t['created_at'])),
      icon: look.$1,
      color: look.$2,
      status: '${t['status']}',
      note:
          meta['failureMessage'] as String? ??
          (meta['note'] is String && '${meta['note']}' != 'fee'
              ? 'Note: ${meta['note']}'
              : meta['note'] == 'fee'
              ? 'Fee entry for this transfer'
              : null),
      onTap: () => showTxnPanel(context, t),
    );
  }

  List<_Hop> _hops(Json r) {
    final hops = <_Hop>[];
    final tp = asJson(r['topup']);
    if (tp.isNotEmpty) {
      hops.add(
        _Hop(
          title: 'Wallet top-up (${str(tp['method']).replaceAll('_', ' ')})',
          kind: MoneyKind.fiatIn,
          from: 'Bank transfer · ${str(tp['reference'])}',
          to: str(tp['user']),
          amount: sfz(n(tp['amount'])),
          ref: str(tp['reference']),
          provider: tp['decided_name'] == null
              ? 'Awaiting approval'
              : 'Approved by ${tp['decided_name']}',
          when: fmtDateTime(ts(tp['created_at'])),
          icon: Icons.add_card_rounded,
          color: AppColors.success,
          status: str(tp['status']),
          note: 'Real money entered SchatzApp here (after confirmation).',
          onTap: () => context.go('/deposits'),
        ),
      );
    }
    for (final t in asList(r['steps'])) {
      hops.add(_fromTxn(t));
    }
    return _forward ? hops : hops.reversed.toList();
  }

  @override
  Widget build(BuildContext context) {
    final r = _res;
    final hops = r == null ? <_Hop>[] : _hops(r);
    final gc = r == null ? <String, dynamic>{} : asJson(r['giftcard']);
    final acct = r == null ? <String, dynamic>{} : asJson(r['account']);
    final people =
        <String>{
          for (final h in hops) ...[
            h.from.split(' · ').first,
            h.to.split(' · ').first,
          ],
        }..removeWhere(
          (p) =>
              p.startsWith('Gift') ||
              p.startsWith('Bank') ||
              p == 'Provider' ||
              p == 'SchatzApp',
        );
    return PageBody(
      children: [
        Row(
          children: [
            InkWell(
              onTap: () => context.go('/transactions'),
              borderRadius: BorderRadius.circular(6),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.arrow_back_rounded,
                      size: 16,
                      color: AppColors.brand,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'Transactions',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.brand,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Text(
              '  /  Transaction Trace',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: 14),
        AppCard(
          padding: 18,
          child: LayoutBuilder(
            builder: (context, c) {
              final narrow = c.maxWidth < 760;
              final toggle = SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: true,
                    label: Text(
                      'Where it went',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text(
                      'Where it came from',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
                selected: {_forward},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _forward = s.first),
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: AppColors.brandSoft,
                  selectedForegroundColor: AppColors.brand,
                  side: const BorderSide(color: AppColors.border),
                ),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const CardHeader(
                    title: 'Trace funds',
                    subtitle: 'Enter a transaction reference, Schatz gift card code, top-up reference or account number.',
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SearchBox(
                        controller: _search,
                        hint: 'Reference, gift card code or account no.',
                        width: narrow ? c.maxWidth : 420,
                      ),
                      toggle,
                      PrimaryButton(
                        label: _busy ? 'Tracing…' : 'Trace',
                        icon: Icons.account_tree_outlined,
                        onTap: _busy ? null : _trace,
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 18),
        if (r != null && r['kind'] == 'none')
          const AppCard(
            child: EmptyState(
              'Nothing matches that reference, code or account number.',
              icon: Icons.search_off_rounded,
            ),
          ),
        if (hops.isNotEmpty) ...[
          TileGrid(
            minTileWidth: 200,
            maxColumns: 4,
            gap: 18,
            allowedColumns: const [1, 2, 4],
            children: [
              _Summary(
                Icons.login_rounded,
                AppColors.success,
                'Starts with',
                (_forward ? hops.first : hops.last).title,
                (_forward ? hops.first : hops.last).amount,
              ),
              _Summary(
                Icons.route_rounded,
                AppColors.brand,
                'Ledger movements',
                '${hops.length} steps',
                '${hops.where((h) => h.status == 'failed').length} failed',
              ),
              _Summary(
                Icons.people_alt_outlined,
                AppColors.info,
                'Accounts involved',
                '${people.length} ${people.length == 1 ? 'user' : 'users'}',
                people.take(3).join(', '),
              ),
              _Summary(
                Icons.logout_rounded,
                AppColors.warning,
                'Ends with',
                (_forward ? hops.last : hops.first).title,
                (_forward ? hops.last : hops.first).to,
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (gc.isNotEmpty) ...[
            AppCard(
              padding: 18,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CardHeader(
                    title: 'Schatz gift card ••••${gc['code_last4']}',
                    trailing: StatusChip(
                      cap(str(gc['status'])),
                      kind: statusChip(str(gc['status'])),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 24,
                    runSpacing: 8,
                    children: [
                      _Meta(
                        'Value',
                        amt(n(gc['value']), str(gc['currency'], '')),
                        bold: true,
                      ),
                      _Meta('Bought by', str(gc['buyer'])),
                      _Meta(
                        'Delivered',
                        '${str(gc['delivery'])}${gc['recipient_email'] == null ? '' : ' · ${gc['recipient_email']}'}',
                      ),
                      _Meta('Recipient', str(gc['recipient'])),
                      _Meta('Redeemed by', str(gc['redeemer'], 'Not yet')),
                      _Meta('Redeemed at', fmtDateTime(ts(gc['redeemed_at']))),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
          ],
          AppCard(
            padding: 18,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CardHeader(
                  title: 'Fund flow',
                  subtitle: _forward
                      ? 'From funding source to final use'
                      : 'From final use back to funding source',
                ),
                const SizedBox(height: 18),
                for (var i = 0; i < hops.length; i++)
                  _HopTile(
                    hop: hops[i],
                    step: _forward ? i + 1 : hops.length - i,
                    last: i == hops.length - 1,
                  ),
              ],
            ),
          ),
        ],
        if (acct.isNotEmpty) ...[
          AppCard(
            padding: 18,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CardHeader(
                  title: '${str(acct['name'])} · ${str(acct['sfz_no'])}',
                  subtitle:
                      'Balance ${sfz(n(acct['sfz_balance']))} · account ${str(acct['status'])}',
                  trailing: LinkText(
                    'Open profile',
                    onTap: () => context.go('/users/${acct['user_id']}'),
                  ),
                ),
                const SizedBox(height: 14),
                for (final t in asList(acct['recent']))
                  ActivityRow(
                    icon: txnLook('${t['type']}').$1,
                    color: txnLook('${t['type']}').$2,
                    title:
                        '${txnLabel('${t['type']}')} · ${shortRef('${t['reference']}')}',
                    amount:
                        '${txnIsOut('${t['type']}') ? '-' : '+'}${txnAmt(t)}',
                    time: fmtDateTime(ts(t['created_at'])),
                    amountColor: txnIsOut('${t['type']}')
                        ? null
                        : AppColors.success,
                  ),
                const SizedBox(height: 8),
                const Text(
                  'Tap Trace with one of these references to follow it further.',
                  style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary(this.icon, this.color, this.label, this.value, this.sub);
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final String sub;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: 16,
      child: Row(
        children: [
          IconCircle(
            icon: icon,
            color: color,
            background: color.withValues(alpha: 0.1),
            size: 42,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HopTile extends StatelessWidget {
  const _HopTile({required this.hop, required this.step, required this.last});
  final _Hop hop;
  final int step;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final ic = (hop.icon, hop.color);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 44,
            child: Column(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: ic.$2.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(color: ic.$2.withValues(alpha: 0.4)),
                  ),
                  child: Icon(ic.$1, size: 18, color: ic.$2),
                ),
                if (!last)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: AppColors.border,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              margin: EdgeInsets.only(bottom: last ? 0 : 16),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Step $step',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        hop.title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      MoneyKindTag(hop.kind),
                      if (hop.status != null)
                        StatusChip(
                          cap(hop.status!),
                          kind: statusChip(hop.status!),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _Party(hop.from),
                      const Icon(
                        Icons.arrow_forward_rounded,
                        size: 16,
                        color: AppColors.textSecondary,
                      ),
                      _Party(hop.to),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 18,
                    runSpacing: 6,
                    children: [
                      _Meta('Amount', hop.amount, bold: true),
                      InkWell(
                        onTap: hop.onTap,
                        child: _Meta(
                          'Reference',
                          hop.ref,
                          color: AppColors.brand,
                        ),
                      ),
                      _Meta('Provider', hop.provider),
                      _Meta('Time', hop.when),
                    ],
                  ),
                  if (hop.note != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.info_outline_rounded,
                            size: 14,
                            color: AppColors.info,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              hop.note!,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppColors.navText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Party extends StatelessWidget {
  const _Party(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final name = text.split('·').first.trim();
    final isPerson =
        !name.startsWith('Gift') &&
        !name.startsWith('Bank') &&
        !name.startsWith('SchatzApp') &&
        !name.startsWith('+') &&
        !name.contains('@') &&
        !RegExp(r'^[0-9]').hasMatch(name);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isPerson) ...[
            Avatar(name: name, size: 22),
            const SizedBox(width: 6),
          ],
          Text(
            text,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta(this.label, this.value, {this.bold = false, this.color});
  final String label;
  final String value;
  final bool bold;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 10.5, color: AppColors.textMuted),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            color: color ?? AppColors.text,
          ),
        ),
      ],
    );
  }
}
