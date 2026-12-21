import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';
import 'adblock.dart';
import 'chrome_ext.dart';
import 'daily_prefs.dart';
import 'extensions.dart' hide UserScript;
import 'extras.dart';
import 'lx_js.dart';
import 'private_session.dart';
import 'privacy_stats.dart';
import 'security_store.dart';
import 'store.dart';
import 'log.dart';

const String kDesktopUA =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/124.0.0.0 Safari/537.36';

/// Mode desktop yang benar-benar terasa desktop: WebView Android tetap mengikuti
/// <meta viewport> situs (lebar ponsel) walau User-Agent desktop, sehingga tampilan
/// rusak. Skrip ini aktif hanya bila UA desktop dipakai: memaksa lebar viewport 1024 di SEMUA tag viewport (yang terakhir menang),
/// serta menyamarkan navigator.userAgentData/platform agar situs tidak menganggap ponsel.
const String kDesktopFixJs = r'''(function(){try{
if(!/X11; Linux x86_64/.test(navigator.userAgent))return;
try{Object.defineProperty(Navigator.prototype,"userAgentData",{get:function(){return undefined;},configurable:true});}catch(e){}
try{Object.defineProperty(Navigator.prototype,"platform",{get:function(){return "Linux x86_64";},configurable:true});}catch(e){}
var W="width=1024",obs=null;
function arm(){if(obs||!document.head)return;
obs=new MutationObserver(fix);
obs.observe(document.head,{childList:true,subtree:true,attributes:true,attributeFilter:["content","name"]});}
function fix(){var h=document.head;if(!h)return;
var ms=document.querySelectorAll('meta[name="viewport"]');
if(!ms.length){var m=document.createElement("meta");m.setAttribute("name","viewport");m.setAttribute("content",W);h.appendChild(m);}
else{for(var i=0;i<ms.length;i++){if(ms[i].getAttribute("content")!==W)ms[i].setAttribute("content",W);}}
arm();}
fix();
document.addEventListener("DOMContentLoaded",fix);
new MutationObserver(fix).observe(document.documentElement,{childList:true});
}catch(e){}})();''';

const Map<String, String?> kUaPresets = {
  'Default': null,
  'Desktop Chrome': kDesktopUA,
  'iPhone Safari':
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 '
          '(KHTML, like Gecko) Version/17.4 Mobile/15E148 Safari/604.1',
  'Googlebot':
      'Mozilla/5.0 (Linux; Android 6.0.1; Nexus 5X Build/MMB29P) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36 '
          '(compatible; Googlebot/2.1; +http://www.google.com/bot.html)',
};

const _okSchemes = ['http', 'https', 'about', 'data', 'blob', 'file', 'javascript'];

const _darkJs =
    r'''(function(){if(document.getElementById("lanfa-dark"))return;var s=document.createElement("style");s.id="lanfa-dark";s.textContent="html{filter:invert(1) hue-rotate(180deg)!important;background:#fff!important}img,video,picture,canvas,iframe{filter:invert(1) hue-rotate(180deg)!important}";(document.head||document.documentElement).appendChild(s);})();''';

// Sembunyikan bar bawaan Google Translate (kita punya banner sendiri).
const _hideTranslateJs =
    r'''(function(){var s=document.createElement("style");s.textContent="#gt-nvframe,.goog-te-banner-frame,#goog-gt-tt,.goog-te-balloon-frame,.VIpgJd-ZVi9od-aZ2wEe-wOHMyf,.VIpgJd-ZVi9od-ORHb-OEVmcd{display:none!important}body{top:0!important}";(document.head||document.documentElement).appendChild(s);})();''';

const _faviconJs =
    r'''(function(){var l=document.querySelector("link[rel~=icon],link[rel=apple-touch-icon]");return l?l.href:"";})()''';

class LogLine {
  final String level; // log/info/warning/error/debug, in, out
  final String text;
  final DateTime time;
  int count = 1;
  LogLine(this.level, this.text) : time = DateTime.now();
}

class DlRequest {
  final String url;
  final String? filename;
  final String? mime;
  final String? ua;
  DlRequest(this.url, {this.filename, this.mime, this.ua});
}

class BrowserTab {
  final int id;
  final bool incognito;
  final int? windowId; // tab hasil popup (window.open) memakai windowId ini
  final VoidCallback onChanged;
  final void Function(String msg)? onMessage;
  final void Function(DlRequest req)? onDownload;
  final Future<bool> Function(String url)? onExternal;
  final void Function(BrowserTab tab)? onLoaded;
  final void Function(Map<String, dynamic> info)? onContextMenu;
  final VoidCallback? onInspected;
  final BrowserTab? Function(int windowId, String? url, BrowserTab opener)? onPopup;
  final void Function(BrowserTab tab)? onCloseRequest;
  final void Function(BrowserTab tab, Map<String, dynamic> m)? onPassword;
  final Future<List<PermissionResourceType>> Function(
      BrowserTab tab, String origin, List<PermissionResourceType> res)? onPermission;
  final Future<bool> Function(BrowserTab tab, String origin)? onGeo;

  InAppWebViewController? ctrl;
  PullToRefreshController? _ptr; // tarik ke bawah untuk muat ulang
  int _ptrGen = -1;

  String url = '';
  String title = 'Tab baru';
  int progress = 0;
  bool loading = false;
  bool isHome = true;
  bool canBack = false;
  bool canForward = false;
  bool desktop = false;
  bool hasError = false;
  String errorText = '';
  String uaName = 'Default';
  String? _customUA;
  bool _noCache = false; // muat ulang tanpa cache sekali (saat ganti UA)

  // Siklus hidup WebView
  bool started = false; // WebView sudah pernah dibuat
  bool discarded = false; // WebView dibuang untuk hemat memori (dimuat ulang saat dipilih)
  int _gen = 0;
  String? _startUrl;
  DateTime lastUsed = DateTime.now();

  // Tampilan tab
  String? favicon;
  Uint8List? iconBytes;
  Uint8List? thumb;
  bool translateDismissed = false;

  // Privasi & keamanan
  SecWarn? warn; // halaman peringatan (situs berbahaya / sertifikat / HTTP)
  int popupsBlocked = 0; // pop-up yang diblokir di halaman ini
  int trackers = 0; // domain pelacak/iklan terdeteksi di halaman ini
  List<String> trackerHosts = [];
  int _trkCounted = 0;
  final Set<String> _seenBad = <String>{};
  String? _httpsUpgradedTo;
  String? _httpsOrigUrl;
  bool _siteUA = false;
  bool _preSiteDesktop = false;
  int _siteZoom = -1;

  // Progress dipisah supaya halaman tidak di-rebuild setiap persen.
  final ValueNotifier<int> progressN = ValueNotifier(0);
  final ValueNotifier<String> findInfo = ValueNotifier('');

  // DevTools
  final List<LogLine> logs = [];
  final ValueNotifier<int> devTick = ValueNotifier(0);
  final ValueNotifier<int> loadTick = ValueNotifier(0);
  Map<String, dynamic>? inspected;
  int inspectSeq = 0;
  bool devOpen = false;
  String _lastFind = '';

  BrowserTab(
    this.id, {
    required this.onChanged,
    this.onMessage,
    this.onDownload,
    this.onExternal,
    this.onLoaded,
    this.onContextMenu,
    this.onInspected,
    this.onPopup,
    this.onCloseRequest,
    this.onPassword,
    this.onPermission,
    this.onGeo,
    this.incognito = false,
    this.windowId,
    String? initialUrl,
    String? restoreUrl,
  }) {
    if (Store.desktopDefault) {
      desktop = true;
      uaName = 'Desktop Chrome';
      _customUA = kDesktopUA;
    }
    if (windowId != null) {
      started = true;
      isHome = false;
      title = 'Memuat…';
    } else if (restoreUrl != null && restoreUrl.isNotEmpty) {
      url = restoreUrl;
      isHome = false;
      title = hostOf(restoreUrl);
      discarded = true;
    } else if (initialUrl != null) {
      open(initialUrl);
    }
  }

  String get host => hostOf(url);
  String get currentUA => _customUA ?? Store.cleanUA;

  /// Apakah widget WebView untuk tab ini perlu ada di pohon widget.
  bool get live => !discarded && (started || isHome);

  /// Ubah input pengguna jadi URL atau pencarian.
  static String resolve(String input) {
    final t = input.trim();
    if (t.isEmpty) return t;
    final sch = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*)://').firstMatch(t);
    if (sch != null) {
      final s = sch.group(1)!.toLowerCase();
      // javascript:// dan sejenisnya tidak boleh dijalankan dari address bar / QR.
      if (s == 'javascript' || s == 'vbscript') {
        return Store.engineUrl + Uri.encodeQueryComponent(t);
      }
      return t;
    }
    // Salah ketik umum: "contoh,com" -> "contoh.com"
    final typo = RegExp(
      r'^([a-z0-9-]+(?:\.[a-z0-9-]+)*),(com|net|org|id|io|me|app|dev|xyz|info|tv|co\.id|my\.id|go\.id|ac\.id)$',
      caseSensitive: false,
    ).firstMatch(t);
    if (typo != null) return 'https://${typo.group(1)}.${typo.group(2)}';
    if (_hostLike(t)) return '${_isLocalAuth(t) ? 'http' : 'https'}://$t';
    return Store.engineUrl + Uri.encodeQueryComponent(t);
  }

  static const _fileExt = <String>{
    'txt', 'pdf', 'png', 'jpg', 'jpeg', 'gif', 'webp', 'zip', 'rar', 'doc', 'docx',
    'xls', 'xlsx', 'ppt', 'pptx', 'mp3', 'mp4', 'mkv', 'apk', 'exe', 'js', 'json', 'csv',
  };

  static String _authority(String t) =>
      t.split(RegExp(r'[/?#]')).first.replaceFirst(RegExp(r':\d{1,5}$'), '');

  /// Teks yang tampak seperti alamat (domain, IPv4, localhost), bukan "file.txt" atau "3.14".
  static bool _hostLike(String t) {
    if (t.contains(' ') || t.endsWith('.')) return false;
    final a = _authority(t);
    if (a.isEmpty) return false;
    if (a.toLowerCase() == 'localhost') return true;
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(a)) return true;
    final labels = a.split('.');
    if (labels.length < 2 || labels.any((l) => l.isEmpty)) return false;
    final tld = labels.last.toLowerCase();
    if (_fileExt.contains(tld)) return false;
    return RegExp(r'^[a-z]{2,24}$').hasMatch(tld) ||
        tld.startsWith('xn--') ||
        RegExp(r'^[^\x00-\x7F]+$').hasMatch(tld);
  }

  /// localhost / jaringan lokal biasanya hanya melayani http.
  static bool _isLocalAuth(String t) {
    final a = _authority(t).toLowerCase();
    if (a == 'localhost' || a.endsWith('.local') || a.endsWith('.localhost')) return true;
    final m = RegExp(r'^(\d{1,3})\.(\d{1,3})\.\d{1,3}\.\d{1,3}$').firstMatch(a);
    if (m == null) return false;
    final x = int.parse(m.group(1)!), y = int.parse(m.group(2)!);
    return x == 10 || x == 127 || (x == 192 && y == 168) || (x == 172 && y >= 16 && y <= 31);
  }

  static bool isSearch(String input) => resolve(input).startsWith(Store.engineUrl);

  // ---------- Pengaturan WebView ----------
  InAppWebViewSettings _settings() => InAppWebViewSettings(
        javaScriptEnabled: true,
        javaScriptCanOpenWindowsAutomatically: true,
        supportMultipleWindows: true,
        thirdPartyCookiesEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        useShouldOverrideUrlLoading: true,
        useOnDownloadStart: true,
        userAgent: currentUA,
        cacheMode: _noCache ? CacheMode.LOAD_NO_CACHE : CacheMode.LOAD_DEFAULT,
        isInspectable: Store.usbDebug,
        textZoom: _zoom(),
        supportZoom: true,
        builtInZoomControls: true,
        displayZoomControls: false,
        useWideViewPort: true,
        loadWithOverviewMode: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        allowFileAccess: true, // buka salinan offline (file://...mht)
        allowsInlineMediaPlayback: true,
        contentBlockers: Store.adBlock ? AdBlock.blockers : <ContentBlocker>[],
      );

  String _lvl(ConsoleMessageLevel l) {
    if (l == ConsoleMessageLevel.ERROR) return 'error';
    if (l == ConsoleMessageLevel.WARNING) return 'warning';
    if (l == ConsoleMessageLevel.TIP) return 'info';
    if (l == ConsoleMessageLevel.DEBUG) return 'debug';
    return 'log';
  }

  // ---------- Widget WebView ----------
  PullToRefreshController? _pullCtl() {
    if (!DailyPrefs.pull) return null;
    if (_ptr == null || _ptrGen != _gen) {
      _ptr = PullToRefreshController(
        settings: PullToRefreshSettings(color: const Color(0xFFFF8A3D)),
        onRefresh: () async {
          final c = ctrl;
          if (c != null) {
            await c.reload();
          } else {
            _ptr?.endRefreshing();
          }
        },
      );
      _ptrGen = _gen;
    }
    return _ptr;
  }

  Widget view() {
    return InAppWebView(
      key: ValueKey('wv_${id}_$_gen'),
      pullToRefreshController: _pullCtl(),
      windowId: windowId,
      initialUrlRequest: (windowId == null && _startUrl != null)
          ? URLRequest(url: WebUri(_startUrl!))
          : null,
      initialSettings: _settings(),
      initialUserScripts: UnmodifiableListView<UserScript>([
        UserScript(source: hookJs, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
        UserScript(source: kStatJs, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
        UserScript(source: kPwJs, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END),
        UserScript(source: kDesktopFixJs, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
        if (ExtraPrefs.cookieShield)
          UserScript(source: CookieShield.js, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
      ]),
      onWebViewCreated: (c) {
        ctrl = c;
        c.addJavaScriptHandler(
          handlerName: 'LanfaDev',
          callback: (args) {
            if (args.isNotEmpty && args[0] is Map) {
              inspected = Map<String, dynamic>.from(args[0] as Map);
              inspectSeq++;
              devTick.value++;
              onInspected?.call();
            }
            return null;
          },
        );
        c.addJavaScriptHandler(
          handlerName: 'LanfaPw',
          callback: (args) {
            if (args.isNotEmpty && args[0] is Map) {
              onPassword?.call(this, Map<String, dynamic>.from(args[0] as Map));
            }
            return null;
          },
        );
      },
      onLoadStart: (c, u) {
        url = u?.toString() ?? url;
        if (incognito) unawaited(PrivateSession.note(hostOf(url)));
        warn = null;
        popupsBlocked = 0;
        trackers = 0;
        trackerHosts = [];
        _trkCounted = 0;
        _seenBad.clear();
        final w = SecGuard.check(url);
        if (w != null) {
          c.stopLoading();
          warn = w;
          loading = false;
          onChanged();
          return;
        }
        loading = true;
        isHome = false;
        hasError = false;
        progress = 0;
        progressN.value = 0;
        iconBytes = null;
        translateDismissed = url.contains('.translate.goog') ? translateDismissed : false;
        logs.clear();
        devTick.value++;
        onChanged();
      },
      onLoadStop: (c, u) async {
        _ptr?.endRefreshing();
        url = u?.toString() ?? url;
        // Jika WebView dibuat ulang, muat halaman terakhir, bukan URL pertama tab.
        if (windowId == null && url.startsWith('http')) _startUrl = url;
        lastUsed = DateTime.now();
        loading = false;
        progressN.value = 100;
        title = (await c.getTitle()) ?? url;
        if (title.trim().isEmpty) title = url;
        canBack = await c.canGoBack();
        canForward = await c.canGoForward();
        if (!incognito && !hasError) Store.addHistory(title, url);
        await _inject();
        final fav = await evalString(_faviconJs);
        favicon = fav.startsWith('http') ? fav : null;
        loadTick.value++;
        onChanged();
        onLoaded?.call(this);
        _afterLoad();
      },
      onProgressChanged: (c, p) {
        progress = p;
        progressN.value = p;
      },
      onTitleChanged: (c, t) {
        if (t != null && t.isNotEmpty) {
          title = t;
          onChanged();
        }
      },
      onUpdateVisitedHistory: (c, u, reload) async {
        if (u == null) return;
        url = u.toString();
        canBack = await c.canGoBack();
        canForward = await c.canGoForward();
        onChanged();
      },
      onReceivedIcon: (c, bytes) {
        iconBytes = bytes;
        onChanged();
      },
      onReceivedError: (c, req, err) {
        _ptr?.endRefreshing();
        if (req.isForMainFrame == true &&
            _httpsUpgradedTo != null &&
            _httpsOrigUrl != null &&
            hostOf(req.url.toString()) == hostOf(_httpsUpgradedTo!) &&
            !err.description.contains('ERR_ABORTED')) {
          warn = SecWarn(
            'http',
            _httpsOrigUrl!,
            'Situs ini tidak mendukung HTTPS',
            'Mode HTTPS saja aktif, tapi ${hostOf(_httpsOrigUrl!)} tidak bisa dibuka lewat koneksi aman. '
                'Kalau kamu lanjut, data yang dikirim (termasuk kata sandi) bisa dibaca orang lain di jaringan.',
          );
          _httpsUpgradedTo = null;
          loading = false;
          onChanged();
          return;
        }
        if (req.isForMainFrame == true && !err.description.contains('ERR_ABORTED')) {
          hasError = true;
          errorText = err.description;
          loading = false;
          onChanged();
        }
      },
      onConsoleMessage: (c, m) => addLog(_lvl(m.messageLevel), m.message),
      shouldOverrideUrlLoading: (c, a) async {
        final uri = Uri.tryParse(a.request.url?.toString() ?? '');
        if (uri == null) return NavigationActionPolicy.CANCEL;
        if (!_okSchemes.contains(uri.scheme)) {
          // intent:, mailto:, tel:, whatsapp:, dll -> tanya dulu
          if (a.isForMainFrame) {
            final ok = await (onExternal?.call(uri.toString()) ?? Future<bool>.value(false));
            if (ok) {
              launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
            }
          }
          return NavigationActionPolicy.CANCEL;
        }
        if (a.isForMainFrame && guardNavigation(uri.toString())) return NavigationActionPolicy.CANCEL;
        // Tautan ke situs yang punya aplikasi (YouTube, Instagram, dll.)
        if (a.isForMainFrame && a.hasGesture == true && ExtraPrefs.appLink != 'off') {
          final app = AppLinks.match(uri.host);
          if (app != null &&
              hostOf(url) != hostOf(uri.toString()) &&
              !AppLinks.declined.contains(uri.host)) {
            var go = ExtraPrefs.appLink == 'always';
            if (!go) {
              go = await (onExternal?.call(uri.toString()) ?? Future<bool>.value(false));
              if (!go) AppLinks.declined.add(uri.host);
            }
            if (go) {
              final opened = await launchUrl(uri, mode: LaunchMode.externalNonBrowserApplication)
                  .catchError((_) => false);
              if (opened) return NavigationActionPolicy.CANCEL;
            }
          }
        }
        if (Store.adBlock && AdBlock.isBlockedHost(uri.host)) return NavigationActionPolicy.CANCEL;
        return NavigationActionPolicy.ALLOW;
      },
      onDownloadStartRequest: (c, r) {
        onDownload?.call(DlRequest(
          r.url.toString(),
          filename: r.suggestedFilename,
          mime: r.mimeType,
          ua: r.userAgent,
        ));
      },
      // window.open / target=_blank / popup login (Firebase, Google) -> tab baru
      // dengan hubungan opener yang benar.
      onCreateWindow: (c, a) async {
        if (PopupGuard.shouldBlock(url, a.hasGesture)) {
          popupsBlocked++;
          if (popupsBlocked == 1 || popupsBlocked % 10 == 0) {
            onMessage?.call('Pop-up diblokir ($popupsBlocked). Buka menu untuk mengizinkan.');
          }
          onChanged();
          return false;
        }
        final child = onPopup?.call(a.windowId, a.request.url?.toString(), this);
        return child != null;
      },
      onCloseWindow: (c) => onCloseRequest?.call(this),
      // Sertifikat tidak valid: tampilkan peringatan (hanya untuk halaman utama).
      onReceivedServerTrustAuthRequest: (c, ch) async {
        final host = ch.protectionSpace.host;
        if (SecGuard.sslAllowed.contains(host)) {
          return ServerTrustAuthResponse(action: ServerTrustAuthResponseAction.PROCEED);
        }
        if (Uri.tryParse(url)?.host == host) {
          warn = SecWarn(
            'cert',
            url.isEmpty ? 'https://$host' : url,
            'Koneksi tidak aman',
            ch.protectionSpace.sslError?.message ?? 'Sertifikat keamanan $host tidak valid atau kedaluwarsa.',
          );
          loading = false;
          onChanged();
        }
        return ServerTrustAuthResponse(action: ServerTrustAuthResponseAction.CANCEL);
      },
      onPermissionRequest: (c, r) async {
        final res = await (onPermission?.call(this, r.origin.toString(), r.resources) ??
            Future.value(<PermissionResourceType>[]));
        return PermissionResponse(
          resources: res,
          action: res.isEmpty ? PermissionResponseAction.DENY : PermissionResponseAction.GRANT,
        );
      },
      onGeolocationPermissionsShowPrompt: (c, origin) async {
        final ok = await (onGeo?.call(this, origin) ?? Future.value(false));
        return GeolocationPermissionShowPromptResponse(origin: origin, allow: ok, retain: false);
      },
      onLongPressHitTestResult: (c, r) {
        final e = r.extra ?? '';
        if (e.isEmpty) return;
        final t = r.type;
        if (t == InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE) {
          onContextMenu?.call({'href': e, 'img': ''});
        } else if (t == InAppWebViewHitTestResultType.IMAGE_TYPE ||
            t == InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE) {
          onContextMenu?.call({'href': '', 'img': e});
        }
      },
      // ignore: deprecated_member_use
      onFindResultReceived: (c, active, total, done) {
        findInfo.value = total == 0 ? '0/0' : '${active + 1}/$total';
      },
    );
  }

  // ---------- Privasi & keamanan ----------
  int _zoom() => SitePrefs.text(hostOf(url)) ?? Store.textSize;

  /// Dipanggil sebelum navigasi halaman utama. true = navigasi dibatalkan
  /// (peringatan ditampilkan, atau sudah dialihkan ke versi https).
  bool guardNavigation(String target) {
    final w = SecGuard.check(target);
    if (w != null) {
      warn = w;
      loading = false;
      onChanged();
      return true;
    }
    final up = SecGuard.upgrade(target);
    if (up != null) {
      _httpsOrigUrl = target;
      _httpsUpgradedTo = up;
      warn = null;
      ctrl?.loadUrl(urlRequest: URLRequest(url: WebUri(up)));
      return true;
    }
    return false;
  }

  /// Keluar dari halaman peringatan.
  void leaveWarn() {
    warn = null;
    if (started && ctrl != null && canBack) {
      goBack();
    } else {
      goHome();
    }
    onChanged();
  }

  /// Lanjutkan walau ada peringatan (pilihan pengguna, berlaku sampai app ditutup).
  void proceedWarn() {
    final w = warn;
    if (w == null) return;
    final host = (Uri.tryParse(w.url)?.host ?? '').toLowerCase();
    if (w.kind == 'cert') {
      SecGuard.sslAllowed.add(host);
    } else if (w.kind == 'http') {
      SecGuard.httpAllowed.add(host);
    } else {
      SecGuard.allowed.add(host);
    }
    warn = null;
    if (w.kind == 'cert' && started && ctrl != null) {
      reloadPage();
    } else {
      open(w.url);
    }
    onChanged();
  }

  Future<void> _afterLoad() async {
    _httpsUpgradedTo = null;
    if (_noCache) {
      _noCache = false;
      unawaited(ctrl?.setSettings(settings: _settings()) ?? Future<void>.value());
    }
    if (ExtraPrefs.cookieShield) {
      unawaited(runScript(CookieShield.js));
    } else {
      unawaited(runScript('var e=document.getElementById("lanfa-cookie");if(e)e.remove();'));
    }
    unawaited(_applySite());
    unawaited(collectTrackers());
    Future.delayed(const Duration(milliseconds: 2500), collectTrackers);
  }

  /// Terapkan pengaturan per situs (mode desktop, ukuran teks) untuk halaman ini.
  Future<void> _applySite() async {
    if (isHome || ctrl == null) return;
    final p = SitePrefs.get(hostOf(url));
    if (p.desktop != null) {
      final want = p.desktop == 1;
      if (desktop != want) {
        if (!_siteUA) {
          _preSiteDesktop = desktop;
          _siteUA = true;
        }
        await setDesktop(want);
        return;
      }
    } else if (_siteUA) {
      _siteUA = false;
      if (desktop != _preSiteDesktop) {
        await setDesktop(_preSiteDesktop);
        return;
      }
    }
    if (_siteZoom < 0) _siteZoom = Store.textSize;
    final z = p.text ?? Store.textSize;
    if (z != _siteZoom) {
      _siteZoom = z;
      await ctrl?.setSettings(settings: _settings());
    }
  }

  /// Dipanggil setelah pengaturan situs diubah dari sheet "Info situs".
  Future<void> applySitePrefs() async {
    await _applySite();
    final on = SitePrefs.dark(hostOf(url)) ?? Store.webDark;
    await runScript(on
        ? _darkJs
        : 'var s=document.getElementById("lanfa-dark");if(s)s.remove();');
  }

  Future<void> collectTrackers() async {
    if (isHome || ctrl == null) return;
    final raw = await evalString(
        'JSON.stringify(window.__lanfaStat?Object.keys(window.__lanfaStat.h):[])');
    try {
      final list = (jsonDecode(raw) as List).cast<String>();
      final bad = list.where(AdBlock.isBlockedHost).toList()..sort();
      trackerHosts = bad;
      if (bad.length != trackers) {
        trackers = bad.length;
        onChanged();
      }
      if (Store.adBlock && bad.length > _trkCounted) {
        final fresh = bad.where(_seenBad.add).toList();
        SecPrefs.addTrackers(bad.length - _trkCounted);
        _trkCounted = bad.length;
        PrivacyStats.record(site: incognito ? '' : hostOf(url), hosts: fresh);
      }
    } catch (e, s) { logErr(e, s); }
  }

  Future<bool> hasPasswordField() async => (await evalString(kHasPwJs)) == 'true';

  Future<String> fillCredentials(String host, String user, String pass) =>
      evalString(buildFillJs(host, user, pass));

  Future<void> clearSiteData() async {
    final u = WebUri(url);
    final cm = CookieManager.instance();
    try {
      final cookies = await cm.getCookies(url: u);
      for (final c in cookies) {
        await cm.deleteCookie(url: u, name: c.name, domain: c.domain, path: c.path ?? '/');
      }
    } catch (e, s) { logErr(e, s); }
    await runScript('try{localStorage.clear();sessionStorage.clear();}catch(e){}');
  }

  Future<Map<String, String>?> certInfo() async {
    try {
      final c = await ctrl?.getCertificate();
      if (c == null) return null;
      final d = c.validNotAfterDate;
      final until = d == null
          ? '-'
          : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      return {
        'issuer': c.issuedBy?.OName ?? c.issuedBy?.CName ?? 'tidak diketahui',
        'until': until,
      };
    } catch (_) {
      return null;
    }
  }

  // ---------- Navigasi ----------
  Future<void> open(String input) async {
    var target = resolve(input);
    if (target.isEmpty) return;
    // Tab privat: catat cookie lama host ini SEBELUM request pertama dikirim.
    if (incognito) {
      await PrivateSession.note(hostOf(target)).timeout(const Duration(seconds: 1), onTimeout: () {});
    }
    final w = SecGuard.check(target);
    if (w != null) {
      warn = w;
      isHome = false;
      hasError = false;
      url = target;
      onChanged();
      return;
    }
    warn = null;
    final up = SecGuard.upgrade(target);
    if (up != null) {
      _httpsOrigUrl = target;
      _httpsUpgradedTo = up;
      target = up;
    }
    isHome = false;
    hasError = false;
    url = target;
    discarded = false;
    if (!started || ctrl == null) {
      started = true;
      _startUrl = target;
      _gen++;
      ctrl = null;
      onChanged();
    } else {
      onChanged();
      await ctrl!.loadUrl(urlRequest: URLRequest(url: WebUri(target)));
    }
  }

  /// Buat ulang WebView yang sebelumnya dibuang / dipulihkan dari sesi.
  void ensureLoaded() {
    lastUsed = DateTime.now();
    if (discarded) {
      discarded = false;
      started = true;
      isHome = false;
      _startUrl = url;
      _gen++;
      ctrl = null;
      onChanged();
    }
  }

  /// Buang WebView (hemat memori). Halaman dimuat ulang saat tab dipilih lagi.
  void discard() {
    if (incognito || windowId != null || !started || isHome || url.isEmpty) return;
    discarded = true;
    ctrl = null;
    _gen++;
  }

  Future<void> reloadPage() async {
    hasError = false;
    onChanged();
    // contentBlockers/UA/zoom hanya berlaku lewat setSettings, jadi terapkan ulang dulu.
    try {
      await ctrl?.setSettings(settings: _settings());
    } catch (e, s) {
      logErr(e, s);
    }
    await ctrl?.reload();
  }

  Future<void> stop() async => ctrl?.stopLoading();
  Future<void> goBack() async => ctrl?.goBack();
  Future<void> goForward() async => ctrl?.goForward();

  void goHome() {
    isHome = true;
    loading = false;
    hasError = false;
    progress = 0;
    onChanged();
  }

  // ---------- User-Agent ----------
  /// Tombol menu: jika situs punya pengaturan desktop sendiri, ikut diperbarui
  /// supaya tidak langsung dibalikkan oleh _applySite().
  Future<void> toggleDesktop() async {
    final h = hostOf(url);
    final p = SitePrefs.get(h);
    if (p.desktop != null) {
      p.desktop = desktop ? 0 : 1;
      SitePrefs.save(h, p);
    }
    _siteUA = false;
    await setDesktop(!desktop);
  }

  Future<void> setDesktop(bool v) => setUA(v ? 'Desktop Chrome' : 'Default', v ? kDesktopUA : null);

  Future<void> setUA(String name, String? ua) async {
    uaName = name;
    desktop = ua == kDesktopUA;
    _customUA = ua;
    // Muat ulang halaman ini tanpa cache (hanya tab ini) agar tidak memakai versi lama.
    _noCache = !isHome;
    await ctrl?.setSettings(settings: _settings());
    if (!isHome) await ctrl?.reload();
    onChanged();
  }

  // ---------- Injeksi ----------
  Future<void> _inject() async {
    final js = StringBuffer();
    if (SitePrefs.dark(hostOf(url)) ?? Store.webDark) js.write(_darkJs);
    if (Store.adBlock) js.write(AdBlock.cosmeticJs(Uri.tryParse(url)?.host ?? ''));
    if (url.contains('.translate.goog')) js.write(_hideTranslateJs);
    if (devOpen) js.write('window.__lxBody=true;$helperJs');
    if (js.isNotEmpty) await runScript(js.toString());

    // Ekstensi: tiap potongan dijalankan terpisah agar error satu script
    // tidak mematikan yang lain.
    final snippets = <String>[
      ...ExtStore.injections(url),
      ...ChromeExtStore.injections(url),
    ];
    for (final sn in snippets) {
      await runScript(sn);
    }
  }

  // ---------- JavaScript ----------
  Future<String> evalString(String js) async {
    final c = ctrl;
    if (c == null) return 'Error: halaman belum siap';
    try {
      final r = await c.evaluateJavascript(source: js);
      if (r == null) return 'null';
      if (r is String) return r;
      return jsonEncode(r);
    } catch (e) {
      return 'Error: $e';
    }
  }

  Future<void> runScript(String code) async {
    final c = ctrl;
    if (c == null) return;
    try {
      await c.evaluateJavascript(source: code);
    } catch (e) {
      addLog('error', 'Gagal menjalankan script: $e');
    }
  }

  /// Jalankan ekspresi di konsol (scope global).
  Future<String> evalExpr(String code) => evalString(
      '(function(){try{var r=(0,eval)(${jsonEncode(code)});if(r===undefined)return "undefined";if(typeof r==="function")return r.toString();if(typeof r==="object"&&r!==null){try{return JSON.stringify(r,null,2);}catch(e){return String(r);}}return String(r);}catch(e){return "Error: "+e;}})()');

  // ---------- Cari di halaman ----------
  Future<void> find(String q, {bool backwards = false}) async {
    final c = ctrl;
    if (c == null || q.isEmpty) return;
    if (q != _lastFind) {
      _lastFind = q;
      // ignore: deprecated_member_use
      await c.findAllAsync(find: q);
      // ignore: deprecated_member_use
      if (backwards) await c.findNext(forward: false);
    } else {
      // ignore: deprecated_member_use
      await c.findNext(forward: !backwards);
    }
  }

  Future<void> clearFind() async {
    _lastFind = '';
    findInfo.value = '';
    // ignore: deprecated_member_use
    await ctrl?.clearMatches();
  }

  // ---------- Pratinjau tab ----------
  Future<void> capture() async {
    final c = ctrl;
    if (incognito || isHome || c == null) return;
    try {
      final b = await c.takeScreenshot(
        screenshotConfiguration: ScreenshotConfiguration(
          compressFormat: CompressFormat.JPEG,
          quality: 45,
          snapshotWidth: 360,
        ),
      );
      if (b != null) thumb = b;
    } catch (e, s) { logErr(e, s); }
  }

  // ---------- DevTools ----------
  void addLog(String level, String text) {
    if (logs.isNotEmpty && logs.last.level == level && logs.last.text == text && level != 'in') {
      logs.last.count++;
    } else {
      logs.add(LogLine(level, text));
      if (logs.length > 500) logs.removeAt(0);
    }
    devTick.value++;
  }

  Future<void> ensureHelper() => runScript(helperJs);
  Future<void> startInspect() => runScript(inspectJs);

  void setDevOpen(bool v) {
    devOpen = v;
    runScript('window.__lxBody=$v;');
    if (v) ensureHelper();
  }
}
