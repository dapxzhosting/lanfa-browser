import 'dart:convert';
import 'package:flutter/material.dart';
import 'log.dart';
import 'security_store.dart';
import 'store.dart';
import 'ui.dart';

/// Statistik pelacak/iklan yang terdeteksi, disimpan lokal (SharedPreferences).
/// Dicatat hanya saat Blokir iklan aktif. Tab privat tidak mencatat nama situs.
class PrivacyStats {
  static const _key = 'priv_stats_v1';
  static const _keepDays = 30;
  static const _maxMap = 300;
  static Map<String, int>? _d; // 'yyyy-MM-dd' -> jumlah domain
  static Map<String, int>? _h; // domain pelacak -> jumlah halaman
  static Map<String, int>? _s; // situs yang dikunjungi -> jumlah pelacak

  static String _day(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  static void _load() {
    if (_d != null) return;
    _d = {};
    _h = {};
    _s = {};
    try {
      final raw = jsonDecode(Store.getRaw(_key) ?? '{}') as Map;
      Map<String, int> read(String k) => {
            for (final e in ((raw[k] ?? {}) as Map).entries) '${e.key}': (e.value as num).toInt(),
          };
      _d = read('d');
      _h = read('h');
      _s = read('s');
    } catch (e, s) {
      logErr(e, s);
    }
  }

  static void _save() =>
      Store.putRaw(_key, jsonEncode({'d': _d, 'h': _h, 's': _s}));

  static void _prune() {
    final cut = _day(DateTime.now().subtract(const Duration(days: _keepDays)));
    _d!.removeWhere((k, _) => k.compareTo(cut) < 0);
    for (final m in [_h!, _s!]) {
      if (m.length > _maxMap) {
        final top = (m.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(_maxMap ~/ 2);
        final kept = {for (final e in top) e.key: e.value};
        m
          ..clear()
          ..addAll(kept);
      }
    }
  }

  /// [hosts] = domain pelacak BARU di halaman ini. [site] kosong untuk tab privat.
  static void record({required String site, required List<String> hosts}) {
    if (hosts.isEmpty) return;
    _load();
    final k = _day(DateTime.now());
    _d![k] = (_d![k] ?? 0) + hosts.length;
    for (final x in hosts) {
      _h![x] = (_h![x] ?? 0) + 1;
    }
    if (site.isNotEmpty) _s![site] = (_s![site] ?? 0) + hosts.length;
    _prune();
    _save();
  }

  /// [n] hari terakhir, paling lama dulu.
  static List<MapEntry<DateTime, int>> lastDays(int n) {
    _load();
    final now = DateTime.now();
    final out = <MapEntry<DateTime, int>>[];
    for (var i = n - 1; i >= 0; i--) {
      final t = DateTime(now.year, now.month, now.day - i);
      out.add(MapEntry(t, _d![_day(t)] ?? 0));
    }
    return out;
  }

  static List<MapEntry<String, int>> _top(Map<String, int> m, int n) {
    final l = m.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return l.take(n).toList();
  }

  static List<MapEntry<String, int>> topHosts(int n) {
    _load();
    return _top(_h!, n);
  }

  static List<MapEntry<String, int>> topSites(int n) {
    _load();
    return _top(_s!, n);
  }

  static void reset() {
    _load();
    _d!.clear();
    _h!.clear();
    _s!.clear();
    _save();
    SecPrefs.resetTrackers();
  }
}

class PrivacyDashboardPage extends StatefulWidget {
  const PrivacyDashboardPage({super.key});
  @override
  State<PrivacyDashboardPage> createState() => _PrivacyDashboardPageState();
}

class _PrivacyDashboardPageState extends State<PrivacyDashboardPage> {
  static const _wd = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];

  Widget _stat(ColorScheme cs, String label, String value) => Expanded(
        child: Column(
          children: [
            Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: cs.primary)),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ],
        ),
      );

  Widget _bars(ColorScheme cs, List<MapEntry<DateTime, int>> days) {
    final max = days.fold<int>(0, (m, e) => e.value > m ? e.value : m);
    return SizedBox(
      height: 150,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final e in days)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (e.value > 0)
                      Text('${e.value}', style: TextStyle(fontSize: 9, color: cs.onSurfaceVariant)),
                    const SizedBox(height: 2),
                    Container(
                      height: max == 0 ? 2 : (e.value == 0 ? 2 : 6 + 94 * e.value / max),
                      decoration: BoxDecoration(
                        color: e.value == 0 ? cs.outlineVariant : cs.primary,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('${e.key.day}', style: const TextStyle(fontSize: 10)),
                    Text(_wd[e.key.weekday - 1], style: TextStyle(fontSize: 8, color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _rank(ColorScheme cs, String title, List<MapEntry<String, int>> items, String unit) {
    if (items.isEmpty) return const SizedBox.shrink();
    final top = items.first.value;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          for (final e in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(e.key, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text('${e.value} $unit', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: top == 0 ? 0 : e.value / top, minHeight: 6),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _reset() async {
    final ok = await confirm(
      context,
      title: 'Reset statistik?',
      message: 'Total, grafik, dan daftar pelacak akan dikosongkan.',
      confirmText: 'Reset',
      destructive: true,
    );
    if (!ok || !mounted) return;
    PrivacyStats.reset();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final days = PrivacyStats.lastDays(14);
    final today = days.last.value;
    final week = days.skip(7).fold<int>(0, (a, e) => a + e.value);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dasbor privasi'),
        actions: [IconButton(icon: const Icon(Icons.delete_outline_rounded), onPressed: _reset)],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!Store.adBlock)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text('Blokir iklan sedang mati, jadi tidak ada data baru yang dicatat.',
                  style: TextStyle(color: cs.error)),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(
                children: [
                  _stat(cs, 'Hari ini', '$today'),
                  _stat(cs, '7 hari', '$week'),
                  _stat(cs, 'Total', '${SecPrefs.trackerTotal}'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('14 hari terakhir', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _bars(cs, days),
          _rank(cs, 'Pelacak paling sering muncul', PrivacyStats.topHosts(10), 'halaman'),
          _rank(cs, 'Situs dengan pelacak terbanyak', PrivacyStats.topSites(8), 'pelacak'),
          const SizedBox(height: 20),
          Text(
            'Dihitung per domain pelacak/iklan yang terdeteksi di tiap halaman saat Blokir iklan aktif. '
            'Data hanya disimpan di perangkat ini dan tidak ikut cadangan. Tab privat tidak mencatat nama situs.',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
