import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' hide Favicon;
import 'package:path_provider/path_provider.dart';
import 'store.dart';
import 'log.dart';

/// Daftar filter gaya Adblock Plus (EasyList dkk).
class FilterList {
  final String id;
  final String name;
  final String url;
  final String desc;
  final bool custom;
  const FilterList(this.id, this.name, this.url, this.desc, {this.custom = false});
}

const kFilterLists = <FilterList>[
  FilterList('easylist', 'EasyList', 'https://easylist.to/easylist/easylist.txt',
      'Iklan umum (internasional)'),
  FilterList(
      'abpindo',
      'ABPindo',
      'https://raw.githubusercontent.com/ABPindo/indonesianadblockrules/master/subscriptions/abpindo.txt',
      'Iklan situs Indonesia'),
  FilterList('easyprivacy', 'EasyPrivacy', 'https://easylist.to/easylist/easyprivacy.txt',
      'Pelacak & analitik'),
  FilterList('cookiemonster', "Fanboy's Cookiemonster",
      'https://secure.fanboy.co.nz/fanboy-cookiemonster.txt', 'Banner & pemberitahuan cookie'),
];

const _builtinHosts = <String>[
  'doubleclick.net', 'googlesyndication.com', 'googleadservices.com',
  'adservice.google.com', 'adnxs.com', 'taboola.com', 'outbrain.com',
  'popads.net', 'propellerads.com', 'exoclick.com', 'adsterra.com',
  'pubmatic.com', 'rubiconproject.com', 'criteo.com', 'mgid.com',
  'amazon-adsystem.com', 'moatads.com', 'adsrvr.org', 'openx.net',
  'casalemedia.com', 'smartadserver.com', 'teads.tv', 'yieldmo.com',
  'zedo.com', 'revcontent.com', 'adform.net', 'adcolony.com',
];

const _baseSelectors = <String>[
  '.adsbygoogle', 'ins.adsbygoogle', '[id^=google_ads]',
  'iframe[src*=doubleclick]', 'iframe[src*=googlesyndication]',
  '[aria-label=Advertisement]', '[class^=ad-banner]', '[class*=" ad-banner"]',
  '[class^=adbox]', '[class*=" adbox"]', '[id^=ad-container]', '[data-ad-slot]',
];

final _hostRe = RegExp(r'^[a-z0-9][a-z0-9.-]*\.[a-z]{2,}$');

/// Mengurai teks filter. Dijalankan di isolate terpisah.
/// Hanya aturan sederhana yang didukung: `||host^` (jaringan) dan
/// `##selector` / `host##selector` (kosmetik). Sisanya dilewati.
Map<String, dynamic> parseFilterText(String text) {
  final hosts = <String>{};
  final allow = <String>{};
  final generic = <String>{};
  final per = <String, Set<String>>{};
  const badSel = [
    ':-abp-', ':has-text', ':xpath', ':matches-css', ':upward', ':style',
    ':remove', ':contains', ':nth-ancestor', '\\', '{', '+js', ':not(:'
  ];
  for (var line in const LineSplitter().convert(text)) {
    line = line.trim();
    if (line.isEmpty || line[0] == '!' || line[0] == '[') continue;

    final ci = line.indexOf('##');
    if (ci >= 0) {
      final dom = line.substring(0, ci);
      final sel = line.substring(ci + 2).trim();
      if (sel.isEmpty || sel.length > 140 || badSel.any(sel.contains)) continue;
      if (dom.isEmpty) {
        if (generic.length < 3000) generic.add(sel);
      } else {
        for (final d in dom.split(',')) {
          if (d.startsWith('~') || !_hostRe.hasMatch(d)) continue;
          final s = per.putIfAbsent(d, () => <String>{});
          if (s.length < 60) s.add(sel);
        }
      }
      continue;
    }
    if (line.contains('#@#') || line.contains('#?#') || line.contains('#\$#') ||
        line.contains('#%#')) {
      continue;
    }

    var r = line;
    var exc = false;
    if (r.startsWith('@@')) {
      exc = true;
      r = r.substring(2);
    }
    if (!r.startsWith('||')) continue;
    r = r.substring(2);
    var opts = '';
    final di = r.indexOf('\$');
    if (di >= 0) {
      opts = r.substring(di + 1);
      r = r.substring(0, di);
    }
    if (r.endsWith('^')) r = r.substring(0, r.length - 1);
    if (!_hostRe.hasMatch(r)) continue;
    const okOpts = ['', 'third-party', '3p', 'important', 'all'];
    if (exc) {
      if (opts.isEmpty) allow.add(r);
    } else if (okOpts.contains(opts)) {
      hosts.add(r);
    }
  }
  return {
    'hosts': hosts.toList(),
    'allow': allow.toList(),
    'generic': generic.toList(),
    'per': {for (final e in per.entries) e.key: e.value.toList()},
  };
}

/// Membaca beberapa berkas hasil parse lalu menggabungkannya (isolate).
Map<String, dynamic> _mergeFiles(List<String> paths) {
  final hosts = <String>{};
  final allow = <String>{};
  final generic = <String>{};
  final per = <String, Set<String>>{};
  for (final p in paths) {
    try {
      final m = jsonDecode(File(p).readAsStringSync()) as Map<String, dynamic>;
      hosts.addAll((m['hosts'] as List).cast<String>());
      allow.addAll((m['allow'] as List).cast<String>());
      generic.addAll((m['generic'] as List).cast<String>());
      (m['per'] as Map<String, dynamic>).forEach((k, v) {
        per.putIfAbsent(k, () => <String>{}).addAll((v as List).cast<String>());
      });
    } catch (e, s) { logErr(e, s); }
  }
  return {
    'hosts': hosts.toList(),
    'allow': allow.toList(),
    'generic': generic.toList(),
    'per': {for (final e in per.entries) e.key: e.value.toList()},
  };
}

class AdBlock {
  static Set<String> _hosts = {..._builtinHosts};
  static Set<String> _allow = {};
  static List<String> _generic = [];
  static Map<String, List<String>> _per = {};
  static List<ContentBlocker> _blockers = [];

  /// Naik setiap kali daftar filter berubah.
  static final ValueNotifier<int> version = ValueNotifier(0);
  static final ValueNotifier<bool> busy = ValueNotifier(false);

  static int get hostCount => _hosts.length;
  static int get cosmeticCount => _generic.length + _per.length;
  static List<ContentBlocker> get blockers => _blockers;

  // ---------- Konfigurasi ----------
  static List<String> get enabledIds {
    try {
      final r = Store.getRaw('adb_enabled');
      if (r != null) return (jsonDecode(r) as List).cast<String>();
    } catch (e, s) { logErr(e, s); }
    return ['easylist', 'abpindo'];
  }

  static Future<void> _setEnabled(List<String> ids) =>
      Store.putRaw('adb_enabled', jsonEncode(ids));

  static List<FilterList> get customLists {
    try {
      final r = Store.getRaw('adb_custom');
      if (r != null) {
        return (jsonDecode(r) as List).map((e) {
          final m = Map<String, dynamic>.from(e as Map);
          return FilterList(m['id'] as String, m['name'] as String, m['url'] as String,
              'Daftar kustom',
              custom: true);
        }).toList();
      }
    } catch (e, s) { logErr(e, s); }
    return [];
  }

  static Future<void> _setCustom(List<FilterList> l) => Store.putRaw(
      'adb_custom',
      jsonEncode([
        for (final f in l) {'id': f.id, 'name': f.name, 'url': f.url}
      ]));

  static List<FilterList> get allLists => [...kFilterLists, ...customLists];

  static Map<String, dynamic> get _meta {
    try {
      final r = Store.getRaw('adb_meta');
      if (r != null) return Map<String, dynamic>.from(jsonDecode(r) as Map);
    } catch (e, s) { logErr(e, s); }
    return {};
  }

  static Future<void> _setMeta(Map<String, dynamic> m) => Store.putRaw('adb_meta', jsonEncode(m));

  static bool isEnabled(String id) => enabledIds.contains(id);

  static Future<void> setEnabled(String id, bool on) async {
    final l = enabledIds.toList();
    if (on) {
      if (!l.contains(id)) l.add(id);
    } else {
      l.remove(id);
    }
    await _setEnabled(l);
    if (on && !_hasFile(id)) {
      final f = allLists.where((e) => e.id == id);
      if (f.isNotEmpty) await update(f.first);
    }
    await reload();
  }

  /// Teks status, mis. "12.431 aturan • diperbarui 3 hari lalu".
  static String status(String id) {
    final m = _meta[id];
    if (m == null) return 'Belum diunduh';
    final t = DateTime.fromMillisecondsSinceEpoch((m['t'] as num).toInt());
    final d = DateTime.now().difference(t);
    final ago = d.inMinutes < 1
        ? 'baru saja'
        : d.inHours < 1
            ? '${d.inMinutes} menit lalu'
            : d.inDays < 1
                ? '${d.inHours} jam lalu'
                : '${d.inDays} hari lalu';
    return '${m['h']} domain • ${m['c']} aturan tampilan • $ago';
  }

  // ---------- Berkas ----------
  static String? _dir;
  static String _path(String id) => '$_dir/adblock_$id.json';
  static bool _hasFile(String id) => _dir != null && File(_path(id)).existsSync();

  // ---------- Siklus hidup ----------
  static Future<void> init() async {
    try {
      final d = await getApplicationSupportDirectory();
      _dir = d.path;
    } catch (e, s) { logErr(e, s); }
    await reload();
    if (Store.adBlock) unawaited(ensureLists());
  }

  /// Unduh daftar yang aktif tapi belum ada / sudah lama (> 5 hari).
  static Future<void> ensureLists({bool force = false}) async {
    if (_dir == null || busy.value) return;
    final m = _meta;
    final now = DateTime.now().millisecondsSinceEpoch;
    final todo = <FilterList>[];
    for (final f in allLists) {
      if (!isEnabled(f.id)) continue;
      final t = (m[f.id]?['t'] as num?)?.toInt() ?? 0;
      if (force || !_hasFile(f.id) || now - t > 5 * 86400000) todo.add(f);
    }
    if (todo.isEmpty) return;
    busy.value = true;
    try {
      for (final f in todo) {
        try {
          await update(f, rebuild: false);
        } catch (e, s) { logErr(e, s); }
      }
      await reload();
    } finally {
      busy.value = false;
    }
  }

  /// Unduh + parse satu daftar. Melempar String kalau gagal.
  static Future<void> update(FilterList f, {bool rebuild = true}) async {
    if (_dir == null) throw 'Penyimpanan belum siap';
    final text = await _fetch(f.url);
    final parsed = await Isolate.run(() => parseFilterText(text));
    await File(_path(f.id)).writeAsString(jsonEncode(parsed));
    final m = _meta;
    m[f.id] = {
      't': DateTime.now().millisecondsSinceEpoch,
      'h': (parsed['hosts'] as List).length,
      'c': (parsed['generic'] as List).length + (parsed['per'] as Map).length,
    };
    await _setMeta(m);
    if (rebuild) await reload();
  }

  static Future<String> _fetch(String url) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await c.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', Store.cleanUA);
      final res = await req.close().timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) throw 'Server membalas HTTP ${res.statusCode}';
      final b = BytesBuilder(copy: false);
      await for (final d in res) {
        b.add(d);
        if (b.length > 40 * 1024 * 1024) throw 'Berkas terlalu besar';
      }
      return utf8.decode(b.takeBytes(), allowMalformed: true);
    } on TimeoutException {
      throw 'Waktu habis';
    } on SocketException catch (e) {
      throw 'Tidak ada koneksi (${e.message})';
    } finally {
      c.close(force: true);
    }
  }

  static Future<FilterList> addCustom(String url, String name) async {
    final l = customLists.toList();
    final id = 'c${DateTime.now().millisecondsSinceEpoch}';
    final f = FilterList(id, name.isEmpty ? Uri.parse(url).host : name, url, 'Daftar kustom',
        custom: true);
    l.add(f);
    await _setCustom(l);
    final en = enabledIds.toList()..add(id);
    await _setEnabled(en);
    return f;
  }

  static Future<void> removeCustom(String id) async {
    await _setCustom(customLists.where((e) => e.id != id).toList());
    await _setEnabled(enabledIds.where((e) => e != id).toList());
    try {
      if (_hasFile(id)) await File(_path(id)).delete();
    } catch (e, s) { logErr(e, s); }
    final m = _meta..remove(id);
    await _setMeta(m);
    await reload();
  }

  /// Gabungkan semua daftar aktif lalu susun ulang aturan blokir.
  static Future<void> reload() async {
    final paths = <String>[
      if (_dir != null)
        for (final f in allLists)
          if (isEnabled(f.id) && _hasFile(f.id)) _path(f.id),
    ];
    var hosts = <String>{..._builtinHosts};
    var allow = <String>{};
    var generic = <String>[];
    var per = <String, List<String>>{};
    if (paths.isNotEmpty) {
      try {
        final m = await Isolate.run(() => _mergeFiles(paths));
        hosts.addAll((m['hosts'] as List).cast<String>());
        allow = (m['allow'] as List).cast<String>().toSet();
        generic = (m['generic'] as List).cast<String>();
        per = {
          for (final e in (m['per'] as Map).entries)
            e.key as String: (e.value as List).cast<String>()
        };
      } catch (e, s) { logErr(e, s); }
    }
    hosts.removeAll(allow);
    _hosts = hosts;
    _allow = allow;
    _generic = generic;
    _per = per;
    _blockers = _build(hosts);
    version.value++;
  }

  // ---------- Penerapan ----------
  /// Satu aturan = ~250 domain (regex alternasi) supaya pencocokan tetap cepat.
  static List<ContentBlocker> _build(Set<String> hosts) {
    final list = hosts.toList()..sort();
    final out = <ContentBlocker>[];
    const step = 250;
    for (var i = 0; i < list.length; i += step) {
      final chunk = list
          .sublist(i, math.min(i + step, list.length))
          .map((h) => h.replaceAll('.', '\\.'))
          .join('|');
      out.add(ContentBlocker(
        trigger: ContentBlockerTrigger(
            urlFilter: '(?i)^https?://([^/?#:]*\\.)?($chunk)(:\\d+)?([/?#].*)?\$'),
        action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
      ));
    }
    return out;
  }

  static bool isBlockedHost(String host) {
    var h = host.toLowerCase();
    while (h.contains('.')) {
      if (_allow.contains(h)) return false;
      if (_hosts.contains(h)) return true;
      h = h.substring(h.indexOf('.') + 1);
    }
    return false;
  }

  /// JS untuk menyembunyikan elemen iklan (aturan tampilan) di halaman [host].
  static String cosmeticJs(String host) {
    final sels = <String>[..._baseSelectors, ..._generic];
    var h = host.toLowerCase();
    while (h.contains('.')) {
      final s = _per[h];
      if (s != null) sels.addAll(s);
      h = h.substring(h.indexOf('.') + 1);
    }
    return '(function(){try{if(document.getElementById("lanfa-ads"))return;'
        'var s=document.createElement("style");s.id="lanfa-ads";'
        '(document.head||document.documentElement).appendChild(s);'
        'var a=${jsonEncode(sels)};var sh=s.sheet;if(!sh)return;'
        'for(var i=0;i<a.length;i++){try{sh.insertRule(a[i]+"{display:none!important}",sh.cssRules.length)}catch(e){}}'
        '}catch(e){}})();';
  }
}
