import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'store.dart';
import 'log.dart';

enum DlState { queued, running, paused, done, failed }

class DlTask {
  final String id;
  final String url;
  String name;
  bool nameAuto;
  String mime;
  final Map<String, String> headers;
  final String folder; // tree URI SAF; kosong = Download bawaan
  final String folderName;
  final String temp;
  int bytes;
  int total;
  DlState state;
  String? error;
  String? outUri;
  int time;

  // Data sementara (tidak disimpan)
  bool saving = false;
  double speed = 0;

  DlTask({
    required this.id,
    required this.url,
    required this.name,
    this.nameAuto = false,
    this.mime = '',
    this.headers = const {},
    this.folder = '',
    this.folderName = '',
    required this.temp,
    this.bytes = 0,
    this.total = -1,
    this.state = DlState.queued,
    this.error,
    this.outUri,
    int? time,
  }) : time = time ?? DateTime.now().millisecondsSinceEpoch;

  bool get active => state == DlState.running || state == DlState.queued;
  bool get canResume => state == DlState.paused || state == DlState.failed;
  double? get progress => total > 0 ? (bytes / total).clamp(0.0, 1.0).toDouble() : null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'name': name,
        'na': nameAuto,
        'mime': mime,
        'h': headers,
        'folder': folder,
        'fn': folderName,
        'temp': temp,
        'bytes': bytes,
        'total': total,
        'state': state.index,
        'err': error,
        'out': outUri,
        'time': time,
      };

  factory DlTask.fromJson(Map<String, dynamic> j) => DlTask(
        id: j['id'] as String,
        url: j['url'] as String,
        name: (j['name'] ?? 'file') as String,
        nameAuto: (j['na'] ?? false) as bool,
        mime: (j['mime'] ?? '') as String,
        headers: {
          for (final e in ((j['h'] ?? {}) as Map).entries) e.key as String: e.value as String
        },
        folder: (j['folder'] ?? '') as String,
        folderName: (j['fn'] ?? '') as String,
        temp: j['temp'] as String,
        bytes: ((j['bytes'] ?? 0) as num).toInt(),
        total: ((j['total'] ?? -1) as num).toInt(),
        state: DlState.values[((j['state'] ?? 0) as num).toInt().clamp(0, 4).toInt()],
        error: j['err'] as String?,
        outUri: j['out'] as String?,
        time: ((j['time'] ?? 0) as num).toInt(),
      );
}

/// Mesin unduhan: HTTP Range (jeda/lanjut), simpan ke folder pilihan lewat
/// MediaStore / SAF, notifikasi + foreground service lewat MainActivity.
class Downloader extends ChangeNotifier {
  Downloader._();
  static final Downloader i = Downloader._();

  static const _ch = MethodChannel('lanfa/dl2');
  static const _maxParallel = 3;

  final List<DlTask> tasks = [];
  final Map<String, HttpClient> _clients = {};
  final Map<String, String> _stop = {}; // id -> 'pause' | 'cancel'
  String? _dir;
  Future<void>? _init;
  Timer? _saveTimer;
  int _lastNotif = 0;
  bool _notifOn = false;

  int get activeCount => tasks.where((t) => t.state == DlState.running).length;

  Future<void> init() => _init ??= _doInit();

  Future<void> _doInit() async {
    Directory d;
    try {
      d = (await getExternalStorageDirectory()) ?? await getApplicationSupportDirectory();
    } catch (_) {
      d = await getApplicationSupportDirectory();
    }
    final dl = Directory('${d.path}/dl');
    await dl.create(recursive: true);
    _dir = dl.path;
    try {
      final raw = Store.getRaw('dl_tasks');
      if (raw != null) {
        for (final e in (jsonDecode(raw) as List)) {
          try {
            final t = DlTask.fromJson(Map<String, dynamic>.from(e as Map));
            if (t.state != DlState.done) {
              // Proses mati saat unduhan berjalan -> jadikan "dijeda".
              final f = File(t.temp);
              t.bytes = f.existsSync() ? f.lengthSync() : 0;
              if (t.state == DlState.running || t.state == DlState.queued) {
                t.state = DlState.paused;
              }
            }
            tasks.add(t);
          } catch (e, s) { logErr(e, s); }
        }
      }
    } catch (e, s) { logErr(e, s); }
    notifyListeners();
  }

  // ---------- API ----------
  Future<DlTask> add({
    required String url,
    required String name,
    bool nameAuto = false,
    String mime = '',
    Map<String, String> headers = const {},
    String folder = '',
    String folderName = '',
  }) async {
    await init();
    _ch.invokeMethod('perms').catchError((_) => null);
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final t = DlTask(
      id: id,
      url: url,
      name: cleanName(name),
      nameAuto: nameAuto,
      mime: mime,
      headers: headers,
      folder: folder,
      folderName: folderName,
      temp: '$_dir/$id.part',
    );
    tasks.insert(0, t);
    _changed(force: true);
    _pump();
    return t;
  }

  void pause(DlTask t) {
    if (t.state == DlState.queued) {
      t.state = DlState.paused;
      _changed(force: true);
      return;
    }
    if (t.state != DlState.running || t.saving) return;
    _stop[t.id] = 'pause';
    _clients[t.id]?.close(force: true);
  }

  void resume(DlTask t) {
    if (!t.canResume) return;
    t.state = DlState.queued;
    t.error = null;
    _changed(force: true);
    _pump();
  }

  Future<void> remove(DlTask t, {bool deleteFile = false}) async {
    tasks.remove(t);
    if (t.state == DlState.running && !t.saving) {
      _stop[t.id] = 'cancel';
      _clients[t.id]?.close(force: true);
    } else if (t.state != DlState.running) {
      try {
        final f = File(t.temp);
        if (await f.exists()) await f.delete();
      } catch (e, s) { logErr(e, s); }
    }
    if (deleteFile && t.outUri != null) {
      try {
        await _ch.invokeMethod('delete', {'uri': t.outUri});
      } catch (e, s) { logErr(e, s); }
    }
    _changed(force: true);
  }

  Future<bool> open(DlTask t) async {
    if (t.outUri == null) return false;
    try {
      return (await _ch.invokeMethod<bool>('open', {
            'uri': t.outUri,
            'mime': t.mime,
            'name': t.name,
          })) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Pilih folder tujuan lewat pemilih folder Android (SAF).
  static Future<({String uri, String name})?> pickFolder() async {
    try {
      final r = await _ch.invokeMethod<Map<Object?, Object?>>('pickFolder');
      if (r == null) return null;
      return (uri: r['uri'] as String, name: (r['name'] ?? 'Folder') as String);
    } catch (_) {
      return null;
    }
  }

  // ---------- Mesin ----------
  void _pump() {
    var running = tasks.where((t) => t.state == DlState.running).length;
    for (final t in tasks.reversed.toList()) {
      if (running >= _maxParallel) break;
      if (t.state == DlState.queued) {
        t.state = DlState.running;
        running++;
        unawaited(_run(t));
      }
    }
  }

  Future<void> _run(DlTask t) async {
    t.error = null;
    t.saving = false;
    t.speed = 0;
    _stop.remove(t.id);
    _changed(force: true);
    var retries = 0;
    while (await _attempt(t, retries)) {
      retries++;
    }
    if (_stop[t.id] == 'cancel') {
      try {
        final f = File(t.temp);
        if (await f.exists()) await f.delete();
      } catch (e, s) { logErr(e, s); }
    }
    _stop.remove(t.id);
    t.speed = 0;
    _changed(force: true);
    _pump();
  }

  /// true = perlu diulang dari awal (416 dengan berkas parsial).
  Future<bool> _attempt(DlTask t, int retries) async {
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 20);
    _clients[t.id] = client;
    RandomAccessFile? raf;
    try {
      final f = File(t.temp);
      var have = await f.exists() ? await f.length() : 0;
      final req = await client.getUrl(Uri.parse(t.url));
      req.followRedirects = true;
      req.maxRedirects = 8;
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      t.headers.forEach((k, v) {
        if (v.isNotEmpty) req.headers.set(k, v);
      });
      if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      final res = await req.close();
      final code = res.statusCode;

      if (code == 416) {
        await res.drain<void>();
        if (have > 0 && t.total > 0 && have >= t.total) {
          t.bytes = have;
          await _publish(t);
          return false;
        }
        try {
          if (await f.exists()) await f.delete();
        } catch (e, s) { logErr(e, s); }
        t.bytes = 0;
        if (retries >= 1) throw 'Server menolak melanjutkan unduhan';
        return true;
      }
      if (code != 200 && code != 206) {
        await res.drain<void>();
        throw 'Server membalas HTTP $code';
      }

      var append = false;
      if (code == 206) {
        append = have > 0;
        final cr = res.headers.value(HttpHeaders.contentRangeHeader);
        final m = cr == null ? null : RegExp(r'/(\d+)\s*$').firstMatch(cr);
        if (m != null) {
          t.total = int.parse(m.group(1)!);
        } else if (res.contentLength >= 0) {
          t.total = have + res.contentLength;
        }
      } else {
        have = 0; // server mengirim dari awal
        t.total = res.contentLength >= 0 ? res.contentLength : -1;
      }

      if (have == 0) {
        if (t.nameAuto) {
          final n = _cdName(res.headers.value('content-disposition'));
          if (n != null && n.trim().isNotEmpty) t.name = cleanName(n);
        }
        final ct = res.headers.contentType;
        if (t.mime.isEmpty && ct != null) t.mime = ct.mimeType;
      }

      t.bytes = have;
      raf = await f.open(mode: append ? FileMode.append : FileMode.write);
      var last = DateTime.now();
      var lastBytes = have;
      await for (final chunk in res) {
        await raf.writeFrom(chunk);
        t.bytes += chunk.length;
        final now = DateTime.now();
        final dt = now.difference(last).inMilliseconds;
        if (dt >= 500) {
          t.speed = (t.bytes - lastBytes) * 1000 / dt;
          last = now;
          lastBytes = t.bytes;
          _changed();
        }
      }
      await raf.close();
      raf = null;
      if (_stop.containsKey(t.id)) throw 'dihentikan';
      if (t.total > 0 && t.bytes < t.total) throw 'Koneksi terputus';
      if (t.total <= 0) t.total = t.bytes;
      await _publish(t);
      return false;
    } catch (e) {
      final why = _stop[t.id];
      if (why == 'cancel') {
        // dihapus pengguna; tidak ada yang perlu dicatat
      } else if (why == 'pause') {
        t.state = DlState.paused;
      } else {
        t.state = DlState.failed;
        t.error = _msg(e);
      }
      return false;
    } finally {
      try {
        await raf?.close();
      } catch (e, s) { logErr(e, s); }
      client.close(force: true);
      _clients.remove(t.id);
    }
  }

  Future<void> _publish(DlTask t) async {
    t.saving = true;
    if (t.total <= 0) t.total = t.bytes;
    _changed(force: true);
    try {
      final uri = await _ch.invokeMethod<String>('publish', {
        'src': t.temp,
        'name': t.name,
        'mime': t.mime,
        'tree': t.folder,
      });
      t.outUri = uri;
      t.state = DlState.done;
      t.time = DateTime.now().millisecondsSinceEpoch;
      try {
        await File(t.temp).delete();
      } catch (e, s) { logErr(e, s); }
      _ch.invokeMethod('done', {'title': t.name, 'text': 'Unduhan selesai'}).catchError((_) => null);
    } on PlatformException catch (e) {
      t.state = DlState.failed;
      t.error = 'Gagal menyimpan: ${e.message ?? e.code}';
    } finally {
      t.saving = false;
    }
  }

  // ---------- Pendukung ----------
  void _changed({bool force = false}) {
    notifyListeners();
    _syncNotif(force: force);
    if (force) {
      _saveNow();
    } else {
      _saveTimer ??= Timer(const Duration(seconds: 3), _saveNow);
    }
  }

  void _saveNow() {
    _saveTimer?.cancel();
    _saveTimer = null;
    final l = tasks.take(200).map((t) => t.toJson()).toList();
    Store.putRaw('dl_tasks', jsonEncode(l));
  }

  void _syncNotif({bool force = false}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastNotif < 1000) return;
    _lastNotif = now;
    final run = tasks.where((t) => t.state == DlState.running).toList();
    if (run.isEmpty) {
      if (_notifOn) {
        _notifOn = false;
        _ch.invokeMethod('stop').catchError((_) => null);
      }
      return;
    }
    var b = 0;
    var tot = 0;
    var unknown = false;
    for (final t in run) {
      b += t.bytes;
      if (t.total > 0) {
        tot += t.total;
      } else {
        unknown = true;
      }
    }
    final pct = (!unknown && tot > 0) ? (b * 100 ~/ tot) : -1;
    final text = run.length == 1 ? run.first.name : '${run.length} unduhan berjalan';
    _notifOn = true;
    _ch.invokeMethod('progress', {'text': text, 'pct': pct}).catchError((_) => null);
  }

  static String _msg(Object e) {
    if (e is SocketException) return 'Koneksi bermasalah (${e.message})';
    if (e is HandshakeException) return 'Sertifikat HTTPS tidak valid';
    if (e is TimeoutException) return 'Waktu habis';
    if (e is HttpException) return 'Koneksi terputus';
    if (e is FileSystemException) return 'Gagal menulis berkas (${e.osError?.message ?? e.message})';
    final s = e.toString();
    return s.startsWith('Exception: ') ? s.substring(11) : s;
  }

  static String? _cdName(String? h) {
    if (h == null) return null;
    final m1 = RegExp(r"filename\*\s*=\s*[^']*'[^']*'([^;]+)", caseSensitive: false).firstMatch(h);
    if (m1 != null) {
      try {
        return Uri.decodeComponent(m1.group(1)!.trim());
      } catch (e, s) { logErr(e, s); }
    }
    final m2 = RegExp(r'filename\s*=\s*"?([^";]+)"?', caseSensitive: false).firstMatch(h);
    return m2?.group(1)?.trim();
  }

  static String cleanName(String n) {
    var s = n.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
    while (s.startsWith('.')) {
      s = s.substring(1);
    }
    if (s.isEmpty) s = 'file';
    if (s.length > 120) {
      final dot = s.lastIndexOf('.');
      final ext = (dot > 0 && s.length - dot <= 10) ? s.substring(dot) : '';
      s = s.substring(0, 120 - ext.length) + ext;
    }
    return s;
  }

  /// Nama berkas dari URL / nama yang disarankan server.
  static String suggestName(String url, String? filename) {
    if (filename != null && filename.trim().isNotEmpty) return cleanName(filename);
    final segs = Uri.tryParse(url)?.pathSegments ?? const <String>[];
    final last = segs.isNotEmpty ? segs.last : '';
    if (last.isEmpty) return cleanName(hostOf(url));
    try {
      return cleanName(Uri.decodeComponent(last));
    } catch (_) {
      return cleanName(last);
    }
  }
}
