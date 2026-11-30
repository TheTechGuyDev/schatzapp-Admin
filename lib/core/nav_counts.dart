import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Live badge counts for the side menu (items waiting for an admin).
/// Refreshed every minute while the panel is open.
class NavCounts {
  NavCounts._();
  static final instance = NavCounts._();

  final counts = ValueNotifier<Map<String, int>>(const {});
  Timer? _timer;

  void start() {
    if (_timer != null) return;
    refresh();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => refresh());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    counts.value = const {};
  }

  Future<void> refresh() async {
    try {
      final r = await Supabase.instance.client.rpc('admin_nav_counts');
      if (r is Map) {
        counts.value = {
          for (final e in r.entries)
            if (e.value is num && (e.value as num) > 0)
              '${e.key}': (e.value as num).toInt(),
        };
      }
    } catch (_) {}
  }
}
