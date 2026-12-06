import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'browser_tab.dart';
import 'store.dart';
import 'ui.dart';

void showDevTools(BuildContext context, BrowserTab tab, {int initial = 0}) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (ctx) {
      final mq = MediaQuery.of(ctx);
      final h = math.max(320.0, (mq.size.height - mq.viewInsets.bottom - mq.padding.top) * .92);
      return Padding(
        padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
        child: SizedBox(
          height: h,
          child: DefaultTabController(
            length: 5,
            initialIndex: initial,
            child: Column(
              children: [
                const TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [
                    Tab(text: 'Konsol'),
                    Tab(text: 'Elemen'),
                    Tab(text: 'Jaringan'),
                    Tab(text: 'Storage'),
                    Tab(text: 'Alat'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    physics: const NeverScrollableScrollPhysics(),
                    children: [
                      _ConsoleTab(tab: tab),
                      _ElementsTab(tab: tab, close: () => Navigator.pop(ctx)),
                      _NetworkTab(tab: tab),
                      _StorageTab(tab: tab),
                      _ToolsTab(tab: tab, close: () => Navigator.pop(ctx)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

const _mono = TextStyle(fontFamily: 'monospace', fontSize: 12);

String _fmtBytes(int b) {
  if (b <= 0) return '-';
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
  return '${(b / 1048576).toStringAsFixed(2)} MB';
}

void _copy(BuildContext c, String text, {String msg = 'Disalin'}) {
  Clipboard.setData(ClipboardData(text: text));
  ScaffoldMessenger.of(c)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 1)));
}

// ======================= KONSOL =======================
class _ConsoleTab extends StatefulWidget {
  final BrowserTab tab;
  const _ConsoleTab({required this.tab});

  @override
  State<_ConsoleTab> createState() => _ConsoleTabState();
}

class _ConsoleTabState extends State<_ConsoleTab> {
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final code = _ctl.text.trim();
    if (code.isEmpty) return;
    _ctl.clear();
    final t = widget.tab;
    t.addLog('in', code);
    final r = await t.evalExpr(code);
    t.addLog(r.startsWith('Error:') ? 'error' : 'out', r);
  }

  Color _color(String l, ColorScheme cs) {
    switch (l) {
      case 'error':
        return Colors.red;
      case 'warning':
        return Colors.orange;
      case 'info':
        return Colors.blue;
      case 'in':
        return cs.primary;
      case 'out':
        return Colors.green;
      default:
        return cs.outlineVariant;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = widget.tab;
    return ValueListenableBuilder<int>(
      valueListenable: t.devTick,
      builder: (_, __, ___) {
        final logs = t.logs;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  Text('${logs.length} pesan', style: TextStyle(color: cs.onSurfaceVariant)),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Salin semua',
                    icon: const Icon(Icons.copy_all_outlined),
                    onPressed: () => _copy(context, logs.map((e) => '[${e.level}] ${e.text}').join('\n')),
                  ),
                  IconButton(
                    tooltip: 'Bersihkan',
                    icon: const Icon(Icons.delete_sweep_outlined),
                    onPressed: () {
                      t.logs.clear();
                      t.devTick.value++;
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: logs.isEmpty
                  ? Center(
                      child: Text('Belum ada log.\nconsole.log() dari halaman akan muncul di sini.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.onSurfaceVariant)),
                    )
                  : ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: logs.length,
                      itemBuilder: (_, i) {
                        final l = logs[logs.length - 1 - i];
                        return Container(
                          margin: const EdgeInsets.only(bottom: 4),
                          padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                          decoration: BoxDecoration(
                            color: _color(l.level, cs).withValues(alpha: .08),
                            border: Border(left: BorderSide(color: _color(l.level, cs), width: 3)),
                          ),
                          child: SelectableText(
                            (l.level == 'in' ? '> ' : l.level == 'out' ? '< ' : '') + l.text,
                            style: _mono,
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctl,
                      style: _mono,
                      autocorrect: false,
                      enableSuggestions: false,
                      onSubmitted: (_) => _run(),
                      decoration: InputDecoration(
                        hintText: 'Ketik JavaScript, mis. document.title',
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                      ),
                    ),
                  ),
                  IconButton.filled(onPressed: _run, icon: const Icon(Icons.play_arrow_rounded)),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// ======================= ELEMEN =======================
class _ElementsTab extends StatelessWidget {
  final BrowserTab tab;
  final VoidCallback close;
  const _ElementsTab({required this.tab, required this.close});

  Future<void> _viewSource(BuildContext c) async {
    final html = await tab.evalString('document.documentElement.outerHTML');
    if (!c.mounted) return;
    const limit = 120000;
    final shown = html.length > limit
        ? '${html.substring(0, limit)}\n\n… dipotong (${html.length} karakter). Gunakan Salin untuk mengambil semuanya.'
        : html;
    showDialog(
      context: c,
      builder: (_) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: const Text('HTML (DOM saat ini)'),
            actions: [
              IconButton(
                icon: const Icon(Icons.copy_all_outlined),
                onPressed: () => _copy(c, html),
              ),
            ],
          ),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: SelectableText(shown, style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext c, String k, String v, {bool copy = false}) {
    if (v.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Text(k, style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant, fontSize: 12)),
          ),
          Expanded(child: SelectableText(v, style: _mono)),
          if (copy)
            InkWell(
              onTap: () => _copy(c, v),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(Icons.copy, size: 16),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.ads_click_rounded),
              label: const Text('Pilih elemen'),
              onPressed: () {
                final m = ScaffoldMessenger.of(context);
                tab.startInspect();
                close();
                m.showSnackBar(const SnackBar(content: Text('Ketuk elemen di halaman untuk memeriksanya')));
              },
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.code_rounded),
              label: const Text('Lihat HTML'),
              onPressed: () => _viewSource(context),
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.bug_report_outlined),
              label: const Text('Eruda'),
              onPressed: () {
                tab.loadEruda();
                close();
              },
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Eruda memuat DevTools lengkap ke dalam halaman (butuh internet; sebagian situs dengan CSP ketat bisa menolaknya).',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
        const SizedBox(height: 16),
        ValueListenableBuilder<int>(
          valueListenable: tab.devTick,
          builder: (_, __, ___) {
            final e = tab.inspected;
            if (e == null) {
              return Text('Belum ada elemen yang dipilih.',
                  style: TextStyle(color: cs.onSurfaceVariant));
            }
            String s(String k) => (e[k] ?? '').toString();
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('<${s('tag')}>',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 16, color: cs.primary)),
                    const SizedBox(height: 8),
                    _row(context, 'Selector', s('sel'), copy: true),
                    _row(context, 'ID', s('id')),
                    _row(context, 'Class', s('cls')),
                    _row(context, 'Ukuran', '${s('w')} × ${s('h')} px'),
                    _row(context, 'Warna', s('color')),
                    _row(context, 'Latar', s('bg')),
                    _row(context, 'Font', s('font')),
                    _row(context, 'Teks', s('text')),
                    const Divider(),
                    Row(
                      children: [
                        const Text('outerHTML', style: TextStyle(fontWeight: FontWeight.w600)),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.copy, size: 18),
                          onPressed: () => _copy(context, s('html')),
                        ),
                      ],
                    ),
                    SelectableText(s('html'), style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

// ======================= JARINGAN =======================
class _Req {
  final String url;
  final String type;
  final int ms;
  final int size;
  final int code;
  _Req(this.url, this.type, this.ms, this.size, this.code);
}

class _NetworkTab extends StatefulWidget {
  final BrowserTab tab;
  const _NetworkTab({required this.tab});

  @override
  State<_NetworkTab> createState() => _NetworkTabState();
}

class _NetworkTabState extends State<_NetworkTab> {
  List<_Req> _items = [];
  bool _loading = true;
  String? _error;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final raw = await widget.tab.evalString(
        'JSON.stringify(performance.getEntriesByType("resource").map(function(e){return {n:e.name,t:e.initiatorType,d:Math.round(e.duration),s:e.transferSize||0,c:e.responseStatus||0};}))');
    try {
      final l = jsonDecode(raw) as List;
      _items = l.map((e) {
        final m = e as Map;
        return _Req((m['n'] ?? '') as String, (m['t'] ?? '') as String,
            (m['d'] as num?)?.toInt() ?? 0, (m['s'] as num?)?.toInt() ?? 0,
            (m['c'] as num?)?.toInt() ?? 0);
      }).toList();
      _error = null;
    } catch (_) {
      _error = raw;
    }
    if (mounted) setState(() => _loading = false);
  }

  Color _typeColor(String t) {
    switch (t) {
      case 'script':
        return Colors.amber.shade700;
      case 'img':
      case 'image':
        return Colors.teal;
      case 'css':
      case 'link':
        return Colors.purple;
      case 'fetch':
      case 'xmlhttprequest':
        return Colors.blue;
      default:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final f = _filter.toLowerCase();
    final list = _items.where((e) => f.isEmpty || e.url.toLowerCase().contains(f)).toList();
    final total = list.fold<int>(0, (a, b) => a + b.size);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _filter = v),
                  decoration: InputDecoration(
                    hintText: 'Filter URL',
                    prefixIcon: const Icon(Icons.filter_list_rounded),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                  ),
                ),
              ),
              IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('${list.length} permintaan • ${_fmtBytes(total)} ditransfer',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
                  : list.isEmpty
                      ? Center(child: Text('Tidak ada data', style: TextStyle(color: cs.onSurfaceVariant)))
                      : ListView.builder(
                          itemCount: list.length,
                          itemBuilder: (_, i) {
                            final e = list[i];
                            final u = Uri.tryParse(e.url);
                            final name = (u != null && u.pathSegments.isNotEmpty && u.pathSegments.last.isNotEmpty)
                                ? u.pathSegments.last
                                : (u?.host ?? e.url);
                            return ListTile(
                              dense: true,
                              leading: Container(
                                width: 54,
                                padding: const EdgeInsets.symmetric(vertical: 3),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: _typeColor(e.type).withValues(alpha: .15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(e.type.isEmpty ? 'lain' : e.type,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 10, color: _typeColor(e.type), fontWeight: FontWeight.w700)),
                              ),
                              title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('${u?.host ?? ''} • ${e.ms} ms • ${_fmtBytes(e.size)}',
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                              trailing: e.code > 0
                                  ? Text('${e.code}',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: e.code >= 400 ? Colors.red : Colors.green))
                                  : null,
                              onTap: () => _copy(context, e.url, msg: 'URL disalin'),
                            );
                          },
                        ),
        ),
      ],
    );
  }
}

// ======================= STORAGE =======================
class _StorageTab extends StatefulWidget {
  final BrowserTab tab;
  const _StorageTab({required this.tab});

  @override
  State<_StorageTab> createState() => _StorageTabState();
}

class _StorageTabState extends State<_StorageTab> {
  Map<String, String> _ls = {}, _ss = {}, _ck = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Map<String, String> _asMap(dynamic m) =>
      (m as Map? ?? {}).map((k, v) => MapEntry(k.toString(), v.toString()));

  Future<void> _load() async {
    setState(() => _loading = true);
    final raw = await widget.tab.evalString(
        'JSON.stringify({ls:(function(){try{return Object.assign({},localStorage)}catch(e){return {}}})(),ss:(function(){try{return Object.assign({},sessionStorage)}catch(e){return {}}})(),ck:document.cookie})');
    try {
      final m = jsonDecode(raw) as Map;
      _ls = _asMap(m['ls']);
      _ss = _asMap(m['ss']);
      final ck = <String, String>{};
      for (final part in (m['ck'] ?? '').toString().split(';')) {
        final p = part.trim();
        if (p.isEmpty) continue;
        final i = p.indexOf('=');
        ck[i < 0 ? p : p.substring(0, i)] = i < 0 ? '' : p.substring(i + 1);
      }
      _ck = ck;
      _error = null;
    } catch (_) {
      _error = raw;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _run(String js) async {
    await widget.tab.evalString(js);
    await _load();
  }

  Future<void> _confirmRun(String what, String js) async {
    final ok = await confirm(
      context,
      title: 'Hapus $what?',
      message: 'Data $what situs ini akan dihapus.',
      confirmText: 'Hapus',
      destructive: true,
    );
    if (ok) _run(js);
  }

  Widget _section(String title, Map<String, String> m) {
    return ExpansionTile(
      initiallyExpanded: m.isNotEmpty,
      title: Text('$title (${m.length})'),
      children: [
        if (m.isEmpty)
          const Padding(padding: EdgeInsets.all(12), child: Text('Kosong'))
        else
          for (final e in m.entries)
            ListTile(
              dense: true,
              title: Text(e.key, style: _mono.copyWith(fontWeight: FontWeight.w700)),
              subtitle: Text(e.value, maxLines: 3, overflow: TextOverflow.ellipsis, style: _mono),
              onTap: () => _copy(context, e.value, msg: 'Nilai disalin'),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)));
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Wrap(
            spacing: 8,
            children: [
              ActionChip(
                avatar: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Muat ulang'),
                onPressed: _load,
              ),
              ActionChip(
                label: const Text('Hapus local'),
                onPressed: () => _confirmRun('localStorage', 'localStorage.clear();"ok"'),
              ),
              ActionChip(
                label: const Text('Hapus session'),
                onPressed: () => _confirmRun('sessionStorage', 'sessionStorage.clear();"ok"'),
              ),
              ActionChip(
                label: const Text('Hapus cookie'),
                onPressed: () => _confirmRun('cookie',
                    'document.cookie.split(";").forEach(function(c){var n=c.split("=")[0].trim();document.cookie=n+"=;expires=Thu, 01 Jan 1970 00:00:00 GMT;path=/";});"ok"'),
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text('Cookie yang ditampilkan hanya yang bisa dibaca JavaScript (bukan HttpOnly).',
              style: TextStyle(fontSize: 12)),
        ),
        _section('localStorage', _ls),
        _section('sessionStorage', _ss),
        _section('Cookie', _ck),
      ],
    );
  }
}

// ======================= ALAT =======================
class _ToolsTab extends StatefulWidget {
  final BrowserTab tab;
  final VoidCallback close;
  const _ToolsTab({required this.tab, required this.close});

  @override
  State<_ToolsTab> createState() => _ToolsTabState();
}

class _ToolsTabState extends State<_ToolsTab> {
  bool _design = false;
  bool _outline = false;
  bool _usb = Store.usbDebug;
  final _uaCtl = TextEditingController();

  @override
  void dispose() {
    _uaCtl.dispose();
    super.dispose();
  }

  Future<void> _info() async {
    final raw = await widget.tab.evalString(
        'JSON.stringify({ua:navigator.userAgent,vp:innerWidth+" x "+innerHeight,dpr:devicePixelRatio,nodes:document.getElementsByTagName("*").length,res:performance.getEntriesByType("resource").length,dcl:(function(){var n=performance.getEntriesByType("navigation")[0];return n?Math.round(n.domContentLoadedEventEnd):0;})(),load:(function(){var n=performance.getEntriesByType("navigation")[0];return n?Math.round(n.loadEventEnd):0;})(),size:document.documentElement.outerHTML.length,charset:document.characterSet,lang:document.documentElement.lang,ref:document.referrer})');
    if (!mounted) return;
    Map m = {};
    try {
      m = jsonDecode(raw) as Map;
    } catch (_) {}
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = widget.tab;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('User-Agent', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700, fontSize: 13)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in kUaPresets.entries)
              ChoiceChip(
                label: Text(e.key),
                selected: t.uaName == e.key,
                onSelected: (_) async {
                  await t.setUA(e.key, e.value);
                  if (mounted) setState(() {});
                },
              ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _uaCtl,
                style: _mono,
                decoration: InputDecoration(
                  hintText: 'User-Agent kustom',
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: () async {
                final v = _uaCtl.text.trim();
                if (v.isEmpty) return;
                await t.setUA('Kustom', v);
                if (mounted) setState(() {});
              },
              child: const Text('Terapkan'),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Edit halaman (designMode)'),
          subtitle: const Text('Ketuk teks di halaman untuk mengubahnya'),
          value: _design,
          onChanged: (v) {
            setState(() => _design = v);
            t.runScript('document.designMode="${v ? 'on' : 'off'}";');
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Outline semua elemen'),
          value: _outline,
          onChanged: (v) {
            setState(() => _outline = v);
            t.runScript(v
                ? 'var s=document.getElementById("lanfa-outline");if(!s){s=document.createElement("style");s.id="lanfa-outline";s.textContent="*{outline:1px solid rgba(255,0,100,.5)!important}";document.head.appendChild(s);}'
                : 'var s=document.getElementById("lanfa-outline");if(s)s.remove();');
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('USB debugging (chrome://inspect)'),
          subtitle: const Text('Aktifkan lalu mulai ulang app, sambungkan HP ke PC, buka chrome://inspect'),
          value: _usb,
          onChanged: (v) async {
            setState(() => _usb = v);
            Store.setUsbDebug(v);
            try {
              await AndroidWebViewController.enableDebugging(v);
            } catch (_) {}
          },
        ),
        const Divider(height: 28),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.info_outline),
          title: const Text('Info halaman'),
          subtitle: const Text('Waktu muat, jumlah elemen, resource, UA'),
          onTap: _info,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.bug_report_outlined),
          title: const Text('Muat Eruda (DevTools lengkap)'),
          onTap: () {
            t.loadEruda();
            widget.close();
          },
        ),
      ],
    );
  }
}
