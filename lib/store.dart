import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

String hostOf(String url) {
  final h = Uri.tryParse(url)?.host ?? '';
  return h.startsWith('www.') ? h.substring(4) : h;
}

class Entry {
  final String title;
  final String url;
  final int time;
  Entry(this.title, this.url, {int? time})
      : time = time ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {'t': title, 'u': url, 'd': time};

  factory Entry.fromJson(Map<String, dynamic> j) => Entry(
        (j['t'] ?? '') as String,
        (j['u'] ?? '') as String,
        time: (j['d'] as num?)?.toInt() ?? 0,
      );

  String get host => hostOf(url);
}

class Site {
  final String host;
  final String url;
  final int count;
  Site(this.host, this.url, this.count);
}

class Store {
  static late SharedPreferences _p;

  /// User-Agent bergaya Chrome (tanpa "wv"), dihitung saat app dimulai.
  /// Perlu agar login Google dan situs lain tidak menolak WebView.
  static String cleanUA =
      'Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
  static List<Entry>? _bm;
  static List<Entry>? _hist;
  static final ValueNotifier<ThemeMode> themeMode = ValueNotifier(ThemeMode.system);

  static const engines = <String, String>{
    'Google': 'https://www.google.com/search?q=',
    'DuckDuckGo': 'https://duckduckgo.com/?q=',
    'Bing': 'https://www.bing.com/search?q=',
    'Brave': 'https://search.brave.com/search?q=',
  };

  static Future<void> init() async {
    _p = await SharedPreferences.getInstance();
    final i = (_p.getInt('theme') ?? 0).clamp(0, 2).toInt();
    themeMode.value = ThemeMode.values[i];
  }

  // ---- Pengaturan ----
  static void setThemeMode(ThemeMode m) {
    themeMode.value = m;
    _p.setInt('theme', m.index);
  }

  static String get engineName => _p.getString('engine') ?? 'Google';
  static String get engineUrl => engines[engineName] ?? engines['Google']!;
  static void setEngine(String n) => _p.setString('engine', n);

  static bool get adBlock => _p.getBool('adblock') ?? false;
  static void setAdBlock(bool v) => _p.setBool('adblock', v);

  static bool get webDark => _p.getBool('webdark') ?? false;
  static void setWebDark(bool v) => _p.setBool('webdark', v);

  static bool get desktopDefault => _p.getBool('desktopdef') ?? false;
  static void setDesktopDefault(bool v) => _p.setBool('desktopdef', v);

  static int get textSize => _p.getInt('textsize') ?? 100;
  static void setTextSize(int v) => _p.setInt('textsize', v);

  static String get homepage => _p.getString('homepage') ?? '';
  static void setHomepage(String v) => _p.setString('homepage', v);

  static bool get lockPrivate => _p.getBool('lockpriv') ?? false;
  static void setLockPrivate(bool v) => _p.setBool('lockpriv', v);

  static bool get blockShots => _p.getBool('blockshots') ?? true;
  static void setBlockShots(bool v) => _p.setBool('blockshots', v);

  /// Folder unduhan kustom (tree URI SAF). Kosong = folder Download bawaan.
  static String get dlFolder => _p.getString('dlfolder') ?? '';
  static String get dlFolderName => _p.getString('dlfoldername') ?? '';
  static Future<void> setDlFolder(String uri, String name) async {
    await _p.setString('dlfolder', uri);
    await _p.setString('dlfoldername', name);
  }

  // ---- Pengaturan unduhan ----
  /// Jumlah koneksi per unduhan (1 = mati/tanpa pemecahan).
  static int get dlConn => (_p.getInt('dl_conn') ?? 8).clamp(1, 16).toInt();
  static Future<void> setDlConn(int v) => _p.setInt('dl_conn', v);

  /// Unduhan yang berjalan bersamaan.
  static int get dlParallel => (_p.getInt('dl_par') ?? 3).clamp(1, 5).toInt();
  static Future<void> setDlParallel(int v) => _p.setInt('dl_par', v);

  /// Batas kecepatan total dalam KB/dtk (0 = tanpa batas).
  static int get dlLimitKb => _p.getInt('dl_limit') ?? 0;
  static Future<void> setDlLimitKb(int v) => _p.setInt('dl_limit', v);

  static bool get dlWifiOnly => _p.getBool('dl_wifi') ?? false;
  static Future<void> setDlWifiOnly(bool v) => _p.setBool('dl_wifi', v);

  static bool get dlChargingOnly => _p.getBool('dl_charge') ?? false;
  static Future<void> setDlChargingOnly(bool v) => _p.setBool('dl_charge', v);

  /// Jadwal: unduhan hanya berjalan pada jendela waktu (menit sejak tengah malam).
  static bool get dlSchedule => _p.getBool('dl_sched') ?? false;
  static Future<void> setDlSchedule(bool v) => _p.setBool('dl_sched', v);
  static int get dlSchedFrom => _p.getInt('dl_sched_from') ?? 0;
  static int get dlSchedTo => _p.getInt('dl_sched_to') ?? 360;
  static Future<void> setDlSchedWindow(int from, int to) async {
    await _p.setInt('dl_sched_from', from);
    await _p.setInt('dl_sched_to', to);
  }

  /// Hitung SHA-256 setelah unduhan selesai.
  static bool get dlHash => _p.getBool('dl_hash') ?? false;
  static Future<void> setDlHash(bool v) => _p.setBool('dl_hash', v);

  static bool get usbDebug => _p.getBool('usbdebug') ?? false;
  static void setUsbDebug(bool v) => _p.setBool('usbdebug', v);

  // Akses mentah (dipakai ekstensi)
  static String? getRaw(String k) => _p.getString(k);
  static Future<bool> putRaw(String k, String v) => _p.setString(k, v);

  // ---- Sesi tab ----
  static List<String> get savedTabs => _p.getStringList('tabs') ?? [];
  static int get savedIndex => _p.getInt('tabIndex') ?? 0;
  static void saveTabs(List<String> urls, int index) {
    _p.setStringList('tabs', urls);
    _p.setInt('tabIndex', index);
  }

  // ---- Bookmark & riwayat ----
  static List<Entry> _load(String k) {
    try {
      final raw = jsonDecode(_p.getString(k) ?? '[]') as List;
      return raw
          .map((e) => Entry.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _save(String k, List<Entry> l) =>
      _p.setString(k, jsonEncode(l.map((e) => e.toJson()).toList()));

  static List<Entry> get bookmarks => _bm ??= _load('bookmarks');
  static bool isBookmarked(String url) => bookmarks.any((e) => e.url == url);

  static Future<bool> toggleBookmark(String title, String url) async {
    final l = bookmarks;
    final i = l.indexWhere((e) => e.url == url);
    if (i >= 0) {
      l.removeAt(i);
      await _save('bookmarks', l);
      return false;
    }
    l.insert(0, Entry(title, url));
    await _save('bookmarks', l);
    return true;
  }

  static Future<void> removeBookmark(String url) async {
    final l = bookmarks..removeWhere((e) => e.url == url);
    await _save('bookmarks', l);
  }

  static Future<void> clearBookmarks() {
    _bm = [];
    return _p.remove('bookmarks');
  }

  static List<Entry> get history => _hist ??= _load('history');

  static Future<void> addHistory(String title, String url) async {
    if (!url.startsWith('http')) return;
    final l = history;
    if (l.isNotEmpty && l.first.url == url) return;
    l.insert(0, Entry(title, url));
    if (l.length > 300) l.removeRange(300, l.length);
    await _save('history', l);
  }

  static Future<void> clearHistory() {
    _hist = [];
    return _p.remove('history');
  }

  // ---- Cadangan & pemulihan ----
  /// Semua preferensi mentah (untuk berkas cadangan). Nilai dipertahankan
  /// dengan tipe aslinya (String, bool, int, double, List<String>).
  static Map<String, Object> dumpPrefs() {
    final out = <String, Object>{};
    for (final k in _p.getKeys()) {
      final v = _p.get(k);
      if (v == null) continue;
      if (v is List) {
        out[k] = v.map((e) => '$e').toList();
      } else {
        out[k] = v;
      }
    }
    return out;
  }

  /// Menulis preferensi hasil cadangan, lalu memuat ulang cache dalam memori.
  static Future<void> restorePrefs(Map<String, dynamic> m) async {
    for (final e in m.entries) {
      final v = e.value;
      if (v is String) {
        await _p.setString(e.key, v);
      } else if (v is bool) {
        await _p.setBool(e.key, v);
      } else if (v is int) {
        await _p.setInt(e.key, v);
      } else if (v is double) {
        await _p.setDouble(e.key, v);
      } else if (v is List) {
        await _p.setStringList(e.key, v.map((x) => '$x').toList());
      }
    }
    _bm = null;
    _hist = null;
    final i = (_p.getInt('theme') ?? 0).clamp(0, 2).toInt();
    themeMode.value = ThemeMode.values[i];
  }

  /// Menggabungkan bookmark/riwayat dari cadangan (tanpa duplikat URL).
  /// Mengembalikan jumlah entri baru.
  static Future<int> importEntries(List<Entry> items, {required bool bookmark}) async {
    final l = bookmark ? bookmarks : history;
    final seen = l.map((e) => e.url).toSet();
    var n = 0;
    for (final e in items) {
      if (e.url.isEmpty || !seen.add(e.url)) continue;
      l.add(e);
      n++;
    }
    if (!bookmark) {
      l.sort((a, b) => b.time.compareTo(a.time));
      if (l.length > 300) l.removeRange(300, l.length);
    }
    await _save(bookmark ? 'bookmarks' : 'history', l);
    return n;
  }

  /// Situs paling sering dikunjungi (untuk akses cepat di beranda).
  static List<Site> topSites([int max = 8]) {
    final counts = <String, int>{};
    for (final e in history) {
      final h = e.host;
      if (h.isEmpty) continue;
      counts[h] = (counts[h] ?? 0) + 1;
    }
    final hosts = counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    return hosts.take(max).map((h) => Site(h, 'https://$h', counts[h]!)).toList();
  }
}
