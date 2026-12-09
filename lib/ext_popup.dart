import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'chrome_ext.dart';
import 'store.dart';

/// Jendela mengambang untuk popup / halaman opsi ekstensi Chrome.
/// Disajikan lewat server lokal 127.0.0.1 dengan shim chrome.*.
/// Harus menjadi anak langsung dari Stack (membangun Positioned).
class FloatingExtWindow extends StatefulWidget {
  final ChromeExt ext;
  final String path;
  final String tabUrl;
  final String tabTitle;
  final Size area;
  final void Function(String url) onOpenTab;
  final Future<String> Function(String code) execInTab;
  final VoidCallback onClose;

  const FloatingExtWindow({
    super.key,
    required this.ext,
    required this.path,
    required this.tabUrl,
    required this.tabTitle,
    required this.area,
    required this.onOpenTab,
    required this.execInTab,
    required this.onClose,
  });

  @override
  State<FloatingExtWindow> createState() => _FloatingExtWindowState();
}

class _FloatingExtWindowState extends State<FloatingExtWindow> {
  late Offset _pos;
  late Size _size;
  InAppWebViewController? _c;
  String _path = '';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _path = widget.path;
    final w = math.min(380.0, widget.area.width - 16);
    final h = math.min(560.0, widget.area.height * .72);
    _size = Size(w, h);
    _pos = Offset((widget.area.width - w) / 2, 24);
  }

  Offset _clampPos(Offset o) => Offset(
        o.dx.clamp(0.0, math.max(0.0, widget.area.width - _size.width)).toDouble(),
        o.dy.clamp(0.0, math.max(0.0, widget.area.height - 40)).toDouble(),
      );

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
    await _c?.loadUrl(urlRequest: URLRequest(url: WebUri('$base$path')));
  }

  dynamic _parse(String r) {
    try {
      return jsonDecode(r);
    } catch (_) {
      return r;
    }
  }

  Future<dynamic> _onHost(List<dynamic> args) async {
    if (args.isEmpty || args[0] is! Map) return null;
    final d = Map<String, dynamic>.from(args[0] as Map);
    switch ((d['op'] ?? '').toString()) {
      case 'close':
        widget.onClose();
        return true;
      case 'openTab':
        final u = (d['url'] ?? '').toString();
        if (u.startsWith('http')) {
          widget.onOpenTab(u);
          widget.onClose();
        }
        return true;
      case 'openOptions':
        final o = widget.ext.options;
        if (o != null) _load(o);
        return true;
      case 'exec':
        return _parse(await widget.execInTab((d['code'] ?? '').toString()));
      case 'execFiles':
        final root = await ChromeExtStore.root();
        final b = StringBuffer();
        for (final f in ((d['files'] ?? []) as List)) {
          final path = f.toString().replaceAll('\\', '/').replaceAll(RegExp(r'^\.?/'), '');
          if (path.contains('..')) continue;
          final file = File('${root.path}/${widget.ext.id}/files/$path');
          if (await file.exists()) b.writeln(await file.readAsString());
        }
        return _parse(await widget.execInTab(b.toString()));
    }
    return null;
  }

  Widget _titleBar(ColorScheme cs) {
    final e = widget.ext;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (d) => setState(() => _pos = _clampPos(_pos + d.delta)),
      child: Container(
        height: 42,
        padding: const EdgeInsets.only(left: 12, right: 4),
        color: cs.surfaceContainerHigh,
        child: Row(
          children: [
            e.icon != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: Image.memory(e.icon!,
                        width: 20,
                        height: 20,
                        errorBuilder: (_, __, ___) => const Icon(Icons.extension_rounded, size: 20)),
                  )
                : const Icon(Icons.extension_rounded, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(e.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
            ),
            if (e.options != null && _path != e.options)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Opsi',
                icon: const Icon(Icons.settings_outlined, size: 20),
                onPressed: () => _load(e.options!),
              ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Muat ulang',
              icon: const Icon(Icons.refresh_rounded, size: 20),
              onPressed: () => _load(_path),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Tutup',
              icon: const Icon(Icons.close_rounded, size: 22),
              onPressed: widget.onClose,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Positioned(
      left: _pos.dx,
      top: _pos.dy,
      width: _size.width,
      height: _size.height,
      child: Material(
        elevation: 18,
        color: cs.surface,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            _titleBar(cs),
            Expanded(
              child: _error != null
                  ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!)))
                  : Stack(
                      children: [
                        InAppWebView(
                          initialSettings: InAppWebViewSettings(
                            javaScriptEnabled: true,
                            userAgent: Store.cleanUA,
                            supportMultipleWindows: false,
                            useShouldOverrideUrlLoading: true,
                            transparentBackground: false,
                          ),
                          onWebViewCreated: (c) {
                            _c = c;
                            c.addJavaScriptHandler(handlerName: 'LanfaHost', callback: _onHost);
                            _load(_path);
                          },
                          onLoadStop: (c, u) {
                            if (mounted) setState(() => _loading = false);
                          },
                          shouldOverrideUrlLoading: (c, a) async {
                            final u = Uri.tryParse(a.request.url?.toString() ?? '');
                            if (u == null) return NavigationActionPolicy.CANCEL;
                            if (u.host == '127.0.0.1' ||
                                u.scheme == 'about' ||
                                u.scheme == 'data' ||
                                u.scheme == 'blob') {
                              return NavigationActionPolicy.ALLOW;
                            }
                            if (u.scheme == 'http' || u.scheme == 'https') {
                              widget.onOpenTab(u.toString());
                              widget.onClose();
                            }
                            return NavigationActionPolicy.CANCEL;
                          },
                        ),
                        if (_loading) const LinearProgressIndicator(minHeight: 2),
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanUpdate: (d) => setState(() {
                              _size = Size(
                                (_size.width + d.delta.dx)
                                    .clamp(240.0, math.max(240.0, widget.area.width - _pos.dx))
                                    .toDouble(),
                                (_size.height + d.delta.dy)
                                    .clamp(200.0, math.max(200.0, widget.area.height - _pos.dy))
                                    .toDouble(),
                              );
                            }),
                            child: Container(
                              width: 32,
                              height: 32,
                              alignment: Alignment.bottomRight,
                              padding: const EdgeInsets.all(4),
                              child: Icon(Icons.south_east_rounded,
                                  size: 16, color: cs.onSurfaceVariant),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
