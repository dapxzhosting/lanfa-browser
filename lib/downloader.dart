import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data' show BytesBuilder, Uint8List;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'store.dart';
import 'log.dart';
import 'sha256.dart';

enum DlState { queued, running, paused, done, failed }

String fmtBytes(int b) {
  if (b <= 0) return '-';
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(1)} KB';
  if (b < 1073741824) return '${(b / 1048576).toStringAsFixed(1)} MB';
  return '${(b / 1073741824).toStringAsFixed(2)} GB';
}

String fmtSpeed(double bps) => bps <= 0 ? '-' : '${fmtBytes(bps.round())}/dtk';

/// "sisa 1 mnt 20 dtk", kosong bila tak bisa dihitung.
String fmtEta(int bytes, int total, double speed) {
  if (total <= 0 || speed < 1 || bytes >= total) return '';
  final sec = ((total - bytes) / speed).ceil();
  if (sec < 60) return 'sisa $sec dtk';
  if (sec < 3600) return 'sisa ${sec ~/ 60} mnt ${sec % 60} dtk';
  return 'sisa ${sec ~/ 3600} j ${(sec % 3600) ~/ 60} mnt';
}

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
  String url;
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
  int prio; // >0 = didahulukan di antrean
  String? sha; // SHA-256 (bila fitur verifikasi aktif)

  // Data sementara (tidak disimpan)
  bool saving = false;
  double speed = 0;
  int conns = 0; // koneksi yang sedang aktif
  bool autoPaused = false; // dijeda otomatis (offline / Wi-Fi / jadwal)
  bool force = false; // abaikan jadwal & syarat jaringan
  String? note; // keterangan sementara (mis. memverifikasi)
  bool extracting = false; // sedang mengekstrak zip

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
    this.prio = 0,
    this.sha,
  })  : time = time ?? DateTime.now().millisecondsSinceEpoch,
        segs = segs ?? <DlSeg>[];

  bool get active => state == DlState.running || state == DlState.queued;
  bool get isZip => name.toLowerCase().endsWith('.zip');
  bool get isApk => name.toLowerCase().endsWith('.apk') || mime == 'application/vnd.android.package-archive';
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
        'pr': prio,
        'sha': sha,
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
        prio: ((j['pr'] ?? 0) as num).toInt(),
        sha: j['sha'] as String?,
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

class _Fatal implements Exception {
  final String m;
  _Fatal(this.m);
  @override
  String toString() => m;
}

/// Ukuran file di server tidak sama dengan yang sudah terunduh (mis. link diganti).
class _Mismatch implements Exception {}

class _NoSplit implements Exception {}

class _Stopped implements Exception {}

/// Mesin unduhan: multi-koneksi (HTTP Range paralel), jeda/lanjut, retry otomatis, simpan ke folder pilihan lewat
/// MediaStore / SAF, notifikasi + foreground service lewat MainActivity.
class Downloader extends ChangeNotifier {
  Downloader._();
  static final Downloader i = Downloader._();

  static const _ch = MethodChannel('lanfa/dl2');
  static int get _maxParallel => Store.dlParallel; // unduhan bersamaan (pengaturan)
  static int get _maxConn => Store.dlConn; // koneksi per unduhan (pengaturan)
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
  Timer? _watch;
  String _net = 'wifi'; // wifi | mobile | none
  bool _charging = true;
  bool _mobileOk = false; // pengguna mengizinkan data seluler untuk sesi ini
  String? _hold; // alasan unduhan tertahan (untuk banner)
  DateTime _limAt = DateTime.now();
  Map<String, dynamic> _stats = {};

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
    try {
      final raw = Store.getRaw('dl_stats');
      if (raw != null) _stats = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (e, s) { logErr(e, s); }
    _ch.setMethodCallHandler((c) async {
      if (c.method == 'notifAction') {
        final a = c.arguments as String?;
        if (a == 'pause_all') pauseAll();
        if (a == 'cancel_all') unawaited(cancelAll());
      }
      return null;
    });
    notifyListeners();
    _ensureWatch();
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
    await _refreshGate();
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

  void pause(DlTask t, {bool auto = false}) {
    if (!auto) t.autoPaused = false;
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
    t.autoPaused = false;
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

  // ---------- Jaringan, jadwal, batas kecepatan ----------
  String? get holdMsg => _hold;

  /// Total kecepatan semua unduhan yang sedang berjalan.
  double get totalSpeed =>
      tasks.where((t) => t.state == DlState.running).fold<double>(0, (a, t) => a + t.speed);

  /// Alasan sebuah unduhan tertahan (null = boleh berjalan).
  String? gateFor(DlTask t) => (t.state == DlState.queued || t.autoPaused) ? _gateMsg(t) : null;

  String? _gateMsg(DlTask? t) {
    if (t != null && t.force) return null;
    if (_net == 'none') return 'Tidak ada koneksi internet';
    if (Store.dlWifiOnly && _net != 'wifi' && !_mobileOk) return 'Menunggu Wi-Fi';
    if (Store.dlChargingOnly && !_charging) return 'Menunggu pengisi daya';
    if (Store.dlSchedule && !_inWindow()) {
      return 'Menunggu jadwal (${_hm(Store.dlSchedFrom)}–${_hm(Store.dlSchedTo)})';
    }
    return null;
  }

  static String _hm(int m) =>
      '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  bool _inWindow() {
    final from = Store.dlSchedFrom, to = Store.dlSchedTo;
    if (from == to) return true;
    final n = DateTime.now();
    final m = n.hour * 60 + n.minute;
    return from < to ? (m >= from && m < to) : (m >= from || m < to);
  }

  /// Izinkan data seluler untuk unduhan yang sedang menunggu Wi-Fi (sampai aplikasi ditutup).
  void continueOnMobile() {
    _mobileOk = true;
    _hold = _gateMsg(null);
    notifyListeners();
    _pump();
  }

  Future<String> _netKind() async {
    try {
      final l = await NetworkInterface.list(includeLoopback: false, includeLinkLocal: true);
      var wifi = false, other = false;
      for (final i in l) {
        final routable = i.addresses.any((a) => !a.isLinkLocal && !a.isLoopback);
        if (!routable) continue;
        final n = i.name.toLowerCase();
        if (n.startsWith('wlan') || n.startsWith('wifi') || n.startsWith('eth')) {
          wifi = true;
        } else if (RegExp(r'rmnet|ccmni|pdp|wwan|ppp|seth|usb|rndis').hasMatch(n)) {
          other = true;
        }
      }
      if (wifi) return 'wifi';
      return other ? 'mobile' : 'none';
    } catch (_) {
      return 'wifi'; // tidak bisa memeriksa: jangan menghalangi unduhan
    }
  }

  Future<void> _refreshGate() async {
    _net = await _netKind();
    if (Store.dlChargingOnly) {
      try {
        _charging = (await _ch.invokeMethod<bool>('charging')) ?? true;
      } catch (_) {
        _charging = true;
      }
    } else {
      _charging = true;
    }
    if (_net == 'wifi') _mobileOk = false;
    _hold = _gateMsg(null);
  }

  bool _hasLive() => tasks.any((t) => t.state == DlState.running || t.state == DlState.queued || t.autoPaused);

  void _ensureWatch() {
    if (_hasLive()) {
      _watch ??= Timer.periodic(const Duration(seconds: 4), (_) => unawaited(_tick()));
    } else if (_watch != null) {
      _watch!.cancel();
      _watch = null;
      _hold = null;
    }
  }

  Future<void> _tick() async {
    await _refreshGate();
    for (final t in tasks.toList()) {
      final m = _gateMsg(t);
      if (t.state == DlState.running && !t.saving && m != null) {
        t.autoPaused = true;
        pause(t, auto: true);
      } else if (t.autoPaused && t.state == DlState.paused && m == null) {
        resume(t);
      }
    }
    notifyListeners();
    _pump();
    _ensureWatch();
  }

  /// Batas kecepatan total (KB/dtk dari pengaturan). Dipanggil per potongan data.
  Future<void> _throttle(int n) {
    final kb = Store.dlLimitKb;
    if (kb <= 0) return Future<void>.value();
    final now = DateTime.now();
    if (_limAt.isBefore(now)) _limAt = now;
    _limAt = _limAt.add(Duration(microseconds: (n * 1000000 / (kb * 1024)).round()));
    final wait = _limAt.difference(now);
    return wait.inMilliseconds > 30 ? Future<void>.delayed(wait) : Future<void>.value();
  }

  // ---------- Ruang penyimpanan ----------
  Future<int?> freeSpace() async {
    if (_dir == null) return null;
    try {
      final r = await _ch.invokeMethod<num>('free', {'path': _dir});
      return r?.toInt();
    } catch (_) {
      return null; // build lama tanpa fitur ini
    }
  }

  Future<void> _checkSpace(DlTask t) async {
    if (t.total <= 0) return;
    final free = await freeSpace();
    if (free == null) return;
    // Folder bawaan: berkas sementara + salinan akhir ada di penyimpanan yang sama.
    final need = (t.folder.isEmpty ? t.total * 2 : t.total) + (32 << 20) - t.bytes;
    if (need > free) {
      throw _Fatal('Ruang penyimpanan tidak cukup (butuh sekitar ${fmtBytes(need)}, tersedia ${fmtBytes(free)})');
    }
  }

  // ---------- Statistik ----------
  static String _monthKey([DateTime? d]) {
    final n = d ?? DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}';
  }

  void _addStat(int bytes) {
    final k = _monthKey();
    final cur = Map<String, dynamic>.from((_stats[k] ?? {'b': 0, 'n': 0}) as Map);
    cur['b'] = ((cur['b'] ?? 0) as num).toInt() + bytes;
    cur['n'] = ((cur['n'] ?? 0) as num).toInt() + 1;
    _stats[k] = cur;
    Store.putRaw('dl_stats', jsonEncode(_stats));
  }

  ({int bytes, int files}) get monthStats {
    final m = _stats[_monthKey()];
    if (m is! Map) return (bytes: 0, files: 0);
    return (bytes: ((m['b'] ?? 0) as num).toInt(), files: ((m['n'] ?? 0) as num).toInt());
  }

  // ---------- Operasi massal & bantu ----------
  void pauseAll() {
    for (final t in tasks.toList()) {
      if (t.state == DlState.running || t.state == DlState.queued) pause(t);
    }
  }

  void resumeAll() {
    for (final t in tasks.toList()) {
      if (t.canResume) resume(t);
    }
  }

  Future<void> cancelAll() async {
    for (final t in tasks.toList()) {
      if (t.state == DlState.running || t.state == DlState.queued || t.state == DlState.paused) {
        await remove(t);
      }
    }
  }

  Future<void> clearFinished({bool deleteFiles = false}) async {
    for (final t in tasks.toList()) {
      if (t.state == DlState.done) await remove(t, deleteFile: deleteFiles);
    }
  }

  /// Dahulukan di antrean (dan abaikan jadwal untuk unduhan ini bila diminta [now]).
  void prioritize(DlTask t) {
    t.prio = 1;
    _changed(force: true);
    _pump();
  }

  void startNow(DlTask t) {
    t.force = true;
    t.prio = 1;
    if (t.canResume) {
      resume(t);
    } else {
      _changed(force: true);
      _pump();
    }
  }

  /// Ganti link (mis. link kedaluwarsa). Bagian yang sudah terunduh dipertahankan;
  /// bila ukuran file di link baru berbeda, mesin otomatis mulai ulang.
  void updateUrl(DlTask t, String url) {
    if (t.state == DlState.running || t.saving) return;
    t.url = url;
    t.error = null;
    _changed(force: true);
    resume(t);
  }

  DlTask? duplicateOf(String url, String name) {
    final n = cleanName(name).toLowerCase();
    for (final t in tasks) {
      if (t.state == DlState.failed) continue;
      if (t.url == url) return t;
      if (t.state == DlState.done && t.name.toLowerCase() == n) return t;
    }
    return null;
  }


  // ---------- Thumbnail & ekstrak zip ----------
  final Map<String, Uint8List?> _thumbs = {};
  final Map<String, Future<Uint8List?>> _thumbBusy = {};
  Future<void> _thumbGate = Future<void>.value();

  static bool _thumbable(DlTask t) {
    final n = t.name.toLowerCase();
    return t.mime.startsWith('image/') ||
        t.mime.startsWith('video/') ||
        RegExp(r'\.(jpe?g|png|gif|webp|bmp|heic|mp4|mkv|webm|avi|mov|3gp)$').hasMatch(n);
  }

  /// Thumbnail JPEG kecil untuk berkas gambar/video yang sudah selesai (null = pakai ikon).
  Future<Uint8List?> thumb(DlTask t) {
    final uri = t.outUri;
    if (t.state != DlState.done || uri == null || !_thumbable(t)) return Future<Uint8List?>.value(null);
    if (_thumbs.containsKey(uri)) return Future<Uint8List?>.value(_thumbs[uri]);
    return _thumbBusy[uri] ??= _loadThumb(t, uri);
  }

  Future<Uint8List?> _loadThumb(DlTask t, String uri) async {
    final prev = _thumbGate; // satu per satu agar UI tetap mulus
    final gate = Completer<void>();
    _thumbGate = gate.future;
    Uint8List? out;
    try {
      await prev;
      out = await _ch.invokeMethod<Uint8List>('thumb', {'uri': uri, 'mime': t.mime, 'name': t.name, 'size': 160});
    } catch (_) {
      out = null; // build lama tanpa fitur ini / gagal: tampilkan ikon
    } finally {
      gate.complete();
      _thumbBusy.remove(uri);
    }
    if (_thumbs.length >= 150) _thumbs.remove(_thumbs.keys.first);
    _thumbs[uri] = out;
    return out;
  }

  /// Ekstrak zip yang sudah selesai ke folder baru di samping berkasnya.
  /// Melempar String berisi pesan bila gagal.
  Future<({int count, String folder})> unzip(DlTask t) async {
    final uri = t.outUri;
    if (uri == null || t.extracting) throw 'Tidak bisa mengekstrak berkas ini';
    t.extracting = true;
    notifyListeners();
    try {
      final base = t.name.replaceFirst(RegExp(r'\.zip$', caseSensitive: false), '');
      final r = await _ch.invokeMethod<Map<Object?, Object?>>('unzip', {'uri': uri, 'root': base, 'tree': t.folder});
      return (count: ((r?['count'] ?? 0) as num).toInt(), folder: (r?['folder'] ?? base) as String);
    } on PlatformException catch (e) {
      throw e.message ?? 'Gagal mengekstrak';
    } on MissingPluginException {
      throw 'Fitur ini belum aktif di build ini (jalankan tool/apply_native.sh)';
    } finally {
      t.extracting = false;
      notifyListeners();
    }
  }

  Future<bool> shareFile(DlTask t) async {
    if (t.outUri == null) return false;
    try {
      return (await _ch.invokeMethod<bool>('share', {'uri': t.outUri, 'mime': t.mime, 'name': t.name})) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openFolder() async {
    try {
      return (await _ch.invokeMethod<bool>('openFolder')) ?? false;
    } catch (_) {
      return false;
    }
  }

  // ---------- Mesin ----------
  void _pump() {
    var running = tasks.where((t) => t.state == DlState.running).length;
    final q = tasks.where((t) => t.state == DlState.queued).toList()
      ..sort((a, b) {
        final c = b.prio.compareTo(a.prio);
        return c != 0 ? c : a.time.compareTo(b.time);
      });
    for (final t in q) {
      if (running >= _maxParallel) break;
      if (_gateMsg(t) != null) continue; // tertahan jaringan / jadwal
      t.state = DlState.running;
      running++;
      unawaited(_run(t));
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
        } on _Mismatch {
          // File di server berbeda dari yang sudah terunduh -> mulai ulang dari nol agar tidak rusak.
          if (restarts >= 2) {
            t.state = DlState.failed;
            t.error = 'Ukuran file di server terus berubah';
            break;
          }
          await _resetFile(t);
          t.total = -1;
          t.noSplit = false;
          restarts++;
          continue;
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
    t.conns = 0;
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
      final probe = have == 0 && !t.noSplit && _maxConn > 1;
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
            await _checkSpace(t);
            await _preallocate(f, total);
            t.segs = _plan(total, _maxConn);
            t.bytes = 0;
            await _runMulti(t, client, res);
            return _Next.done;
          }
          have = 0; // berkas kecil: seluruh isinya ada di balasan ini
        } else {
          if (total > 0 && t.total > 0 && total != t.total) {
            // File di server berbeda dari yang sudah terunduh -> mulai ulang agar tidak rusak.
            await _resetFile(t);
            t.total = -1;
            t.noSplit = false;
            if (restarts >= 2) throw _Fatal('Ukuran file di server berubah');
            return _Next.restart;
          }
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

      await _checkSpace(t);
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
      t.conns = 1;
      await for (final chunk in res.timeout(_stall)) {
        await _throttle(chunk.length);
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
  static List<DlSeg> _plan(int total, int conn) {
    final piece = (total ~/ (conn * 3)).clamp(2 << 20, 16 << 20).toInt();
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
                t.conns++;
                try {
                  await _fetchPiece(t, client, raf, seg, p);
                } finally {
                  t.conns--;
                }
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
      final m = RegExp(r'bytes\s+(\d+)-\d+/(\d+|\*)')
          .firstMatch(res.headers.value(HttpHeaders.contentRangeHeader) ?? '');
      if (m == null || int.parse(m.group(1)!) != seg.next) throw _NoSplit();
      final tot = m.group(2) == '*' ? -1 : int.parse(m.group(2)!);
      if (tot > 0 && t.total > 0 && tot != t.total) {
        throw _Mismatch();
      }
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
        await _throttle(c.length);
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
    if (Store.dlHash) {
      t.note = 'Memverifikasi (SHA-256)…';
      _changed(force: true);
      try {
        t.sha = await sha256File(t.temp);
      } catch (e, s) { logErr(e, s); }
      t.note = null;
    }
    t.note = 'Menyimpan ke folder tujuan…';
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
      _addStat(t.total > 0 ? t.total : t.bytes);
      try {
        await File(t.temp).delete();
      } catch (e, s) { logErr(e, s); }
      _ch.invokeMethod('done', {'title': t.name, 'text': 'Unduhan selesai'}).catchError((_) => null);
    } on PlatformException catch (e) {
      t.state = DlState.failed;
      t.error = 'Gagal menyimpan: ${e.message ?? e.code}';
    } finally {
      t.saving = false;
      t.note = null;
    }
  }

  // ---------- Pendukung ----------
  void _changed({bool force = false}) {
    notifyListeners();
    _ensureWatch();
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
    final sp = run.fold<double>(0, (a, t) => a + t.speed);
    final head = run.length == 1 ? run.first.name : '${run.length} unduhan berjalan';
    final text = sp > 0 ? '$head • ${fmtSpeed(sp)}' : head;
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
