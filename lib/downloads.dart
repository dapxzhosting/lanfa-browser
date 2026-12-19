import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'dl_risk.dart';
import 'download_settings_page.dart';
import 'downloader.dart';
import 'store.dart';
import 'ui.dart';
import 'log.dart';

/// Pengunduh memakai DownloadManager Android (lewat MethodChannel di MainActivity).
class Downloads {
  static const _ch = MethodChannel('lanfa/download');

  static Future<int?> enqueue({
    required String url,
    String? name,
    String? ua,
    String? cookie,
    String? referer,
    String? mime,
  }) async {
    try {
      final r = await _ch.invokeMethod('enqueue', {
        'url': url,
        'name': name,
        'ua': ua,
        'cookie': cookie,
        'referer': referer,
        'mime': mime,
      });
      return (r as num?)?.toInt();
    } on PlatformException catch (e) {
      throw e.message ?? 'Gagal memulai unduhan';
    } on MissingPluginException {
      throw 'Fitur unduhan belum aktif di build ini (jalankan tool/apply_native.sh)';
    }
  }

  static Future<List<DlItem>> list() async {
    try {
      final r = await _ch.invokeMethod<List<dynamic>>('list');
      final out = (r ?? []).map((e) => DlItem.from(Map<Object?, Object?>.from(e as Map))).toList();
      out.sort((a, b) => b.time.compareTo(a.time));
      return out;
    } catch (_) {
      return [];
    }
  }

  static Future<bool> open(int id) async {
    try {
      return (await _ch.invokeMethod<bool>('open', {'id': id})) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> remove(int id) async {
    try {
      await _ch.invokeMethod('remove', {'id': id});
    } catch (e, s) { logErr(e, s); }
  }
}

class DlItem {
  final int id;
  final String title;
  final int status; // 1 pending, 2 running, 4 paused, 8 ok, 16 gagal
  final int bytes;
  final int total;
  final String mime;
  final int time;
  DlItem(this.id, this.title, this.status, this.bytes, this.total, this.mime, this.time);

  factory DlItem.from(Map<Object?, Object?> m) => DlItem(
        (m['id'] as num).toInt(),
        (m['title'] ?? '') as String,
        (m['status'] as num?)?.toInt() ?? 0,
        (m['bytes'] as num?)?.toInt() ?? 0,
        (m['total'] as num?)?.toInt() ?? -1,
        (m['mime'] ?? '') as String,
        (m['time'] as num?)?.toInt() ?? 0,
      );

  bool get running => status == 1 || status == 2 || status == 4;
  bool get ok => status == 8;
  bool get failed => status == 16;
  double? get progress => (total > 0) ? (bytes / total).clamp(0.0, 1.0).toDouble() : null;
}

String _fmt(int b) => fmtBytes(b);

IconData _icon(String mime, String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.apk')) return Icons.android_rounded;
  if (mime.startsWith('image/')) return Icons.image_outlined;
  if (mime.startsWith('video/')) return Icons.movie_outlined;
  if (mime.startsWith('audio/')) return Icons.audiotrack_outlined;
  if (mime.contains('pdf')) return Icons.picture_as_pdf_outlined;
  if (n.endsWith('.zip') || n.endsWith('.rar') || n.endsWith('.7z')) return Icons.folder_zip_outlined;
  return Icons.insert_drive_file_outlined;
}

// ---------------------------------------------------------------------------
// Tampilan
// ---------------------------------------------------------------------------

class _Kind {
  final IconData icon;
  final Color color;
  const _Kind(this.icon, this.color);
}

_Kind _kind(String mime, String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.apk') || n.endsWith('.xapk') || n.endsWith('.apks')) {
    return const _Kind(Icons.android_rounded, Color(0xFF3DDC84));
  }
  if (mime.startsWith('video/') || RegExp(r'\.(mp4|mkv|webm|avi|mov|3gp)$').hasMatch(n)) {
    return const _Kind(Icons.movie_rounded, Color(0xFF8E67F0));
  }
  if (mime.startsWith('image/') || RegExp(r'\.(jpe?g|png|gif|webp|bmp|heic)$').hasMatch(n)) {
    return const _Kind(Icons.image_rounded, Color(0xFF2D9CDB));
  }
  if (mime.startsWith('audio/') || RegExp(r'\.(mp3|m4a|aac|ogg|opus|flac|wav)$').hasMatch(n)) {
    return const _Kind(Icons.audiotrack_rounded, Color(0xFFE91E63));
  }
  if (mime.contains('pdf') || n.endsWith('.pdf')) {
    return const _Kind(Icons.picture_as_pdf_rounded, Color(0xFFE53935));
  }
  if (RegExp(r'\.(zip|rar|7z|tar|gz|bz2|xz)$').hasMatch(n)) {
    return const _Kind(Icons.folder_zip_rounded, Color(0xFFF2994A));
  }
  if (RegExp(r'\.(docx?|xlsx?|pptx?|odt|ods|csv|txt)$').hasMatch(n)) {
    return const _Kind(Icons.description_rounded, Color(0xFF2F80ED));
  }
  return const _Kind(Icons.insert_drive_file_rounded, Color(0xFF78909C));
}

const _bln = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

String _hhmm(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String _dayLabel(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Hari ini';
  if (diff == 1) return 'Kemarin';
  return '${d.day} ${_bln[d.month - 1]} ${d.year}';
}

String _hostOf(String url) => Uri.tryParse(url)?.host ?? '';

const _ua =
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

/// Hasil dialog "Unduh file".
class DlChoice {
  final String name;
  final String folder;
  final String folderName;
  DlChoice(this.name, this.folder, this.folderName);
}

/// Dialog konfirmasi unduhan: ubah nama berkas & pilih folder tujuan.
/// Bila [url] diberikan, dialog juga memperingatkan link berisiko dan unduhan ganda.
Future<DlChoice?> showDownloadDialog(
  BuildContext context, {
  required String name,
  required String host,
  String url = '',
}) {
  final ctl = TextEditingController(text: name);
  return showDialog<DlChoice>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final cs = Theme.of(ctx).colorScheme;
        final custom = Store.dlFolder.isNotEmpty;
        final risk = url.isEmpty ? null : assessDownload(url, ctl.text);
        final dup = url.isEmpty ? null : Downloader.i.duplicateOf(url, ctl.text);
        Widget banner(IconData icon, Color bg, Color fg, List<String> lines) => Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 18, color: fg),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(lines.join('\n'), style: TextStyle(color: fg, fontSize: 12.5)),
                  ),
                ],
              ),
            );
        return AlertDialog(
          title: const Text('Unduh file?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: ctl,
                  onChanged: (_) => setS(() {}),
                  decoration: const InputDecoration(labelText: 'Nama berkas'),
                ),
                const SizedBox(height: 4),
                Text(host, style: TextStyle(color: cs.onSurfaceVariant)),
                if (dup != null)
                  banner(
                    Icons.content_copy_rounded,
                    cs.secondaryContainer,
                    cs.onSecondaryContainer,
                    [
                      dup.state == DlState.done
                          ? 'Berkas ini sudah pernah diunduh.'
                          : 'Link ini sudah ada di daftar unduhan.'
                    ],
                  ),
                if (risk != null && risk.any)
                  banner(
                    Icons.warning_amber_rounded,
                    risk.severe ? cs.errorContainer : cs.tertiaryContainer,
                    risk.severe ? cs.onErrorContainer : cs.onTertiaryContainer,
                    risk.notes,
                  ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(custom ? Store.dlFolderName : 'Download'),
                  subtitle: const Text('Folder tujuan'),
                  trailing: Wrap(
                    children: [
                      if (custom)
                        IconButton(
                          tooltip: 'Kembali ke Download',
                          icon: const Icon(Icons.restart_alt_rounded),
                          onPressed: () async {
                            await Store.setDlFolder('', '');
                            setS(() {});
                          },
                        ),
                      TextButton(
                        onPressed: () async {
                          final r = await Downloader.pickFolder();
                          if (r != null) {
                            await Store.setDlFolder(r.uri, r.name);
                            setS(() {});
                          }
                        },
                        child: const Text('Ubah'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
            FilledButton(
              onPressed: () {
                final n = ctl.text.trim();
                Navigator.pop(
                  ctx,
                  DlChoice(n.isEmpty ? name : n, Store.dlFolder, Store.dlFolderName),
                );
              },
              child: Text(dup != null ? 'Unduh lagi' : 'Unduh'),
            ),
          ],
        );
      },
    ),
  );
}

enum _Filter { all, active, done, failed }

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  List<DlItem> _legacy = [];
  bool _loaded = false;
  _Filter _filter = _Filter.all;
  String _query = '';
  bool _searching = false;
  final _searchCtl = TextEditingController();
  final Set<String> _sel = {};
  int? _free;

  @override
  void initState() {
    super.initState();
    Downloader.i.init().then((_) {
      if (mounted) setState(() => _loaded = true);
    });
    _loadLegacy();
    _loadFree();
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _loadLegacy() async {
    final l = await Downloads.list();
    if (mounted) setState(() => _legacy = l);
  }

  Future<void> _loadFree() async {
    final f = await Downloader.i.freeSpace();
    if (mounted) setState(() => _free = f);
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  // ---------- teks status ----------
  String _sub(DlTask d) {
    switch (d.state) {
      case DlState.done:
        if (d.extracting) return 'Mengekstrak…';
        return 'Selesai • ${_fmt(d.total > 0 ? d.total : d.bytes)} • ${_hhmm(d.time)}'
            '${d.folderName.isNotEmpty ? ' • ${d.folderName}' : ''}';
      case DlState.failed:
        return d.error ?? 'Gagal';
      case DlState.paused:
        if (d.autoPaused) return Downloader.i.gateFor(d) ?? 'Dijeda otomatis';
        return 'Dijeda';
      case DlState.queued:
        return Downloader.i.gateFor(d) ?? 'Menunggu antrean…';
      case DlState.running:
        if (d.saving) return d.note ?? 'Menyimpan ke folder tujuan…';
        final eta = fmtEta(d.bytes, d.total, d.speed);
        return 'Mengunduh${d.speed > 0 ? ' • ${fmtSpeed(d.speed)}' : ''}${eta.isNotEmpty ? ' • $eta' : ''}';
    }
  }

  Color _stateColor(ColorScheme cs, DlTask d) {
    switch (d.state) {
      case DlState.running:
        return cs.primary;
      case DlState.paused:
        return const Color(0xFFE09B00);
      case DlState.failed:
        return cs.error;
      case DlState.done:
        return const Color(0xFF2E9E5B);
      case DlState.queued:
        return cs.outline;
    }
  }

  // ---------- aksi ----------
  Future<void> _remove(DlTask d, {required bool withFile}) async {
    final running = d.active;
    final okc = await confirm(
      context,
      title: running
          ? 'Batalkan unduhan?'
          : withFile
              ? 'Hapus beserta file?'
              : 'Hapus dari daftar?',
      message: withFile
          ? '${d.name}\n\nFile juga akan dihapus dari perangkat.'
          : running || d.canResume
              ? '${d.name}\n\nData yang sudah terunduh akan dibuang.'
              : '${d.name}\n\nFile tetap tersimpan di perangkat.',
      confirmText: running ? 'Batalkan' : 'Hapus',
      destructive: true,
    );
    if (!okc) return;
    await Downloader.i.remove(d, deleteFile: withFile);
  }

  Future<void> _open(DlTask d) async {
    if (d.isApk) {
      final go = await confirm(
        context,
        title: 'Pasang aplikasi ini?',
        message: '${d.name}\n\nDiunduh dari ${_hostOf(d.url)}.\n\n'
            'Pasang hanya jika kamu percaya sumbernya. Aplikasi dari luar toko resmi bisa berbahaya.',
        confirmText: 'Lanjutkan',
      );
      if (!go) return;
    }
    if (!await Downloader.i.open(d)) {
      _snack('File tidak ditemukan atau tidak ada aplikasi untuk membukanya');
    }
  }

  void _toggle(DlTask d) {
    setState(() {
      if (!_sel.remove(d.id)) _sel.add(d.id);
    });
  }

  void _pauseResume(DlTask d) {
    if (d.canResume) {
      Downloader.i.resume(d);
    } else if (d.state == DlState.running || d.state == DlState.queued) {
      Downloader.i.pause(d);
    }
  }

  Future<void> _bulkRemove({required bool withFile}) async {
    final list = Downloader.i.tasks.where((t) => _sel.contains(t.id)).toList();
    if (list.isEmpty) return;
    final ok = await confirm(
      context,
      title: withFile ? 'Hapus ${list.length} unduhan beserta file?' : 'Hapus ${list.length} unduhan dari daftar?',
      message: withFile ? 'File yang sudah selesai juga dihapus dari perangkat.' : 'File yang sudah selesai tetap tersimpan.',
      confirmText: 'Hapus',
      destructive: true,
    );
    if (!ok) return;
    for (final t in list) {
      await Downloader.i.remove(t, deleteFile: withFile);
    }
    if (mounted) setState(_sel.clear);
  }

  Future<String?> _askText(String title, String initial, {String? hint, String action = 'Lanjut'}) {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.url,
          minLines: 1,
          maxLines: 4,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: Text(action)),
        ],
      ),
    );
  }

  bool _isHttp(String u) => RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(u);

  Future<void> _paste() async {
    String clip = '';
    try {
      clip = ((await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '').trim();
    } catch (_) {}
    if (!mounted) return;
    final url = await _askText('Unduh dari link', _isHttp(clip) ? clip : '', hint: 'https://…', action: 'Lanjut');
    if (url == null || !mounted) return;
    if (!_isHttp(url)) {
      _snack('Link harus diawali http:// atau https://');
      return;
    }
    final name = Downloader.suggestName(url, null);
    final choice = await showDownloadDialog(context, name: name, host: _hostOf(url), url: url);
    if (choice == null || !mounted) return;
    try {
      await Downloader.i.add(
        url: url,
        name: choice.name,
        nameAuto: choice.name == name,
        headers: const {'User-Agent': _ua},
        folder: choice.folder,
        folderName: choice.folderName,
      );
      _snack('Mengunduh ${choice.name}');
    } catch (e) {
      _snack('Gagal mengunduh: $e');
    }
  }

  Future<void> _newLink(DlTask d) async {
    final url = await _askText('Perbarui link', d.url, hint: 'https://…', action: 'Simpan & lanjut');
    if (url == null || url == d.url) return;
    if (!_isHttp(url)) {
      _snack('Link harus diawali http:// atau https://');
      return;
    }
    Downloader.i.updateUrl(d, url);
    _snack('Link diperbarui, melanjutkan…');
  }

  Future<void> _shareLink(DlTask d) async {
    try {
      await Share.share(d.url, subject: d.name);
    } catch (e, s) {
      logErr(e, s);
    }
  }

  Future<void> _extract(DlTask d) async {
    if (d.extracting) return;
    _snack('Mengekstrak ${d.name}…');
    try {
      final r = await Downloader.i.unzip(d);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text('${r.count} berkas diekstrak ke folder "${r.folder}"'),
          action: SnackBarAction(label: 'Buka folder', onPressed: () => Downloader.i.openFolder()),
        ));
    } catch (e) {
      if (mounted) _snack('Gagal mengekstrak: $e');
    }
  }

  Future<void> _shareFile(DlTask d) async {
    if (!await Downloader.i.shareFile(d)) _snack('Tidak bisa membagikan file ini');
  }

  void _detail(DlTask d) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _Detail(
        task: d,
        onNewLink: () {
          Navigator.pop(ctx);
          _newLink(d);
        },
        onShareLink: () => _shareLink(d),
        onOpenFolder: () async {
          if (!await Downloader.i.openFolder()) _snack('Tidak bisa membuka folder unduhan');
        },
      ),
    );
  }

  void _settings() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const DownloadSettingsPage()));
    if (mounted) setState(() {});
  }

  // ---------- potongan UI ----------
  Widget _leading(_Kind k, bool selected, DlTask d) {
    final icon = Icon(selected ? Icons.check_circle_rounded : k.icon, color: selected ? null : k.color, size: 26);
    return Container(
      width: 46,
      height: 46,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: selected ? Colors.transparent : k.color.withAlpha(34),
        borderRadius: BorderRadius.circular(14),
      ),
      child: selected || d.state != DlState.done
          ? icon
          : FutureBuilder<Uint8List?>(
              future: Downloader.i.thumb(d),
              builder: (_, snap) {
                final b = snap.data;
                if (b == null) return icon;
                return Image.memory(b, width: 46, height: 46, fit: BoxFit.cover, gaplessPlayback: true);
              },
            ),
    );
  }

  Widget _chip(ColorScheme cs, IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: cs.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _iconBtn(IconData icon, String tip, VoidCallback? onTap) => IconButton(
        tooltip: tip,
        icon: Icon(icon),
        iconSize: 22,
        visualDensity: VisualDensity.compact,
        onPressed: onTap,
      );

  Widget _doneMenu(DlTask d) {
    return PopupMenuButton<String>(
      tooltip: 'Menu',
      onSelected: (v) async {
        switch (v) {
          case 'open':
            await _open(d);
          case 'extract':
            await _extract(d);
          case 'share':
            await _shareFile(d);
          case 'sharelink':
            await _shareLink(d);
          case 'folder':
            if (!await Downloader.i.openFolder()) _snack('Tidak bisa membuka folder unduhan');
          case 'detail':
            _detail(d);
          case 'copy':
            await Clipboard.setData(ClipboardData(text: d.url));
            _snack('Link disalin');
          case 'list':
            await _remove(d, withFile: false);
          case 'file':
            await _remove(d, withFile: true);
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'open', child: Text('Buka')),
        if (d.isZip) PopupMenuItem(value: 'extract', child: Text('Ekstrak di sini')),
        PopupMenuItem(value: 'share', child: Text('Bagikan file')),
        PopupMenuItem(value: 'sharelink', child: Text('Bagikan link')),
        PopupMenuItem(value: 'folder', child: Text('Buka folder Download')),
        PopupMenuItem(value: 'detail', child: Text('Detail')),
        PopupMenuItem(value: 'copy', child: Text('Salin link')),
        PopupMenuItem(value: 'list', child: Text('Hapus dari daftar')),
        PopupMenuItem(value: 'file', child: Text('Hapus beserta file')),
      ],
    );
  }

  Widget _card(ColorScheme cs, DlTask d) {
    final k = _kind(d.mime, d.name);
    final selected = _sel.contains(d.id);
    final isDone = d.state == DlState.done;
    final showBar = d.state == DlState.running ||
        d.state == DlState.paused ||
        d.state == DlState.queued && d.bytes > 0 ||
        d.extracting;
    final sc = _stateColor(cs, d);
    final pct = d.progress == null ? null : (d.progress! * 100).round();

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _leading(k, selected, d),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 3),
                  Text(_sub(d), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: sc)),
                ],
              ),
            ),
            if (_sel.isEmpty)
              if (isDone)
                _doneMenu(d)
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (d.canResume)
                      _iconBtn(Icons.play_arrow_rounded, 'Lanjutkan', () => Downloader.i.resume(d))
                    else
                      _iconBtn(Icons.pause_rounded, 'Jeda', d.saving ? null : () => Downloader.i.pause(d)),
                    _iconBtn(Icons.close_rounded, 'Batalkan', d.saving ? null : () => _remove(d, withFile: false)),
                  ],
                ),
          ],
        ),
        if (showBar) ...[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: d.extracting || (d.state == DlState.running && d.saving) ? null : d.progress,
              minHeight: 6,
              color: sc,
              backgroundColor: sc.withAlpha(40),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_fmt(d.bytes)}${d.total > 0 ? ' / ${_fmt(d.total)}' : ''}${pct != null ? ' • $pct%' : ''}',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
              if (d.state == DlState.running && d.conns > 0 && !d.saving)
                _chip(cs, Icons.alt_route_rounded, '${d.conns} koneksi'),
            ],
          ),
        ],
        if (isDone && _sel.isEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => _open(d),
                icon: Icon(d.isApk ? Icons.system_update_alt_rounded : Icons.open_in_new_rounded, size: 18),
                label: Text(d.isApk ? 'Instal' : 'Buka'),
                style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
              ),
              TextButton.icon(
                onPressed: () => _shareFile(d),
                icon: const Icon(Icons.share_rounded, size: 18),
                label: const Text('Bagikan'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              ),
              if (d.isZip)
                TextButton.icon(
                  onPressed: d.extracting ? null : () => _extract(d),
                  icon: const Icon(Icons.unarchive_rounded, size: 18),
                  label: const Text('Ekstrak'),
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                ),
              if (d.sha != null) _chip(cs, Icons.verified_outlined, 'SHA-256'),
            ],
          ),
        ],
      ],
    );

    final card = Material(
      color: selected ? cs.primaryContainer : cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _sel.isNotEmpty ? _toggle(d) : (isDone ? _open(d) : _detail(d)),
        onLongPress: () => _toggle(d),
        child: Padding(padding: const EdgeInsets.fromLTRB(14, 14, 8, 12), child: body),
      ),
    );

    Widget bg(Color c, IconData icon, Alignment al) => Container(
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(20)),
          alignment: al,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Icon(icon, color: Colors.white),
        );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: Dismissible(
        key: ValueKey(d.id),
        direction: isDone ? DismissDirection.endToStart : DismissDirection.horizontal,
        background: bg(
          d.canResume ? const Color(0xFF2E9E5B) : const Color(0xFFE09B00),
          d.canResume ? Icons.play_arrow_rounded : Icons.pause_rounded,
          Alignment.centerLeft,
        ),
        secondaryBackground: bg(cs.error, Icons.delete_outline_rounded, Alignment.centerRight),
        confirmDismiss: (dir) async {
          if (_sel.isNotEmpty) return false;
          if (dir == DismissDirection.endToStart) {
            await _remove(d, withFile: false);
          } else if (!d.saving) {
            _pauseResume(d);
          }
          return false; // daftar diperbarui oleh Downloader, bukan oleh animasi geser
        },
        child: card,
      ),
    );
  }

  Widget _summary(ColorScheme cs, List<DlTask> all) {
    final run = all.where((t) => t.state == DlState.running).length;
    final queued = all.where((t) => t.state == DlState.queued).length;
    final paused = all.where((t) => t.state == DlState.paused).length;
    final sp = Downloader.i.totalSpeed;
    final ms = Downloader.i.monthStats;
    final idle = run == 0;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withAlpha(idle ? 110 : 190),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(idle ? Icons.download_done_rounded : Icons.speed_rounded, color: cs.onPrimaryContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  idle ? 'Tidak ada unduhan aktif' : fmtSpeed(sp),
                  style: TextStyle(fontSize: idle ? 16 : 22, fontWeight: FontWeight.w700, color: cs.onPrimaryContainer),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '$run aktif • $queued antre • $paused dijeda',
            style: TextStyle(color: cs.onPrimaryContainer.withAlpha(200), fontSize: 13),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _chip(cs, Icons.sd_storage_outlined, _free == null ? 'Ruang kosong: -' : 'Kosong ${_fmt(_free!)}'),
              _chip(cs, Icons.calendar_month_outlined, 'Bulan ini ${ms.bytes > 0 ? _fmt(ms.bytes) : '0 B'} • ${ms.files} berkas'),
              if (Store.dlLimitKb > 0) _chip(cs, Icons.speed_outlined, 'Batas ${Store.dlLimitKb >= 1024 ? '${Store.dlLimitKb ~/ 1024} MB' : '${Store.dlLimitKb} KB'}/dtk'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _holdBanner(ColorScheme cs, List<DlTask> all) {
    final msg = Downloader.i.holdMsg;
    final waiting = all.any((t) => t.state == DlState.queued || t.autoPaused);
    if (msg == null || !waiting) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          Icon(msg.contains('Wi-Fi') ? Icons.wifi_off_rounded : Icons.schedule_rounded, color: cs.onTertiaryContainer, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(msg, style: TextStyle(color: cs.onTertiaryContainer, fontWeight: FontWeight.w600))),
          if (msg.contains('Wi-Fi'))
            TextButton(onPressed: Downloader.i.continueOnMobile, child: const Text('Pakai data')),
        ],
      ),
    );
  }

  Widget _filters(List<DlTask> base) {
    int n(bool Function(DlTask) f) => base.where(f).length;
    final items = <(_Filter, String, int)>[
      (_Filter.all, 'Semua', base.length),
      (_Filter.active, 'Aktif', n((t) => t.state != DlState.done && t.state != DlState.failed)),
      (_Filter.done, 'Selesai', n((t) => t.state == DlState.done)),
      (_Filter.failed, 'Gagal', n((t) => t.state == DlState.failed)),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Row(
        children: [
          for (final it in items)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text('${it.$2} ${it.$3}'),
                selected: _filter == it.$1,
                onSelected: (_) => setState(() => _filter = it.$1),
              ),
            ),
        ],
      ),
    );
  }

  Widget _header(ColorScheme cs, String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
        child: Text(t, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700, fontSize: 13)),
      );

  Widget _legacyTile(ColorScheme cs, DlItem d) {
    final sub = d.ok
        ? 'Selesai • ${_fmt(d.total > 0 ? d.total : d.bytes)}'
        : d.failed
            ? 'Gagal'
            : d.status == 4
                ? 'Dijeda'
                : '${_fmt(d.bytes)}${d.total > 0 ? ' / ${_fmt(d.total)}' : ''}';
    return ListTile(
      leading: Icon(_icon(d.mime, d.title), color: cs.primary),
      title: Text(d.title.isEmpty ? 'File' : d.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(sub, style: TextStyle(color: d.failed ? cs.error : null)),
      onTap: d.ok
          ? () async {
              final ok = await Downloads.open(d.id);
              if (!ok) _snack('Tidak ada aplikasi untuk membuka file ini');
            }
          : null,
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline_rounded),
        onPressed: () async {
          final okc = await confirm(
            context,
            title: 'Hapus unduhan?',
            message: '${d.title}\n\nFile juga akan dihapus dari perangkat.',
            confirmText: 'Hapus',
            destructive: true,
          );
          if (!okc) return;
          await Downloads.remove(d.id);
          _loadLegacy();
        },
      ),
    );
  }

  PreferredSizeWidget _bar(ColorScheme cs) {
    if (_sel.isNotEmpty) {
      return AppBar(
        leading: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(_sel.clear)),
        title: Text('${_sel.length} dipilih'),
        actions: [
          IconButton(
            tooltip: 'Pilih semua',
            icon: const Icon(Icons.select_all_rounded),
            onPressed: () => setState(() => _sel.addAll(Downloader.i.tasks.map((t) => t.id))),
          ),
          IconButton(
            tooltip: 'Salin link',
            icon: const Icon(Icons.link_rounded),
            onPressed: () async {
              final urls = Downloader.i.tasks.where((t) => _sel.contains(t.id)).map((t) => t.url).join('\n');
              await Clipboard.setData(ClipboardData(text: urls));
              if (mounted) {
                _snack('${_sel.length} link disalin');
                setState(_sel.clear);
              }
            },
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.delete_outline_rounded),
            tooltip: 'Hapus',
            onSelected: (v) => _bulkRemove(withFile: v == 'file'),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'list', child: Text('Hapus dari daftar')),
              PopupMenuItem(value: 'file', child: Text('Hapus beserta file')),
            ],
          ),
        ],
      );
    }
    return AppBar(
      title: _searching
          ? TextField(
              controller: _searchCtl,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'Cari unduhan', border: InputBorder.none),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            )
          : const Text('Unduhan'),
      actions: [
        IconButton(
          tooltip: _searching ? 'Tutup pencarian' : 'Cari',
          icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded),
          onPressed: () => setState(() {
            _searching = !_searching;
            if (!_searching) {
              _query = '';
              _searchCtl.clear();
            }
          }),
        ),
        PopupMenuButton<String>(
          onSelected: (v) async {
            switch (v) {
              case 'pause':
                Downloader.i.pauseAll();
              case 'resume':
                Downloader.i.resumeAll();
              case 'clear':
                final ok = await confirm(context,
                    title: 'Bersihkan yang selesai?',
                    message: 'Hanya daftar yang dibersihkan. File tetap tersimpan.',
                    confirmText: 'Bersihkan');
                if (ok) await Downloader.i.clearFinished();
              case 'folder':
                if (!await Downloader.i.openFolder()) _snack('Tidak bisa membuka folder unduhan');
              case 'settings':
                _settings();
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'pause', child: Text('Jeda semua')),
            PopupMenuItem(value: 'resume', child: Text('Lanjutkan semua')),
            PopupMenuItem(value: 'clear', child: Text('Bersihkan yang selesai')),
            PopupMenuItem(value: 'folder', child: Text('Buka folder Download')),
            PopupMenuItem(value: 'settings', child: Text('Pengaturan unduhan')),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: _sel.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _sel.isNotEmpty) setState(_sel.clear);
      },
      child: Scaffold(
        appBar: _bar(cs),
        floatingActionButton: _sel.isEmpty
            ? FloatingActionButton.extended(
                onPressed: _paste,
                icon: const Icon(Icons.add_link_rounded),
                label: const Text('Tempel link'),
              )
            : null,
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : AnimatedBuilder(
                animation: Downloader.i,
                builder: (_, __) {
                  final all = Downloader.i.tasks;
                  if (all.isEmpty && _legacy.isEmpty) return _empty(cs);
                  bool match(DlTask d) =>
                      _query.isEmpty || d.name.toLowerCase().contains(_query) || d.url.toLowerCase().contains(_query);
                  final base = all.where(match).toList();
                  final act = base.where((d) => d.state != DlState.done && d.state != DlState.failed).toList();
                  final fail = base.where((d) => d.state == DlState.failed).toList();
                  final done = base.where((d) => d.state == DlState.done).toList()
                    ..sort((a, b) => b.time.compareTo(a.time));
                  final f = _filter;
                  final rows = <Widget>[];
                  if ((f == _Filter.all || f == _Filter.active) && act.isNotEmpty) {
                    if (f == _Filter.all) rows.add(_header(cs, 'Sedang berjalan'));
                    rows.addAll(act.map((d) => _card(cs, d)));
                  }
                  if ((f == _Filter.all || f == _Filter.failed) && fail.isNotEmpty) {
                    if (f == _Filter.all) rows.add(_header(cs, 'Gagal'));
                    rows.addAll(fail.map((d) => _card(cs, d)));
                  }
                  if ((f == _Filter.all || f == _Filter.done) && done.isNotEmpty) {
                    String? last;
                    for (final d in done) {
                      final label = _dayLabel(d.time);
                      if (label != last) {
                        rows.add(_header(cs, label));
                        last = label;
                      }
                      rows.add(_card(cs, d));
                    }
                  }
                  if ((f == _Filter.all || f == _Filter.done) && _legacy.isNotEmpty && _query.isEmpty) {
                    rows.add(_header(cs, 'Unduhan lama'));
                    rows.addAll(_legacy.map((d) => _legacyTile(cs, d)));
                  }
                  if (rows.isEmpty) {
                    rows.add(Padding(
                      padding: const EdgeInsets.only(top: 60),
                      child: Center(
                        child: Text(_query.isNotEmpty ? 'Tidak ada hasil untuk "$_query"' : 'Tidak ada unduhan di kategori ini',
                            style: TextStyle(color: cs.onSurfaceVariant)),
                      ),
                    ));
                  }
                  return ListView(
                    padding: const EdgeInsets.only(bottom: 96),
                    children: [
                      _summary(cs, all),
                      _holdBanner(cs, all),
                      _filters(base),
                      ...rows,
                    ],
                  );
                },
              ),
      ),
    );
  }

  Widget _empty(ColorScheme cs) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(color: cs.primaryContainer.withAlpha(140), shape: BoxShape.circle),
              child: Icon(Icons.download_rounded, size: 46, color: cs.onPrimaryContainer),
            ),
            const SizedBox(height: 18),
            const Text('Belum ada unduhan', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              'Ketuk file di halaman web untuk mengunduh,\natau tempel link langsung.',
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            FilledButton.tonalIcon(
              onPressed: _paste,
              icon: const Icon(Icons.add_link_rounded),
              label: const Text('Tempel link'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lembar detail satu unduhan (diperbarui langsung saat unduhan berjalan).
class _Detail extends StatefulWidget {
  final DlTask task;
  final VoidCallback onNewLink;
  final VoidCallback onShareLink;
  final VoidCallback onOpenFolder;
  const _Detail({
    required this.task,
    required this.onNewLink,
    required this.onShareLink,
    required this.onOpenFolder,
  });

  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  final _cmp = TextEditingController();

  @override
  void dispose() {
    _cmp.dispose();
    super.dispose();
  }

  Widget _row(ColorScheme cs, String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 104, child: Text(k, style: TextStyle(color: cs.onSurfaceVariant))),
            Expanded(child: Text(v)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final d = widget.task;
    return AnimatedBuilder(
      animation: Downloader.i,
      builder: (_, __) {
        final gate = Downloader.i.gateFor(d);
        final want = _cmp.text.trim().toLowerCase();
        return SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(d.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                _row(cs, 'Status', switch (d.state) {
                  DlState.queued => gate ?? 'Menunggu antrean',
                  DlState.running => d.saving ? (d.note ?? 'Menyimpan…') : 'Mengunduh',
                  DlState.paused => d.autoPaused ? (gate ?? 'Dijeda otomatis') : 'Dijeda',
                  DlState.done => 'Selesai',
                  DlState.failed => d.error ?? 'Gagal',
                }),
                _row(cs, 'Ukuran', d.total > 0 ? fmtBytes(d.total) : 'Tidak diketahui'),
                if (d.state != DlState.done) _row(cs, 'Terunduh', '${fmtBytes(d.bytes)}${d.progress != null ? ' (${(d.progress! * 100).round()}%)' : ''}'),
                if (d.state == DlState.running && !d.saving) ...[
                  _row(cs, 'Kecepatan', fmtSpeed(d.speed)),
                  _row(cs, 'Koneksi', d.conns > 0 ? '${d.conns} aktif' : '-'),
                  if (fmtEta(d.bytes, d.total, d.speed).isNotEmpty) _row(cs, 'Perkiraan', fmtEta(d.bytes, d.total, d.speed)),
                ],
                _row(cs, 'Folder', d.folderName.isEmpty ? 'Download (bawaan)' : d.folderName),
                const SizedBox(height: 6),
                Text('Link', style: TextStyle(color: cs.onSurfaceVariant)),
                const SizedBox(height: 2),
                SelectableText(d.url, style: const TextStyle(fontSize: 13)),
                if (d.sha != null) ...[
                  const SizedBox(height: 12),
                  Text('SHA-256', style: TextStyle(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 2),
                  SelectableText(d.sha!, style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _cmp,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: 'Cocokkan dengan hash dari situs',
                      border: const OutlineInputBorder(),
                      suffixIcon: want.isEmpty
                          ? null
                          : Icon(
                              want == d.sha ? Icons.check_circle_rounded : Icons.cancel_rounded,
                              color: want == d.sha ? const Color(0xFF2E9E5B) : cs.error,
                            ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('Salin link'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: d.url));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context)
                            ..hideCurrentSnackBar()
                            ..showSnackBar(const SnackBar(content: Text('Link disalin')));
                        }
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.share_rounded, size: 18),
                      label: const Text('Bagikan link'),
                      onPressed: widget.onShareLink,
                    ),
                    if (d.state == DlState.done)
                      ActionChip(
                        avatar: const Icon(Icons.folder_open_rounded, size: 18),
                        label: const Text('Buka folder'),
                        onPressed: widget.onOpenFolder,
                      ),
                    if (d.state != DlState.done && d.state != DlState.running)
                      ActionChip(
                        avatar: const Icon(Icons.edit_rounded, size: 18),
                        label: const Text('Perbarui link'),
                        onPressed: widget.onNewLink,
                      ),
                    if (d.state == DlState.queued)
                      ActionChip(
                        avatar: const Icon(Icons.vertical_align_top_rounded, size: 18),
                        label: const Text('Dahulukan'),
                        onPressed: () => Downloader.i.prioritize(d),
                      ),
                    if ((d.state == DlState.queued || d.autoPaused) && gate != null)
                      ActionChip(
                        avatar: const Icon(Icons.bolt_rounded, size: 18),
                        label: const Text('Mulai sekarang'),
                        onPressed: () => Downloader.i.startNow(d),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
