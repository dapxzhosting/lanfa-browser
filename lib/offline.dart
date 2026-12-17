// Konten & offline (v1.11): simpan halaman sebagai MHTML + daftar "Baca nanti".
// Berkas disimpan di folder privat app (documents/offline), metadata di Store.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'browser_tab.dart';
import 'store.dart';
import 'ui.dart';
import 'page_export.dart';
import 'log.dart';

class OfflineItem {
  final String id;
  final String url;
  String title;
  final int time;
  String? file; // path .mht, null = belum/ gagal disimpan
  bool later; // masuk daftar Baca nanti
  bool read;
  int bytes;

  OfflineItem({
    required this.id,
    required this.url,
    required this.title,
    required this.time,
    this.file,
    this.later = false,
    this.read = false,
    this.bytes = 0,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'u': url,
        't': title,
        'd': time,
        'f': file,
        'l': later,
        'r': read,
        'b': bytes,
      };

  factory OfflineItem.fromJson(Map<String, dynamic> j) => OfflineItem(
        id: (j['id'] ?? '') as String,
        url: (j['u'] ?? '') as String,
        title: (j['t'] ?? '') as String,
        time: (j['d'] as num?)?.toInt() ?? 0,
        file: j['f'] as String?,
        later: (j['l'] ?? false) as bool,
        read: (j['r'] ?? false) as bool,
        bytes: (j['b'] as num?)?.toInt() ?? 0,
      );

  bool get hasFile => file != null && File(file!).existsSync();

  /// Alamat yang dibuka: salinan offline kalau ada, kalau tidak versi online.
  String get target => hasFile ? Uri.file(file!).toString() : url;
}

enum SaveResult { ok, noFile, failed }

class OfflineStore {
  static const _key = 'offline_items';
  static List<OfflineItem>? _l;
  static final ValueNotifier<int> tick = ValueNotifier<int>(0);

  static List<OfflineItem> get items => _l ??= _load();

  static List<OfflineItem> _load() {
    try {
      final raw = jsonDecode(Store.getRaw(_key) ?? '[]') as List;
      return raw.map((e) => OfflineItem.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {
      return <OfflineItem>[];
    }
  }

  static Future<void> _save() async {
    await Store.putRaw(_key, jsonEncode(items.map((e) => e.toJson()).toList()));
    tick.value++;
  }

  static OfflineItem? byUrl(String url) {
    for (final e in items) {
      if (e.url == url) return e;
    }
    return null;
  }

  static bool isLater(String url) => byUrl(url)?.later ?? false;
  static int get laterCount => items.where((e) => e.later && !e.read).length;

  static Future<Directory> _dir() async {
    final base = await getApplicationDocumentsDirectory();
    final d = Directory('${base.path}/offline');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Simpan halaman yang sedang dibuka sebagai MHTML.
  /// [later] = sekaligus masukkan ke daftar Baca nanti.
  static Future<SaveResult> savePage(BrowserTab t, {bool later = false}) async {
    final c = t.ctrl;
    final url = t.url;
    if (c == null || t.isHome || !url.startsWith('http')) return SaveResult.failed;

    var item = byUrl(url);
    final isNew = item == null;
    item ??= OfflineItem(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      url: url,
      title: t.title,
      time: DateTime.now().millisecondsSinceEpoch,
    );
    item.title = t.title.trim().isEmpty ? url : t.title;
    if (later) {
      item.later = true;
      item.read = false;
    }

    SaveResult res = SaveResult.noFile;
    try {
      final dir = await _dir();
      final path = '${dir.path}/${item.id}.mht';
      final saved = await c.saveWebArchive(filePath: path, autoname: false);
      final f = File(saved ?? path);
      if (await f.exists() && await f.length() > 0) {
        item.file = f.path;
        item.bytes = await f.length();
        res = SaveResult.ok;
      }
    } catch (_) {
      res = SaveResult.noFile;
    }

    // Baca nanti tetap dicatat walau salinan offline gagal dibuat.
    if (res == SaveResult.ok || later) {
      if (isNew) items.insert(0, item);
      await _save();
    }
    return res == SaveResult.ok ? SaveResult.ok : (later ? SaveResult.noFile : SaveResult.failed);
  }

  static Future<void> toggleLater(OfflineItem i) async {
    i.later = !i.later;
    if (i.later) i.read = false;
    // Item tanpa berkas dan bukan Baca nanti tidak ada gunanya disimpan.
    if (!i.later && !i.hasFile) items.remove(i);
    await _save();
  }

  static Future<void> setRead(OfflineItem i, bool v) async {
    i.read = v;
    await _save();
  }

  static Future<void> remove(OfflineItem i) async {
    try {
      if (i.file != null) await File(i.file!).delete();
    } catch (e, s) { logErr(e, s); }
    items.remove(i);
    await _save();
  }

  /// Hapus salinan offline saja (item tetap di Baca nanti kalau ditandai).
  static Future<void> removeFile(OfflineItem i) async {
    try {
      if (i.file != null) await File(i.file!).delete();
    } catch (e, s) { logErr(e, s); }
    i.file = null;
    i.bytes = 0;
    if (!i.later) items.remove(i);
    await _save();
  }

  static Future<void> clearAll() async {
    for (final i in List<OfflineItem>.from(items)) {
      try {
        if (i.file != null) await File(i.file!).delete();
      } catch (e, s) { logErr(e, s); }
    }
    items.clear();
    await _save();
  }

  static int get totalBytes => items.fold<int>(0, (a, e) => a + (e.hasFile ? e.bytes : 0));
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

/// Daftar halaman offline & Baca nanti. [onOpen] dipanggil dengan alamat yang
/// harus dibuka di tab (file:// untuk salinan offline, atau URL asli).
class OfflinePage extends StatefulWidget {
  final int initialTab; // 0 = Baca nanti, 1 = Offline
  final void Function(String target) onOpen;
  const OfflinePage({super.key, this.initialTab = 0, required this.onOpen});

  @override
  State<OfflinePage> createState() => _OfflinePageState();
}

class _OfflinePageState extends State<OfflinePage> {
  String _q = '';
  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 2)));
  }

  Future<void> _open(OfflineItem i, {bool online = false}) async {
    if (i.later && !i.read) await OfflineStore.setRead(i, true);
    if (!mounted) return;
    Navigator.pop(context);
    widget.onOpen(online ? i.url : i.target);
  }

  Future<void> _menu(OfflineItem i, String v) async {
    switch (v) {
      case 'online':
        await _open(i, online: true);
        break;
      case 'share':
        if (i.hasFile) {
          await Share.shareXFiles([XFile(i.file!)], subject: i.title);
        }
        break;
      case 'read':
        await OfflineStore.setRead(i, !i.read);
        break;
      case 'later':
        await OfflineStore.toggleLater(i);
        break;
      case 'rmfile':
        await OfflineStore.removeFile(i);
        _snack('Salinan offline dihapus');
        break;
      case 'del':
        await OfflineStore.remove(i);
        _snack('Dihapus');
        break;
    }
  }

  Widget _tile(OfflineItem i) {
    final cs = Theme.of(context).colorScheme;
    final sub = <String>[
      hostOf(i.url),
      _date(i.time),
      if (i.hasFile) fmtBytes(i.bytes) else 'online saja',
      if (i.later && i.read) 'sudah dibaca',
    ].join(' • ');
    return ListTile(
      leading: Icon(
        i.hasFile ? Icons.offline_pin_rounded : Icons.cloud_outlined,
        color: i.hasFile ? cs.primary : cs.outline,
      ),
      title: Text(
        i.title.isEmpty ? i.url : i.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: (i.later && !i.read) ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      subtitle: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: () => _open(i),
      trailing: PopupMenuButton<String>(
        onSelected: (v) => _menu(i, v),
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'online', child: Text('Buka versi online')),
          if (i.hasFile) const PopupMenuItem(value: 'share', child: Text('Bagikan berkas (.mht)')),
          if (i.later)
            PopupMenuItem(value: 'read', child: Text(i.read ? 'Tandai belum dibaca' : 'Tandai sudah dibaca')),
          PopupMenuItem(value: 'later', child: Text(i.later ? 'Hapus dari Baca nanti' : 'Masukkan Baca nanti')),
          if (i.hasFile) const PopupMenuItem(value: 'rmfile', child: Text('Hapus salinan offline')),
          const PopupMenuItem(value: 'del', child: Text('Hapus')),
        ],
      ),
    );
  }

  Widget _list(List<OfflineItem> all, String empty) {
    final ql = _q.trim().toLowerCase();
    final l = ql.isEmpty
        ? all
        : all.where((e) => e.title.toLowerCase().contains(ql) || e.url.toLowerCase().contains(ql)).toList();
    if (l.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(empty, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.outline)),
        ),
      );
    }
    return ListView.separated(
      itemCount: l.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, k) => _tile(l[k]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab.clamp(0, 1).toInt(),
      child: ValueListenableBuilder<int>(
        valueListenable: OfflineStore.tick,
        builder: (context, _, __) {
          final later = OfflineStore.items.where((e) => e.later).toList();
          final off = OfflineStore.items.where((e) => e.hasFile).toList();
          return Scaffold(
            appBar: AppBar(
              title: const Text('Offline & Baca nanti'),
              actions: [
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'clear') {
                      final ok = await confirm(
                        context,
                        title: 'Hapus semua?',
                        message: 'Semua salinan offline dan daftar Baca nanti akan dihapus.',
                        confirmText: 'Hapus',
                        destructive: true,
                      );
                      if (ok) await OfflineStore.clearAll();
                    }
                  },
                  itemBuilder: (_) => const [PopupMenuItem(value: 'clear', child: Text('Hapus semua'))],
                ),
              ],
              bottom: TabBar(tabs: [
                Tab(text: 'Baca nanti (${later.length})'),
                Tab(text: 'Offline (${off.length})'),
              ]),
            ),
            body: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: 'Cari judul atau alamat',
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onChanged: (v) => setState(() => _q = v),
                ),
              ),
              Expanded(
                child: TabBarView(children: [
                  _list(later, 'Belum ada halaman di Baca nanti.\nMenu → Simpan → Baca nanti.'),
                  _list(off, 'Belum ada halaman yang disimpan offline.\nMenu → Simpan → Simpan offline.'),
                ]),
              ),
            ]),
            bottomNavigationBar: off.isEmpty
                ? null
                : SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                      child: Text(
                        'Ruang terpakai: ${fmtBytes(OfflineStore.totalBytes)}',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline),
                      ),
                    ),
                  ),
          );
        },
      ),
    );
  }
}
