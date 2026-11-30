import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/live/admin_repo.dart' show friendlyError;
import '../../data/live/fmt.dart';
import '../../data/live/money_repo.dart';
import '../../data/live/users_repo.dart' show Json;
import '../../theme/app_colors.dart';
import '../../widgets/avatar.dart';
import '../../widgets/charts.dart' show groupDigits;
import '../../widgets/kit.dart';
import '../../widgets/page_body.dart';
import '../../widgets/table.dart';
import '../../widgets/ui.dart';

/// Cards (live): payment cards users saved for wallet top-ups (saved_cards).
/// Only the brand and last four digits are ever stored or shown.
class CardsPage extends StatefulWidget {
  const CardsPage({super.key});

  @override
  State<CardsPage> createState() => _CardsPageState();
}

Color _brandColor(String b) => switch (b.toLowerCase()) {
  'visa' => const Color(0xFF1A1F71),
  'mastercard' => const Color(0xFFEB001B),
  'verve' => const Color(0xFF00A651),
  'amex' || 'american express' => const Color(0xFF2E77BB),
  _ => AppColors.textSecondary,
};

class _CardsPageState extends State<CardsPage> {
  int _tab = 0;
  String _q = '';
  List<Json> _all = [];
  bool _loading = true;
  String? _error;

  static const _tabs = ['All Cards', 'Default cards', 'Owner restricted'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final r = await MoneyRepo.instance.cards();
      if (mounted) {
        setState(() {
          _all = r;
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
    return _all.where((c) {
      if (_tab == 1 && c['is_default'] != true) return false;
      if (_tab == 2 && c['account_status'] == 'active') return false;
      if (q.isEmpty) return true;
      return [
        c['user'],
        c['email'],
        c['last4'],
        c['brand'],
        c['billing_name'],
      ].any((v) => '${v ?? ''}'.toLowerCase().contains(q));
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final brands = <String, double>{};
    for (final c in _all) {
      final b = cap(str(c['brand'], 'Other'));
      brands[b] = (brands[b] ?? 0) + 1;
    }
    final users = _all.map((c) => c['user_id']).toSet().length;
    final countries = <String, double>{};
    for (final c in _all) {
      final k = str(c['billing_country'], 'Unknown');
      countries[k] = (countries[k] ?? 0) + 1;
    }
    return PageBody(
      children: [
        TileGrid(
          minTileWidth: 200,
          maxColumns: 4,
          gap: 18,
          allowedColumns: const [1, 2, 4],
          children: [
            StatCard(
              label: 'Saved Cards',
              value: _loading ? '—' : groupDigits(_all.length),
              change: 'brand and last 4 only',
              icon: Icons.credit_card_rounded,
              color: AppColors.brand,
              background: AppColors.brandSoft,
            ),
            StatCard(
              label: 'Card Holders',
              value: _loading ? '—' : groupDigits(users),
              change: 'users with a saved card',
              icon: Icons.people_alt_outlined,
              color: AppColors.success,
              background: AppColors.successSoft,
            ),
            StatCard(
              label: 'Default Cards',
              value: _loading
                  ? '—'
                  : groupDigits(
                      _all.where((c) => c['is_default'] == true).length,
                    ),
              change: 'used first for top-ups',
              icon: Icons.star_outline_rounded,
              color: AppColors.info,
              background: AppColors.infoSoft,
            ),
            StatCard(
              label: 'Owner Restricted',
              value: _loading
                  ? '—'
                  : groupDigits(
                      _all.where((c) => c['account_status'] != 'active').length,
                    ),
              change: 'account not active',
              icon: Icons.lock_outline_rounded,
              color: AppColors.warning,
              background: AppColors.warningSoft,
              positive: false,
            ),
          ],
        ),
        const SizedBox(height: 18),
        MainSideLayout(
          main: TableCard(
            tabs: _tabs,
            tab: _tab,
            onTab: (i) => setState(() => _tab = i),
            toolbar: [
              OutlineButtonBox(
                label: 'Refresh',
                icon: Icons.refresh_rounded,
                onTap: _load,
              ),
            ],
            filters: [
              SearchBox(
                hint: 'User, email, brand or last 4 digits',
                width: 280,
                onChanged: (q) => setState(() => _q = q.trim()),
              ),
            ],
            checkbox: false,
            cols: const [
              Col('Card', 18),
              Col('Owner', 22),
              Col('Billing name', 18),
              Col('Billing country', 14),
              Col('Added', 14),
              Col('Owner status', 12),
            ],
            onRowTap: (i) => context.go('/users/${rows[i]['user_id']}'),
            rows: [
              for (final c in rows)
                [
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 22,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _brandColor(str(c['brand'], ''))
                              .withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          str(c['brand'], '?')
                              .substring(
                                0,
                                str(c['brand'], '?').length.clamp(0, 4),
                              )
                              .toUpperCase(),
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            color: _brandColor(str(c['brand'], '')),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TwoLine(
                          '•••• ${str(c['last4'])}',
                          c['is_default'] == true
                              ? 'Default'
                              : cap(str(c['brand'], '')),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Avatar(name: str(c['user'], '?'), size: 26),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TwoLine(str(c['user']), str(c['email'], '')),
                      ),
                    ],
                  ),
                  Text(
                    str(c['billing_name']),
                    style: const TextStyle(fontSize: 12),
                  ),
                  Text(
                    '${str(c['billing_city'], '')}${c['billing_city'] == null ? '' : ', '}${str(c['billing_country'])}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  Text(
                    fmtDate(ts(c['created_at'])),
                    style: const TextStyle(fontSize: 12),
                  ),
                  StatusChip(
                    cap(str(c['account_status'])),
                    kind: c['account_status'] == 'active'
                        ? ChipKind.success
                        : ChipKind.warning,
                  ),
                ],
            ],
            narrowRow: (i) => NarrowRow(
              leading: TintIcon(
                Icons.credit_card_rounded,
                _brandColor(str(rows[i]['brand'], '')),
              ),
              title:
                  '${cap(str(rows[i]['brand'], ''))} •••• ${str(rows[i]['last4'])}',
              subtitle: str(rows[i]['user']),
              trailing: Text(
                fmtDate(ts(rows[i]['created_at'])),
                style: const TextStyle(fontSize: 11),
              ),
            ),
            empty: _loading ? 'Loading…' : (_error ?? 'No saved cards.'),
            footerNote: 'Full card numbers are never stored by SchatzApp. Tap a card to open its owner.',
          ),
          side: SideStack(
            children: [
              DonutCard(
                title: 'Cards by Brand',
                centerTop: groupDigits(_all.length),
                centerBottom: 'cards',
                items: [
                  for (final (i, e) in brands.entries.indexed)
                    (
                      e.key,
                      e.value,
                      [
                        AppColors.brand,
                        AppColors.danger,
                        AppColors.success,
                        AppColors.info,
                      ][i % 4],
                    ),
                ],
              ),
              const SizedBox(height: 18),
              BarsCard(
                title: 'Billing Country',
                items: [
                  for (final e in countries.entries)
                    (
                      e.key,
                      _all.isEmpty ? 0.0 : e.value / _all.length,
                      groupDigits(e.value),
                      AppColors.brand,
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
