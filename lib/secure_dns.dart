// DNS aman (DNS-over-HTTPS). Aplikasi menjalankan proxy lokal kecil di
// perangkat; WebView dialihkan ke proxy itu, dan proxy menerjemahkan nama situs
// lewat Cloudflare/Google (terenkripsi), bukan lewat DNS jaringan.
//
// Membantu bila DNS jaringan (penyedia internet, kantor, sekolah) menolak atau
// membelokkan nama situs. TIDAK membantu bila akses dibatasi di tingkat lain
// (mis. filter SNI/alamat IP): itu tidak bisa diatasi dengan DNS.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'store.dart';
import 'log.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;

class _Cached {
  final InternetAddress addr;
  final DateTime until;
  _Cached(this.addr, this.until);
}

class SecureDns {
  static ServerSocket? _srv;
  static final Map<String, _Cached> _cache = {};
  static const _doh = <String>[
    'https://1.1.1.1/dns-query',
    'https://8.8.8.8/resolve',
  ];
  static final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5);

  /// Pengaturan pengguna (default mati).
  static bool get enabled => Store.getRaw('x_doh') == '1';

  /// Apakah proxy sedang berjalan dan dipakai WebView.
  static bool get active => _srv != null;

  /// Untuk indikator di UI.
  static final ValueNotifier<bool> activeNotifier = ValueNotifier(false);

  /// Pesan yang perlu ditampilkan ke pengguna (mis. dimatikan otomatis).
  static final ValueNotifier<String?> notice = ValueNotifier(null);

  static int _faults = 0; // kegagalan DoH beruntun
  static const int _maxFaults = 6;

  static void _fault() {
    _faults++;
    if (_faults >= _maxFaults && active) {
      _faults = 0;
      unawaited(_autoOff());
    }
  }

  static Future<void> _autoOff() async {
    await setEnabled(false);
    notice.value =
        'DNS aman dimatikan otomatis karena server DNS tidak bisa dijangkau dari jaringan ini.';
  }

  /// Dipanggil saat aplikasi dimulai.
  static Future<void> init() async {
    if (enabled) await _start();
  }

  /// Nyalakan/matikan. Mengembalikan false bila gagal dinyalakan.
  static Future<bool> setEnabled(bool on) async {
    if (on) {
      final ok = await _start();
      await Store.putRaw('x_doh', ok ? '1' : '0');
      return ok;
    }
    await Store.putRaw('x_doh', '0');
    await _stop();
    return true;
  }

  static Future<bool> _start() async {
    try {
      if (_srv == null) {
        final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        srv.listen(_onClient, onError: (Object e, StackTrace s) => logErr(e, s));
        _srv = srv;
      }
      _faults = 0;
      await ProxyController.instance().setProxyOverride(
        settings: ProxySettings(
          proxyRules: [ProxyRule(url: 'http://127.0.0.1:${_srv!.port}')],
        ),
      );
      activeNotifier.value = true;
      return true;
    } catch (e, s) {
      logErr(e, s);
      await _stop();
      return false;
    }
  }

  static Future<void> _stop() async {
    try {
      await ProxyController.instance().clearProxyOverride();
    } catch (e, s) {
      logErr(e, s);
    }
    try {
      await _srv?.close();
    } catch (e, s) {
      logErr(e, s);
    }
    _srv = null;
    _cache.clear();
    activeNotifier.value = false;
  }

  // ------------------------------------------------------------------
  // Proxy lokal
  // ------------------------------------------------------------------
  static int _headerEnd(Uint8List b) {
    for (var i = 0; i + 3 < b.length; i++) {
      if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) return i;
    }
    return -1;
  }

  static void _onClient(Socket client) {
    final buf = BytesBuilder();
    var handled = false;
    late StreamSubscription<Uint8List> sub;
    sub = client.listen(
      (data) {
        if (handled) return;
        buf.add(data);
        final bytes = buf.toBytes();
        final end = _headerEnd(bytes);
        if (end < 0) {
          if (bytes.length > 65536) {
            handled = true;
            client.destroy();
          }
          return;
        }
        handled = true;
        sub.pause();
        _handle(client, sub, bytes, end);
      },
      onError: (Object _) => client.destroy(),
      onDone: () {
        if (!handled) client.destroy();
      },
      cancelOnError: true,
    );
  }

  static Future<void> _handle(
    Socket client,
    StreamSubscription<Uint8List> sub,
    Uint8List bytes,
    int end,
  ) async {
    Socket? up;
    try {
      final head = latin1.decode(bytes.sublist(0, end));
      final first = head.split('\r\n').first.split(' ');
      if (first.length < 3) throw const FormatException('permintaan proxy tidak valid');
      final method = first[0];
      final target = first[1];

      String host;
      int port;
      final isConnect = method == 'CONNECT';
      if (isConnect) {
        final i = target.lastIndexOf(':');
        host = i > 0 ? target.substring(0, i) : target;
        port = i > 0 ? (int.tryParse(target.substring(i + 1)) ?? 443) : 443;
        if (host.startsWith('[') && host.endsWith(']')) {
          host = host.substring(1, host.length - 1);
        }
      } else {
        final u = Uri.tryParse(target);
        if (u == null || u.host.isEmpty) throw const FormatException('alamat proxy tidak valid');
        host = u.host;
        port = u.hasPort ? u.port : 80;
      }

      final ip = await _resolve(host);
      up = await Socket.connect(ip, port, timeout: const Duration(seconds: 12));
      final upstream = up;

      if (isConnect) {
        client.add(ascii.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
        final rest = bytes.sublist(end + 4);
        if (rest.isNotEmpty) upstream.add(rest);
      } else {
        upstream.add(bytes);
      }

      upstream.listen(
        client.add,
        onDone: () => client.close(),
        onError: (Object _) {
          client.destroy();
          upstream.destroy();
        },
        cancelOnError: true,
      );
      sub.onData(upstream.add);
      sub.onDone(() => upstream.close());
      sub.onError((Object _) {
        upstream.destroy();
        client.destroy();
      });
      sub.resume();
    } catch (e, s) {
      logErr(e, s);
      try {
        client.add(ascii.encode('HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n'));
      } catch (_) {}
      up?.destroy();
      client.destroy();
    }
  }

  /// Terjemahkan nama lewat DoH saja (tanpa cadangan DNS sistem). Untuk diagnosa.
  static Future<InternetAddress?> lookupDoh(String host) async {
    for (final base in _doh) {
      try {
        final a = await _query(base, host);
        if (a != null) return a;
      } catch (e, s) {
        logErr(e, s);
      }
    }
    return null;
  }

  // ------------------------------------------------------------------
  // Resolver DNS-over-HTTPS
  // ------------------------------------------------------------------
  static Future<InternetAddress> _resolve(String host) async {
    final literal = InternetAddress.tryParse(host);
    if (literal != null) return literal;
    final c = _cache[host];
    if (c != null && c.until.isAfter(DateTime.now())) return c.addr;
    var threw = 0;
    for (final base in _doh) {
      try {
        final a = await _query(base, host);
        _faults = 0;
        if (a != null) {
          _cache[host] = _Cached(a, DateTime.now().add(const Duration(seconds: 60)));
          return a;
        }
      } catch (e, s) {
        threw++;
        logErr(e, s, 'DoH');
      }
    }
    // Hanya dihitung gangguan bila SEMUA server DNS gagal dijangkau
    // (nama yang memang tidak ada bukan gangguan).
    if (threw == _doh.length) _fault();
    // Cadangan terakhir: DNS sistem.
    final sys = await InternetAddress.lookup(host);
    if (sys.isEmpty) throw SocketException('Tidak bisa menerjemahkan $host');
    return sys.first;
  }

  static Future<InternetAddress?> _query(String base, String host) async {
    for (final type in const ['A', 'AAAA']) {
      final uri = Uri.parse('$base?name=${Uri.encodeQueryComponent(host)}&type=$type');
      final req = await _http.getUrl(uri);
      req.headers.set('accept', 'application/dns-json');
      final res = await req.close().timeout(const Duration(seconds: 5));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) continue;
      final j = jsonDecode(body);
      final ans = j is Map ? j['Answer'] : null;
      if (ans is! List) continue;
      final want = type == 'A' ? 1 : 28;
      for (final a in ans) {
        if (a is Map && a['type'] == want) {
          final ip = InternetAddress.tryParse('${a['data']}');
          if (ip != null) return ip;
        }
      }
    }
    return null;
  }
}
