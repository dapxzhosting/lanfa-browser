import 'dart:convert';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'log.dart';
import 'store.dart';

/// Pembersih sesi privat.
///
/// WebView Android memakai SATU CookieManager untuk semua tab, jadi tab privat
/// tidak bisa diisolasi penuh lewat plugin (opsi `incognito: true` milik plugin
/// malah memanggil removeAllCookies() global dan melogout tab biasa).
///
/// Cara kerja di sini:
///  1. Saat tab privat pertama kali menyentuh sebuah host, cookie yang SUDAH ada
///     untuk host itu dicatat (snapshot).
///  2. Setelah tab privat terakhir ditutup (atau app dibuka lagi setelah mati
///     mendadak), cookie host itu yang TIDAK ada di snapshot dihapus, plus cache.
///
/// Batasan: cookie pihak ketiga, localStorage/IndexedDB, dan cookie lama yang
/// ditimpa nilainya oleh sesi privat tidak dibersihkan.
class PrivateSession {
  static const _key = 'priv_hosts';
  static Map<String, Set<String>>? _m;
  static bool _busy = false;

  static Map<String, Set<String>> get _pre => _m ??= _load();

  static Map<String, Set<String>> _load() {
    final out = <String, Set<String>>{};
    try {
      final raw = jsonDecode(Store.getRaw(_key) ?? '{}') as Map;
      raw.forEach((k, v) => out['$k'] = {for (final e in (v as List)) '$e'});
    } catch (e, s) {
      logErr(e, s);
    }
    return out;
  }

  static void _save() =>
      Store.putRaw(_key, jsonEncode({for (final e in _pre.entries) e.key: e.value.toList()}));

  /// Ada sisa cookie sesi privat yang belum dibersihkan?
  static bool get pending => _pre.isNotEmpty;

  static String _k(Cookie c) => '${c.name}|${(c.domain ?? '').toLowerCase()}|${c.path ?? '/'}';

  /// Catat host yang dibuka tab privat (snapshot cookie lama). Aman dipanggil berulang.
  static Future<void> note(String host) async {
    final h = host.toLowerCase();
    if (h.isEmpty || _pre.containsKey(h)) return;
    _pre[h] = <String>{}; // tandai dulu agar tidak dobel
    final keys = <String>{};
    try {
      final cm = CookieManager.instance();
      for (final scheme in const ['https', 'http']) {
        for (final c in await cm.getCookies(url: WebUri('$scheme://$h'))) {
          keys.add(_k(c));
        }
      }
      _pre[h] = keys;
      _save();
    } catch (e, s) {
      _pre.remove(h); // gagal: jangan sampai menghapus cookie milik tab biasa
      logErr(e, s);
    }
  }

  /// Hapus cookie yang dibuat selama sesi privat. Panggil hanya saat tidak ada tab privat.
  static Future<void> purge() async {
    if (_busy || _pre.isEmpty) return;
    _busy = true;
    final done = <String>[];
    try {
      final cm = CookieManager.instance();
      for (final e in _pre.entries.toList()) {
        for (final scheme in const ['https', 'http']) {
          final u = WebUri('$scheme://${e.key}');
          try {
            for (final c in await cm.getCookies(url: u)) {
              if (e.value.contains(_k(c))) continue;
              await cm.deleteCookie(url: u, name: c.name, domain: c.domain, path: c.path ?? '/');
            }
          } catch (x, s) {
            logErr(x, s);
          }
        }
        done.add(e.key);
      }
      try {
        await InAppWebViewController.clearAllCache();
      } catch (x, s) {
        logErr(x, s);
      }
    } finally {
      for (final d in done) {
        _pre.remove(d);
      }
      _save();
      _busy = false;
    }
  }
}
