// Privasi & keamanan (v1.10): pengelola kata sandi, izin & pengaturan per situs,
// HTTPS-only, peringatan situs berbahaya, statistik pelacak.
// Logika/data ada di file ini; tampilan ada di security_ui.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'applock.dart';
import 'store.dart';
import 'log.dart';

// =====================================================================
// Preferensi keamanan
// =====================================================================
class SecPrefs {
  static bool _b(String k, bool d) {
    final v = Store.getRaw(k);
    return v == null ? d : v == '1';
  }

  static void _set(String k, bool v) => Store.putRaw(k, v ? '1' : '0');

  /// Upgrade http -> https otomatis; peringatan kalau situs tidak mendukung HTTPS.
  static bool get httpsOnly => _b('sec_https', false);
  static void setHttpsOnly(bool v) => _set('sec_https', v);

  /// Peringatan untuk situs berbahaya (daftar URLhaus + pemeriksaan URL).
  static bool get safeBrowse => _b('sec_safe', true);
  static void setSafeBrowse(bool v) => _set('sec_safe', v);

  /// Tawarkan menyimpan kata sandi setelah login.
  static bool get offerSave => _b('sec_offer', true);
  static void setOfferSave(bool v) => _set('sec_offer', v);

  /// Minta sidik jari/wajah/PIN sebelum mengisi atau melihat kata sandi.
  static bool get pwLock => _b('sec_pwlock', true);
  static void setPwLock(bool v) => _set('sec_pwlock', v);

  /// Total domain pelacak/iklan yang diblokir (kumulatif, tanpa menyimpan situs).
  static int get trackerTotal => int.tryParse(Store.getRaw('sec_trk_total') ?? '') ?? 0;
  static void addTrackers(int n) {
    if (n > 0) Store.putRaw('sec_trk_total', '${trackerTotal + n}');
  }

  static void resetTrackers() => Store.putRaw('sec_trk_total', '0');
}

// =====================================================================
// Pengaturan per situs (tema, mode desktop, ukuran teks, izin)
// =====================================================================
class SiteCfg {
  int? dark; // null = ikuti default, 0 = mati, 1 = hidup
  int? desktop; // sama
  int? text; // persen, null = ikuti default
  int cam; // 0 = tanya, 1 = izinkan, 2 = blokir
  int mic;
  int loc;
  SiteCfg({this.dark, this.desktop, this.text, this.cam = 0, this.mic = 0, this.loc = 0});

  bool get isDefault =>
      dark == null && desktop == null && text == null && cam == 0 && mic == 0 && loc == 0;

  SiteCfg copy() =>
      SiteCfg(dark: dark, desktop: desktop, text: text, cam: cam, mic: mic, loc: loc);

  Map<String, dynamic> toJson() => {
        if (dark != null) 'd': dark,
        if (desktop != null) 'k': desktop,
        if (text != null) 't': text,
        if (cam != 0) 'c': cam,
        if (mic != 0) 'm': mic,
        if (loc != 0) 'l': loc,
      };

  factory SiteCfg.fromJson(Map<String, dynamic> j) => SiteCfg(
        dark: (j['d'] as num?)?.toInt(),
        desktop: (j['k'] as num?)?.toInt(),
        text: (j['t'] as num?)?.toInt(),
        cam: (j['c'] as num?)?.toInt() ?? 0,
        mic: (j['m'] as num?)?.toInt() ?? 0,
        loc: (j['l'] as num?)?.toInt() ?? 0,
      );

  String get summary {
    final p = <String>[];
    if (dark != null) p.add(dark == 1 ? 'Web gelap' : 'Tanpa web gelap');
    if (desktop != null) p.add(desktop == 1 ? 'Desktop' : 'Seluler');
    if (text != null) p.add('Teks $text%');
    String perm(String n, int v) => v == 1 ? '$n diizinkan' : '$n diblokir';
    if (cam != 0) p.add(perm('Kamera', cam));
    if (mic != 0) p.add(perm('Mikrofon', mic));
    if (loc != 0) p.add(perm('Lokasi', loc));
    return p.join(' • ');
  }
}

class SitePrefs {
  static Map<String, SiteCfg>? _m;

  static Map<String, SiteCfg> get _all {
    final cur = _m;
    if (cur != null) return cur;
    final out = <String, SiteCfg>{};
    try {
      final raw = jsonDecode(Store.getRaw('site_prefs') ?? '{}') as Map;
      raw.forEach((k, v) {
        out[k as String] = SiteCfg.fromJson(Map<String, dynamic>.from(v as Map));
      });
    } catch (e, s) { logErr(e, s); }
    _m = out;
    return out;
  }

  /// Salinan pengaturan situs (aman diubah lalu disimpan lewat [save]).
  static SiteCfg get(String host) => (_all[host] ?? SiteCfg()).copy();

  static void save(String host, SiteCfg c) {
    if (host.isEmpty) return;
    if (c.isDefault) {
      _all.remove(host);
    } else {
      _all[host] = c;
    }
    Store.putRaw('site_prefs', jsonEncode(_all.map((k, v) => MapEntry(k, v.toJson()))));
  }

  static void remove(String host) => save(host, SiteCfg());

  static List<MapEntry<String, SiteCfg>> get entries {
    final l = _all.entries.toList();
    l.sort((a, b) => a.key.compareTo(b.key));
    return l;
  }

  static bool? dark(String host) {
    final v = _all[host]?.dark;
    return v == null ? null : v == 1;
  }

  static bool? desktop(String host) {
    final v = _all[host]?.desktop;
    return v == null ? null : v == 1;
  }

  static int? text(String host) => _all[host]?.text;
}

// =====================================================================
// Pengelola kata sandi (disimpan terenkripsi di Android Keystore)
// =====================================================================
class Cred {
  String host;
  String user;
  String pass;
  int time;
  Cred(this.host, this.user, this.pass, {int? time})
      : time = time ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {'h': host, 'u': user, 'p': pass, 't': time};

  factory Cred.fromJson(Map<String, dynamic> j) => Cred(
        (j['h'] ?? '') as String,
        (j['u'] ?? '') as String,
        (j['p'] ?? '') as String,
        time: (j['t'] as num?)?.toInt(),
      );
}

enum PwCompare { fresh, update, same }

class PasswordStore {
  static const _s = FlutterSecureStorage();
  static const _key = 'lanfa_creds_v1';
  static List<Cred>? _c;
  static DateTime? _unlockedAt;

  /// null = penyimpanan aman tidak bisa dibaca (jangan menimpa isinya).
  static Future<List<Cred>?> _ensure() async {
    final cur = _c;
    if (cur != null) return cur;
    try {
      final raw = await _s.read(key: _key);
      final list = <Cred>[];
      if (raw != null && raw.isNotEmpty) {
        for (final e in jsonDecode(raw) as List) {
          list.add(Cred.fromJson(Map<String, dynamic>.from(e as Map)));
        }
      }
      _c = list;
      return list;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _persist() async {
    final cur = _c;
    if (cur == null) return false;
    try {
      await _s.write(key: _key, value: jsonEncode(cur.map((c) => c.toJson()).toList()));
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<List<Cred>> all() async {
    final l = await _ensure();
    final out = [...?l];
    out.sort((a, b) {
      final h = a.host.compareTo(b.host);
      return h != 0 ? h : a.user.compareTo(b.user);
    });
    return out;
  }

  static Future<List<Cred>> forHost(String host) async {
    final l = await _ensure() ?? const <Cred>[];
    final out = l.where((c) => c.host == host).toList();
    out.sort((a, b) => b.time.compareTo(a.time));
    return out;
  }

  static Future<PwCompare> compare(String host, String user, String pass) async {
    final l = await _ensure() ?? const <Cred>[];
    for (final c in l) {
      if (c.host == host && c.user == user) {
        return c.pass == pass ? PwCompare.same : PwCompare.update;
      }
    }
    return PwCompare.fresh;
  }

  static Future<bool> save(String host, String user, String pass) async {
    final l = await _ensure();
    if (l == null) return false;
    final i = l.indexWhere((c) => c.host == host && c.user == user);
    if (i >= 0) {
      l[i].pass = pass;
      l[i].time = DateTime.now().millisecondsSinceEpoch;
    } else {
      l.add(Cred(host, user, pass));
    }
    return _persist();
  }

  static Future<bool> replace(Cred old, String host, String user, String pass) async {
    final l = await _ensure();
    if (l == null) return false;
    old.host = host;
    old.user = user;
    old.pass = pass;
    old.time = DateTime.now().millisecondsSinceEpoch;
    return _persist();
  }

  static Future<bool> delete(Cred c) async {
    final l = await _ensure();
    if (l == null) return false;
    l.remove(c);
    return _persist();
  }

  /// Minta sidik jari/wajah/PIN (berlaku 2 menit setelah berhasil).
  static Future<bool> unlock(String reason) async {
    if (!SecPrefs.pwLock) return true;
    if (!await AppLock.supported()) return true;
    final t = _unlockedAt;
    if (t != null && DateTime.now().difference(t).inMinutes < 2) return true;
    final ok = await AppLock.authenticate(reason);
    if (ok) _unlockedAt = DateTime.now();
    return ok;
  }

  static void lockNow() => _unlockedAt = null;

  // Situs yang pengguna minta "jangan pernah simpan".
  static List<String> get neverList {
    try {
      return (jsonDecode(Store.getRaw('sec_never') ?? '[]') as List).cast<String>();
    } catch (_) {
      return [];
    }
  }

  static Future<bool> isNever(String host) async => neverList.contains(host);

  static void addNever(String host) {
    final l = neverList;
    if (!l.contains(host)) l.add(host);
    Store.putRaw('sec_never', jsonEncode(l));
  }

  static void clearNever() => Store.putRaw('sec_never', '[]');
}

// =====================================================================
// Peringatan & HTTPS-only
// =====================================================================
class SecWarn {
  final String kind; // malware | phish | cert | http
  final String url;
  final String title;
  final String detail;
  const SecWarn(this.kind, this.url, this.title, this.detail);
}

class SecGuard {
  static Set<String> _bad = {};
  static DateTime? updated;
  static String? _dir;
  static const maxAge = Duration(days: 3);

  /// Pengecualian yang dipilih pengguna (hanya selama app berjalan).
  static final Set<String> allowed = {};
  static final Set<String> sslAllowed = {};
  static final Set<String> httpAllowed = {};

  static final ValueNotifier<bool> busy = ValueNotifier(false);
  static int get count => _bad.length;

  // URLhaus menyertakan sebagian subdomain layanan besar (mis. host unduhan
  // file). Domain populer di bawah tidak pernah ditandai agar tidak salah blokir.
  static const _safeSuffix = <String>[
    'google.com', 'googleusercontent.com', 'googleapis.com', 'gstatic.com',
    'github.com', 'githubusercontent.com', 'github.io', 'gitlab.com',
    'dropbox.com', 'mediafire.com', 'mega.nz', 'onedrive.live.com', 'sharepoint.com',
    'microsoft.com', 'apple.com', 'amazonaws.com', 'cloudfront.net',
    'discord.com', 'discordapp.com', 'telegram.org', 't.me', 'whatsapp.com',
    'firebaseapp.com', 'web.app', 'vercel.app', 'netlify.app', 'railway.app',
    'pages.dev', 'workers.dev', 'wikipedia.org', 'youtube.com', 'facebook.com',
    'instagram.com', 'tiktok.com', 'twitter.com', 'x.com',
  ];

  static const _sources = <String>[
    'https://urlhaus.abuse.ch/downloads/hostfile/',
    'https://cdn.jsdelivr.net/gh/curbengh/urlhaus-filter/urlhaus-filter-hosts-online.txt',
  ];

  static File? get _file => _dir == null ? null : File('$_dir/safebrowse_hosts.txt');

  static Future<void> init() async {
    try {
      _dir = (await getApplicationSupportDirectory()).path;
      final f = _file;
      if (f != null && f.existsSync()) {
        _bad = _parse(await f.readAsString());
        updated = f.lastModifiedSync();
      }
      if (SecPrefs.safeBrowse &&
          (updated == null || DateTime.now().difference(updated!) > maxAge)) {
        unawaited(update());
      }
    } catch (e, s) { logErr(e, s); }
  }

  static Future<bool> update() async {
    if (busy.value) return false;
    busy.value = true;
    try {
      for (final src in _sources) {
        try {
          final body = await _fetch(src);
          final set = _parse(body);
          if (set.length < 50) continue; // tampak rusak / kosong
          _bad = set;
          final f = _file;
          if (f != null) {
            await f.writeAsString(set.join('\n'));
            updated = DateTime.now();
          }
          return true;
        } catch (e, s) { logErr(e, s); }
      }
      return false;
    } finally {
      busy.value = false;
    }
  }

  static Future<String> _fetch(String url) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await c.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', 'LanfaBrowser');
      final res = await req.close().timeout(const Duration(seconds: 40));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final bytes = <int>[];
      await for (final chunk in res) {
        bytes.addAll(chunk);
        if (bytes.length > 16 * 1024 * 1024) throw const HttpException('terlalu besar');
      }
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      c.close(force: true);
    }
  }

  static Set<String> _parse(String body) {
    final out = <String>{};
    for (final raw in const LineSplitter().convert(body)) {
      final l = raw.trim();
      if (l.isEmpty || l.startsWith('#')) continue;
      final parts = l.split(RegExp(r'\s+'));
      var h = (parts.length >= 2 ? parts[1] : parts[0]).toLowerCase();
      if (h == 'localhost' || !h.contains('.')) continue;
      if (h.startsWith('www.')) h = h.substring(4);
      out.add(h);
    }
    return out;
  }

  static bool _inSafe(String host) {
    for (final s in _safeSuffix) {
      if (host == s || host.endsWith('.$s')) return true;
    }
    return false;
  }

  static bool isLocalHost(String h) {
    if (h == 'localhost' ||
        h.endsWith('.local') ||
        h.endsWith('.lan') ||
        h.endsWith('.internal') ||
        h.endsWith('.home.arpa') ||
        !h.contains('.') ||
        h.contains(':')) {
      return true;
    }
    final p = h.split('.');
    if (p.length == 4 && p.every((x) => int.tryParse(x) != null)) {
      final a = int.parse(p[0]);
      final b = int.parse(p[1]);
      if (a == 10 || a == 127 || (a == 169 && b == 254) || (a == 192 && b == 168)) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
    }
    return false;
  }

  /// Periksa URL tujuan. null = aman (atau pengecekan dimatikan).
  static SecWarn? check(String url) {
    if (!SecPrefs.safeBrowse) return null;
    final u = Uri.tryParse(url);
    if (u == null || (u.scheme != 'http' && u.scheme != 'https')) return null;
    final host = u.host.toLowerCase();
    if (host.isEmpty || allowed.contains(host)) return null;

    // Trik "https://google.com@situs-asli.com": bagian sebelum @ menyamar sebagai domain.
    final info = u.userInfo;
    if (info.isNotEmpty) {
      final name = info.split(':').first;
      if (name.contains('.')) {
        return SecWarn(
          'phish',
          url,
          'Alamat ini menyamar',
          'Alamat memuat "$name@" di depan nama situs, sehingga tujuan sebenarnya adalah $host, '
              'bukan $name. Ini trik yang sering dipakai penipuan (phishing).',
        );
      }
    }

    if (_inSafe(host) || isLocalHost(host)) return null;
    final h = host.startsWith('www.') ? host.substring(4) : host;
    if (_bad.contains(h) || _bad.contains(host)) {
      return SecWarn(
        'malware',
        url,
        'Situs berbahaya terdeteksi',
        '$host tercantum di daftar situs penyebar malware (URLhaus, abuse.ch). '
            'Membukanya bisa menginfeksi perangkatmu. Daftar ini tidak mencakup semua situs berbahaya.',
      );
    }
    return null;
  }

  /// Jika HTTPS-only aktif dan [url] berupa http biasa, kembalikan versi https-nya.
  static String? upgrade(String url) {
    if (!SecPrefs.httpsOnly) return null;
    final u = Uri.tryParse(url);
    if (u == null || u.scheme != 'http') return null;
    final host = u.host.toLowerCase();
    if (host.isEmpty || httpAllowed.contains(host) || isLocalHost(host) || u.hasPort) {
      return null;
    }
    return u.replace(scheme: 'https').toString();
  }
}

// =====================================================================
// JavaScript yang disuntikkan
// =====================================================================

/// Mengumpulkan host pihak ketiga yang diminta halaman (untuk statistik pelacak).
const String kStatJs = r'''(function(){
if(window.__lanfaStat)return;
var S=window.__lanfaStat={h:{}};
var me=location.hostname;
function add(u){try{var x=new URL(u,location.href);if(x.protocol!=='http:'&&x.protocol!=='https:')return;var h=x.hostname;if(!h||h===me)return;S.h[h]=1;}catch(e){}}
try{new PerformanceObserver(function(l){l.getEntries().forEach(function(e){add(e.name);});}).observe({type:'resource',buffered:true});}catch(e){}
try{
var tags={SCRIPT:1,IMG:1,IFRAME:1,LINK:1,VIDEO:1,SOURCE:1,AUDIO:1,EMBED:1};
function scan(n){if(n.nodeType!==1)return;if(tags[n.tagName]){var u=n.src||n.href;if(u)add(u);}
if(n.querySelectorAll){var a=n.querySelectorAll('script[src],img[src],iframe[src],link[href],video[src],source[src]');for(var i=0;i<a.length;i++){add(a[i].src||a[i].href);}}}
new MutationObserver(function(ms){ms.forEach(function(m){m.addedNodes.forEach(scan);});}).observe(document,{childList:true,subtree:true});
}catch(e){}
})();''';

/// Menangkap login (submit / klik tombol / Enter) dan mendeteksi form kata sandi.
const String kPwJs = r'''(function(){
if(window.__lanfaPw)return;window.__lanfaPw=1;
var tries=0;
function call(o){var f=window.flutter_inappwebview;if(f&&f.callHandler){try{f.callHandler('LanfaPw',o);}catch(e){}return;}if(tries++<20)setTimeout(function(){call(o);},250);}
function vis(e){var r=e.getBoundingClientRect(),s=getComputedStyle(e);return r.width>0&&r.height>0&&s.visibility!=='hidden'&&s.display!=='none';}
function pws(root){return [].filter.call((root||document).querySelectorAll('input[type=password]'),vis);}
function userOf(pw){var scope=pw.form||document;var all=[].slice.call(scope.querySelectorAll('input'));var i=all.indexOf(pw);for(var j=i-1;j>=0;j--){var e=all[j],t=(e.type||'text').toLowerCase();if((t==='text'||t==='email'||t==='tel')&&vis(e))return e;}return null;}
var last='';
function report(root){var f=pws(root).filter(function(e){return e.value;});if(!f.length)return;var pick=f.length>=3?f[1]:f[0];var u=userOf(pick);var key=(u?u.value:'')+'\u0001'+pick.value;if(key===last)return;last=key;call({t:'save',u:u?u.value:'',p:pick.value});}
document.addEventListener('submit',function(e){report(e.target);},true);
document.addEventListener('click',function(e){var b=e.target&&e.target.closest?e.target.closest('button,input[type=submit],input[type=button],[role=button],a'):null;if(!b)return;var f=b.form||document;setTimeout(function(){report(f);},0);},true);
document.addEventListener('keydown',function(e){if(e.key==='Enter'&&e.target&&e.target.type==='password')report(e.target.form||document);},true);
var seen=false,tm=null;
function check(){var has=pws().length>0;if(has&&!seen)call({t:'seen'});seen=has;}
check();
try{new MutationObserver(function(){clearTimeout(tm);tm=setTimeout(check,400);}).observe(document.documentElement,{childList:true,subtree:true});}catch(e){}
})();''';

const String kHasPwJs =
    r'''(function(){var a=document.querySelectorAll("input[type=password]");for(var i=0;i<a.length;i++){var r=a[i].getBoundingClientRect();if(r.width>0&&r.height>0)return "true";}return "false";})()''';

const String _fillBody = r'''
if(location.protocol!=='https:'||location.hostname.replace(/^www\./,'')!==h)return 'host';
function vis(e){var r=e.getBoundingClientRect(),s=getComputedStyle(e);return r.width>0&&r.height>0&&s.visibility!=='hidden'&&s.display!=='none';}
function set(el,v){var pr=el.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype;var d=Object.getOwnPropertyDescriptor(pr,'value');if(d&&d.set)d.set.call(el,v);else el.value=v;el.dispatchEvent(new Event('input',{bubbles:true}));el.dispatchEvent(new Event('change',{bubbles:true}));}
var pws=[].filter.call(document.querySelectorAll('input[type=password]'),vis);
if(!pws.length)return 'nofield';
var pw=pws[0];var scope=pw.form||document;var all=[].slice.call(scope.querySelectorAll('input'));var i=all.indexOf(pw),us=null;
for(var j=i-1;j>=0;j--){var e=all[j],t=(e.type||'text').toLowerCase();if((t==='text'||t==='email'||t==='tel')&&vis(e)){us=e;break;}}
if(us&&u)set(us,u);
set(pw,p);
return 'ok';''';

String buildFillJs(String host, String user, String pass) =>
    '(function(h,u,p){$_fillBody})(${jsonEncode(host)},${jsonEncode(user)},${jsonEncode(pass)})';
