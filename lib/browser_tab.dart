import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'store.dart';

const String kDesktopUA =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/124.0.0.0 Safari/537.36';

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

class BrowserTab {
  final int id;
  final bool incognito;
  final VoidCallback onChanged;
  final void Function(String msg)? onMessage;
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

  BrowserTab(
    this.id, {
    required this.onChanged,
    this.onMessage,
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
          onChanged();
        },
        onProgress: (p) {
          progress = p;
          onChanged();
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
          onChanged();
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
        onNavigationRequest: (req) {
          final uri = Uri.tryParse(req.url);
          if (uri == null) return NavigationDecision.prevent;
          if (!_okSchemes.contains(uri.scheme)) {
            // intent:, mailto:, tel:, whatsapp:, dll -> buka aplikasi lain
            launchUrl(uri, mode: LaunchMode.externalApplication)
                .catchError((_) => false);
            return NavigationDecision.prevent;
          }
          if (Store.adBlock && _isBlocked(uri)) return NavigationDecision.prevent;
          if (req.isMainFrame && _isDownload(uri)) {
            launchUrl(uri, mode: LaunchMode.externalApplication)
                .catchError((_) => false);
            onMessage?.call('Unduhan diteruskan ke pengunduh sistem');
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ));

    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      platform.setMediaPlaybackRequiresUserGesture(false);
    }

    if (Store.desktopDefault) {
      desktop = true;
      controller.setUserAgent(kDesktopUA);
    }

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

  Future<void> setDesktop(bool v) async {
    desktop = v;
    await controller.setUserAgent(v ? kDesktopUA : null);
    if (!isHome) await controller.reload();
    onChanged();
  }

  Future<void> _inject() async {
    final js = StringBuffer();
    if (Store.webDark) js.write(_darkJs);
    if (Store.adBlock) js.write(_adJs);
    if (Store.textSize != 100) {
      js.write(
          "document.documentElement.style.webkitTextSizeAdjust='${Store.textSize}%';");
    }
    if (js.isNotEmpty) {
      try {
        await controller.runJavaScript(js.toString());
      } catch (_) {}
    }
  }

  // Cari di halaman
  Future<void> find(String q, {bool backwards = false}) async {
    if (q.isEmpty) return;
    await controller.runJavaScript(
        'window.find(${jsonEncode(q)}, false, $backwards, true, false, false, false);');
  }

  Future<void> clearFind() =>
      controller.runJavaScript('window.getSelection().removeAllRanges();');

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
