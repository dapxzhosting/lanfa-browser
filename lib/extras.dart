// Fitur tambahan (v1.0): pemblokir pop-up, penyembunyi banner cookie,
// buka tautan di aplikasi, tutup tab tidak aktif, pintasan beranda,
// serta cadangan & pemulihan data. Tampilannya ada di extras_ui.dart.
import 'dart:convert';
import 'browser_tab.dart';
import 'store.dart';
import 'log.dart';

// =====================================================================
// Preferensi
// =====================================================================
class ExtraPrefs {
  static bool _b(String k, bool d) {
    final v = Store.getRaw(k);
    return v == null ? d : v == '1';
  }

  static void _set(String k, bool v) => Store.putRaw(k, v ? '1' : '0');

  /// Blokir pop-up yang muncul tanpa ketukan pengguna.
  static bool get popupBlock => _b('x_popup', true);
  static void setPopupBlock(bool v) => _set('x_popup', v);

  /// Sembunyikan banner persetujuan cookie.
  static bool get cookieShield => _b('x_cookie', true);
  static void setCookieShield(bool v) => _set('x_cookie', v);

  /// Tutup tab yang tidak dibuka selama N hari (0 = mati). Dicek saat aplikasi dibuka.
  static int get autoCloseDays => int.tryParse(Store.getRaw('x_autoclose') ?? '') ?? 0;
  static void setAutoCloseDays(int v) => Store.putRaw('x_autoclose', '$v');

  /// Buka tautan aplikasi (YouTube, Instagram, dll): off | ask | always.
  static String get appLink {
    final v = Store.getRaw('x_applink');
    return (v == 'off' || v == 'always') ? v! : 'ask';
  }

  static void setAppLink(String v) => Store.putRaw('x_applink', v);
}

// =====================================================================
// Pemblokir pop-up
// =====================================================================
class PopupGuard {
  static Set<String>? _allow;

  static Set<String> get allowed {
    final cur = _allow;
    if (cur != null) return cur;
    final out = <String>{};
    try {
      final raw = jsonDecode(Store.getRaw('x_popup_allow') ?? '[]') as List;
      for (final e in raw) {
        out.add('$e');
      }
    } catch (e, s) {
      logErr(e, s);
    }
    _allow = out;
    return out;
  }

  static void _save() => Store.putRaw('x_popup_allow', jsonEncode(allowed.toList()..sort()));

  static void allowHost(String host) {
    if (host.isEmpty) return;
    allowed.add(host);
    _save();
  }

  static void removeHost(String host) {
    allowed.remove(host);
    _save();
  }

  /// true = pop-up ini harus diblokir. [gesture] == false berarti halaman
  /// membuka jendela sendiri tanpa ketukan pengguna (iklan, dll).
  static bool shouldBlock(String pageUrl, bool? gesture) {
    if (!ExtraPrefs.popupBlock) return false;
    if (gesture != false) return false;
    return !allowed.contains(hostOf(pageUrl));
  }
}

// =====================================================================
// Penyembunyi banner cookie
// =====================================================================
class CookieShield {
  static const _sel = <String>[
    '#onetrust-banner-sdk', '#onetrust-consent-sdk', '#CybotCookiebotDialog',
    '#CybotCookiebotDialogBodyUnderlay', '.cc-window', '.cc-banner',
    '#cookie-law-info-bar', '#cookieNotice', '#cookie-notice', '.cookie-notice',
    '.cookie-banner', '#cookie-banner', '.cookie-consent', '#cookie-consent',
    '#cookieconsent', '.cookieconsent', '.cookies-banner', '#gdpr-cookie-notice',
    '.gdpr-banner', '#gdpr-banner', '#truste-consent-track', '#didomi-host',
    '.didomi-popup-container', '#qc-cmp2-container', '.qc-cmp2-container',
    '#usercentrics-root', '.fc-consent-root', 'div[id^="sp_message_container"]',
    'iframe[id^="sp_message_iframe"]', '#cmpwrapper', '.osano-cm-window',
    '#hs-eu-cookie-confirmation', '.js-cookie-consent', '#cookiescript_injected',
    '.cookie-popup', '#cookiePopup', '[id*="cookie-banner" i]',
    '[class*="cookie-banner" i]', '[id*="cookie-consent" i]',
    '[class*="cookie-consent" i]', '[id*="cookie-notice" i]',
    '[class*="cookie-notice" i]', '[id*="gdpr-consent" i]',
  ];

  /// Hanya menyembunyikan (tidak menekan tombol apa pun), sehingga situs
  /// menganggap tidak ada persetujuan yang diberikan.
  static final String js = '''(function(){try{
var sel=${jsonEncode(_sel.map((s) => s.startsWith('[') ? '$s:not(html):not(body)' : s).join(','))};
if(!document.getElementById("lanfa-cookie")){
var st=document.createElement("style");st.id="lanfa-cookie";
st.textContent=sel+"{display:none!important}";
(document.head||document.documentElement).appendChild(st);}
var n=0;try{n=document.querySelectorAll(sel).length;}catch(e){}
if(n>0){[document.documentElement,document.body].forEach(function(el){
if(!el)return;var c=getComputedStyle(el);
if(c.overflow==="hidden"||c.overflowY==="hidden"){el.style.setProperty("overflow","auto","important");}});}
}catch(e){}})();''';
}

// =====================================================================
// Buka tautan di aplikasi
// =====================================================================
class AppLinks {
  static const _apps = <String, String>{
    'youtube.com': 'YouTube',
    'youtu.be': 'YouTube',
    'instagram.com': 'Instagram',
    'tiktok.com': 'TikTok',
    'twitter.com': 'X',
    'x.com': 'X',
    'facebook.com': 'Facebook',
    'fb.com': 'Facebook',
    'wa.me': 'WhatsApp',
    'api.whatsapp.com': 'WhatsApp',
    't.me': 'Telegram',
    'open.spotify.com': 'Spotify',
    'play.google.com': 'Play Store',
    'shopee.co.id': 'Shopee',
    'tokopedia.com': 'Tokopedia',
    'linkedin.com': 'LinkedIn',
    'reddit.com': 'Reddit',
  };

  /// Host yang ditolak pengguna pada sesi ini (tidak ditanya lagi).
  static final Set<String> declined = {};

  /// Nama aplikasi untuk host ini, atau null kalau bukan situs aplikasi yang dikenal.
  static String? match(String host) {
    final h = host.toLowerCase();
    if (h == 'web.whatsapp.com') return null;
    for (final e in _apps.entries) {
      if (h == e.key || h.endsWith('.${e.key}')) return e.value;
    }
    return null;
  }
}

// =====================================================================
// Ingatan tab (untuk menutup tab yang lama tidak dibuka)
// =====================================================================
class TabMemory {
  /// Simpan waktu terakhir dipakai, sejajar dengan daftar tab yang disimpan.
  static void save(List<BrowserTab> persisted) {
    Store.putRaw(
      'x_tab_last',
      jsonEncode(persisted.map((t) => t.lastUsed.millisecondsSinceEpoch).toList()),
    );
  }

  static List<int?> _load() {
    try {
      final raw = jsonDecode(Store.getRaw('x_tab_last') ?? '[]') as List;
      return raw.map((e) => (e as num?)?.toInt()).toList();
    } catch (e, s) {
      logErr(e, s);
      return [];
    }
  }

  /// Pulihkan lastUsed tiap tab hasil restore, lalu kembalikan indeks tab
  /// yang sudah melewati batas hari (tab aktif tidak pernah ikut).
  static List<int> restoreAndFindStale(List<BrowserTab> tabs, int current) {
    final last = _load();
    final days = ExtraPrefs.autoCloseDays;
    final limit = DateTime.now().subtract(Duration(days: days));
    final stale = <int>[];
    for (var i = 0; i < tabs.length; i++) {
      final ms = i < last.length ? last[i] : null;
      if (ms == null) continue;
      final t = DateTime.fromMillisecondsSinceEpoch(ms);
      tabs[i].lastUsed = t;
      if (days > 0 && i != current && t.isBefore(limit)) stale.add(i);
    }
    return stale;
  }
}

// =====================================================================
// Pintasan beranda
// =====================================================================
class DialItem {
  String name;
  String url;
  DialItem(this.name, this.url);
}

class SpeedDial {
  static List<DialItem> get items {
    try {
      final raw = jsonDecode(Store.getRaw('x_dial') ?? '[]') as List;
      return [
        for (final e in raw)
          if (e is Map && '${e['u'] ?? ''}'.isNotEmpty)
            DialItem('${e['n'] ?? ''}', '${e['u']}'),
      ];
    } catch (e, s) {
      logErr(e, s);
      return [];
    }
  }

  static void _save(List<DialItem> l) => Store.putRaw(
        'x_dial',
        jsonEncode([for (final d in l) {'n': d.name, 'u': d.url}]),
      );

  static String normalize(String input) {
    final t = input.trim();
    if (t.isEmpty) return '';
    return t.contains('://') ? t : 'https://$t';
  }

  static void add(String name, String url) {
    final u = normalize(url);
    if (u.isEmpty) return;
    final l = items..removeWhere((d) => d.url == u);
    l.add(DialItem(name.trim().isEmpty ? hostOf(u) : name.trim(), u));
    _save(l);
  }

  static void update(String oldUrl, String name, String url) {
    final u = normalize(url);
    if (u.isEmpty) return;
    final l = items;
    final i = l.indexWhere((d) => d.url == oldUrl);
    final item = DialItem(name.trim().isEmpty ? hostOf(u) : name.trim(), u);
    if (i < 0) {
      l.add(item);
    } else {
      l[i] = item;
    }
    _save(l);
  }

  static void remove(String url) => _save(items..removeWhere((d) => d.url == url));
}

// =====================================================================
// Cadangan & pemulihan
// =====================================================================
class Backup {
  static const _skip = <String>{
    'bookmarks', 'history', // ditangani terpisah
    'tabs', 'tabIndex', 'x_tab_last', 'daily_tabgroups', 'daily_closed', // sesi tab
    'dl_tasks', 'dlfolder', 'dlfoldername', 'offline_items', // spesifik perangkat
    'usbdebug', 'priv_hosts', 'priv_stats_v1',
  };

  /// Membuat JSON cadangan. Kata sandi tersimpan TIDAK ikut (ada di Keystore).
  static String build({bool bookmarks = true, bool history = true, bool settings = true}) {
    final prefs = Store.dumpPrefs()..removeWhere((k, _) => _skip.contains(k));
    final m = <String, dynamic>{
      'app': 'lanfa-browser',
      'version': 1,
      'created': DateTime.now().toIso8601String(),
      if (bookmarks) 'bookmarks': Store.bookmarks.map((e) => e.toJson()).toList(),
      if (history) 'history': Store.history.map((e) => e.toJson()).toList(),
      if (settings) 'prefs': prefs,
    };
    return const JsonEncoder.withIndent(' ').convert(m);
  }

  /// Mengurai teks cadangan. Mengembalikan null kalau bukan berkas cadangan Lanfa.
  static Map<String, dynamic>? parse(String text) {
    try {
      final m = jsonDecode(text.trim());
      if (m is Map && m['app'] == 'lanfa-browser') return Map<String, dynamic>.from(m);
    } catch (e, s) {
      logErr(e, s);
    }
    return null;
  }

  static List<Entry> _entries(dynamic raw) {
    if (raw is! List) return [];
    final out = <Entry>[];
    for (final e in raw) {
      if (e is Map) out.add(Entry.fromJson(Map<String, dynamic>.from(e)));
    }
    return out;
  }

  static int countBookmarks(Map<String, dynamic> m) => _entries(m['bookmarks']).length;
  static int countHistory(Map<String, dynamic> m) => _entries(m['history']).length;
  static int countPrefs(Map<String, dynamic> m) =>
      m['prefs'] is Map ? (m['prefs'] as Map).length : 0;

  /// Memulihkan data. Bookmark & riwayat digabung; pengaturan ditimpa.
  static Future<String> restore(Map<String, dynamic> m,
      {bool bookmarks = true, bool history = true, bool settings = true}) async {
    final parts = <String>[];
    if (settings && m['prefs'] is Map) {
      final p = Map<String, dynamic>.from(m['prefs'] as Map)..removeWhere((k, _) => _skip.contains(k));
      await Store.restorePrefs(p);
      parts.add('${p.length} pengaturan');
    }
    if (bookmarks) {
      final n = await Store.importEntries(_entries(m['bookmarks']), bookmark: true);
      parts.add('$n bookmark baru');
    }
    if (history) {
      final n = await Store.importEntries(_entries(m['history']), bookmark: false);
      parts.add('$n riwayat baru');
    }
    return parts.isEmpty ? 'Tidak ada data yang dipulihkan' : 'Dipulihkan: ${parts.join(', ')}';
  }
}
