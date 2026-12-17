import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'browser_tab.dart';
import 'store.dart';
import 'ui.dart';
import 'log.dart';

// ======================= Palet (mirip Chrome DevTools) =======================
class _Pal {
  final Color bg, bar, border, text, dim, accent, sel, tag, attr, val, comment;
  final Color errFg, errBg, warnFg, warnBg;
  const _Pal({
    required this.bg,
    required this.bar,
    required this.border,
    required this.text,
    required this.dim,
    required this.accent,
    required this.sel,
    required this.tag,
    required this.attr,
    required this.val,
    required this.comment,
    required this.errFg,
    required this.errBg,
    required this.warnFg,
    required this.warnBg,
  });

  static const dark = _Pal(
    bg: Color(0xFF202124),
    bar: Color(0xFF292A2D),
    border: Color(0xFF3C4043),
    text: Color(0xFFE8EAED),
    dim: Color(0xFF9AA0A6),
    accent: Color(0xFF8AB4F8),
    sel: Color(0xFF334155),
    tag: Color(0xFF5DB0D7),
    attr: Color(0xFF9BBBDC),
    val: Color(0xFFF29766),
    comment: Color(0xFF898989),
    errFg: Color(0xFFFF8080),
    errBg: Color(0xFF290000),
    warnFg: Color(0xFFF0D473),
    warnBg: Color(0xFF332B00),
  );

  static const light = _Pal(
    bg: Color(0xFFFFFFFF),
    bar: Color(0xFFF1F3F4),
    border: Color(0xFFDADCE0),
    text: Color(0xFF202124),
    dim: Color(0xFF5F6368),
    accent: Color(0xFF1A73E8),
    sel: Color(0xFFCFE8FC),
    tag: Color(0xFF881280),
    attr: Color(0xFF994500),
    val: Color(0xFF1A1AA6),
    comment: Color(0xFF236E25),
    errFg: Color(0xFFD93025),
    errBg: Color(0xFFFFF0F0),
    warnFg: Color(0xFF5C3C00),
    warnBg: Color(0xFFFFFBE6),
  );
}

const _mono = TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.35);

void _copy(BuildContext c, String text, {String msg = 'Disalin'}) {
  Clipboard.setData(ClipboardData(text: text));
  ScaffoldMessenger.maybeOf(c)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 1)));
}

String _fmtBytes(int b) {
  if (b <= 0) return '0 B';
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(1)} kB';
  return '${(b / 1048576).toStringAsFixed(2)} MB';
}

String _fmtMs(int ms) => ms >= 1000 ? '${(ms / 1000).toStringAsFixed(2)} s' : '$ms ms';

dynamic _json(String raw) {
  try {
    return jsonDecode(raw);
  } catch (_) {
    return null;
  }
}

// ======================= Panel utama (docked di bawah halaman) =======================
class DevToolsPanel extends StatefulWidget {
  final BrowserTab tab;
  final double height;
  final void Function(double dy) onResize;
  final VoidCallback onClose;
  const DevToolsPanel({
    super.key,
    required this.tab,
    required this.height,
    required this.onResize,
    required this.onClose,
  });

  @override
  State<DevToolsPanel> createState() => _DevToolsPanelState();
}

class _DevToolsPanelState extends State<DevToolsPanel> {
  int _tab = 0;
  final Set<int> _visited = {0};
  int _seenSeq = 0;
  bool _design = false;
  bool _outline = false;
  bool _usb = Store.usbDebug;

  static const _names = ['Elemen', 'Konsol', 'Sumber', 'Jaringan', 'Aplikasi'];

  @override
  void initState() {
    super.initState();
    widget.tab.setDevOpen(true);
    _seenSeq = widget.tab.inspectSeq;
    widget.tab.devTick.addListener(_onTick);
  }

  @override
  void dispose() {
    widget.tab.devTick.removeListener(_onTick);
    widget.tab.setDevOpen(false);
    super.dispose();
  }

  void _onTick() {
    if (widget.tab.inspectSeq != _seenSeq) {
      _seenSeq = widget.tab.inspectSeq;
      if (mounted) {
        setState(() {
          _tab = 0;
          _visited.add(0);
        });
      }
    }
  }

  Future<void> _menu(String v) async {
    final t = widget.tab;
    switch (v) {
      case 'ua':
        _pickUa();
        break;
      case 'design':
        setState(() => _design = !_design);
        t.runScript('document.designMode="${_design ? 'on' : 'off'}";');
        break;
      case 'outline':
        setState(() => _outline = !_outline);
        t.runScript(_outline
            ? 'var s=document.getElementById("lanfa-outline");if(!s){s=document.createElement("style");s.id="lanfa-outline";s.textContent="*{outline:1px solid rgba(255,0,100,.5)!important}";document.head.appendChild(s);}'
            : 'var s=document.getElementById("lanfa-outline");if(s)s.remove();');
        break;
      case 'usb':
        setState(() => _usb = !_usb);
        Store.setUsbDebug(_usb);
        try {
          await InAppWebViewController.setWebContentsDebuggingEnabled(_usb);
        } catch (e, s) { logErr(e, s); }
        break;
      case 'info':
        _info();
        break;
    }
  }

  Future<void> _pickUa() async {
    final t = widget.tab;
    final ctl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('User-Agent'),
        children: [
          for (final e in kUaPresets.entries)
            ListTile(
              dense: true,
              leading: Icon(t.uaName == e.key ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text(e.key),
              onTap: () {
                Navigator.pop(ctx);
                t.setUA(e.key, e.value);
              },
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: TextField(
              controller: ctl,
              style: _mono,
              decoration: InputDecoration(
                hintText: 'User-Agent kustom',
                isDense: true,
                suffixIcon: IconButton(
                  icon: const Icon(Icons.check_rounded),
                  onPressed: () {
                    final v = ctl.text.trim();
                    if (v.isEmpty) return;
                    Navigator.pop(ctx);
                    t.setUA('Kustom', v);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _info() async {
    final raw = await widget.tab.evalString(
        'JSON.stringify({ua:navigator.userAgent,vp:innerWidth+" x "+innerHeight,dpr:devicePixelRatio,nodes:document.getElementsByTagName("*").length,res:performance.getEntriesByType("resource").length,dcl:(function(){var n=performance.getEntriesByType("navigation")[0];return n?Math.round(n.domContentLoadedEventEnd):0;})(),load:(function(){var n=performance.getEntriesByType("navigation")[0];return n?Math.round(n.loadEventEnd):0;})(),size:document.documentElement.outerHTML.length,charset:document.characterSet,lang:document.documentElement.lang,ref:document.referrer})');
    if (!mounted) return;
    final m = (_json(raw) as Map?) ?? {};
    String g(String k) => (m[k] ?? '-').toString();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Info halaman'),
        content: SingleChildScrollView(
          child: SelectableText(
            'URL: ${widget.tab.url}\n'
            'Judul: ${widget.tab.title}\n'
            'Viewport: ${g('vp')} (DPR ${g('dpr')})\n'
            'Elemen DOM: ${g('nodes')}\n'
            'Resource: ${g('res')}\n'
            'DOMContentLoaded: ${g('dcl')} ms\n'
            'Load: ${g('load')} ms\n'
            'Ukuran HTML: ${g('size')} karakter\n'
            'Charset: ${g('charset')}  Lang: ${g('lang')}\n'
            'Referrer: ${g('ref')}\n\n'
            'User-Agent:\n${g('ua')}',
            style: _mono,
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tutup'))],
      ),
    );
  }

  Widget _view(int i, _Pal p) {
    if (!_visited.contains(i)) return const SizedBox.shrink();
    switch (i) {
      case 0:
        return _ElementsView(tab: widget.tab, p: p);
      case 1:
        return _ConsoleView(tab: widget.tab, p: p);
      case 2:
        return _SourcesView(tab: widget.tab, p: p);
      case 3:
        return _NetworkView(tab: widget.tab, p: p);
      default:
        return _AppView(tab: widget.tab, p: p);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark ? _Pal.dark : _Pal.light;
    return Container(
      height: widget.height,
      decoration: BoxDecoration(color: p.bg, border: Border(top: BorderSide(color: p.border))),
      child: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: (d) => widget.onResize(-d.delta.dy),
            child: Container(
              height: 14,
              color: p.bar,
              alignment: Alignment.center,
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: p.dim.withValues(alpha: .5),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
          Container(
            height: 38,
            color: p.bar,
            child: Row(
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Pilih elemen di halaman',
                  icon: Icon(Icons.ads_click_rounded, color: p.accent, size: 20),
                  onPressed: widget.tab.startInspect,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < _names.length; i++)
                          InkWell(
                            onTap: () => setState(() {
                              _tab = i;
                              _visited.add(i);
                            }),
                            child: Container(
                              height: 38,
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    color: _tab == i ? p.accent : Colors.transparent,
                                    width: 2,
                                  ),
                                ),
                              ),
                              child: Text(
                                _names[i],
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: _tab == i ? FontWeight.w600 : FontWeight.w400,
                                  color: _tab == i ? p.accent : p.dim,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert_rounded, color: p.dim, size: 20),
                  onSelected: _menu,
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'ua', child: Text('Ganti User-Agent…')),
                    CheckedPopupMenuItem(
                        value: 'design', checked: _design, child: const Text('Edit halaman (designMode)')),
                    CheckedPopupMenuItem(
                        value: 'outline', checked: _outline, child: const Text('Outline semua elemen')),
                    CheckedPopupMenuItem(
                        value: 'usb', checked: _usb, child: const Text('USB debugging (chrome://inspect)')),
                    const PopupMenuItem(value: 'info', child: Text('Info halaman')),
                  ],
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Tutup DevTools',
                  icon: Icon(Icons.close_rounded, color: p.dim, size: 22),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: p.border),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [for (var i = 0; i < _names.length; i++) _view(i, p)],
            ),
          ),
        ],
      ),
    );
  }
}

// ======================= ELEMEN =======================
class _El {
  final List<int> path;
  final int t; // 1 elemen, 3 teks, 8 komentar
  final String tag;
  final List<List<String>> attrs;
  final int n;
  final String text;
  _El(this.path, this.t, this.tag, this.attrs, this.n, this.text);
  String get key => path.join('.');
}

class _Row {
  final _El e;
  final int depth;
  final bool closing;
  final bool open;
  _Row(this.e, this.depth, {this.closing = false, this.open = false});
}

class _ElementsView extends StatefulWidget {
  final BrowserTab tab;
  final _Pal p;
  const _ElementsView({required this.tab, required this.p});

  @override
  State<_ElementsView> createState() => _ElementsViewState();
}

class _ElementsViewState extends State<_ElementsView> {
  _El? _root;
  String _doctype = '';
  final Map<String, List<_El>> _kids = {};
  final Set<String> _open = {};
  _El? _sel;
  Map<String, dynamic>? _info;
  int _pane = 0;
  int _seenSeq = 0;
  String _cfilter = '';
  bool _loading = true;

  _Pal get p => widget.p;
  BrowserTab get tab => widget.tab;

  @override
  void initState() {
    super.initState();
    _seenSeq = tab.inspectSeq;
    tab.devTick.addListener(_onTick);
    tab.loadTick.addListener(_reload);
    _init();
  }

  @override
  void dispose() {
    tab.devTick.removeListener(_onTick);
    tab.loadTick.removeListener(_reload);
    tab.runScript('window.__lx&&__lx.unhl();');
    super.dispose();
  }

  void _onTick() {
    if (tab.inspectSeq != _seenSeq) {
      _seenSeq = tab.inspectSeq;
      final path = tab.inspected?['path'];
      if (path is List) _reveal(path.map((e) => (e as num).toInt()).toList());
    }
  }

  void _reload() {
    _kids.clear();
    _open.clear();
    _sel = null;
    _info = null;
    _init();
  }

  Future<void> _init() async {
    setState(() => _loading = true);
    await tab.ensureHelper();
    final m = _json(await tab.evalString('__lx.root()'));
    if (m is Map) {
      _doctype = (m['doctype'] ?? '').toString();
      _root = _El([], 1, 'html', _attrs(m['a']), (m['n'] as num?)?.toInt() ?? 0, '');
      _open.add('');
      await _loadKids(_root!);
      for (final k in _kids[''] ?? <_El>[]) {
        if (k.t == 1 && k.tag == 'body') {
          _open.add(k.key);
          await _loadKids(k);
        }
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  List<List<String>> _attrs(dynamic a) {
    if (a is! List) return [];
    return a.map<List<String>>((e) => [(e as List)[0].toString(), e[1].toString()]).toList();
  }

  Future<void> _loadKids(_El e) async {
    final l = _json(await tab.evalString('__lx.kids(${jsonEncode(e.path)})'));
    if (l is! List) return;
    _kids[e.key] = [
      for (final k in l)
        _El(
          [...e.path, ((k as Map)['i'] as num).toInt()],
          (k['t'] as num).toInt(),
          (k['tag'] ?? '').toString(),
          _attrs(k['a']),
          (k['n'] as num?)?.toInt() ?? 0,
          (k['s'] ?? '').toString(),
        ),
    ];
  }

  Future<void> _toggle(_El e) async {
    if (_open.contains(e.key)) {
      setState(() => _open.remove(e.key));
    } else {
      _open.add(e.key);
      if (!_kids.containsKey(e.key)) await _loadKids(e);
      if (mounted) setState(() {});
    }
  }

  Future<void> _select(_El e) async {
    if (e.t != 1) return;
    setState(() => _sel = e);
    tab.runScript('__lx.hl(${jsonEncode(e.path)});');
    final m = _json(await tab.evalString('__lx.info(${jsonEncode(e.path)})'));
    if (mounted && identical(_sel, e) && m is Map) {
      setState(() => _info = Map<String, dynamic>.from(m));
    }
  }

  Future<void> _reveal(List<int> path) async {
    final root = _root;
    if (root == null) return;
    var cur = root;
    for (var i = 0; i < path.length; i++) {
      _open.add(cur.key);
      if (!_kids.containsKey(cur.key)) await _loadKids(cur);
      _El? nxt;
      for (final k in _kids[cur.key] ?? <_El>[]) {
        if (k.path.last == path[i]) nxt = k;
      }
      if (nxt == null) break;
      cur = nxt;
    }
    if (mounted) {
      setState(() {});
      _select(cur);
    }
  }

  void _flat(_El e, int depth, List<_Row> out) {
    final open = e.t == 1 && _open.contains(e.key);
    out.add(_Row(e, depth, open: open));
    if (open) {
      for (final k in _kids[e.key] ?? <_El>[]) {
        _flat(k, depth + 1, out);
      }
      if (e.n > 0) out.add(_Row(e, depth, closing: true));
    }
  }

  List<InlineSpan> _openTag(_El e, bool open) {
    final tagS = TextStyle(color: p.tag);
    final sp = <InlineSpan>[
      TextSpan(text: '<', style: tagS),
      TextSpan(text: e.tag, style: tagS),
    ];
    for (final a in e.attrs) {
      sp.add(TextSpan(text: ' ${a[0]}', style: TextStyle(color: p.attr)));
      if (a[1].isNotEmpty) {
        sp.add(TextSpan(text: '="', style: TextStyle(color: p.dim)));
        sp.add(TextSpan(text: a[1], style: TextStyle(color: p.val)));
        sp.add(TextSpan(text: '"', style: TextStyle(color: p.dim)));
      }
    }
    sp.add(TextSpan(text: '>', style: tagS));
    if (!open && e.n > 0) {
      sp.add(TextSpan(text: '…', style: TextStyle(color: p.dim)));
      sp.add(TextSpan(text: '</${e.tag}>', style: tagS));
    }
    return sp;
  }

  Widget _rowW(_Row r) {
    final e = r.e;
    final selected = !r.closing && e.t == 1 && identical(e, _sel);
    Widget content;
    if (r.closing) {
      content = Text.rich(TextSpan(
          text: '</${e.tag}>', style: TextStyle(color: p.tag)));
    } else if (e.t == 1) {
      content = Text.rich(TextSpan(children: _openTag(e, r.open)));
    } else if (e.t == 3) {
      content = Text(e.text, style: TextStyle(color: p.text));
    } else {
      content = Text('<!-- ${e.text} -->', style: TextStyle(color: p.comment));
    }
    final hasKids = !r.closing && e.t == 1 && e.n > 0;
    return InkWell(
      onTap: (!r.closing && e.t == 1) ? () => _select(e) : null,
      onLongPress: (!r.closing && e.t == 1) ? () => _menu(e) : null,
      child: Container(
        color: selected ? p.sel : null,
        padding: EdgeInsets.only(left: 4.0 + r.depth * 14, right: 8, top: 3, bottom: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 20,
              child: hasKids
                  ? InkWell(
                      onTap: () => _toggle(e),
                      child: Icon(r.open ? Icons.arrow_drop_down : Icons.arrow_right,
                          size: 20, color: p.dim),
                    )
                  : null,
            ),
            Expanded(child: DefaultTextStyle(style: _mono.copyWith(color: p.text), child: content)),
          ],
        ),
      ),
    );
  }

  // ---- menu aksi elemen ----
  void _menu(_El e) {
    final path = jsonEncode(e.path);
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget item(IconData i, String t, VoidCallback f) => ListTile(
              dense: true,
              leading: Icon(i, size: 20),
              title: Text(t),
              onTap: () {
                Navigator.pop(ctx);
                f();
              },
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              item(Icons.copy, 'Salin outerHTML', () async {
                final h = await tab.evalString('__lx.html($path)');
                if (mounted) _copy(context, h);
              }),
              item(Icons.copy_all_outlined, 'Salin selector', () async {
                final h = await tab.evalString('__lx.selector($path)');
                if (mounted) _copy(context, h);
              }),
              item(Icons.edit_outlined, 'Edit sebagai HTML', () => _editHtml(e)),
              item(Icons.visibility_off_outlined, 'Sembunyikan / tampilkan', () {
                tab.runScript('__lx.hide($path);');
              }),
              item(Icons.delete_outline_rounded, 'Hapus node', () async {
                final ok = await confirm(context,
                    title: 'Hapus node <${e.tag}>?',
                    message: 'Hanya mengubah halaman saat ini, bukan situs aslinya.',
                    confirmText: 'Hapus',
                    destructive: true);
                if (!ok) return;
                await tab.evalString('__lx.del($path)');
                _reload();
              }),
            ],
          ),
        );
      },
    );
  }

  Future<void> _editHtml(_El e) async {
    final path = jsonEncode(e.path);
    final html = await tab.evalString('__lx.html($path)');
    if (!mounted) return;
    final ctl = TextEditingController(text: html);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit sebagai HTML'),
        content: TextField(
          controller: ctl,
          maxLines: 12,
          minLines: 6,
          style: _mono,
          autocorrect: false,
          enableSuggestions: false,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Terapkan')),
        ],
      ),
    );
    if (r == null) return;
    await tab.evalString('__lx.setHtml($path,${jsonEncode(r)})');
    _reload();
  }

  // ---- panel Styles / Computed / Layout ----
  Future<void> _editDecl(String prop, String value) async {
    final s = _sel;
    if (s == null) return;
    final ctl = TextEditingController(text: value);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(prop, style: _mono),
        content: TextField(controller: ctl, style: _mono, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Terapkan')),
        ],
      ),
    );
    if (r == null) return;
    await tab.evalString('__lx.setStyle(${jsonEncode(s.path)},${jsonEncode(prop)},${jsonEncode(r)})');
    _select(s);
  }

  Future<void> _addDecl() async {
    final s = _sel;
    if (s == null) return;
    final ctl = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah properti'),
        content: TextField(
          controller: ctl,
          style: _mono,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'color: red'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Tambah')),
        ],
      ),
    );
    if (r == null || !r.contains(':')) return;
    final i = r.indexOf(':');
    await tab.evalString(
        '__lx.setStyle(${jsonEncode(s.path)},${jsonEncode(r.substring(0, i).trim())},${jsonEncode(r.substring(i + 1).trim().replaceAll(';', ''))})');
    _select(s);
  }

  Widget _decl(String prop, String value, String prio, {bool editable = true}) {
    return InkWell(
      onTap: editable ? () => _editDecl(prop, value) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 1, 8, 1),
        child: Text.rich(
          TextSpan(children: [
            TextSpan(text: prop, style: TextStyle(color: p.attr)),
            TextSpan(text: ': ', style: TextStyle(color: p.text)),
            TextSpan(text: value, style: TextStyle(color: p.val)),
            if (prio.isNotEmpty) TextSpan(text: ' !$prio', style: TextStyle(color: p.val)),
            TextSpan(text: ';', style: TextStyle(color: p.text)),
          ]),
          style: _mono,
        ),
      ),
    );
  }

  Widget _stylesPane() {
    final info = _info;
    if (info == null) return const SizedBox.shrink();
    final inline = (info['inline'] as List? ?? []);
    final rules = (info['rules'] as List? ?? []);
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 6),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Expanded(
                child: Text('element.style {',
                    style: _mono.copyWith(color: p.text, fontWeight: FontWeight.w600)),
              ),
              InkWell(
                onTap: _addDecl,
                child: Icon(Icons.add_rounded, size: 18, color: p.accent),
              ),
            ],
          ),
        ),
        for (final d in inline) _decl(d[0].toString(), d[1].toString(), d[2].toString()),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          child: Text('}', style: _mono.copyWith(color: p.text)),
        ),
        for (final r in rules) ...[
          Divider(height: 1, color: p.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text('${r['s']} {', style: _mono.copyWith(color: p.text)),
                ),
                Text(r['src'].toString(), style: TextStyle(color: p.dim, fontSize: 11)),
              ],
            ),
          ),
          for (final d in (r['p'] as List))
            _decl(d[0].toString(), d[1].toString(), d[2].toString()),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
            child: Text('}', style: _mono.copyWith(color: p.text)),
          ),
        ],
      ],
    );
  }

  Widget _computedPane() {
    final comp = Map<String, dynamic>.from((_info?['comp'] as Map?) ?? {});
    final f = _cfilter.toLowerCase();
    final keys = comp.keys.where((k) => f.isEmpty || k.contains(f)).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
          child: TextField(
            style: _mono.copyWith(color: p.text),
            onChanged: (v) => setState(() => _cfilter = v),
            decoration: InputDecoration(
              hintText: 'Filter',
              hintStyle: TextStyle(color: p.dim),
              isDense: true,
              prefixIcon: Icon(Icons.filter_alt_outlined, size: 18, color: p.dim),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              for (final k in keys)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 130,
                        child: Text(k, style: _mono.copyWith(color: p.attr)),
                      ),
                      Expanded(
                        child: Text(comp[k].toString(), style: _mono.copyWith(color: p.text)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _layoutPane() {
    final info = _info;
    if (info == null) return const SizedBox.shrink();
    final box = Map<String, dynamic>.from((info['box'] as Map?) ?? {});
    List<String> sides(String k) =>
        ((box[k] as List?) ?? [0, 0, 0, 0]).map((e) => _n(e)).toList();
    final m = sides('m'), b = sides('b'), pd = sides('p');
    Widget side(String v) => Text(v, style: TextStyle(fontSize: 11, color: const Color(0xFF202124)));
    Widget layer(String name, Color c, List<String> s, Widget child) => Container(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          decoration: BoxDecoration(
            color: c,
            border: Border.all(color: Colors.black26, style: BorderStyle.solid),
          ),
          child: Column(
            children: [
              Row(children: [
                Text(name, style: const TextStyle(fontSize: 9, color: Color(0xFF202124))),
                Expanded(child: Center(child: side(s[0]))),
              ]),
              Row(
                children: [
                  side(s[3]),
                  const SizedBox(width: 6),
                  Expanded(child: child),
                  const SizedBox(width: 6),
                  side(s[1]),
                ],
              ),
              side(s[2]),
            ],
          ),
        );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: layer(
          'margin',
          const Color(0xFFF9CC9D),
          m,
          layer(
            'border',
            const Color(0xFFFDDD9B),
            b,
            layer(
              'padding',
              const Color(0xFFC3D08B),
              pd,
              Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                color: const Color(0xFF8CB6C0),
                alignment: Alignment.center,
                child: Text('${_n(info['w'])} × ${_n(info['h'])}',
                    style: const TextStyle(fontSize: 11, color: Color(0xFF202124))),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _n(dynamic v) {
    final d = (v is num) ? v.toDouble() : double.tryParse(v.toString()) ?? 0;
    return d == d.roundToDouble() ? d.toInt().toString() : d.toStringAsFixed(1);
  }

  Widget _pane2() {
    return Column(
      children: [
        Container(
          height: 32,
          color: p.bar,
          child: Row(
            children: [
              for (final e in const [(0, 'Styles'), (1, 'Computed'), (2, 'Layout')])
                InkWell(
                  onTap: () => setState(() => _pane = e.$1),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                            color: _pane == e.$1 ? p.accent : Colors.transparent, width: 2),
                      ),
                    ),
                    child: Text(e.$2,
                        style: TextStyle(
                            fontSize: 12.5, color: _pane == e.$1 ? p.accent : p.dim)),
                  ),
                ),
              const Spacer(),
              if (_info != null)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(_info!['sel'].toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.dim, fontSize: 11)),
                  ),
                ),
            ],
          ),
        ),
        Divider(height: 1, color: p.border),
        Expanded(
          child: _pane == 0 ? _stylesPane() : (_pane == 1 ? _computedPane() : _layoutPane()),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return Center(child: CircularProgressIndicator(color: p.accent));
    final root = _root;
    if (root == null) {
      return Center(
        child: Text('DOM tidak tersedia', style: TextStyle(color: p.dim)),
      );
    }
    final rows = <_Row>[];
    _flat(root, 0, rows);
    final tree = Column(
      children: [
        Expanded(
          child: ListView.builder(
            itemCount: rows.length + (_doctype.isEmpty ? 0 : 1),
            itemBuilder: (_, i) {
              if (_doctype.isNotEmpty) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(24, 4, 8, 2),
                    child: Text(_doctype, style: _mono.copyWith(color: p.comment)),
                  );
                }
                return _rowW(rows[i - 1]);
              }
              return _rowW(rows[i]);
            },
          ),
        ),
      ],
    );
    if (_sel == null) return tree;
    return Column(
      children: [
        Expanded(flex: 5, child: tree),
        Divider(height: 1, color: p.border),
        Expanded(flex: 4, child: _pane2()),
      ],
    );
  }
}

// ======================= KONSOL =======================
class _ConsoleView extends StatefulWidget {
  final BrowserTab tab;
  final _Pal p;
  const _ConsoleView({required this.tab, required this.p});

  @override
  State<_ConsoleView> createState() => _ConsoleViewState();
}

class _ConsoleViewState extends State<_ConsoleView> {
  final _in = TextEditingController();
  final _filter = TextEditingController();
  String _level = 'all';

  _Pal get p => widget.p;
  BrowserTab get tab => widget.tab;

  @override
  void dispose() {
    _in.dispose();
    _filter.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final code = _in.text.trim();
    if (code.isEmpty) return;
    _in.clear();
    tab.addLog('in', code);
    final r = await tab.evalExpr(code);
    tab.addLog(r.startsWith('Error:') ? 'error' : 'out', r);
  }

  Widget _msg(LogLine l) {
    var fg = p.text;
    Color? bg;
    Widget lead = const SizedBox.shrink();
    switch (l.level) {
      case 'error':
        fg = p.errFg;
        bg = p.errBg;
        lead = Icon(Icons.cancel_rounded, size: 14, color: p.errFg);
        break;
      case 'warning':
        fg = p.warnFg;
        bg = p.warnBg;
        lead = Icon(Icons.warning_amber_rounded, size: 14, color: p.warnFg);
        break;
      case 'info':
        lead = Icon(Icons.info_outline_rounded, size: 14, color: p.accent);
        break;
      case 'in':
        lead = Text('›', style: TextStyle(color: p.accent, fontSize: 16, height: 1));
        break;
      case 'out':
        lead = Text('‹', style: TextStyle(color: p.dim, fontSize: 16, height: 1));
        break;
    }
    return Container(
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: p.border.withValues(alpha: .5))),
      ),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 20, child: lead),
          Expanded(child: SelectableText(l.text, style: _mono.copyWith(color: fg))),
          if (l.count > 1)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: .3),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text('${l.count}', style: TextStyle(fontSize: 10, color: p.text)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: tab.devTick,
      builder: (_, __, ___) {
        final f = _filter.text.toLowerCase();
        final logs = tab.logs.where((l) {
          if (l.level == 'in' || l.level == 'out') return true;
          if (_level != 'all' && l.level != _level) return false;
          return f.isEmpty || l.text.toLowerCase().contains(f);
        }).toList();
        return Column(
          children: [
            Container(
              color: p.bar,
              height: 36,
              child: Row(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Bersihkan konsol',
                    icon: Icon(Icons.block_rounded, size: 18, color: p.dim),
                    onPressed: () {
                      tab.logs.clear();
                      tab.devTick.value++;
                    },
                  ),
                  Expanded(
                    child: TextField(
                      controller: _filter,
                      onChanged: (_) => setState(() {}),
                      style: TextStyle(fontSize: 12.5, color: p.text),
                      decoration: InputDecoration(
                        hintText: 'Filter',
                        hintStyle: TextStyle(color: p.dim, fontSize: 12.5),
                        isDense: true,
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Level log',
                    onSelected: (v) => setState(() => _level = v),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          Text(_level == 'all' ? 'Semua level' : _level,
                              style: TextStyle(fontSize: 12, color: p.dim)),
                          Icon(Icons.arrow_drop_down, size: 18, color: p.dim),
                        ],
                      ),
                    ),
                    itemBuilder: (_) => [
                      for (final l in const ['all', 'error', 'warning', 'info', 'log', 'debug'])
                        PopupMenuItem(value: l, child: Text(l == 'all' ? 'Semua level' : l)),
                    ],
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Salin semua',
                    icon: Icon(Icons.copy_all_outlined, size: 18, color: p.dim),
                    onPressed: () =>
                        _copy(context, tab.logs.map((e) => '[${e.level}] ${e.text}').join('\n')),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.border),
            Expanded(
              child: logs.isEmpty
                  ? Center(
                      child: Text('Belum ada pesan konsol',
                          style: TextStyle(color: p.dim, fontSize: 12.5)),
                    )
                  : ListView.builder(
                      reverse: true,
                      itemCount: logs.length,
                      itemBuilder: (_, i) => _msg(logs[logs.length - 1 - i]),
                    ),
            ),
            Divider(height: 1, color: p.border),
            Container(
              color: p.bg,
              padding: const EdgeInsets.fromLTRB(10, 2, 4, 2),
              child: Row(
                children: [
                  Text('›', style: TextStyle(color: p.accent, fontSize: 18)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _in,
                      style: _mono.copyWith(color: p.text),
                      autocorrect: false,
                      enableSuggestions: false,
                      onSubmitted: (_) => _run(),
                      decoration: InputDecoration(
                        hintText: 'Ketik JavaScript, mis. document.title',
                        hintStyle: TextStyle(color: p.dim, fontSize: 12),
                        isDense: true,
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.play_arrow_rounded, color: p.accent),
                    onPressed: _run,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// ======================= SUMBER =======================
class _Src {
  final String label;
  final String kind; // doc, js, css
  final String url;
  final int idx;
  final String sub;
  _Src(this.label, this.kind, this.url, this.idx, this.sub);
}

class _SourcesView extends StatefulWidget {
  final BrowserTab tab;
  final _Pal p;
  const _SourcesView({required this.tab, required this.p});

  @override
  State<_SourcesView> createState() => _SourcesViewState();
}

class _SourcesViewState extends State<_SourcesView> {
  final List<_Src> _items = [];
  bool _loading = true;
  _Src? _open;
  String _text = '';
  bool _loadingText = false;

  _Pal get p => widget.p;
  BrowserTab get tab => widget.tab;

  @override
  void initState() {
    super.initState();
    tab.loadTick.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    tab.loadTick.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final m = _json(await tab.evalString(
        'JSON.stringify({page:location.href,sc:Array.prototype.map.call(document.scripts,function(s,i){return {src:s.src||"",i:i,len:s.src?0:s.textContent.length};}),cs:Array.prototype.map.call(document.styleSheets,function(s,i){return {href:s.href||"",i:i};})})'));
    _items.clear();
    _open = null;
    if (m is Map) {
      final page = (m['page'] ?? '').toString();
      _items.add(_Src('(index)', 'doc', page, 0, hostOf(page)));
      for (final s in (m['sc'] as List? ?? [])) {
        final src = (s['src'] ?? '').toString();
        _items.add(src.isEmpty
            ? _Src('<script> inline #${s['i']}', 'js', '', (s['i'] as num).toInt(), '${s['len']} karakter')
            : _Src(_name(src), 'js', src, (s['i'] as num).toInt(), hostOf(src)));
      }
      for (final s in (m['cs'] as List? ?? [])) {
        final href = (s['href'] ?? '').toString();
        _items.add(href.isEmpty
            ? _Src('<style> inline #${s['i']}', 'css', '', (s['i'] as num).toInt(), 'inline')
            : _Src(_name(href), 'css', href, (s['i'] as num).toInt(), hostOf(href)));
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  String _name(String url) {
    final u = Uri.tryParse(url);
    if (u != null && u.pathSegments.isNotEmpty && u.pathSegments.last.isNotEmpty) {
      return u.pathSegments.last;
    }
    return hostOf(url);
  }

  Future<void> _openSrc(_Src s) async {
    setState(() {
      _open = s;
      _text = '';
      _loadingText = true;
    });
    String js;
    if (s.kind == 'doc') {
      js = '(document.doctype?"<!DOCTYPE html>\\n":"")+document.documentElement.outerHTML';
    } else if (s.url.isEmpty) {
      js = s.kind == 'js'
          ? 'document.scripts[${s.idx}].textContent'
          : 'document.styleSheets[${s.idx}].ownerNode.textContent';
    } else {
      js = '(function(u){try{var x=new XMLHttpRequest();x.open("GET",u,false);x.send();return x.responseText;}catch(e){return "Gagal memuat: "+e;}})(${jsonEncode(s.url)})';
    }
    final t = await tab.evalString(js);
    if (mounted && identical(_open, s)) {
      setState(() {
        _text = t;
        _loadingText = false;
      });
    }
  }

  Widget _viewer() {
    final s = _open!;
    final all = _text.split('\n');
    final lines = all.length > 4000 ? all.sublist(0, 4000) : all;
    var maxLen = 40;
    for (final l in lines) {
      if (l.length > maxLen) maxLen = l.length;
    }
    if (maxLen > 600) maxLen = 600;
    return Column(
      children: [
        Container(
          color: p.bar,
          height: 36,
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.arrow_back_rounded, size: 20, color: p.dim),
                onPressed: () => setState(() => _open = null),
              ),
              Expanded(
                child: Text(s.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.text, fontSize: 13)),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.copy_all_outlined, size: 18, color: p.dim),
                onPressed: () => _copy(context, _text),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: p.border),
        Expanded(
          child: _loadingText
              ? Center(child: CircularProgressIndicator(color: p.accent))
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: maxLen * 7.4 + 60,
                    child: ListView.builder(
                      itemCount: lines.length + (all.length > 4000 ? 1 : 0),
                      itemBuilder: (_, i) {
                        if (i >= lines.length) {
                          return Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text('… dipotong (${all.length} baris). Gunakan Salin untuk semuanya.',
                                style: TextStyle(color: p.dim, fontSize: 11)),
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 44,
                              child: Text('${i + 1}  ',
                                  textAlign: TextAlign.right,
                                  style: _mono.copyWith(color: p.dim, fontSize: 11)),
                            ),
                            Expanded(
                              child: Text(lines[i], style: _mono.copyWith(color: p.text, fontSize: 11)),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_open != null) return _viewer();
    if (_loading) return Center(child: CircularProgressIndicator(color: p.accent));
    Widget head(String t) => Container(
          width: double.infinity,
          color: p.bar,
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Text(t, style: TextStyle(color: p.dim, fontSize: 12, fontWeight: FontWeight.w600)),
        );
    Widget tile(_Src s) => ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          leading: Icon(
            s.kind == 'doc'
                ? Icons.description_outlined
                : (s.kind == 'js' ? Icons.javascript_rounded : Icons.palette_outlined),
            size: 18,
            color: s.kind == 'js' ? const Color(0xFFF0B429) : p.accent,
          ),
          title: Text(s.label, style: TextStyle(color: p.text, fontSize: 13)),
          subtitle: Text(s.sub, style: TextStyle(color: p.dim, fontSize: 11)),
          onTap: () => _openSrc(s),
        );
    final docs = _items.where((e) => e.kind == 'doc');
    final js = _items.where((e) => e.kind == 'js');
    final css = _items.where((e) => e.kind == 'css');
    return ListView(
      children: [
        head('Halaman'),
        for (final s in docs) tile(s),
        if (js.isNotEmpty) head('Skrip (${js.length})'),
        for (final s in js) tile(s),
        if (css.isNotEmpty) head('Stylesheet (${css.length})'),
        for (final s in css) tile(s),
      ],
    );
  }
}

// ======================= JARINGAN =======================
class _Net {
  String url = '', name = '', host = '', type = 'other', method = 'GET', proto = '', ct = '';
  int status = 0, size = 0, ms = 0, start = 0, end = 0;
  int dns = 0, con = 0, ssl = 0, req = 0, ttfb = 0, dl = 0;
  Map<String, dynamic> reqH = {}, resH = {};
  String? body, err;
}

const _netJs =
    '(function(){var res=performance.getEntriesByType("resource").map(function(e){return {n:e.name,t:e.initiatorType,st:Math.round(e.startTime),d:Math.round(e.duration),s:e.transferSize||0,eb:e.encodedBodySize||0,c:e.responseStatus||0,p:e.nextHopProtocol||"",dns:Math.round(e.domainLookupEnd-e.domainLookupStart),con:Math.round(e.connectEnd-e.connectStart),ssl:e.secureConnectionStart>0?Math.round(e.connectEnd-e.secureConnectionStart):0,req:Math.round(e.responseStart-e.requestStart),ttfb:Math.round(e.responseStart-e.startTime),dl:Math.round(e.responseEnd-e.responseStart)};});var nav=performance.getEntriesByType("navigation")[0];var doc=nav?{n:location.href,t:"navigation",st:0,d:Math.round(nav.duration),s:nav.transferSize||0,eb:nav.encodedBodySize||0,c:nav.responseStatus||200,p:nav.nextHopProtocol||"",dns:Math.round(nav.domainLookupEnd-nav.domainLookupStart),con:Math.round(nav.connectEnd-nav.connectStart),ssl:nav.secureConnectionStart>0?Math.round(nav.connectEnd-nav.secureConnectionStart):0,req:Math.round(nav.responseStart-nav.requestStart),ttfb:Math.round(nav.responseStart-nav.startTime),dl:Math.round(nav.responseEnd-nav.responseStart)}:null;return JSON.stringify({res:doc?[doc].concat(res):res,hook:(window.__lxNet||[]),end:Math.round(performance.now())});})()';

String _typeOf(String init, String url) {
  final path = (Uri.tryParse(url)?.path ?? '').toLowerCase();
  final dot = path.lastIndexOf('.');
  final ext = dot >= 0 ? path.substring(dot + 1) : '';
  if (init == 'navigation') return 'document';
  if (init == 'fetch' || init == 'xmlhttprequest' || init == 'xhr') return 'fetch/xhr';
  if (const {'js', 'mjs'}.contains(ext)) return 'script';
  if (ext == 'css') return 'stylesheet';
  if (const {'png', 'jpg', 'jpeg', 'gif', 'webp', 'svg', 'ico', 'avif', 'bmp'}.contains(ext)) return 'image';
  if (const {'woff', 'woff2', 'ttf', 'otf', 'eot'}.contains(ext)) return 'font';
  if (const {'mp4', 'webm', 'mp3', 'm4a', 'ogg', 'wav', 'm3u8', 'ts'}.contains(ext)) return 'media';
  if (init == 'script') return 'script';
  if (init == 'img' || init == 'image') return 'image';
  if (init == 'css' || init == 'link') return 'stylesheet';
  return 'other';
}

class _NetworkView extends StatefulWidget {
  final BrowserTab tab;
  final _Pal p;
  const _NetworkView({required this.tab, required this.p});

  @override
  State<_NetworkView> createState() => _NetworkViewState();
}

class _NetworkViewState extends State<_NetworkView> {
  List<_Net> _items = [];
  int _end = 1;
  bool _loading = true;
  String _filter = '';
  int _chip = 0;
  _Net? _detail;

  static const _chips = ['Semua', 'Fetch/XHR', 'Doc', 'CSS', 'JS', 'Font', 'Img', 'Media', 'Lainnya'];

  _Pal get p => widget.p;
  BrowserTab get tab => widget.tab;

  @override
  void initState() {
    super.initState();
    tab.loadTick.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    tab.loadTick.removeListener(_load);
    super.dispose();
  }

  int _i(dynamic v) => (v is num) ? v.round() : 0;

  Future<void> _load() async {
    setState(() => _loading = true);
    final m = _json(await tab.evalString(_netJs));
    final out = <_Net>[];
    if (m is Map) {
      _end = _i(m['end']) < 1 ? 1 : _i(m['end']);
      final hookBy = <String, Map>{};
      for (final h in (m['hook'] as List? ?? [])) {
        hookBy[(h['u'] ?? '').toString()] = h as Map;
      }
      final seen = <String>{};
      for (final e in (m['res'] as List? ?? [])) {
        final n = _Net();
        n.url = (e['n'] ?? '').toString();
        final u = Uri.tryParse(n.url);
        n.host = u?.host ?? '';
        n.name = (u != null && u.pathSegments.isNotEmpty && u.pathSegments.last.isNotEmpty)
            ? u.pathSegments.last
            : (n.host.isEmpty ? n.url : n.host);
        n.type = _typeOf((e['t'] ?? '').toString(), n.url);
        n.start = _i(e['st']);
        n.ms = _i(e['d']);
        n.end = n.start + n.ms;
        n.size = _i(e['s']) > 0 ? _i(e['s']) : _i(e['eb']);
        n.status = _i(e['c']);
        n.proto = (e['p'] ?? '').toString();
        n.dns = _i(e['dns']);
        n.con = _i(e['con']);
        n.ssl = _i(e['ssl']);
        n.req = _i(e['req']);
        n.ttfb = _i(e['ttfb']);
        n.dl = _i(e['dl']);
        final h = hookBy[n.url];
        if (h != null) {
          seen.add(n.url);
          n.method = (h['m'] ?? 'GET').toString();
          if (n.status == 0) n.status = _i(h['st']);
          n.reqH = Map<String, dynamic>.from((h['rh'] as Map?) ?? {});
          n.resH = Map<String, dynamic>.from((h['hh'] as Map?) ?? {});
          n.ct = (h['ct'] ?? '').toString();
          n.body = h['body']?.toString();
          n.err = h['err']?.toString();
        }
        out.add(n);
      }
      // permintaan fetch/XHR yang tidak muncul di Resource Timing (mis. gagal)
      for (final h in hookBy.entries) {
        if (seen.contains(h.key)) continue;
        final n = _Net();
        n.url = h.key;
        final u = Uri.tryParse(n.url);
        n.host = u?.host ?? '';
        n.name = (u != null && u.pathSegments.isNotEmpty && u.pathSegments.last.isNotEmpty)
            ? u.pathSegments.last
            : n.host;
        n.type = 'fetch/xhr';
        n.method = (h.value['m'] ?? 'GET').toString();
        n.status = _i(h.value['st']);
        n.ms = _i(h.value['d']);
        n.end = n.ms;
        n.reqH = Map<String, dynamic>.from((h.value['rh'] as Map?) ?? {});
        n.resH = Map<String, dynamic>.from((h.value['hh'] as Map?) ?? {});
        n.ct = (h.value['ct'] ?? '').toString();
        n.body = h.value['body']?.toString();
        n.err = h.value['err']?.toString();
        out.add(n);
      }
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    if (mounted) {
      setState(() {
        _items = out;
        _loading = false;
      });
    }
  }

  bool _match(_Net n) {
    switch (_chip) {
      case 0:
        return true;
      case 1:
        return n.type == 'fetch/xhr';
      case 2:
        return n.type == 'document';
      case 3:
        return n.type == 'stylesheet';
      case 4:
        return n.type == 'script';
      case 5:
        return n.type == 'font';
      case 6:
        return n.type == 'image';
      case 7:
        return n.type == 'media';
      default:
        return !const {'fetch/xhr', 'document', 'stylesheet', 'script', 'font', 'image', 'media'}
            .contains(n.type);
    }
  }

  Color _typeColor(String t) {
    switch (t) {
      case 'script':
        return const Color(0xFFF0B429);
      case 'image':
        return const Color(0xFF34A853);
      case 'stylesheet':
        return const Color(0xFFAB47BC);
      case 'fetch/xhr':
        return p.accent;
      case 'document':
        return const Color(0xFF4285F4);
      case 'font':
        return const Color(0xFFEF6C00);
      default:
        return p.dim;
    }
  }

  Color _statusColor(_Net n) {
    if (n.err != null || n.status >= 400 || n.status < 0) return p.errFg;
    if (n.status >= 300) return p.warnFg;
    return p.text;
  }

  Widget _row(_Net n) {
    final bad = n.err != null || n.status >= 400 || n.status < 0;
    return InkWell(
      onTap: () => setState(() => _detail = n),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 5, 10, 4),
        decoration: BoxDecoration(
          color: bad ? p.errBg : null,
          border: Border(bottom: BorderSide(color: p.border.withValues(alpha: .5))),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(color: _typeColor(n.type), shape: BoxShape.circle),
                ),
                Expanded(
                  child: Text(
                    n.method == 'GET' ? n.name : '${n.method} ${n.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _mono.copyWith(color: bad ? p.errFg : p.text),
                  ),
                ),
                SizedBox(
                  width: 36,
                  child: Text(n.status == 0 ? '—' : '${n.status}',
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: 11.5, color: _statusColor(n))),
                ),
                SizedBox(
                  width: 58,
                  child: Text(n.size == 0 ? '—' : _fmtBytes(n.size),
                      textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, color: p.dim)),
                ),
                SizedBox(
                  width: 58,
                  child: Text(_fmtMs(n.ms),
                      textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, color: p.dim)),
                ),
              ],
            ),
            const SizedBox(height: 3),
            LayoutBuilder(
              builder: (_, c) {
                final left = (n.start / _end * c.maxWidth).clamp(0.0, c.maxWidth - 2).toDouble();
                final w = ((n.end - n.start) / _end * c.maxWidth).clamp(2.0, c.maxWidth - left).toDouble();
                return SizedBox(
                  height: 3,
                  child: Stack(
                    children: [
                      Positioned(
                        left: left,
                        width: w,
                        top: 0,
                        bottom: 0,
                        child: Container(color: _typeColor(n.type).withValues(alpha: .8)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    if (d != null) return _NetDetail(n: d, p: p, onBack: () => setState(() => _detail = null));
    final f = _filter.toLowerCase();
    final list = _items.where((n) => _match(n) && (f.isEmpty || n.url.toLowerCase().contains(f))).toList();
    final total = list.fold<int>(0, (a, b) => a + b.size);
    return Column(
      children: [
        Container(
          color: p.bar,
          height: 36,
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Bersihkan',
                icon: Icon(Icons.block_rounded, size: 18, color: p.dim),
                onPressed: () async {
                  await tab.evalString('window.__lxNet&&(window.__lxNet.length=0);performance.clearResourceTimings();"ok"');
                  _load();
                },
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Muat ulang data',
                icon: Icon(Icons.refresh_rounded, size: 18, color: p.dim),
                onPressed: _load,
              ),
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _filter = v),
                  style: TextStyle(fontSize: 12.5, color: p.text),
                  decoration: InputDecoration(
                    hintText: 'Filter URL',
                    hintStyle: TextStyle(color: p.dim, fontSize: 12.5),
                    isDense: true,
                    border: InputBorder.none,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              for (var i = 0; i < _chips.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _chip = i),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _chip == i ? p.accent.withValues(alpha: .25) : null,
                        border: Border.all(color: _chip == i ? p.accent : p.border),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(_chips[i],
                          style: TextStyle(fontSize: 11.5, color: _chip == i ? p.accent : p.dim)),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Container(
          color: p.bar,
          padding: const EdgeInsets.fromLTRB(28, 3, 10, 3),
          child: Row(
            children: [
              Expanded(child: Text('Nama', style: TextStyle(fontSize: 11, color: p.dim))),
              SizedBox(width: 36, child: Text('Status', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, color: p.dim))),
              SizedBox(width: 58, child: Text('Ukuran', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, color: p.dim))),
              SizedBox(width: 58, child: Text('Waktu', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, color: p.dim))),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? Center(child: CircularProgressIndicator(color: p.accent))
              : list.isEmpty
                  ? Center(child: Text('Tidak ada permintaan', style: TextStyle(color: p.dim)))
                  : ListView.builder(itemCount: list.length, itemBuilder: (_, i) => _row(list[i])),
        ),
        Container(
          width: double.infinity,
          color: p.bar,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Text(
            '${list.length} permintaan  |  ${_fmtBytes(total)} ditransfer  |  Selesai: ${_fmtMs(_end)}',
            style: TextStyle(fontSize: 11, color: p.dim),
          ),
        ),
      ],
    );
  }
}

class _NetDetail extends StatefulWidget {
  final _Net n;
  final _Pal p;
  final VoidCallback onBack;
  const _NetDetail({required this.n, required this.p, required this.onBack});

  @override
  State<_NetDetail> createState() => _NetDetailState();
}

class _NetDetailState extends State<_NetDetail> {
  int _t = 0;
  _Pal get p => widget.p;
  _Net get n => widget.n;

  Widget _kv(String k, String v, {Color? vc}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 110, child: Text(k, style: _mono.copyWith(color: p.attr))),
            Expanded(child: SelectableText(v, style: _mono.copyWith(color: vc ?? p.text))),
          ],
        ),
      );

  Widget _sec(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 10, 0, 4),
        child: Text(t, style: TextStyle(color: p.accent, fontWeight: FontWeight.w600, fontSize: 12.5)),
      );

  Widget _headers() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _sec('Umum'),
        _kv('URL', n.url),
        _kv('Metode', n.method),
        _kv('Status', n.status == 0 ? '—' : '${n.status}',
            vc: (n.status >= 400 || n.err != null) ? p.errFg : null),
        if (n.proto.isNotEmpty) _kv('Protokol', n.proto),
        _kv('Tipe', n.type),
        _kv('Ukuran', _fmtBytes(n.size)),
        if (n.err != null) _kv('Error', n.err!, vc: p.errFg),
        _sec('Header respons'),
        if (n.resH.isEmpty)
          Text('Tidak tersedia (hanya untuk fetch/XHR yang terjadi saat DevTools terbuka).',
              style: TextStyle(color: p.dim, fontSize: 12))
        else
          for (final e in n.resH.entries) _kv(e.key, e.value.toString()),
        _sec('Header permintaan'),
        if (n.reqH.isEmpty)
          Text('Tidak tersedia.', style: TextStyle(color: p.dim, fontSize: 12))
        else
          for (final e in n.reqH.entries) _kv(e.key, e.value.toString()),
      ],
    );
  }

  Widget _preview() {
    if (n.type == 'image') {
      return Center(
        child: InteractiveViewer(
          child: Image.network(
            n.url,
            errorBuilder: (_, __, ___) =>
                Text('Pratinjau tidak tersedia', style: TextStyle(color: p.dim)),
          ),
        ),
      );
    }
    final b = n.body;
    if (b == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Pratinjau hanya tersedia untuk gambar dan respons fetch/XHR teks yang terjadi saat DevTools terbuka.',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.dim),
          ),
        ),
      );
    }
    var shown = b;
    try {
      shown = const JsonEncoder.withIndent('  ').convert(jsonDecode(b));
    } catch (e, s) { logErr(e, s); }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: SelectableText(shown, style: _mono.copyWith(color: p.text)),
    );
  }

  Widget _response() {
    final b = n.body;
    return b == null
        ? Center(child: Text('Tidak tersedia', style: TextStyle(color: p.dim)))
        : SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: SelectableText(b, style: _mono.copyWith(color: p.text)),
          );
  }

  Widget _timing() {
    final rows = <(String, int, Color)>[
      ('DNS', n.dns, const Color(0xFF34A853)),
      ('Koneksi awal', n.con, const Color(0xFFF0B429)),
      ('SSL', n.ssl, const Color(0xFFAB47BC)),
      ('Menunggu (TTFB)', n.ttfb - n.dns - n.con < 0 ? n.req : n.ttfb - n.dns - n.con, const Color(0xFF34A853)),
      ('Unduh konten', n.dl, const Color(0xFF4285F4)),
    ];
    final total = n.ms < 1 ? 1 : n.ms;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _sec('Waktu'),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(width: 120, child: Text(r.$1, style: TextStyle(color: p.text, fontSize: 12))),
                Expanded(
                  child: LayoutBuilder(
                    builder: (_, c) => Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        height: 8,
                        width: (r.$2 / total * c.maxWidth).clamp(2.0, c.maxWidth).toDouble(),
                        color: r.$3,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 60,
                  child: Text(_fmtMs(r.$2),
                      textAlign: TextAlign.right, style: TextStyle(color: p.dim, fontSize: 11.5)),
                ),
              ],
            ),
          ),
        const Divider(),
        _kv('Total', _fmtMs(n.ms)),
        _kv('Mulai', _fmtMs(n.start)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    const tabs = ['Header', 'Pratinjau', 'Respons', 'Waktu'];
    return Column(
      children: [
        Container(
          color: p.bar,
          height: 36,
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 20, color: p.dim),
                onPressed: widget.onBack,
              ),
              for (var i = 0; i < tabs.length; i++)
                InkWell(
                  onTap: () => setState(() => _t = i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: _t == i ? p.accent : Colors.transparent, width: 2),
                      ),
                    ),
                    child: Text(tabs[i],
                        style: TextStyle(fontSize: 12.5, color: _t == i ? p.accent : p.dim)),
                  ),
                ),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Salin URL',
                icon: Icon(Icons.link_rounded, size: 18, color: p.dim),
                onPressed: () => _copy(context, n.url, msg: 'URL disalin'),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: p.border),
        Expanded(child: _t == 0 ? _headers() : (_t == 1 ? _preview() : (_t == 2 ? _response() : _timing()))),
      ],
    );
  }
}

// ======================= APLIKASI (Storage & Cookie) =======================
class _AppView extends StatefulWidget {
  final BrowserTab tab;
  final _Pal p;
  const _AppView({required this.tab, required this.p});

  @override
  State<_AppView> createState() => _AppViewState();
}

class _AppViewState extends State<_AppView> {
  int _kind = 0; // 0 local, 1 session, 2 cookies
  List<List<String>> _rows = [];
  List<Cookie> _cookies = [];
  bool _loading = true;
  String _filter = '';

  _Pal get p => widget.p;
  BrowserTab get tab => widget.tab;

  String get _store => _kind == 0 ? 'localStorage' : 'sessionStorage';

  @override
  void initState() {
    super.initState();
    tab.loadTick.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    tab.loadTick.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    if (_kind == 2) {
      try {
        _cookies = await CookieManager.instance().getCookies(
          url: WebUri(tab.url),
          webViewController: tab.ctrl,
        );
      } catch (_) {
        _cookies = [];
      }
    } else {
      final m = _json(await tab.evalString(
          'JSON.stringify((function(){try{return Object.keys($_store).map(function(k){return [k,$_store.getItem(k)];});}catch(e){return [];}})())'));
      _rows = (m is List)
          ? m.map<List<String>>((e) => [(e as List)[0].toString(), e[1].toString()]).toList()
          : <List<String>>[];
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<String?> _ask(String title, {String initial = '', String hint = '', int lines = 4}) {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctl,
          maxLines: lines,
          minLines: 1,
          style: _mono,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Simpan')),
        ],
      ),
    );
  }

  Future<void> _edit(String key, String value) async {
    final r = await _ask('Edit "$key"', initial: value);
    if (r == null) return;
    await tab.evalString('$_store.setItem(${jsonEncode(key)},${jsonEncode(r)});"ok"');
    _load();
  }

  Future<void> _add() async {
    final k = await _ask('Nama kunci', lines: 1);
    if (k == null || k.trim().isEmpty) return;
    final v = await _ask('Nilai untuk "$k"');
    if (v == null) return;
    await tab.evalString('$_store.setItem(${jsonEncode(k.trim())},${jsonEncode(v)});"ok"');
    _load();
  }

  Future<void> _delete(String key) async {
    final ok = await confirm(context,
        title: 'Hapus "$key"?', confirmText: 'Hapus', destructive: true);
    if (!ok) return;
    await tab.evalString('$_store.removeItem(${jsonEncode(key)});"ok"');
    _load();
  }

  Future<void> _clearAll() async {
    final ok = await confirm(context,
        title: _kind == 2 ? 'Hapus semua cookie situs ini?' : 'Kosongkan $_store?',
        message: 'Tindakan ini tidak bisa dibatalkan.',
        confirmText: 'Hapus',
        destructive: true);
    if (!ok) return;
    if (_kind == 2) {
      for (final c in _cookies) {
        try {
          await CookieManager.instance().deleteCookie(
            url: WebUri(tab.url),
            name: c.name,
            path: c.path ?? '/',
            domain: c.domain,
            webViewController: tab.ctrl,
          );
        } catch (e, s) { logErr(e, s); }
      }
    } else {
      await tab.evalString('$_store.clear();"ok"');
    }
    _load();
  }

  Future<void> _deleteCookie(Cookie c) async {
    final ok = await confirm(context,
        title: 'Hapus cookie "${c.name}"?', confirmText: 'Hapus', destructive: true);
    if (!ok) return;
    try {
      await CookieManager.instance().deleteCookie(
        url: WebUri(tab.url),
        name: c.name,
        path: c.path ?? '/',
        domain: c.domain,
        webViewController: tab.ctrl,
      );
    } catch (e, s) { logErr(e, s); }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    const kinds = ['Local Storage', 'Session Storage', 'Cookie'];
    final f = _filter.toLowerCase();
    Widget body;
    if (_loading) {
      body = Center(child: CircularProgressIndicator(color: p.accent));
    } else if (_kind == 2) {
      final list = _cookies.where((c) => f.isEmpty || c.name.toLowerCase().contains(f)).toList();
      body = list.isEmpty
          ? Center(child: Text('Tidak ada cookie', style: TextStyle(color: p.dim)))
          : ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) {
                final c = list[i];
                final flags = [
                  if (c.isHttpOnly == true) 'HttpOnly',
                  if (c.isSecure == true) 'Secure',
                  if (c.sameSite != null) c.sameSite.toString().split('.').last,
                ].join(' · ');
                return InkWell(
                  onTap: () => _copy(context, '${c.name}=${c.value}', msg: 'Cookie disalin'),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: p.border.withValues(alpha: .5))),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(c.name, style: _mono.copyWith(color: p.attr, fontWeight: FontWeight.w600)),
                              Text(c.value.toString(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: _mono.copyWith(color: p.text)),
                              Text('${c.domain ?? ''}${c.path ?? ''}${flags.isEmpty ? '' : '  •  $flags'}',
                                  style: TextStyle(color: p.dim, fontSize: 11)),
                            ],
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.delete_outline_rounded, size: 18, color: p.dim),
                          onPressed: () => _deleteCookie(c),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
    } else {
      final list = _rows.where((r) => f.isEmpty || r[0].toLowerCase().contains(f)).toList();
      body = list.isEmpty
          ? Center(child: Text('Kosong', style: TextStyle(color: p.dim)))
          : ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) {
                final r = list[i];
                return InkWell(
                  onTap: () => _edit(r[0], r[1]),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: p.border.withValues(alpha: .5))),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r[0], style: _mono.copyWith(color: p.attr, fontWeight: FontWeight.w600)),
                              Text(r[1],
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: _mono.copyWith(color: p.text)),
                            ],
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.delete_outline_rounded, size: 18, color: p.dim),
                          onPressed: () => _delete(r[0]),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
    }
    return Column(
      children: [
        Container(
          color: p.bar,
          height: 36,
          child: Row(
            children: [
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (var i = 0; i < kinds.length; i++)
                      InkWell(
                        onTap: () {
                          setState(() => _kind = i);
                          _load();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                  color: _kind == i ? p.accent : Colors.transparent, width: 2),
                            ),
                          ),
                          child: Text(kinds[i],
                              style: TextStyle(
                                  fontSize: 12.5, color: _kind == i ? p.accent : p.dim)),
                        ),
                      ),
                  ],
                ),
              ),
              if (_kind != 2)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Tambah',
                  icon: Icon(Icons.add_rounded, size: 20, color: p.dim),
                  onPressed: _add,
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Muat ulang',
                icon: Icon(Icons.refresh_rounded, size: 18, color: p.dim),
                onPressed: _load,
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Hapus semua',
                icon: Icon(Icons.block_rounded, size: 18, color: p.dim),
                onPressed: _clearAll,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 2, 10, 0),
          child: TextField(
            onChanged: (v) => setState(() => _filter = v),
            style: TextStyle(fontSize: 12.5, color: p.text),
            decoration: InputDecoration(
              hintText: 'Filter kunci',
              hintStyle: TextStyle(color: p.dim, fontSize: 12.5),
              isDense: true,
              border: InputBorder.none,
              prefixIcon: Icon(Icons.filter_alt_outlined, size: 16, color: p.dim),
            ),
          ),
        ),
        Divider(height: 1, color: p.border),
        Expanded(child: body),
      ],
    );
  }
}
