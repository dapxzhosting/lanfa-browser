import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

String _fmt(int b) {
  if (b <= 0) return '-';
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(1)} KB';
  if (b < 1073741824) return '${(b / 1048576).toStringAsFixed(1)} MB';
  return '${(b / 1073741824).toStringAsFixed(2)} GB';
}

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

/// Hasil dialog "Unduh file".
class DlChoice {
  final String name;
  final String folder;
  final String folderName;
  DlChoice(this.name, this.folder, this.folderName);
}

/// Dialog konfirmasi unduhan: ubah nama berkas & pilih folder tujuan.
Future<DlChoice?> showDownloadDialog(
  BuildContext context, {
  required String name,
  required String host,
}) {
  final ctl = TextEditingController(text: name);
  return showDialog<DlChoice>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final custom = Store.dlFolder.isNotEmpty;
        return AlertDialog(
          title: const Text('Unduh file?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: ctl,
                decoration: const InputDecoration(labelText: 'Nama berkas'),
              ),
              const SizedBox(height: 4),
              Text(host, style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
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
              child: const Text('Unduh'),
            ),
          ],
        );
      },
    ),
  );
}

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  List<DlItem> _legacy = [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    Downloader.i.init().then((_) {
      if (mounted) setState(() => _loaded = true);
    });
    _loadLegacy();
  }

  Future<void> _loadLegacy() async {
    final l = await Downloads.list();
    if (mounted) setState(() => _legacy = l);
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  String _sub(DlTask d) {
    switch (d.state) {
      case DlState.done:
        return 'Selesai • ${_fmt(d.total > 0 ? d.total : d.bytes)}'
            '${d.folderName.isNotEmpty ? ' • ${d.folderName}' : ''}';
      case DlState.failed:
        return '${d.error ?? 'Gagal'} • ${_fmt(d.bytes)}${d.total > 0 ? ' / ${_fmt(d.total)}' : ''}';
      case DlState.paused:
        return 'Dijeda • ${_fmt(d.bytes)}${d.total > 0 ? ' / ${_fmt(d.total)}' : ''}';
      case DlState.queued:
        return 'Menunggu antrean…';
      case DlState.running:
        if (d.saving) return 'Menyimpan ke folder tujuan…';
        final sp = d.speed > 0 ? ' • ${_fmt(d.speed.round())}/dtk' : '';
        return '${_fmt(d.bytes)}${d.total > 0 ? ' / ${_fmt(d.total)}' : ''}$sp';
    }
  }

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

  Widget _taskTile(ColorScheme cs, DlTask d) {
    final showBar = d.state == DlState.running || d.state == DlState.paused;
    return ListTile(
      leading: Icon(_icon(d.mime, d.name), color: cs.primary),
      title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_sub(d),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: d.state == DlState.failed ? cs.error : null)),
          if (showBar)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(
                value: d.state == DlState.running && d.saving ? null : d.progress,
              ),
            ),
        ],
      ),
      onTap: d.state == DlState.done
          ? () async {
              if (!await Downloader.i.open(d)) {
                _snack('File tidak ditemukan atau tidak ada aplikasi untuk membukanya');
              }
            }
          : null,
      trailing: d.state == DlState.done
          ? PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'open':
                    if (!await Downloader.i.open(d)) _snack('Tidak bisa membuka file ini');
                  case 'copy':
                    await Clipboard.setData(ClipboardData(text: d.url));
                    _snack('Link disalin');
                  case 'list':
                    _remove(d, withFile: false);
                  case 'file':
                    _remove(d, withFile: true);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'open', child: Text('Buka')),
                PopupMenuItem(value: 'copy', child: Text('Salin link')),
                PopupMenuItem(value: 'list', child: Text('Hapus dari daftar')),
                PopupMenuItem(value: 'file', child: Text('Hapus beserta file')),
              ],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (d.canResume)
                  IconButton(
                    tooltip: 'Lanjutkan',
                    icon: const Icon(Icons.play_arrow_rounded),
                    onPressed: () => Downloader.i.resume(d),
                  )
                else
                  IconButton(
                    tooltip: 'Jeda',
                    icon: const Icon(Icons.pause_rounded),
                    onPressed: d.saving ? null : () => Downloader.i.pause(d),
                  ),
                IconButton(
                  tooltip: 'Batalkan',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: d.saving ? null : () => _remove(d, withFile: false),
                ),
              ],
            ),
    );
  }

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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Unduhan')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : AnimatedBuilder(
              animation: Downloader.i,
              builder: (_, __) {
                final tasks = Downloader.i.tasks;
                if (tasks.isEmpty && _legacy.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.download_done_rounded, size: 64, color: cs.onSurfaceVariant),
                        const SizedBox(height: 12),
                        Text('Belum ada unduhan', style: TextStyle(color: cs.onSurfaceVariant)),
                      ],
                    ),
                  );
                }
                return ListView(
                  children: [
                    for (final d in tasks) _taskTile(cs, d),
                    if (_legacy.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                        child: Text('Unduhan lama',
                            style: TextStyle(
                                color: cs.primary, fontWeight: FontWeight.w700, fontSize: 13)),
                      ),
                      for (final d in _legacy) _legacyTile(cs, d),
                    ],
                  ],
                );
              },
            ),
    );
  }
}
