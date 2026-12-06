import 'dart:convert';
import 'dart:io';
import 'store.dart';

/// "Ekstensi" Lanfa = user script (JS/CSS) ala Tampermonkey.
class UserScript {
  final String id;
  String name;
  String kind; // 'js' | 'css'
  String code;
  List<String> matches; // kosong = manual (dijalankan lewat tombol Jalankan)
  bool enabled;

  UserScript({
    required this.id,
    required this.name,
    this.kind = 'js',
    required this.code,
    List<String>? matches,
    this.enabled = true,
  }) : matches = matches ?? <String>[];

  bool get manual => matches.isEmpty;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind,
        'code': code,
        'matches': matches,
        'enabled': enabled,
      };

  factory UserScript.fromJson(Map<String, dynamic> j) => UserScript(
        id: (j['id'] ?? '') as String,
        name: (j['name'] ?? 'Tanpa nama') as String,
        kind: (j['kind'] ?? 'js') as String,
        code: (j['code'] ?? '') as String,
        matches: ((j['matches'] ?? []) as List).map((e) => e.toString()).toList(),
        enabled: (j['enabled'] ?? true) as bool,
      );
}

class ExtStore {
  static const _key = 'userscripts';

  static String newId() => DateTime.now().microsecondsSinceEpoch.toString();

  static List<UserScript> all() {
    try {
      final raw = jsonDecode(Store.getRaw(_key) ?? '[]') as List;
      return raw
          .map((e) => UserScript.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveAll(List<UserScript> l) =>
      Store.putRaw(_key, jsonEncode(l.map((e) => e.toJson()).toList()));

  // ---- Pencocokan URL (gaya Chrome: *://*.contoh.com/*) ----
  static final Map<String, RegExp> _cache = {};

  static bool matchPattern(String pattern, String url) {
    final p = pattern.trim();
    if (p.isEmpty) return false;
    if (p == '<all_urls>' || p == '*') return true;
    try {
      final re = _cache.putIfAbsent(p, () {
        var r = RegExp.escape(p);
        r = r.replaceAll(r'\*://', 'https?://');
        r = r.replaceAll(r'://\*\.', r'://([^/]*\.)?');
        r = r.replaceAll(r'\*', '.*');
        return RegExp('^$r\$');
      });
      return re.hasMatch(url);
    } catch (_) {
      return false;
    }
  }

  static bool appliesTo(UserScript s, String url) =>
      s.matches.any((p) => matchPattern(p, url));

  // ---- Pembuatan kode injeksi ----
  static const shim =
      'window.GM_addStyle=function(c){var s=document.createElement("style");s.textContent=c;(document.head||document.documentElement).appendChild(s);return s;};window.GM_log=console.log.bind(console);';

  static String _wrap(UserScript s) {
    final body = s.kind == 'css' ? 'GM_addStyle(${jsonEncode(s.code)});' : s.code;
    return 'try{(function(){\n$body\n})();}catch(e){console.error("[Ekstensi: " + ${jsonEncode(s.name)} + "]", e);}\n';
  }

  /// Satu potongan kode per ekstensi aktif yang cocok (dijalankan terpisah
  /// supaya error sintaks di satu script tidak merusak yang lain).
  static List<String> injections(String url) {
    return all()
        .where((s) => s.enabled && !s.manual && appliesTo(s, url))
        .map((s) => shim + _wrap(s))
        .toList();
  }

  /// Kode untuk dijalankan manual (tombol "Jalankan sekarang").
  static String manualCode(UserScript s) => shim + _wrap(s);

  // ---- Impor .user.js ----
  static UserScript? parseUserJs(String src) {
    var name = 'Script impor';
    final matches = <String>[];
    final m = RegExp(r'//\s*==UserScript==([\s\S]*?)//\s*==/UserScript==').firstMatch(src);
    if (m != null) {
      for (final line in m.group(1)!.split('\n')) {
        final lm = RegExp(r'//\s*@(\S+)\s+(.*)$').firstMatch(line.trim());
        if (lm == null) continue;
        final k = lm.group(1)!;
        final v = lm.group(2)!.trim();
        if (k == 'name' && v.isNotEmpty) name = v;
        if ((k == 'match' || k == 'include') && v.isNotEmpty && !v.startsWith('/')) {
          matches.add(v);
        }
      }
    }
    if (src.trim().isEmpty) return null;
    return UserScript(id: newId(), name: name, code: src, matches: matches);
  }

  static Future<String> fetchText(String url) async {
    final u = Uri.tryParse(url);
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https')) {
      throw 'URL tidak valid';
    }
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await c.getUrl(u);
      final res = await req.close();
      if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
      final bytes = <int>[];
      await for (final chunk in res) {
        bytes.addAll(chunk);
        if (bytes.length > 500000) throw 'File terlalu besar (maks 500 KB)';
      }
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      c.close();
    }
  }

  // ---- Katalog bawaan ----
  static List<UserScript> catalog() => [
        UserScript(
          id: 'cat_utm',
          name: 'Bersihkan parameter pelacak',
          matches: ['*://*/*'],
          code:
              r'''try{var u=new URL(location.href);var ch=false;Array.from(u.searchParams.keys()).forEach(function(k){if(/^(utm_|fbclid|gclid)/.test(k)){u.searchParams.delete(k);ch=true;}});if(ch)history.replaceState(null,"",u.toString());}catch(e){}''',
        ),
        UserScript(
          id: 'cat_cookie',
          name: 'Sembunyikan banner cookie',
          kind: 'css',
          matches: ['*://*/*'],
          code:
              r'''#onetrust-banner-sdk,#CybotCookiebotDialog,.cc-window,.cookie-banner,.cookie-consent,[id^=cookie-banner],[class*=cookie-banner]{display:none!important}''',
        ),
        UserScript(
          id: 'cat_copy',
          name: 'Izinkan salin & klik kanan (manual)',
          code:
              r'''var s=document.createElement("style");s.textContent="*{-webkit-user-select:text!important;user-select:text!important;-webkit-touch-callout:default!important}";(document.head||document.documentElement).appendChild(s);["contextmenu","copy","cut","paste","selectstart","dragstart"].forEach(function(e){document.addEventListener(e,function(ev){ev.stopPropagation();},true);});''',
        ),
        UserScript(
          id: 'cat_reader',
          name: 'Mode baca sederhana (manual)',
          kind: 'css',
          code:
              r'''header,nav,aside,footer,[role=banner],[role=navigation],[role=complementary],.sidebar,.ads,.advert,.comments,#comments{display:none!important}
body{max-width:720px!important;margin:0 auto!important;padding:16px!important;font-size:19px!important;line-height:1.7!important;background:#faf8f3!important;color:#222!important;font-family:Georgia,serif!important}
img,video{max-width:100%!important;height:auto!important}''',
        ),
        UserScript(
          id: 'cat_pass',
          name: 'Tampilkan password (manual)',
          code:
              r'''document.querySelectorAll("input[type=password]").forEach(function(i){i.type="text";});''',
        ),
        UserScript(
          id: 'cat_scroll',
          name: 'Scroll otomatis, ketuk lagi untuk berhenti (manual)',
          code:
              r'''if(window.__lanfaScroll){clearInterval(window.__lanfaScroll);window.__lanfaScroll=null;}else{window.__lanfaScroll=setInterval(function(){window.scrollBy(0,2);},16);}''',
        ),
      ];
}
