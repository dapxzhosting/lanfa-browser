import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'chrome_ext.dart';
import 'extensions.dart';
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

const _downloadExt = {
  'apk', 'apks', 'xapk', 'zip', 'rar', '7z', 'pdf', 'mp3', 'mp4', 'mkv',
  'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'iso', 'exe', 'torrent',
};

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

// Pemilih elemen (inspector). Hasil dikirim lewat channel "LanfaDev".
const _inspectJs = r"""(function(){
if(window.__lanfaInsp){return;}
function sel(el){if(el.id)return '#'+el.id;var p=[];while(el&&el.nodeType===1&&p.length<5){var s=el.tagName.toLowerCase();if(el.classList.length)s+='.'+[].slice.call(el.classList).slice(0,2).join('.');p.unshift(s);if(el.id)break;el=el.parentElement;}return p.join(' > ');}
var box=document.createElement('div');
box.style.cssText='position:fixed;pointer-events:none;z-index:2147483647;border:2px solid #6c5ce7;background:rgba(108,92,231,.2);display:none';
document.documentElement.appendChild(box);
function onClick(e){
e.preventDefault();e.stopPropagation();
var el=e.target;var r=el.getBoundingClientRect();
box.style.display='block';box.style.left=r.left+'px';box.style.top=r.top+'px';box.style.width=r.width+'px';box.style.height=r.height+'px';
var cs=getComputedStyle(el);
LanfaDev.postMessage(JSON.stringify({tag:el.tagName.toLowerCase(),id:el.id||'',cls:(el.className&&el.className.toString())||'',sel:sel(el),w:Math.round(r.width),h:Math.round(r.height),color:cs.color,bg:cs.backgroundColor,font:cs.fontSize+' '+cs.fontFamily,text:(el.innerText||'').slice(0,200),html:el.outerHTML.slice(0,800)}));
document.removeEventListener('click',onClick,true);window.__lanfaInsp=false;
setTimeout(function(){box.remove();},1500);
}
document.addEventListener('click',onClick,true);window.__lanfaInsp=true;
})();""";

const _ctxJs =
    r'''(function(){if(window.__lanfaCtx)return;window.__lanfaCtx=true;document.addEventListener("contextmenu",function(e){var t=e.target;var a=t.closest?t.closest("a[href]"):null;var im=t.closest?t.closest("img"):null;if(!a&&!im)return;LanfaDev.postMessage(JSON.stringify({type:"ctx",href:a?a.href:"",img:im?(im.currentSrc||im.src):""}));},true);})();''';

const _erudaJs =
    r'''(function(){if(window.eruda){eruda.show();return;}var s=document.createElement("script");s.src="https://cdn.jsdelivr.net/npm/eruda@3.4.1/eruda.js";s.onload=function(){eruda.init();eruda.show();};s.onerror=function(){console.error("Gagal memuat Eruda (cek internet / CSP situs)");};document.head.appendChild(s);})();''';

bool _isBlocked(Uri u) {
  final h = u.host;
  return _adHosts.any((d) => h == d || h.endsWith('.$d'));
}

bool _isDownload(Uri u) {
  final p = u.path.toLowerCase();
  final i = p.lastIndexOf('.');
  if (i < 0) return false;
  return _downloadExt.contains(p.substring(i + 1));
}

String _unwrap(Object r) {
  final s = r.toString();
  if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
    try {
      final d = jsonDecode(s);
      if (d is String) return d;
    } catch (_) {}
  }
  return s;
}

class LogLine {
  final String level; // log/info/warning/error/debug, in, out
  final String text;
  final DateTime time;
  LogLine(this.level, this.text) : time = DateTime.now();
}

class BrowserTab {
  final int id;
  final bool incognito;
  final VoidCallback onChanged;
  final VoidCallback? onInspected;
  final void Function(Map<String, dynamic> info)? onContextMenu;
  final void Function(String msg)? onMessage;
  final void Function(String url)? onDownload;
  final Future<bool> Function(String url)? onExternal;
  final void Function(BrowserTab tab)? onLoaded;
  late final WebViewController controller;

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
  String? _pending;
  String? _customUA; // null = User-Agent bersih (mirip Chrome)

  // Favicon & thumbnail tab
  String? favicon;
  Uint8List? thumb;
  final GlobalKey captureKey = GlobalKey();
  // Progress dipisah supaya halaman tidak di-rebuild setiap persen.
  final ValueNotifier<int> progressN = ValueNotifier(0);

  // DevTools
  final List<LogLine> logs = [];
  final ValueNotifier<int> devTick = ValueNotifier(0);
  Map<String, dynamic>? inspected;
  String uaName = 'Default';

  BrowserTab(
    this.id, {
    required this.onChanged,
    this.onMessage,
    this.onDownload,
    this.onExternal,
    this.onLoaded,
    this.onInspected,
    this.onContextMenu,
    this.incognito = false,
    String? initialUrl,
    String? restoreUrl,
  }) {
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (u) {
          url = u;
          loading = true;
          isHome = false;
          hasError = false;
          logs.clear();
          devTick.value++;
          onChanged();
        },
        onProgress: (p) {
          progress = p;
          progressN.value = p;
        },
        onUrlChange: (c) {
          if (c.url != null) {
            url = c.url!;
            onChanged();
          }
        },
        onPageFinished: (u) async {
          url = u;
          loading = false;
          title = (await controller.getTitle()) ?? u;
          if (title.trim().isEmpty) title = u;
          canBack = await controller.canGoBack();
          canForward = await controller.canGoForward();
          if (!incognito && !hasError) Store.addHistory(title, u);
          await _inject();
          final fav = await evalString(
              '(function(){var l=document.querySelector("link[rel~=icon],link[rel=apple-touch-icon]");return l?l.href:"";})()');
          favicon = fav.startsWith('http') ? fav : null;
          onChanged();
          onLoaded?.call(this);
        },
        onWebResourceError: (e) {
          if ((e.isForMainFrame ?? false) &&
              e.errorType != WebResourceErrorType.unknown) {
            hasError = true;
            errorText = e.description;
            loading = false;
            onChanged();
          }
        },
        onNavigationRequest: (req) async {
          final uri = Uri.tryParse(req.url);
          if (uri == null) return NavigationDecision.prevent;
          if (!_okSchemes.contains(uri.scheme)) {
            // intent:, mailto:, tel:, whatsapp:, dll -> tanya dulu
            if (req.isMainFrame) {
              final ok = await (onExternal?.call(req.url) ?? Future<bool>.value(false));
              if (ok) {
                launchUrl(uri, mode: LaunchMode.externalApplication)
                    .catchError((_) => false);
              }
            }
            return NavigationDecision.prevent;
          }
          if (Store.adBlock && _isBlocked(uri)) return NavigationDecision.prevent;
          if (req.isMainFrame && _isDownload(uri)) {
            if (onDownload != null) {
              onDownload!(req.url);
            } else {
              launchUrl(uri, mode: LaunchMode.externalApplication)
                  .catchError((_) => false);
            }
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ));

    // Konsol JavaScript -> panel DevTools
    controller.setOnConsoleMessage((m) => addLog(m.level.name, m.message));

    // Channel untuk inspector elemen
    controller.addJavaScriptChannel('LanfaDev', onMessageReceived: (m) {
      Map<String, dynamic> data;
      try {
        data = Map<String, dynamic>.from(jsonDecode(m.message) as Map);
      } catch (_) {
        return;
      }
      if (data['type'] == 'ctx') {
        onContextMenu?.call(data);
        return;
      }
      inspected = data;
      devTick.value++;
      onInspected?.call();
    });

    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      platform.setMediaPlaybackRequiresUserGesture(false);
      // Cookie pihak ketiga dibutuhkan untuk login (Google, dll.)
      try {
        final cm = WebViewCookieManager().platform;
        if (cm is AndroidWebViewCookieManager) {
          cm.setAcceptThirdPartyCookies(platform, true);
        }
      } catch (_) {}
    }

    if (Store.desktopDefault) {
      desktop = true;
      uaName = 'Desktop Chrome';
      _customUA = kDesktopUA;
    }
    controller.setUserAgent(currentUA);

    if (restoreUrl != null && restoreUrl.isNotEmpty) {
      url = restoreUrl;
      isHome = false;
      title = hostOf(restoreUrl);
      _pending = restoreUrl;
    } else if (initialUrl != null) {
      open(initialUrl);
    }
  }

  String get host => hostOf(url);

  String get currentUA => _customUA ?? Store.cleanUA;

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

  static bool isSearch(String input) =>
      resolve(input).startsWith(Store.engineUrl);

  void ensureLoaded() {
    final p = _pending;
    if (p != null) {
      _pending = null;
      open(p);
    }
  }

  Future<void> open(String input) async {
    final target = resolve(input);
    if (target.isEmpty) return;
    _pending = null;
    isHome = false;
    hasError = false;
    url = target;
    onChanged();
    await controller.loadRequest(Uri.parse(target));
  }

  Future<void> reloadPage() async {
    hasError = false;
    onChanged();
    await controller.reload();
  }

  Future<void> stop() => controller.runJavaScript('window.stop();');

  Future<void> setDesktop(bool v) => setUA(
        v ? 'Desktop Chrome' : 'Default',
        v ? kDesktopUA : null,
      );

  Future<void> setUA(String name, String? ua) async {
    uaName = name;
    desktop = ua == kDesktopUA;
    _customUA = ua;
    await controller.setUserAgent(currentUA);
    if (!isHome) await controller.reload();
    onChanged();
  }

  Future<void> _inject() async {
    final js = StringBuffer(_ctxJs);
    if (Store.webDark) js.write(_darkJs);
    if (Store.adBlock) js.write(_adJs);
    if (Store.textSize != 100) {
      js.write(
          "document.documentElement.style.webkitTextSizeAdjust='${Store.textSize}%';");
    }
    try {
      await controller.runJavaScript(js.toString());
    } catch (_) {}

    // Ekstensi: tiap potongan dijalankan terpisah agar error satu script
    // tidak mematikan yang lain.
    final snippets = <String>[
      ...ExtStore.injections(url),
      ...ChromeExtStore.injections(url),
    ];
    for (final sn in snippets) {
      try {
        await controller.runJavaScript(sn);
      } catch (_) {}
    }
  }

  /// Ambil tangkapan layar tab (untuk pratinjau di daftar tab).
  Future<void> capture() async {
    if (incognito || isHome) return;
    try {
      final ro = captureKey.currentContext?.findRenderObject();
      if (ro is! RenderRepaintBoundary) return;
      final img = await ro.toImage(pixelRatio: 0.4);
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      if (bd != null) thumb = bd.buffer.asUint8List();
    } catch (_) {}
  }

  // ---------- Cari di halaman ----------
  Future<void> find(String q, {bool backwards = false}) async {
    if (q.isEmpty) return;
    await controller.runJavaScript(
        'window.find(${jsonEncode(q)}, false, $backwards, true, false, false, false);');
  }

  Future<void> clearFind() =>
      controller.runJavaScript('window.getSelection().removeAllRanges();');

  // ---------- DevTools ----------
  void addLog(String level, String text) {
    logs.add(LogLine(level, text));
    if (logs.length > 500) logs.removeAt(0);
    devTick.value++;
  }

  Future<String> evalString(String js) async {
    try {
      return _unwrap(await controller.runJavaScriptReturningResult(js));
    } catch (e) {
      return 'Error: $e';
    }
  }

  /// Jalankan ekspresi di konsol (scope global).
  Future<String> evalExpr(String code) => evalString(
      '(function(){try{var r=(0,eval)(${jsonEncode(code)});if(r===undefined)return "undefined";if(typeof r==="function")return r.toString();if(typeof r==="object"&&r!==null){try{return JSON.stringify(r,null,2);}catch(e){return String(r);}}return String(r);}catch(e){return "Error: "+e;}})()');

  Future<void> runScript(String code) async {
    try {
      await controller.runJavaScript(code);
    } catch (e) {
      addLog('error', 'Gagal menjalankan script: $e');
    }
  }

  Future<void> startInspect() => runScript(_inspectJs);
  Future<void> loadEruda() => runScript(_erudaJs);

  void goHome() {
    isHome = true;
    url = '';
    title = 'Tab baru';
    loading = false;
    hasError = false;
    progress = 0;
    onChanged();
  }
}
