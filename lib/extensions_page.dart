import 'package:flutter/material.dart';
import 'extensions.dart';

class ExtensionsPage extends StatefulWidget {
  final String currentUrl;
  final Future<void> Function(UserScript s) onRun;
  const ExtensionsPage({super.key, required this.currentUrl, required this.onRun});

  @override
  State<ExtensionsPage> createState() => _ExtensionsPageState();
}

class _ExtensionsPageState extends State<ExtensionsPage> {
  List<UserScript> _list = [];
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _list = ExtStore.all();
  }

  Future<void> _persist() async {
    await ExtStore.saveAll(_list);
    _changed = true;
    if (mounted) setState(() {});
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _edit(UserScript? s, {UserScript? draft}) async {
    final r = await Navigator.push<UserScript>(
      context,
      MaterialPageRoute(builder: (_) => ScriptEditorPage(script: s ?? draft, isNew: s == null)),
    );
    if (r == null) return;
    final i = _list.indexWhere((e) => e.id == r.id);
    if (i >= 0) {
      _list[i] = r;
    } else {
      _list.insert(0, r);
    }
    await _persist();
  }

  void _addMenu() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_note_rounded),
              title: const Text('Tulis sendiri'),
              subtitle: const Text('JavaScript atau CSS'),
              onTap: () {
                Navigator.pop(ctx);
                _edit(null);
              },
            ),
            ListTile(
              leading: const Icon(Icons.cloud_download_outlined),
              title: const Text('Impor dari URL'),
              subtitle: const Text('File .user.js (format Tampermonkey)'),
              onTap: () {
                Navigator.pop(ctx);
                _import();
              },
            ),
            ListTile(
              leading: const Icon(Icons.apps_rounded),
              title: const Text('Katalog bawaan'),
              onTap: () {
                Navigator.pop(ctx);
                _catalog();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _import() async {
    final ctl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Impor script'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ctl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(hintText: 'https://.../script.user.js'),
            ),
            const SizedBox(height: 12),
            const Text(
              'Script berjalan di halaman web dengan akses penuh ke isinya. '
              'Pasang hanya dari sumber yang kamu percaya. Kamu bisa memeriksa kodenya sebelum menyimpan.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('Ambil')),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;
    try {
      final src = await ExtStore.fetchText(url);
      final s = ExtStore.parseUserJs(src);
      if (s == null) {
        _snack('File kosong');
        return;
      }
      if (!mounted) return;
      await _edit(null, draft: s);
    } catch (e) {
      _snack('Gagal mengambil: $e');
    }
  }

  void _catalog() {
    final cat = ExtStore.catalog();
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .7),
            child: ListView(
              shrinkWrap: true,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text('Katalog bawaan',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                for (final c in cat)
                  ListTile(
                    leading: Icon(c.kind == 'css' ? Icons.palette_outlined : Icons.javascript_rounded),
                    title: Text(c.name),
                    subtitle: Text(c.manual ? 'Dijalankan manual' : 'Otomatis di semua situs'),
                    trailing: _list.any((e) => e.name == c.name)
                        ? const Icon(Icons.check_circle, color: Colors.green)
                        : FilledButton.tonal(
                            onPressed: () async {
                              _list.insert(
                                0,
                                UserScript(
                                  id: ExtStore.newId(),
                                  name: c.name,
                                  kind: c.kind,
                                  code: c.code,
                                  matches: List<String>.from(c.matches),
                                ),
                              );
                              await _persist();
                              setSheet(() {});
                            },
                            child: const Text('Pasang'),
                          ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Ekstensi')),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _addMenu,
          icon: const Icon(Icons.add_rounded),
          label: const Text('Tambah'),
        ),
        body: _list.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.extension_outlined, size: 64, color: cs.onSurfaceVariant),
                      const SizedBox(height: 16),
                      const Text('Belum ada ekstensi',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      Text(
                        'Ekstensi di Lanfa berupa user script (JavaScript/CSS) seperti Tampermonkey. '
                        'Ekstensi Chrome (.crx) tidak didukung oleh WebView Android.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Script otomatis dijalankan setelah halaman selesai dimuat.',
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                    ),
                  ),
                  for (final s in _list) _tile(cs, s),
                ],
              ),
      ),
    );
  }

  Widget _tile(ColorScheme cs, UserScript s) {
    final active = widget.currentUrl.isNotEmpty &&
        s.enabled &&
        !s.manual &&
        ExtStore.appliesTo(s, widget.currentUrl);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(s.kind == 'css' ? Icons.palette_outlined : Icons.javascript_rounded,
                color: cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: InkWell(
                onTap: () => _edit(s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      s.manual ? 'Manual' : s.matches.join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                    ),
                    if (active)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('Aktif di halaman ini',
                            style: TextStyle(color: cs.primary, fontSize: 12)),
                      ),
                  ],
                ),
              ),
            ),
            if (widget.currentUrl.isNotEmpty)
              IconButton(
                tooltip: 'Jalankan sekarang',
                icon: const Icon(Icons.play_arrow_rounded),
                onPressed: () async {
                  await widget.onRun(s);
                  _snack('Dijalankan di tab ini');
                },
              ),
            Switch(
              value: s.enabled,
              onChanged: (v) {
                s.enabled = v;
                _persist();
              },
            ),
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'edit') _edit(s);
                if (v == 'del') {
                  _list.removeWhere((e) => e.id == s.id);
                  _persist();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'del', child: Text('Hapus')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class ScriptEditorPage extends StatefulWidget {
  final UserScript? script;
  final bool isNew;
  const ScriptEditorPage({super.key, this.script, this.isNew = true});

  @override
  State<ScriptEditorPage> createState() => _ScriptEditorPageState();
}

class _ScriptEditorPageState extends State<ScriptEditorPage> {
  late final TextEditingController _name;
  late final TextEditingController _match;
  late final TextEditingController _code;
  late String _kind;

  @override
  void initState() {
    super.initState();
    final s = widget.script;
    _name = TextEditingController(text: s?.name ?? '');
    _match = TextEditingController(text: s?.matches.join('\n') ?? '*://*/*');
    _code = TextEditingController(text: s?.code ?? '');
    _kind = s?.kind ?? 'js';
  }

  @override
  void dispose() {
    _name.dispose();
    _match.dispose();
    _code.dispose();
    super.dispose();
  }

  void _save() {
    if (_name.text.trim().isEmpty || _code.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nama dan kode wajib diisi')));
      return;
    }
    final matches = _match.text
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    Navigator.pop(
      context,
      UserScript(
        id: widget.script?.id ?? ExtStore.newId(),
        name: _name.text.trim(),
        kind: _kind,
        code: _code.text,
        matches: matches,
        enabled: widget.script?.enabled ?? true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? 'Ekstensi baru' : 'Edit ekstensi'),
        actions: [
          TextButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.check_rounded),
            label: const Text('Simpan'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(
                labelText: 'Nama', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 14),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'js', label: Text('JavaScript'), icon: Icon(Icons.javascript_rounded)),
              ButtonSegment(value: 'css', label: Text('CSS'), icon: Icon(Icons.palette_outlined)),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _match,
            minLines: 2,
            maxLines: 5,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: const InputDecoration(
              labelText: 'Pola URL (satu per baris)',
              helperText: 'Contoh: *://*.github.com/*  •  Kosongkan = hanya dijalankan manual',
              helperMaxLines: 2,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _code,
            minLines: 12,
            maxLines: null,
            keyboardType: TextInputType.multiline,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: InputDecoration(
              labelText: _kind == 'css' ? 'Kode CSS' : 'Kode JavaScript',
              alignLabelWithHint: true,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
    );
  }
}
