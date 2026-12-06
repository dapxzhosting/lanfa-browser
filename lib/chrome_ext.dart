import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';
import 'extensions.dart';

/// Shim `chrome.*` / `browser.*` minimal untuk content script.
const _chromeShim = r"""window.__lanfaChrome=window.__lanfaChrome||function(id,manifest,msgs){
var P='__lx_'+id+'_';
function ls(){try{return window.localStorage;}catch(e){return null;}}
function mkArea(name){
 function read(){var s=ls();if(!s)return {};try{return JSON.parse(s.getItem(P+name)||'{}');}catch(e){return {};}}
 function write(o){var s=ls();if(s){try{s.setItem(P+name,JSON.stringify(o));}catch(e){}}}
 function wrap(fn){return function(){var a=[].slice.call(arguments);var cb=typeof a[a.length-1]==='function'?a.pop():null;var r=fn.apply(null,a);if(cb){setTimeout(function(){cb(r);},0);return undefined;}return Promise.resolve(r);};}
 return {
  get:wrap(function(keys){var o=read();if(keys==null)return o;var out={};if(typeof keys==='string')keys=[keys];if(Array.isArray(keys)){keys.forEach(function(k){if(k in o)out[k]=o[k];});}else{for(var k in keys){out[k]=(k in o)?o[k]:keys[k];}}return out;}),
  set:wrap(function(items){var o=read();for(var k in items){o[k]=items[k];}write(o);}),
  remove:wrap(function(keys){var o=read();[].concat(keys).forEach(function(k){delete o[k];});write(o);}),
  clear:wrap(function(){write({});}),
  getBytesInUse:wrap(function(){return 0;}),
  setAccessLevel:wrap(function(){})
 };
}
function ev(){var l=[];return {addListener:function(f){l.push(f);},removeListener:function(f){var i=l.indexOf(f);if(i>=0)l.splice(i,1);},hasListener:function(f){return l.indexOf(f)>=0;}};}
var runtime={
 id:id,
 getManifest:function(){return manifest;},
 getURL:function(p){return 'about:blank#'+id+'/'+String(p).replace(/^\//,'');},
 sendMessage:function(){var a=[].slice.call(arguments);var cb=typeof a[a.length-1]==='function'?a.pop():null;if(cb){setTimeout(function(){cb(undefined);},0);return undefined;}return Promise.resolve(undefined);},
 onMessage:ev(),onInstalled:ev(),onStartup:ev(),onConnect:ev(),
 connect:function(){return {postMessage:function(){},onMessage:ev(),onDisconnect:ev(),disconnect:function(){}};},
 getPlatformInfo:function(cb){var r={os:'android',arch:'arm64'};if(cb){cb(r);return;}return Promise.resolve(r);},
 openOptionsPage:function(){},
 lastError:undefined
};
return {
 runtime:runtime,
 extension:{getURL:runtime.getURL,inIncognitoContext:false,getBackgroundPage:function(){return null;}},
 storage:{local:mkArea('local'),sync:mkArea('sync'),session:mkArea('session'),managed:mkArea('managed'),onChanged:ev()},
 i18n:{getMessage:function(n,subs){var m=msgs[n];if(!m){var lk=String(n).toLowerCase();for(var k in msgs){if(k.toLowerCase()===lk){m=msgs[k];break;}}}if(!m)return '';var s=m.message||'';if(subs!=null){[].concat(subs).forEach(function(v,i){s=s.split('$'+(i+1)).join(v);});}return s;},getUILanguage:function(){return navigator.language;}},
 tabs:{query:function(q,cb){var r=[{id:1,url:location.href,title:document.title,active:true}];if(cb){cb(r);return;}return Promise.resolve(r);},sendMessage:function(){}},
 alarms:{create:function(){},clear:function(){},onAlarm:ev()},
 action:{},browserAction:{},
 permissions:{contains:function(p,cb){if(cb){cb(true);return;}return Promise.resolve(true);},request:function(p,cb){if(cb){cb(true);return;}return Promise.resolve(true);}}
};
};
""";

class ContentGroup {
  final List<String> matches;
  final List<String> excludes;
  final List<String> js;
  final List<String> css;
  ContentGroup(this.matches, this.excludes, this.js, this.css);

  bool matchesUrl(String url) =>
      matches.any((p) => ExtStore.matchPattern(p, url)) &&
      !excludes.any((p) => ExtStore.matchPattern(p, url));

  Map<String, dynamic> toJson() => {'m': matches, 'x': excludes, 'js': js, 'css': css};

  static List<String> _l(dynamic v) =>
      ((v ?? []) as List).map((e) => e.toString()).toList();

  factory ContentGroup.fromJson(Map<String, dynamic> j) =>
      ContentGroup(_l(j['m']), _l(j['x']), _l(j['js']), _l(j['css']));
}

class ChromeExt {
  final String id;
  final String name;
  final String version;
  final String description;
  bool enabled;
  final Map<String, dynamic> manifest; // versi ringkas untuk chrome.runtime.getManifest()
  final List<ContentGroup> groups;
  final Map<String, dynamic> msgs;
  final List<String> warnings;
  final Uint8List? icon;

  ChromeExt({
    required this.id,
    required this.name,
    required this.version,
    required this.description,
    required this.manifest,
    required this.groups,
    required this.msgs,
    required this.warnings,
    this.icon,
    this.enabled = true,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'description': description,
        'enabled': enabled,
        'manifest': manifest,
        'groups': groups.map((g) => g.toJson()).toList(),
        'msgs': msgs,
        'warnings': warnings,
        'icon': icon == null ? null : base64Encode(icon!),
      };

  factory ChromeExt.fromJson(Map<String, dynamic> j) => ChromeExt(
        id: j['id'] as String,
        name: (j['name'] ?? '') as String,
        version: (j['version'] ?? '') as String,
        description: (j['description'] ?? '') as String,
        enabled: (j['enabled'] ?? true) as bool,
        manifest: Map<String, dynamic>.from((j['manifest'] ?? {}) as Map),
        groups: ((j['groups'] ?? []) as List)
            .map((e) => ContentGroup.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        msgs: Map<String, dynamic>.from((j['msgs'] ?? {}) as Map),
        warnings: ((j['warnings'] ?? []) as List).map((e) => e.toString()).toList(),
        icon: j['icon'] == null ? null : base64Decode(j['icon'] as String),
      );
}

class ChromeExtStore {
  static final List<ChromeExt> _all = [];
  static List<ChromeExt> get all => List.unmodifiable(_all);

  static Future<Directory> _root() async {
    final b = await getApplicationSupportDirectory();
    return Directory('${b.path}/chrome_ext');
  }

  static Future<void> init() async {
    try {
      final d = await _root();
      if (!d.existsSync()) return;
      for (final e in d.listSync()) {
        if (e is! Directory) continue;
        final f = File('${e.path}/meta.json');
        if (!f.existsSync()) continue;
        try {
          _all.add(ChromeExt.fromJson(
              Map<String, dynamic>.from(jsonDecode(f.readAsStringSync()) as Map)));
        } catch (_) {}
      }
    } catch (_) {}
  }

  static bool isInstalled(String id) => _all.any((e) => e.id == id);

  static Future<void> _save(ChromeExt e) async {
    final r = await _root();
    final d = Directory('${r.path}/${e.id}');
    await d.create(recursive: true);
    await File('${d.path}/meta.json').writeAsString(jsonEncode(e.toJson()));
  }

  static Future<void> setEnabled(ChromeExt e, bool v) async {
    e.enabled = v;
    await _save(e);
  }

  static Future<void> remove(ChromeExt e) async {
    _all.removeWhere((x) => x.id == e.id);
    final r = await _root();
    final d = Directory('${r.path}/${e.id}');
    if (await d.exists()) await d.delete(recursive: true);
  }

  // ---- ID dari URL Chrome Web Store ----
  static String? idFrom(String input) {
    final t = input.trim();
    if (RegExp(r'^[a-p]{32}$').hasMatch(t)) return t;
    if (t.contains('chromewebstore') || t.contains('chrome.google.com/webstore')) {
      final m = RegExp(r'/([a-p]{32})(?:[/?#]|$)').firstMatch(t);
      return m?.group(1);
    }
    return null;
  }

  // ---- Unduh & pasang ----
  static Future<List<int>> download(String id) async {
    final u = Uri.parse(
        'https://clients2.google.com/service/update2/crx?response=redirect&os=android&arch=arm64&os_arch=arm64&nacl_arch=arm&prod=chromecrx&prodchannel=&prodversion=124.0.0.0&lang=en-US&acceptformat=crx2,crx3&x=id%3D$id%26installsource%3Dondemand%26uc');
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await c.getUrl(u);
      req.followRedirects = true;
      req.maxRedirects = 8;
      final res = await req.close();
      if (res.statusCode != 200) {
        throw 'Tidak bisa mengunduh (HTTP ${res.statusCode}). Pastikan ID benar dan ekstensi tersedia.';
      }
      final bytes = <int>[];
      await for (final chunk in res) {
        bytes.addAll(chunk);
        if (bytes.length > 40 * 1024 * 1024) throw 'Ekstensi terlalu besar (maks 40 MB)';
      }
      if (bytes.length < 200) throw 'Ekstensi tidak ditemukan';
      return bytes;
    } finally {
      c.close();
    }
  }

  static int _u32(List<int> b, int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

  static List<int> _zipBytes(List<int> b) {
    if (b.length > 16 && b[0] == 0x43 && b[1] == 0x72 && b[2] == 0x32 && b[3] == 0x34) {
      final ver = _u32(b, 4);
      if (ver == 3) return b.sublist(12 + _u32(b, 8));
      if (ver == 2) return b.sublist(16 + _u32(b, 8) + _u32(b, 12));
      throw 'Versi CRX tidak dikenal ($ver)';
    }
    return b; // mungkin zip biasa
  }

  static String _norm(String p) {
    var s = p.replaceAll('\\', '/');
    while (s.startsWith('./')) {
      s = s.substring(2);
    }
    if (s.startsWith('/')) s = s.substring(1);
    return s;
  }

  static String _text(List<int> b) {
    var t = utf8.decode(b, allowMalformed: true);
    if (t.startsWith('\uFEFF')) t = t.substring(1);
    return t;
  }

  static Map<String, dynamic> _loadMsgs(Map<String, List<int>> files, Map manifest) {
    final loc = (manifest['default_locale'] ?? 'en').toString();
    for (final l in [loc, 'en', 'en_US']) {
      final f = files['_locales/$l/messages.json'];
      if (f == null) continue;
      try {
        return Map<String, dynamic>.from(jsonDecode(_text(f)) as Map);
      } catch (_) {}
    }
    return {};
  }

  static String _loc(String s, Map<String, dynamic> msgs) {
    final m = RegExp(r'^__MSG_(.+)__$').firstMatch(s);
    if (m == null) return s;
    final key = m.group(1)!.toLowerCase();
    for (final e in msgs.entries) {
      if (e.key.toLowerCase() == key && e.value is Map && e.value['message'] is String) {
        return e.value['message'] as String;
      }
    }
    return s;
  }

  static Future<ChromeExt> installFromStore(String id) async {
    final crx = await download(id);
    return installFromBytes(crx, id);
  }

  static Future<ChromeExt> installFromBytes(List<int> crx, String id) async {
    final Archive arc;
    try {
      arc = ZipDecoder().decodeBytes(_zipBytes(crx));
    } catch (e) {
      throw 'File ekstensi tidak valid: $e';
    }
    final files = <String, List<int>>{};
    for (final f in arc.files) {
      if (f.isFile) files[f.name.replaceAll('\\', '/')] = f.content as List<int>;
    }
    final mfBytes = files['manifest.json'];
    if (mfBytes == null) throw 'manifest.json tidak ditemukan';
    final Map<String, dynamic> mf;
    try {
      mf = Map<String, dynamic>.from(jsonDecode(_text(mfBytes)) as Map);
    } catch (_) {
      throw 'manifest.json tidak bisa dibaca';
    }

    final msgs = _loadMsgs(files, mf);
    final name = _loc((mf['name'] ?? id).toString(), msgs);
    final desc = _loc((mf['description'] ?? '').toString(), msgs);
    final version = (mf['version'] ?? '').toString();

    final groups = <ContentGroup>[];
    for (final cs in ((mf['content_scripts'] ?? []) as List)) {
      final m = Map<String, dynamic>.from(cs as Map);
      List<String> strs(dynamic v) => ((v ?? []) as List).map((e) => e.toString()).toList();
      final js = <String>[];
      for (final f in strs(m['js'])) {
        final b = files[_norm(f)];
        if (b != null) js.add(_text(b));
      }
      final css = <String>[];
      for (final f in strs(m['css'])) {
        final b = files[_norm(f)];
        if (b != null) css.add(_text(b));
      }
      final matches = strs(m['matches']);
      if (matches.isEmpty || (js.isEmpty && css.isEmpty)) continue;
      groups.add(ContentGroup(matches, strs(m['exclude_matches']), js, css));
    }

    final warnings = <String>[];
    if (mf['background'] != null) {
      warnings.add('Background script / service worker tidak didukung.');
    }
    if (mf['action'] != null || mf['browser_action'] != null || mf['page_action'] != null) {
      warnings.add('Popup ekstensi tidak didukung.');
    }
    if (mf['options_page'] != null || mf['options_ui'] != null) {
      warnings.add('Halaman opsi tidak didukung.');
    }
    final perms = [...((mf['permissions'] ?? []) as List), ...((mf['host_permissions'] ?? []) as List)]
        .map((e) => e.toString())
        .toList();
    if (perms.any((p) => p.startsWith('webRequest') || p.startsWith('declarativeNetRequest'))) {
      warnings.add('Pemblokiran/pengubahan request jaringan tidak didukung (mis. adblock).');
    }
    if (groups.isEmpty) {
      warnings.add('Tidak ada content script, jadi ekstensi ini tidak akan mengubah halaman apa pun di Lanfa.');
    }

    Uint8List? icon;
    final icons = mf['icons'];
    if (icons is Map && icons.isNotEmpty) {
      final keys = icons.keys.map((e) => int.tryParse(e.toString()) ?? 0).toList()..sort();
      final path = icons[keys.last.toString()] ?? icons.values.last;
      final b = files[_norm(path.toString())];
      if (b != null && b.length < 300000) icon = Uint8List.fromList(b);
    }

    final ext = ChromeExt(
      id: id,
      name: name,
      version: version,
      description: desc,
      manifest: {
        'name': name,
        'version': version,
        'manifest_version': mf['manifest_version'],
        'description': desc,
        'permissions': perms,
      },
      groups: groups,
      msgs: msgs,
      warnings: warnings,
      icon: icon,
    );

    _all.removeWhere((e) => e.id == id);
    _all.add(ext);
    await _save(ext);
    return ext;
  }

  // ---- Injeksi: satu potongan per grup content script ----
  static List<String> injections(String url) {
    final out = <String>[];
    for (final e in _all) {
      if (!e.enabled) continue;
      for (final g in e.groups) {
        if (!g.matchesUrl(url)) continue;
        final b = StringBuffer(_chromeShim)..write(ExtStore.shim);
        b.write(
            '(function(){var chrome=window.__lanfaChrome(${jsonEncode(e.id)},${jsonEncode(e.manifest)},${jsonEncode(e.msgs)});var browser=chrome;try{\n');
        for (final c in g.css) {
          b.write('GM_addStyle(${jsonEncode(c)});\n');
        }
        for (final j in g.js) {
          b.write(j);
          b.write('\n;\n');
        }
        b.write(
            '}catch(err){console.error("[Ekstensi Chrome: " + ${jsonEncode(e.name)} + "]", err);}})();\n');
        out.add(b.toString());
      }
    }
    return out;
  }
}
