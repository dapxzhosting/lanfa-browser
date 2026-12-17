// Diagnosa koneksi: membedakan DNS dibelokkan, IP tidak terjangkau, filter SNI,
// atau sambungan normal. Hasilnya hanya kesimpulan teknis dari apa yang terlihat
// dari perangkat ini; tidak bisa membuktikan siapa yang membatasi.
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'secure_dns.dart';
import 'log.dart';

class DiagStep {
  final String label;
  final bool? ok; // null = informasi netral
  final String detail;
  const DiagStep(this.label, this.ok, this.detail);
}

class DiagResult {
  final List<DiagStep> steps;
  final String verdict;
  const DiagResult(this.steps, this.verdict);
}

/// Alamat yang jelas bukan server publik (tanda DNS dibelokkan).
bool isBogusAddress(InternetAddress a) {
  if (a.isLoopback || a.isLinkLocal || a.isMulticast) return true;
  if (a.type == InternetAddressType.IPv4) {
    final r = a.rawAddress;
    if (r[0] == 0 || r[0] == 10) return true;
    if (r[0] == 172 && r[1] >= 16 && r[1] < 32) return true;
    if (r[0] == 192 && r[1] == 168) return true;
  }
  return false;
}

String _err(Object e) {
  if (e is TimeoutException) return 'tidak ada jawaban (timeout)';
  if (e is SocketException) {
    final m = e.osError?.message ?? e.message;
    return m.isEmpty ? 'sambungan gagal' : m;
  }
  if (e is HandshakeException) return 'jabat tangan TLS gagal';
  return '$e';
}

Future<(bool, String)> _tcp(InternetAddress ip, int port) async {
  try {
    final s = await Socket.connect(ip, port, timeout: const Duration(seconds: 6));
    s.destroy();
    return (true, 'tersambung');
  } catch (e) {
    return (false, _err(e));
  }
}

/// Mengembalikan (berhasil, sertifikatTidakCocok, keterangan).
Future<(bool, bool, String)> _tls(InternetAddress ip, String host) async {
  Socket? raw;
  var bad = false;
  try {
    raw = await Socket.connect(ip, 443, timeout: const Duration(seconds: 6));
    final s = await SecureSocket.secure(
      raw,
      host: host,
      onBadCertificate: (_) {
        bad = true;
        return true;
      },
    ).timeout(const Duration(seconds: 6));
    s.destroy();
    return (true, bad, bad ? 'tersambung, tetapi sertifikat tidak cocok' : 'jabat tangan TLS berhasil');
  } catch (e) {
    raw?.destroy();
    return (false, false, _err(e));
  }
}

Future<DiagResult> runDiagnosis(String host, {void Function(List<DiagStep>)? onProgress}) async {
  final steps = <DiagStep>[];
  void add(DiagStep s) {
    steps.add(s);
    onProgress?.call(List.of(steps));
  }

  // 1) Internet dasar
  final base = await _tcp(InternetAddress('1.1.1.1'), 443);
  add(DiagStep('Internet perangkat', base.$1, base.$1 ? 'bisa menjangkau server publik' : base.$2));
  if (!base.$1) {
    return DiagResult(steps, 'Internet perangkat bermasalah (server publik pun tidak terjangkau). Periksa sinyal atau Wi-Fi dulu.');
  }

  // 2) DNS sistem
  InternetAddress? sys;
  try {
    final l = await InternetAddress.lookup(host).timeout(const Duration(seconds: 4));
    sys = l.firstWhere((a) => a.type == InternetAddressType.IPv4, orElse: () => l.first);
    add(DiagStep('DNS jaringan', !isBogusAddress(sys), '${sys.address}${isBogusAddress(sys) ? ' (alamat tidak wajar)' : ''}'));
  } catch (e) {
    add(DiagStep('DNS jaringan', false, _err(e)));
  }

  // 3) DNS aman
  final doh = await SecureDns.lookupDoh(host);
  add(DiagStep('DNS aman (DoH)', doh != null, doh?.address ?? 'tidak ada jawaban'));

  final target = doh ?? ((sys != null && !isBogusAddress(sys)) ? sys : null);
  if (target == null) {
    return DiagResult(steps, 'Nama "$host" tidak bisa diterjemahkan oleh DNS mana pun. Periksa ejaan alamat; situsnya mungkin sudah tidak ada.');
  }
  final dnsTampered = sys == null || isBogusAddress(sys);

  // 4) TCP ke server
  final tcp = await _tcp(target, 443);
  add(DiagStep('Sambungan ke server (${target.address}:443)', tcp.$1, tcp.$2));
  if (!tcp.$1) {
    return DiagResult(
      steps,
      'Server ${target.address} tidak menjawab dari jaringanmu, sedangkan server publik lain bisa dijangkau. '
      'Ini ciri alamat IP situs dibatasi atau diblokir di jaringan ini (atau server situs mati). '
      'Pengaturan DNS tidak bisa mengatasinya.',
    );
  }

  // 5) TLS dengan nama situs (menguji filter SNI)
  final tls = await _tls(target, host);
  add(DiagStep('Jabat tangan TLS (nama situs dikirim)', tls.$1 && !tls.$2, tls.$3));
  if (!tls.$1) {
    return DiagResult(
      steps,
      'Alamat IP terjangkau, tetapi koneksi putus begitu nama situs disebut. Ini ciri filter berbasis nama (SNI) di jaringan. '
      'DNS aman tidak bisa mengatasinya.',
    );
  }
  if (tls.$2) {
    return DiagResult(
      steps,
      'Sambungan dibelokkan ke server lain (sertifikat tidak cocok dengan "$host"). Jaringan mengalihkan lalu lintasmu.',
    );
  }

  // 6) Semua normal dari sisi jaringan
  if (dnsTampered) {
    return DiagResult(
      steps,
      'DNS jaringanmu membelokkan nama situs, tetapi lewat DNS aman situs ini terjangkau penuh. '
      'Nyalakan DNS aman (Pengaturan → Fitur tambahan), lalu muat ulang. Jika sudah menyala tapi tetap gagal, '
      'matikan lalu nyalakan lagi, atau coba DNS pribadi di pengaturan Android.',
    );
  }
  return DiagResult(
    steps,
    'Dari sisi jaringan semuanya normal: nama diterjemahkan, server terjangkau, dan TLS berhasil. '
    'Jika halaman tetap timeout di browser, coba matikan DNS aman (proxy aplikasi bisa jadi penyebabnya), '
    'lalu muat ulang. Kalau tetap gagal, kirim hasil diagnosa ini agar bisa diperiksa lebih lanjut.',
  );
}

class DiagnoseSheet extends StatefulWidget {
  final String host;
  const DiagnoseSheet({super.key, required this.host});

  @override
  State<DiagnoseSheet> createState() => _DiagnoseSheetState();
}

class _DiagnoseSheetState extends State<DiagnoseSheet> {
  List<DiagStep> _steps = [];
  String? _verdict;
  bool _running = true;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _verdict = null;
      _steps = [];
    });
    try {
      final r = await runDiagnosis(widget.host, onProgress: (s) {
        if (mounted) setState(() => _steps = s);
      });
      if (!mounted) return;
      setState(() {
        _steps = r.steps;
        _verdict = r.verdict;
        _running = false;
      });
    } catch (e, s) {
      logErr(e, s);
      if (mounted) {
        setState(() {
          _verdict = 'Diagnosa gagal dijalankan: $e';
          _running = false;
        });
      }
    }
  }

  String _text() {
    final b = StringBuffer('Diagnosa ${widget.host}\n');
    for (final s in _steps) {
      b.writeln('- ${s.label}: ${s.ok == null ? '' : (s.ok! ? 'OK' : 'GAGAL')} ${s.detail}');
    }
    if (_verdict != null) b.writeln('Kesimpulan: $_verdict');
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Diagnosa koneksi', style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(widget.host,
                style: tt.bodyMedium?.copyWith(fontFamily: 'monospace', color: cs.onSurfaceVariant)),
            const SizedBox(height: 14),
            for (final s in _steps)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      s.ok == null
                          ? Icons.remove_circle_outline_rounded
                          : (s.ok! ? Icons.check_circle_rounded : Icons.cancel_rounded),
                      size: 20,
                      color: s.ok == null ? cs.onSurfaceVariant : (s.ok! ? Colors.green : cs.error),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.label, style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                          Text(s.detail,
                              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            if (_running)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
                    SizedBox(width: 12),
                    Text('Memeriksa…'),
                  ],
                ),
              ),
            if (_verdict != null) ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(_verdict!, style: tt.bodyMedium?.copyWith(height: 1.45)),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _run,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Ulangi'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _text()));
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(const SnackBar(content: Text('Hasil disalin')));
                      },
                      icon: const Icon(Icons.copy_rounded),
                      label: const Text('Salin hasil'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
