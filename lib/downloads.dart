import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'ui.dart';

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
    } catch (_) {}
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

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  List<DlItem> _items = [];
  bool _loaded = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final l = await Downloads.list();
    if (mounted) {
      setState(() {
        _items = l;
        _loaded = true;
      });
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Unduhan')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.download_done_rounded, size: 64, color: cs.onSurfaceVariant),
                      const SizedBox(height: 12),
                      Text('Belum ada unduhan', style: TextStyle(color: cs.onSurfaceVariant)),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final d = _items[i];
                    final sub = d.ok
                        ? 'Selesai • ${_fmt(d.total > 0 ? d.total : d.bytes)}'
                        : d.failed
                            ? 'Gagal'
                            : d.status == 4
                                ? 'Dijeda'
                                : '${_fmt(d.bytes)}${d.total > 0 ? ' / ${_fmt(d.total)}' : ''}';
                    return ListTile(
                      leading: Icon(_icon(d.mime, d.title), color: cs.primary),
                      title: Text(d.title.isEmpty ? 'File' : d.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(sub, style: TextStyle(color: d.failed ? cs.error : null)),
                          if (d.running)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: LinearProgressIndicator(value: d.progress),
                            ),
                        ],
                      ),
                      onTap: d.ok
                          ? () async {
                              final ok = await Downloads.open(d.id);
                              if (!ok) _snack('Tidak ada aplikasi untuk membuka file ini');
                            }
                          : null,
                      trailing: IconButton(
                        icon: Icon(d.running ? Icons.close_rounded : Icons.delete_outline_rounded),
                        onPressed: () async {
                          final okc = await confirm(
                            context,
                            title: d.running ? 'Batalkan unduhan?' : 'Hapus unduhan?',
                            message: '${d.title}\n\nFile juga akan dihapus dari perangkat.',
                            confirmText: d.running ? 'Batalkan' : 'Hapus',
                            destructive: true,
                          );
                          if (!okc) return;
                          await Downloads.remove(d.id);
                          _load();
                        },
                      ),
                    );
                  },
                ),
    );
  }
}
