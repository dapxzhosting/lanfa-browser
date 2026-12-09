import 'package:flutter/material.dart';
import 'chrome_ext.dart';
import 'extensions.dart';
import 'ui.dart';


/// Unduh + pasang ekstensi Chrome dengan dialog progres dan hasil.
Future<ChromeExt?> installWithDialog(BuildContext context, String id) async {
  final ok = await confirm(
    context,
    title: 'Pasang ekstensi ini?',
    message: 'ID: $id\n\nEkstensi dapat membaca dan mengubah isi halaman yang kamu buka. '
        'Pasang hanya dari sumber yang kamu percaya.',
    confirmText: 'Pasang',
  );
  if (!ok || !context.mounted) return null;
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Expanded(child: Text('Mengunduh ekstensi…')),
          ],
        ),
      ),
    ),
  );
  ChromeExt? ext;
  String? err;
  try {
    ext = await ChromeExtStore.installFromStore(id);
  } catch (e) {
    err = e.toString();
  }
  if (!context.mounted) return ext;
  Navigator.of(context, rootNavigator: true).pop();
  await showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(err != null ? 'Gagal memasang' : 'Terpasang: ${ext!.name}'),
      content: SingleChildScrollView(
        child: err != null
            ? Text(err)
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Versi ${ext!.version} • ${ext!.groups.length} grup content script'),
                  const SizedBox(height: 10),
                  if (ext!.warnings.isEmpty)
                    const Text('Siap dipakai.')
                  else ...[
                    const Text('Perlu diketahui:',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    for (final w in ext!.warnings) Text('• $w'),
                  ],
                ],
              ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );
  return ext;
}

class ExtensionsPage extends StatefulWidget {
  final String currentUrl;
  final Future<void> Function(UserScript s) onRun;
  final void Function(String url) onOpenUrl;
  final void Function(ChromeExt ext, String path) onExtPage;
  const ExtensionsPage({
    super.key,
    required this.currentUrl,
    required this.onRun,
    required this.onOpenUrl,
    required this.onExtPage,
  });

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

  // ---------- Ekstensi Chrome ----------
  Future<void> _installById() async {
    final ctl = TextEditingController();
    final input = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pasang ekstensi Chrome'),
        content: TextField(
          controller: ctl,
          decoration: const InputDecoration(
              hintText: 'ID (32 huruf) atau URL Chrome Web Store'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('Pasang')),
        ],
      ),
    );
    if (input == null || input.isEmpty) return;
    final id = ChromeExtStore.idFrom(input);
    if (id == null) {
      _snack('ID atau URL tidak valid');
      return;
    }
    if (!mounted) return;
    final ext = await installWithDialog(context, id);
    if (ext != null) _changed = true;
    if (mounted) setState(() {});
  }

  void _detail(ChromeExt e) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(e.name),
        content: SingleChildScrollView(
          child: SelectableText(
            'ID: ${e.id}\n'
            'Versi: ${e.version}\n'
            '${e.description.isEmpty ? '' : '${e.description}\n'}'
            '\nContent script:\n'
            '${e.groups.isEmpty ? '-' : e.groups.map((g) => '• ${g.matches.join(', ')}').join('\n')}'
            '${e.warnings.isEmpty ? '' : '\n\nCatatan:\n${e.warnings.map((w) => '• $w').join('\n')}'}',
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tutup'))],
      ),
    );
  }

  Widget _chromeTab(ColorScheme cs) {
    final list = ChromeExtStore.all;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.secondaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            'Lanfa menjalankan content script dari ekstensi Chrome (bagian yang mengubah tampilan/perilaku halaman). '
            'Background script, popup, halaman opsi, dan pemblokiran jaringan (mis. uBlock, Dark Reader penuh) '
            'tidak bisa dijalankan di WebView Android.',
            style: TextStyle(color: cs.onSecondaryContainer, fontSize: 12.5, height: 1.4),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.storefront_rounded),
              label: const Text('Buka Chrome Web Store'),
              onPressed: () {
                widget.onOpenUrl('https://chromewebstore.google.com/category/extensions');
                Navigator.pop(context, _changed);
              },
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.download_rounded),
              label: const Text('Pasang dari ID / URL'),
              onPressed: _installById,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Tip: buka halaman ekstensi di Chrome Web Store, lalu ketuk tombol "Pasang" yang muncul di atas halaman.',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
        const SizedBox(height: 16),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text('Belum ada ekstensi Chrome terpasang',
                  style: TextStyle(color: cs.onSurfaceVariant)),
            ),
          ),
        for (final e in list)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      e.icon != null
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.memory(e.icon!,
                                  width: 40,
                                  height: 40,
                                  errorBuilder: (_, __, ___) =>
                                      const Icon(Icons.extension_rounded, size: 36)),
                            )
                          : const Icon(Icons.extension_rounded, size: 36),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(e.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text(
                              'v${e.version}${e.warnings.isNotEmpty ? ' • ${e.warnings.length} catatan' : ''}',
                              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: e.enabled,
                        onChanged: (v) async {
                          await ChromeExtStore.setEnabled(e, v);
                          _changed = true;
                          if (mounted) setState(() {});
                        },
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 4,
                    children: [
                      if (e.popup != null)
                        TextButton.icon(
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: const Text('Buka'),
                          onPressed: () {
                            widget.onExtPage(e, e.popup!);
                            Navigator.pop(context, _changed);
                          },
                        ),
                      if (e.options != null)
                        TextButton.icon(
                          icon: const Icon(Icons.settings_outlined, size: 18),
                          label: const Text('Opsi'),
                          onPressed: () {
                            widget.onExtPage(e, e.options!);
                            Navigator.pop(context, _changed);
                          },
                        ),
                      TextButton.icon(
                        icon: const Icon(Icons.info_outline, size: 18),
                        label: const Text('Detail'),
                        onPressed: () => _detail(e),
                      ),
                      TextButton.icon(
                        icon: Icon(Icons.delete_outline_rounded, size: 18, color: cs.error),
                        label: Text('Hapus', style: TextStyle(color: cs.error)),
                        onPressed: () async {
                          final ok = await confirm(
                            context,
                            title: 'Hapus ekstensi?',
                            message: e.name,
                            confirmText: 'Hapus',
                            destructive: true,
                          );
                          if (!ok) return;
                          await ChromeExtStore.remove(e);
                          _changed = true;
                          if (mounted) setState(() {});
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // ---------- User script ----------
  Widget _scriptTab(ColorScheme cs) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.edit_note_rounded),
              label: const Text('Tulis'),
              onPressed: () => _edit(null),
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.cloud_download_outlined),
              label: const Text('Impor URL'),
              onPressed: _import,
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.apps_rounded),
              label: const Text('Katalog'),
              onPressed: _catalog,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'User script (JS/CSS ala Tampermonkey) otomatis dijalankan setelah halaman selesai dimuat.',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
        const SizedBox(height: 12),
        if (_list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text('Belum ada user script',
                  style: TextStyle(color: cs.onSurfaceVariant)),
            ),
          ),
        for (final s in _list) _tile(cs, s),
      ],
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
      child: DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Ekstensi'),
            bottom: const TabBar(
              tabs: [
                Tab(text: 'Chrome Web Store'),
                Tab(text: 'User script'),
              ],
            ),
          ),
          body: TabBarView(
            children: [_chromeTab(cs), _scriptTab(cs)],
          ),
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
              onSelected: (v) async {
                if (v == 'edit') _edit(s);
                if (v == 'del') {
                  final ok = await confirm(
                    context,
                    title: 'Hapus ekstensi?',
                    message: s.name,
                    confirmText: 'Hapus',
                    destructive: true,
                  );
                  if (!ok) return;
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
