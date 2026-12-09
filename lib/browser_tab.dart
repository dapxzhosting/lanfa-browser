import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';
import 'chrome_ext.dart';
import 'extensions.dart' hide UserScript;
import 'lx_js.dart';
import 'store.dart';

const String kDesktopUA =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/124.0.0.0 Safari/537.36';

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

const _adHosts = [
  'doubleclick.net', 'googlesyndication.com', 'googleadservices.com',
  'adservice.google.com', 'adnxs.com', 'taboola.com', 'outbrain.com',
  'popads.net', 'propellerads.com', 'exoclick.com', 'adsterra.com',
  'pubmatic.com', 'rubiconproject.com', 'criteo.com', 'mgid.com',
];

const _darkJs =
    r'''(function(){if(document.getElementById("lanfa-dark"))return;var s=document.createElement("style");s.id="lanfa-dark";s.textContent="html{filter:invert(1) hue-rotate(180deg)!important;background:#fff!important}img,video,picture,canvas,iframe{filter:invert(1) hue-rotate(180deg)!important}";(document.head||document.documentElement).appendChild(s);})();''';

const _adJs =
    r'''(function(){if(document.getElementById("lanfa-ads"))return;var s=document.createElement("style");s.id="lanfa-ads";s.textContent=".adsbygoogle,ins.adsbygoogle,[id^=google_ads],iframe[src*=doubleclick],iframe[src*=googlesyndication],[aria-label=Advertisement],[class*=ad-banner],[class*=adbox],[id*=ad-container],[data-ad-slot]{display:none!important}";(document.head||document.documentElement).appendChild(s);})();''';

// Sembunyikan bar bawaan Google Translate (kita punya banner sendiri).
const _hideTranslateJs =
    r'''(function(){var s=document.createElement("style");s.textContent="#gt-nvframe,.goog-te-banner-frame,#goog-gt-tt,.goog-te-balloon-frame,.VIpgJd-ZVi9od-aZ2wEe-wOHMyf,.VIpgJd-ZVi9od-ORHb-OEVmcd{display:none!important}body{top:0!important}";(document.head||document.documentElement).appendChild(s);})();''';

const _faviconJs =
    r'''(function(){var l=document.querySelector("link[rel~=icon],link[rel=apple-touch-icon]");return l?l.href:"";})()''';

bool _isBlockedHost(String h) => _adHosts.any((d) => h == d || h.endsWith('.$d'));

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
  final BrowserTab? Function(int windowId, String? url)? onPopup;
  final void Function(BrowserTab tab)? onCloseRequest;

  InAppWebViewController? ctrl;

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
    if (RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(t)) return t;
    final looksLikeHost = !t.contains(' ') &&
        (t.contains('.') || t.startsWith('localhost')) &&
        !t.endsWith('.');
    if (looksLikeHost) return 'https://$t';
    return Store.engineUrl + Uri.encodeQueryComponent(t);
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
        isInspectable: Store.usbDebug,
        textZoom: Store.textSize,
        supportZoom: true,
        builtInZoomControls: true,
        displayZoomControls: false,
        useWideViewPort: true,
        loadWithOverviewMode: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        allowsInlineMediaPlayback: true,
        contentBlockers: Store.adBlock ? _blockers() : <ContentBlocker>[],
      );

  List<ContentBlocker> _blockers() => [
        for (final d in _adHosts)
          ContentBlocker(
            trigger: ContentBlockerTrigger(urlFilter: '.*${RegExp.escape(d)}.*'),
            action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
          ),
      ];

  String _lvl(ConsoleMessageLevel l) {
    if (l == ConsoleMessageLevel.ERROR) return 'error';
    if (l == ConsoleMessageLevel.WARNING) return 'warning';
    if (l == ConsoleMessageLevel.TIP) return 'info';
    if (l == ConsoleMessageLevel.DEBUG) return 'debug';
    return 'log';
  }

  // ---------- Widget WebView ----------
  Widget view() {
    return InAppWebView(
      key: ValueKey('wv_${id}_$_gen'),
      windowId: windowId,
      initialUrlRequest: (windowId == null && _startUrl != null)
          ? URLRequest(url: WebUri(_startUrl!))
          : null,
      initialSettings: _settings(),
      initialUserScripts: UnmodifiableListView<UserScript>([
        UserScript(source: hookJs, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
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
      },
      onLoadStart: (c, u) {
        url = u?.toString() ?? url;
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
        url = u?.toString() ?? url;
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
        if (Store.adBlock && _isBlockedHost(uri.host)) return NavigationActionPolicy.CANCEL;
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
        final child = onPopup?.call(a.windowId, a.request.url?.toString());
        return child != null;
      },
      onCloseWindow: (c) => onCloseRequest?.call(this),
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

  // ---------- Navigasi ----------
  Future<void> open(String input) async {
    final target = resolve(input);
    if (target.isEmpty) return;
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
  Future<void> setDesktop(bool v) => setUA(v ? 'Desktop Chrome' : 'Default', v ? kDesktopUA : null);

  Future<void> setUA(String name, String? ua) async {
    uaName = name;
    desktop = ua == kDesktopUA;
    _customUA = ua;
    await ctrl?.setSettings(settings: _settings());
    if (!isHome) await ctrl?.reload();
    onChanged();
  }

  // ---------- Injeksi ----------
  Future<void> _inject() async {
    final js = StringBuffer();
    if (Store.webDark) js.write(_darkJs);
    if (Store.adBlock) js.write(_adJs);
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
    } catch (_) {}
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
