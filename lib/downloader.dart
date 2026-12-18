import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data' show BytesBuilder;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'store.dart';
import 'log.dart';

enum DlState { queued, running, paused, done, failed }

/// Satu potongan berkas pada unduhan multi-koneksi. [end] inklusif.
/// [done] hanya bertambah SETELAH datanya benar-benar tertulis ke disk,
/// jadi aman dipakai untuk melanjutkan unduhan.
class DlSeg {
  final int start;
  final int end;
  int done;
  DlSeg(this.start, this.end, [this.done = 0]);
  int get next => start + done;
  int get remaining => end - next + 1;
  bool get finished => next > end;
}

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
  List<DlSeg> segs; // rencana potongan (kosong = unduhan satu aliran)
  bool noSplit; // server tidak cocok untuk multi-koneksi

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
    List<DlSeg>? segs,
    this.noSplit = false,
  })  : time = time ?? DateTime.now().millisecondsSinceEpoch,
        segs = segs ?? <DlSeg>[];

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
        'sg': [for (final g in segs) [g.start, g.end, g.done]],
        'ns': noSplit,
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
        segs: [
          for (final e in ((j['sg'] ?? const []) as List))
            DlSeg((e[0] as num).toInt(), (e[1] as num).toInt(), (e[2] as num).toInt())
        ],
        noSplit: (j['ns'] ?? false) as bool,
      );
}

enum _Next { done, restart }

class _Refused implements Exception {
  final int code;
  final bool ranged;
  _Refused(this.code, {this.ranged = false});
  bool get retry => const {408, 425, 429, 500, 502, 503, 504, 509}.contains(code) || (ranged && code == 403);
  bool get throttled => ranged && const {403, 429, 503, 509}.contains(code);
  @override
  String toString() => 'Server membalas HTTP $code';
}

class _Retry implements Exception {
  final String m;
  _Retry(this.m);
  @override
  String toString() => m;
}

class _NoSplit implements Exception {}

class _Stopped implements Exception {}

/// Mesin unduhan: multi-koneksi (HTTP Range paralel), jeda/lanjut, retry otomatis, simpan ke folder pilihan lewat
/// MediaStore / SAF, notifikasi + foreground service lewat MainActivity.
class Downloader extends ChangeNotifier {
  Downloader._();
  static final Downloader i = Downloader._();

  static const _ch = MethodChannel('lanfa/dl2');
  static const _maxParallel = 3; // unduhan yang berjalan bersamaan
  static const _maxConn = 8; // koneksi per unduhan (mode multi-koneksi)
  static const _firstPiece = 4 << 20; // potongan pertama sekaligus "probe" server
  static const _flushBytes = 256 << 10; // tulis ke disk per 256 KB, bukan per paket
  static const _stall = Duration(seconds: 30); // koneksi diam selama ini dianggap macet
  static const _maxTries = 6; // percobaan ulang otomatis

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
              if (t.segs.isNotEmpty) {
                if (f.existsSync() && f.lengthSync() == t.total) {
                  t.bytes = t.segs.fold<int>(0, (a, g) => a + g.done);
                } else {
                  t.segs = <DlSeg>[];
                  t.bytes = 0;
                }
              } else {
                t.bytes = f.existsSync() ? f.lengthSync() : 0;
              }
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
    var tries = 0;
    var restarts = 0;
    while (true) {
      var why = _stop[t.id];
      if (why == null) {
        final before = t.bytes;
        try {
          final r = await _transfer(t, restarts);
          if (r == _Next.restart) {
            restarts++;
            continue;
          }
          why = _stop[t.id];
          if (why == null) {
            await _publish(t);
            break;
          }
        } on _NoSplit {
          // Server tidak benar-benar mendukung Range -> ulang sebagai satu aliran.
          await _resetFile(t);
          t.noSplit = true;
          restarts++;
          continue;
        } catch (e) {
          why = _stop[t.id];
          if (why == null) {
            if (_retryable(e) && tries < _maxTries) {
              // Koneksi putus / macet: coba lagi otomatis, lanjut dari byte terakhir.
              if (t.bytes > before) {
                tries = 0; // ada kemajuan: sambung lagi langsung
                continue;
              }
              tries++;
              await Future<void>.delayed(Duration(seconds: min(8, 1 << tries)));
              continue;
            }
            t.state = DlState.failed;
            t.error = _msg(e);
            break;
          }
        }
      }
      if (why == 'pause') t.state = DlState.paused;
      break;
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

  Future<void> _resetFile(DlTask t) async {
    try {
      final f = File(t.temp);
      if (await f.exists()) await f.delete();
    } catch (e, s) { logErr(e, s); }
    t.segs = <DlSeg>[];
    t.bytes = 0;
  }

  Future<HttpClientResponse> _request(DlTask t, HttpClient client, {int? from, int? to}) async {
    final req = await client.getUrl(Uri.parse(t.url));
    req.followRedirects = true;
    req.maxRedirects = 8;
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    t.headers.forEach((k, v) {
      if (v.isNotEmpty) req.headers.set(k, v);
    });
    if (from != null) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-${to ?? ''}');
    // Server yang menerima koneksi tapi tidak menjawab = macet; jangan menunggu selamanya.
    return req.close().timeout(_stall, onTimeout: () {
      req.abort();
      throw TimeoutException('Server tidak merespons');
    });
  }

  void _meta(DlTask t, HttpClientResponse res) {
    if (t.nameAuto) {
      final n = _cdName(res.headers.value('content-disposition'));
      if (n != null && n.trim().isNotEmpty) t.name = cleanName(n);
    }
    final ct = res.headers.contentType;
    if (t.mime.isEmpty && ct != null) t.mime = ct.mimeType;
  }

  /// Penghitung kecepatan + penyegar tampilan (setiap 0,5 detik).
  Timer _startMeter(DlTask t) {
    var last = DateTime.now();
    var lastBytes = t.bytes;
    return Timer.periodic(const Duration(milliseconds: 500), (_) {
      final now = DateTime.now();
      final dt = now.difference(last).inMilliseconds;
      if (dt <= 0) return;
      final inst = ((t.bytes - lastBytes) * 1000 / dt).clamp(0.0, double.infinity).toDouble();
      t.speed = t.speed <= 0 ? inst : (t.speed * 0.5 + inst * 0.5);
      last = now;
      lastBytes = t.bytes;
      _changed();
    });
  }

  /// Satu putaran jaringan. Mengembalikan [_Next.restart] bila perlu diulang
  /// dari awal (mis. 416), melempar error bila gagal.
  Future<_Next> _transfer(DlTask t, int restarts) async {
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 20);
    _clients[t.id] = client;
    final meter = _startMeter(t);
    try {
      final f = File(t.temp);

      // Lanjutkan unduhan multi-koneksi yang sudah punya rencana potongan.
      if (t.segs.isNotEmpty) {
        if (await f.exists() && await f.length() == t.total) {
          await _runMulti(t, client, null);
          return _Next.done;
        }
        await _resetFile(t);
      }

      var have = await f.exists() ? await f.length() : 0;
      final probe = have == 0 && !t.noSplit;
      final res = await _request(
        t,
        client,
        from: probe ? 0 : (have > 0 ? have : null),
        to: probe ? _firstPiece - 1 : null,
      );
      final code = res.statusCode;

      if (code == 416) {
        try { await res.drain<void>(); } catch (_) {}
        if (have > 0 && t.total > 0 && have >= t.total) {
          t.bytes = have;
          return _Next.done;
        }
        await _resetFile(t);
        if (have == 0) t.noSplit = true; // berkas kosong / Range ditolak
        if (restarts >= 2) throw 'Server menolak melanjutkan unduhan';
        return _Next.restart;
      }
      if (code != 200 && code != 206) {
        throw _Refused(code);
      }

      var append = false;
      if (code == 206) {
        final m = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)')
            .firstMatch(res.headers.value(HttpHeaders.contentRangeHeader) ?? '');
        final start = m == null ? -1 : int.parse(m.group(1)!);
        final total = (m == null || m.group(3) == '*') ? -1 : int.parse(m.group(3)!);
        if (probe) {
          if (start != 0 || total <= 0) {
            t.noSplit = true;
            return _Next.restart;
          }
          t.total = total;
          _meta(t, res);
          if (total > _firstPiece) {
            // Server mendukung Range & berkas besar -> pecah jadi potongan paralel.
            await _preallocate(f, total);
            t.segs = _plan(total);
            t.bytes = 0;
            await _runMulti(t, client, res);
            return _Next.done;
          }
          have = 0; // berkas kecil: seluruh isinya ada di balasan ini
        } else {
          append = have > 0;
          if (total > 0) {
            t.total = total;
          } else if (res.contentLength >= 0) {
            t.total = have + res.contentLength;
          }
        }
      } else {
        have = 0; // server mengirim dari awal
        t.total = res.contentLength >= 0 ? res.contentLength : -1;
        _meta(t, res);
      }

      await _pipeSingle(t, res, f, have, append);
      return _Next.done;
    } finally {
      meter.cancel();
      client.close(force: true);
      _clients.remove(t.id);
    }
  }

  /// Unduhan satu aliran (server tanpa Range, berkas kecil, atau lanjutan lama).
  Future<void> _pipeSingle(DlTask t, HttpClientResponse res, File f, int have, bool append) async {
    RandomAccessFile? raf;
    final buf = BytesBuilder(copy: false);
    var last = DateTime.now();
    Future<void> flush() async {
      final r = raf;
      if (r == null || buf.isEmpty) return;
      final data = buf.takeBytes();
      await r.writeFrom(data);
      t.bytes += data.length;
      last = DateTime.now();
    }

    t.bytes = have;
    try {
      raf = await f.open(mode: append ? FileMode.append : FileMode.write);
      await for (final chunk in res.timeout(_stall)) {
        buf.add(chunk);
        if (buf.length >= _flushBytes || DateTime.now().difference(last).inMilliseconds >= 1000) {
          await flush();
        }
      }
      await flush();
    } finally {
      try { await flush(); } catch (_) {} // sisa data (mis. saat dijeda)
      try { await raf?.close(); } catch (e, s) { logErr(e, s); }
    }
    if (_stop.containsKey(t.id)) throw _Stopped();
    if (t.total > 0 && t.bytes < t.total) throw _Retry('Koneksi terputus');
    if (t.total <= 0) t.total = t.bytes;
  }

  static Future<void> _preallocate(File f, int total) async {
    final r = await f.open(mode: FileMode.write);
    try {
      await r.truncate(total);
    } finally {
      await r.close();
    }
  }

  /// Potongan pertama [_firstPiece] (sudah diminta saat probe), sisanya
  /// dibagi rata; pekerja mengambil potongan secara dinamis sehingga koneksi
  /// yang cepat otomatis mengerjakan lebih banyak.
  static List<DlSeg> _plan(int total) {
    final piece = (total ~/ (_maxConn * 3)).clamp(2 << 20, 16 << 20).toInt();
    final segs = <DlSeg>[DlSeg(0, _firstPiece - 1)];
    var s = _firstPiece;
    while (s < total) {
      final e = (s + piece < total ? s + piece : total) - 1;
      segs.add(DlSeg(s, e));
      s = e + 1;
    }
    return segs;
  }

  Future<void> _runMulti(DlTask t, HttpClient client, HttpClientResponse? first) async {
    final f = File(t.temp);
    final segs = t.segs;
    t.bytes = segs.fold<int>(0, (a, g) => a + g.done);
    _changed(force: true); // simpan rencana potongan
    final claimed = <int>{};
    var allowed = _maxConn;
    Object? fatal;
    HttpClientResponse? pre = first;

    bool halted() => fatal != null || _stop.containsKey(t.id);

    Future<void> worker(int wid) async {
      RandomAccessFile? raf;
      try {
        raf = await f.open(mode: FileMode.append);
        while (!halted() && wid < allowed) {
          var idx = -1;
          for (var k = 0; k < segs.length; k++) {
            if (!segs[k].finished && !claimed.contains(k)) {
              idx = k;
              break;
            }
          }
          if (idx < 0) break;
          claimed.add(idx);
          try {
            final seg = segs[idx];
            var fails = 0;
            while (!seg.finished && !halted() && wid < allowed) {
              final before = seg.done;
              try {
                final p = (idx == 0 && seg.done == 0) ? pre : null;
                if (p != null) pre = null;
                await _fetchPiece(t, client, raf, seg, p);
              } catch (e) {
                if (_stop.containsKey(t.id)) return;
                // Server menolak terlalu banyak koneksi -> kurangi jumlah koneksi.
                if (e is _Refused && e.throttled && allowed > 1) allowed--;
                if (!_retryable(e)) {
                  fatal ??= e;
                  return;
                }
                if (seg.done > before) {
                  fails = 0; // ada kemajuan: sambung lagi langsung, tanpa jeda
                  continue;
                }
                if (++fails > _maxTries) {
                  fatal ??= e;
                  return;
                }
                await Future<void>.delayed(Duration(seconds: min(8, 1 << fails)));
              }
            }
          } finally {
            claimed.remove(idx);
          }
        }
      } catch (e) {
        fatal ??= e;
      } finally {
        try { await raf?.close(); } catch (e, s) { logErr(e, s); }
      }
    }

    var lastProgress = -1;
    while (segs.any((g) => !g.finished) && !halted()) {
      final prog = segs.fold<int>(0, (a, g) => a + g.done);
      if (prog == lastProgress) throw _Retry('Koneksi terputus'); // satu putaran tanpa kemajuan
      lastProgress = prog;
      final n = min(allowed, segs.where((g) => !g.finished).length);
      await Future.wait([for (var w = 0; w < n; w++) worker(w)]);
    }
    if (_stop.containsKey(t.id)) throw _Stopped();
    final fe = fatal;
    if (fe != null) throw fe;
    if (segs.any((g) => !g.finished)) throw _Retry('Koneksi terputus');
    t.bytes = t.total;
  }

  Future<void> _fetchPiece(
      DlTask t, HttpClient client, RandomAccessFile raf, DlSeg seg, HttpClientResponse? pre) async {
    final res = pre ?? await _request(t, client, from: seg.next, to: seg.end);
    if (res.statusCode != 206) {
      if (res.statusCode == 200) throw _NoSplit();
      throw _Refused(res.statusCode, ranged: true);
    }
    if (pre == null) {
      final m = RegExp(r'bytes\s+(\d+)-').firstMatch(res.headers.value(HttpHeaders.contentRangeHeader) ?? '');
      if (m == null || int.parse(m.group(1)!) != seg.next) throw _NoSplit();
    }

    final want = seg.remaining;
    var got = 0;
    final buf = BytesBuilder(copy: false);
    var last = DateTime.now();
    Future<void> flush() async {
      if (buf.isEmpty) return;
      final data = buf.takeBytes();
      await raf.setPosition(seg.next);
      await raf.writeFrom(data);
      seg.done += data.length;
      t.bytes += data.length;
      last = DateTime.now();
    }

    try {
      await for (final chunk in res.timeout(_stall)) {
        final room = want - got;
        if (room <= 0) continue; // kelebihan dari server diabaikan
        final c = chunk.length > room ? chunk.sublist(0, room) : chunk;
        buf.add(c);
        got += c.length;
        if (buf.length >= _flushBytes || DateTime.now().difference(last).inMilliseconds >= 1000) {
          await flush();
        }
      }
      await flush();
    } finally {
      try { await flush(); } catch (_) {} // simpan sisa data saat dijeda / terputus
    }
    if (!seg.finished) throw _Retry('Koneksi terputus');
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

  static bool _retryable(Object e) =>
      e is SocketException ||
      e is HttpException ||
      e is TimeoutException ||
      e is _Retry ||
      (e is _Refused && e.retry);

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
