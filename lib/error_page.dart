// Halaman error saat situs tidak bisa dibuka (DNS, koneksi diputus, timeout,
// sertifikat, tanpa internet, dll.). Menjelaskan kemungkinan penyebabnya
// tanpa menuduh, dan memberi aksi yang berguna.
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'diagnose.dart';
import 'secure_dns.dart';
import 'store.dart';

enum NetErrorKind {
  offline,
  dns,
  refused,
  reset,
  timeout,
  unreachable,
  ssl,
  redirect,
  scheme,
  proxy,
  blocked,
  unknown,
}

class NetError {
  final NetErrorKind kind;
  final String code; // contoh: ERR_NAME_NOT_RESOLVED (boleh kosong)
  const NetError(this.kind, this.code);
}

/// Mengelompokkan teks error WebView (mis. "net::ERR_NAME_NOT_RESOLVED").
NetError classifyNetError(String description) {
  final d = description.toUpperCase();
  final code = RegExp(r'ERR_[A-Z0-9_]+').firstMatch(d)?.group(0) ?? '';
  final c = code.isEmpty ? d : code;
  NetErrorKind k;
  if (c.contains('NAME_NOT_RESOLVED') || c.contains('NAME_RESOLUTION')) {
    k = NetErrorKind.dns;
  } else if (c.contains('INTERNET_DISCONNECTED') || c.contains('NETWORK_CHANGED')) {
    k = NetErrorKind.offline;
  } else if (c.contains('ADDRESS_UNREACHABLE') || c.contains('NETWORK_ACCESS_DENIED')) {
    k = NetErrorKind.unreachable;
  } else if (c.contains('CONNECTION_REFUSED')) {
    k = NetErrorKind.refused;
  } else if (c.contains('CONNECTION_RESET') ||
      c.contains('CONNECTION_CLOSED') ||
      c.contains('CONNECTION_ABORTED') ||
      c.contains('EMPTY_RESPONSE')) {
    k = NetErrorKind.reset;
  } else if (c.contains('TIMED_OUT') || c.contains('TIMEOUT')) {
    k = NetErrorKind.timeout;
  } else if (c.contains('SSL') || c.contains('CERT')) {
    k = NetErrorKind.ssl;
  } else if (c.contains('TOO_MANY_REDIRECTS')) {
    k = NetErrorKind.redirect;
  } else if (c.contains('UNKNOWN_URL_SCHEME')) {
    k = NetErrorKind.scheme;
  } else if (c.contains('PROXY')) {
    k = NetErrorKind.proxy;
  } else if (c.contains('BLOCKED_BY')) {
    k = NetErrorKind.blocked;
  } else {
    k = NetErrorKind.unknown;
  }
  return NetError(k, code);
}

class _Info {
  final IconData icon;
  final String title;
  final String body;
  final List<String> tips;
  const _Info(this.icon, this.title, this.body, this.tips);
}

_Info _infoFor(NetErrorKind k, String host) {
  switch (k) {
    case NetErrorKind.offline:
      return const _Info(
        Icons.wifi_off_rounded,
        'Tidak ada koneksi internet',
        'Perangkatmu sedang tidak terhubung ke internet.',
        [
          'Pastikan Wi-Fi atau data seluler aktif.',
          'Matikan lalu nyalakan mode pesawat.',
          'Coba lagi setelah sinyal membaik.',
        ],
      );
    case NetErrorKind.dns:
      return _Info(
        Icons.search_off_rounded,
        'Alamat situs tidak ditemukan',
        'Nama "$host" tidak bisa diterjemahkan menjadi alamat server. '
            'Biasanya karena salah ketik, situsnya sudah tidak ada, atau DNS jaringanmu tidak mau menjawab.',
        const [
          'Periksa ejaan alamatnya.',
          'Coba di jaringan lain (Wi-Fi atau data seluler) untuk membandingkan.',
          'Coba lagi beberapa menit lagi.',
        ],
      );
    case NetErrorKind.refused:
      return const _Info(
        Icons.block_rounded,
        'Server menolak koneksi',
        'Server situs ini menolak sambungan. Bisa jadi server sedang mati atau tidak menerima koneksi dari jaringanmu.',
        [
          'Coba lagi nanti.',
          'Coba di jaringan lain untuk membandingkan.',
        ],
      );
    case NetErrorKind.reset:
      return const _Info(
        Icons.link_off_rounded,
        'Koneksi diputus',
        'Koneksi terputus sebelum halaman selesai dimuat. Penyebabnya bisa server situs yang bermasalah, '
            'atau jaringan (penyedia internet, kantor, sekolah) yang membatasi akses ke situs tertentu.',
        [
          'Muat ulang satu kali lagi.',
          'Coba di jaringan lain untuk memastikan masalahnya di jaringan atau di situs.',
        ],
      );
    case NetErrorKind.timeout:
      return const _Info(
        Icons.timer_off_outlined,
        'Situs terlalu lama merespons',
        'Server tidak menjawab dalam waktu yang wajar. Koneksimu mungkin lambat, atau situs sedang sibuk.',
        [
          'Periksa kekuatan sinyal.',
          'Coba lagi beberapa saat lagi.',
        ],
      );
    case NetErrorKind.unreachable:
      return const _Info(
        Icons.public_off_rounded,
        'Server tidak dapat dijangkau',
        'Tidak ada jalur jaringan menuju server situs ini dari koneksimu saat ini.',
        [
          'Periksa koneksi internet.',
          'Coba di jaringan lain.',
        ],
      );
    case NetErrorKind.ssl:
      return const _Info(
        Icons.gpp_maybe_outlined,
        'Koneksi aman gagal dibuat',
        'Sertifikat keamanan situs bermasalah, atau pengaturan tanggal dan jam perangkat salah.',
        [
          'Pastikan tanggal dan jam perangkat sudah benar.',
          'Jangan memasukkan kata sandi di situs yang sertifikatnya bermasalah.',
        ],
      );
    case NetErrorKind.redirect:
      return const _Info(
        Icons.loop_rounded,
        'Terlalu banyak pengalihan',
        'Situs terus mengalihkanmu berputar-putar. Cookie yang rusak sering jadi penyebabnya.',
        [
          'Hapus cookie lewat Pengaturan, lalu coba lagi.',
        ],
      );
    case NetErrorKind.scheme:
      return const _Info(
        Icons.link_off_rounded,
        'Jenis tautan tidak didukung',
        'Tautan ini memakai protokol yang tidak bisa dibuka langsung oleh browser.',
        [
          'Buka tautannya lewat aplikasi yang sesuai.',
        ],
      );
    case NetErrorKind.proxy:
      return const _Info(
        Icons.dns_outlined,
        'Masalah pada proxy',
        'Pengaturan proxy atau VPN di perangkatmu tidak bisa dipakai untuk membuka situs ini.',
        [
          'Periksa pengaturan proxy/VPN, atau matikan sementara.',
        ],
      );
    case NetErrorKind.blocked:
      return const _Info(
        Icons.gpp_bad_outlined,
        'Akses diblokir',
        'Permintaan ke situs ini diblokir oleh kebijakan di perangkat atau jaringanmu.',
        [
          'Periksa pengaturan blokir iklan atau kebijakan perangkat.',
        ],
      );
    case NetErrorKind.unknown:
      return const _Info(
        Icons.cloud_off_rounded,
        'Halaman tidak dapat dimuat',
        'Terjadi masalah saat membuka halaman ini.',
        [
          'Periksa koneksi internet dan alamat situs.',
          'Coba lagi beberapa saat lagi.',
        ],
      );
  }
}

class ErrorPage extends StatefulWidget {
  final String url;
  final String description;
  final VoidCallback onRetry;
  final VoidCallback onHome;
  final ValueChanged<String> onSearch;
  final VoidCallback? onRetrySecureDns;

  const ErrorPage({
    super.key,
    required this.url,
    required this.description,
    required this.onRetry,
    required this.onHome,
    required this.onSearch,
    this.onRetrySecureDns,
  });

  @override
  State<ErrorPage> createState() => _ErrorPageState();
}

class _ErrorPageState extends State<ErrorPage> {
  bool? _online; // null = sedang memeriksa

  @override
  void initState() {
    super.initState();
    _probe();
  }

  /// Cek cepat apakah internet perangkat hidup (pencarian DNS situs besar).
  Future<void> _probe() async {
    bool ok;
    try {
      final r = await InternetAddress.lookup('www.google.com').timeout(const Duration(seconds: 3));
      ok = r.isNotEmpty;
    } catch (_) {
      ok = false;
    }
    if (mounted) setState(() => _online = ok);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final err = classifyNetError(widget.description);
    final host = hostOf(widget.url).isEmpty ? widget.url : hostOf(widget.url);

    // Kalau internet perangkat mati, itu penyebab utamanya apa pun kodenya.
    final kind = (_online == false && err.kind != NetErrorKind.ssl) ? NetErrorKind.offline : err.kind;
    final info = _infoFor(kind, host);
    final siteSpecific = _online == true &&
        (kind == NetErrorKind.dns ||
            kind == NetErrorKind.reset ||
            kind == NetErrorKind.timeout ||
            kind == NetErrorKind.refused ||
            kind == NetErrorKind.unreachable);

    final warm = kind == NetErrorKind.ssl || kind == NetErrorKind.blocked;
    final tint = warm ? cs.errorContainer : cs.secondaryContainer;
    final onTint = warm ? cs.onErrorContainer : cs.onSecondaryContainer;

    return Container(
      color: cs.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
                    child: Icon(info.icon, size: 40, color: onTint),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    info.title,
                    textAlign: TextAlign.center,
                    style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -.3),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.bodyMedium?.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    info.body,
                    textAlign: TextAlign.center,
                    style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.45),
                  ),
                  if (siteSpecific) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.info_outline_rounded, size: 18, color: cs.primary),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Internetmu aktif dan situs lain bisa dijangkau, jadi masalahnya khusus untuk situs ini '
                              '(server bermasalah atau akses dibatasi di jaringan ini).',
                              style: tt.bodySmall?.copyWith(height: 1.4),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Yang bisa dicoba',
                        style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(height: 8),
                  for (final t in info.tips)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(Icons.check_circle_outline_rounded,
                                size: 16, color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(width: 10),
                          Expanded(child: Text(t, style: tt.bodyMedium?.copyWith(height: 1.35))),
                        ],
                      ),
                    ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: widget.onRetry,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Coba lagi'),
                    ),
                  ),
                  if (siteSpecific &&
                      !SecureDns.active &&
                      widget.onRetrySecureDns != null &&
                      (kind == NetErrorKind.dns || kind == NetErrorKind.reset ||
                          kind == NetErrorKind.unreachable)) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: widget.onRetrySecureDns,
                        icon: const Icon(Icons.dns_outlined),
                        label: const Text('Coba dengan DNS aman'),
                      ),
                    ),
                  ],
                  if (siteSpecific && SecureDns.active) ...[
                    const SizedBox(height: 10),
                    Text(
                      'DNS aman sudah aktif tetapi situs tetap gagal. Kemungkinan pembatasannya di tingkat '
                      'lain (bukan DNS), jadi pengaturan aplikasi tidak bisa mengatasinya.',
                      textAlign: TextAlign.center,
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.4),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: widget.onHome,
                          icon: const Icon(Icons.home_outlined),
                          label: const Text('Beranda'),
                        ),
                      ),
                      if (kind == NetErrorKind.dns || kind == NetErrorKind.unknown) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => widget.onSearch(host),
                            icon: const Icon(Icons.search_rounded),
                            label: const Text('Cari'),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (kind != NetErrorKind.offline && kind != NetErrorKind.scheme) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          showDragHandle: true,
                          builder: (_) => DiagnoseSheet(host: host),
                        ),
                        icon: const Icon(Icons.network_check_rounded),
                        label: const Text('Diagnosa koneksi'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: widget.url));
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(const SnackBar(content: Text('Alamat disalin')));
                    },
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Salin alamat'),
                  ),
                  Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text('Detail teknis',
                          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: SelectableText(
                            'Kode: ${err.code.isEmpty ? '-' : err.code}\n'
                            'Pesan: ${widget.description}\n'
                            'Alamat: ${widget.url}',
                            style: tt.bodySmall?.copyWith(fontFamily: 'monospace', height: 1.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
