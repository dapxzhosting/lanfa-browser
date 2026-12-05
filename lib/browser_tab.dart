import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'store.dart';

const String kDesktopUA =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/124.0.0.0 Safari/537.36';

class BrowserTab {
  final int id;
  final VoidCallback onChanged;
  late final WebViewController controller;

  String url = '';
  String title = 'Tab baru';
  int progress = 0;
  bool loading = false;
  bool isHome = true;
  bool canBack = false;
  bool canForward = false;
  bool desktop = false;

  BrowserTab(this.id, {required this.onChanged, String? initialUrl}) {
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (u) {
          url = u;
          loading = true;
          isHome = false;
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
          Store.addHistory(title, u);
          onChanged();
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? false) {
            loading = false;
            onChanged();
          }
        },
        onNavigationRequest: (req) {
          final uri = Uri.tryParse(req.url);
          if (uri == null) return NavigationDecision.prevent;
          const ok = ['http', 'https', 'about', 'data', 'blob', 'file', 'javascript'];
          if (!ok.contains(uri.scheme)) {
            // intent:, mailto:, tel:, whatsapp:, dll -> buka aplikasi eksternal
            launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ));

    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      platform.setMediaPlaybackRequiresUserGesture(false);
      // Dukungan tombol "Pilih file" (upload) bisa ditambah via setOnShowFileSelector.
    }

    if (initialUrl != null) open(initialUrl);
  }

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

  Future<void> open(String input) async {
    final target = resolve(input);
    if (target.isEmpty) return;
    isHome = false;
    url = target;
    onChanged();
    await controller.loadRequest(Uri.parse(target));
  }

  Future<void> setDesktop(bool v) async {
    desktop = v;
    await controller.setUserAgent(v ? kDesktopUA : null);
    if (!isHome) await controller.reload();
    onChanged();
  }

  void goHome() {
    isHome = true;
    url = '';
    title = 'Tab baru';
    loading = false;
    progress = 0;
    onChanged();
  }
}
