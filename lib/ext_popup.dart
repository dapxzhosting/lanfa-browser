import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'chrome_ext.dart';

/// Membuka popup / halaman opsi ekstensi Chrome di dalam WebView
/// (disajikan lewat server lokal, dengan shim chrome.* ).
class ExtPopupPage extends StatefulWidget {
  final ChromeExt ext;
  final String path;
  final String tabUrl;
  final String tabTitle;
  final void Function(String url) onOpenTab;
  final Future<String> Function(String code) execInTab;

  const ExtPopupPage({
    super.key,
    required this.ext,
    required this.path,
    required this.tabUrl,
    required this.tabTitle,
    required this.onOpenTab,
    required this.execInTab,
  });

  @override
  State<ExtPopupPage> createState() => _ExtPopupPageState();
}

class _ExtPopupPageState extends State<ExtPopupPage> {
  late final WebViewController _c;
  String _path = '';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _path = widget.path;
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('LanfaHost', onMessageReceived: _onMsg)
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) {
          if (mounted) setState(() => _loading = false);
        },
        onNavigationRequest: (req) {
          final u = Uri.tryParse(req.url);
          if (u == null) return NavigationDecision.prevent;
          if (u.host == '127.0.0.1' ||
              u.scheme == 'about' ||
              u.scheme == 'data' ||
              u.scheme == 'blob') {
            return NavigationDecision.navigate;
          }
          if (u.scheme == 'http' || u.scheme == 'https') {
            widget.onOpenTab(req.url);
            Navigator.maybePop(context);
          }
          return NavigationDecision.prevent;
        },
      ));
    _load(_path);
  }

  Future<void> _load(String path) async {
    await ChromeExtServer.ensure();
    ChromeExtServer.tabUrl = widget.tabUrl;
    ChromeExtServer.tabTitle = widget.tabTitle;
    final base = ChromeExtServer.baseFor(widget.ext.id);
    if (base.isEmpty) {
      if (mounted) setState(() => _error = 'Server lokal ekstensi tidak bisa dijalankan.');
      return;
    }
    if (mounted) {
      setState(() {
        _path = path;
        _loading = true;
      });
    }
    await _c.loadRequest(Uri.parse('$base$path'));
  }

  dynamic _parse(String r) {
    try {
      return jsonDecode(r);
    } catch (_) {
      return r;
    }
  }

  Future<void> _reply(String id, dynamic v) async {
    try {
      await _c.runJavaScript(
          'window.__lanfaResolve(${jsonEncode(id)}, ${jsonEncode(jsonEncode(v))});');
    } catch (_) {}
  }

  Future<void> _onMsg(JavaScriptMessage m) async {
    Map<String, dynamic> d;
    try {
      d = Map<String, dynamic>.from(jsonDecode(m.message) as Map);
    } catch (_) {
      return;
    }
    final id = (d['id'] ?? '').toString();
    final op = (d['op'] ?? '').toString();
    switch (op) {
      case 'close':
        if (mounted) Navigator.maybePop(context);
        break;
      case 'openTab':
        final u = (d['url'] ?? '').toString();
        await _reply(id, true);
        if (u.startsWith('http')) {
          widget.onOpenTab(u);
          if (mounted) Navigator.maybePop(context);
        }
        break;
      case 'openOptions':
        await _reply(id, true);
        final o = widget.ext.options;
        if (o != null) _load(o);
        break;
      case 'exec':
        final r = await widget.execInTab((d['code'] ?? '').toString());
        await _reply(id, _parse(r));
        break;
      case 'execFiles':
        final root = await ChromeExtStore.root();
        final b = StringBuffer();
        for (final f in ((d['files'] ?? []) as List)) {
          final path = f.toString().replaceAll('\\', '/').replaceAll(RegExp(r'^\.?/'), '');
          if (path.contains('..')) continue;
          final file = File('${root.path}/${widget.ext.id}/files/$path');
          if (await file.exists()) b.writeln(await file.readAsString());
        }
        final r = await widget.execInTab(b.toString());
        await _reply(id, _parse(r));
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.ext;
    return Scaffold(
      appBar: AppBar(
        title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (e.options != null && _path != e.options)
            IconButton(
              tooltip: 'Opsi',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => _load(e.options!),
            ),
          IconButton(
            tooltip: 'Muat ulang',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _load(_path),
          ),
        ],
      ),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
          : Stack(
              children: [
                WebViewWidget(controller: _c),
                if (_loading) const LinearProgressIndicator(),
              ],
            ),
    );
  }
}
