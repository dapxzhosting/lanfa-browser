import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'logo.dart';
import 'store.dart';
import 'extras.dart';
import 'extras_ui.dart';

/// Ikon situs (favicon): ikon dari halaman -> Google -> DuckDuckGo -> /favicon.ico -> huruf.
class Favicon extends StatelessWidget {
  final String url;
  final String? iconUrl;
  final Uint8List? iconBytes;
  final double size;
  const Favicon({super.key, required this.url, this.iconUrl, this.iconBytes, this.size = 28});

  Widget _net(List<String> urls, int i, Widget fallback) {
    if (i >= urls.length) return fallback;
    return Image.network(
      urls[i],
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => _net(urls, i + 1, fallback),
      loadingBuilder: (_, child, p) => p == null ? child : fallback,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final host = hostOf(url);
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(size * .3),
      ),
      child: Text(
        host.isEmpty ? '?' : host[0].toUpperCase(),
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: size * .45,
          color: cs.onPrimaryContainer,
        ),
      ),
    );
    if (host.isEmpty) return fallback;
    final urls = <String>[
      if (iconUrl != null && iconUrl!.isNotEmpty) iconUrl!,
      'https://www.google.com/s2/favicons?domain=$host&sz=64',
      'https://icons.duckduckgo.com/ip3/$host.ico',
      'https://$host/favicon.ico',
    ];
    final chain = _net(urls, 0, fallback);
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * .3),
      child: (iconBytes != null && iconBytes!.isNotEmpty)
          ? Image.memory(
              iconBytes!,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => chain,
            )
          : chain,
    );
  }
}

String _label(String host) {
  final parts = host.split('.');
  String s = host;
  if (parts.length >= 2) {
    const sld = {'co', 'com', 'or', 'go', 'ac', 'web', 'net', 'my'};
    s = (parts.length >= 3 && sld.contains(parts[parts.length - 2]))
        ? parts[parts.length - 3]
        : parts[parts.length - 2];
  }
  return s.isEmpty ? host : s[0].toUpperCase() + s.substring(1);
}

class HomeView extends StatefulWidget {
  final bool incognito;
  final ValueChanged<String> onOpen;
  final VoidCallback onSearchTap;
  const HomeView({
    super.key,
    required this.incognito,
    required this.onOpen,
    required this.onSearchTap,
  });

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  bool get incognito => widget.incognito;
  ValueChanged<String> get onOpen => widget.onOpen;
  VoidCallback get onSearchTap => widget.onSearchTap;

  static const _defaults = <(String, String)>[
    ('Google', 'https://www.google.com'),
    ('YouTube', 'https://m.youtube.com'),
    ('GitHub', 'https://github.com'),
    ('Wikipedia', 'https://id.wikipedia.org'),
    ('Tokopedia', 'https://www.tokopedia.com'),
    ('Detik', 'https://www.detik.com'),
    ('Claude', 'https://claude.ai'),
    ('WhatsApp', 'https://web.whatsapp.com'),
  ];

  Future<void> _addDial() async {
    final r = await showDialEditor(context);
    if (r == null) return;
    SpeedDial.add(r.name, r.url);
    if (mounted) setState(() {});
  }

  void _dialMenu((String, String) q, bool pinned) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Favicon(url: q.$2, size: 28),
              title: Text(q.$1, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(hostOf(q.$2)),
            ),
            if (!pinned)
              ListTile(
                leading: const Icon(Icons.push_pin_outlined),
                title: const Text('Sematkan ke pintasan'),
                onTap: () {
                  Navigator.pop(ctx);
                  SpeedDial.add(q.$1, q.$2);
                  setState(() {});
                },
              ),
            if (pinned) ...[
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Ubah'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final r = await showDialEditor(context, edit: DialItem(q.$1, q.$2));
                  if (r == null) return;
                  SpeedDial.update(q.$2, r.name, r.url);
                  if (mounted) setState(() {});
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('Hapus pintasan'),
                onTap: () {
                  Navigator.pop(ctx);
                  SpeedDial.remove(q.$2);
                  setState(() {});
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 11) return 'Selamat pagi';
    if (h < 15) return 'Selamat siang';
    if (h < 18) return 'Selamat sore';
    return 'Selamat malam';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    // Pintasan yang disematkan pengguna dulu, lalu situs sering dibuka & bawaan.
    final pinned = SpeedDial.items;
    final quick = <(String, String)>[
      for (final d in pinned) (d.name, d.url),
    ];
    final pinnedCount = quick.length;
    for (final s in Store.topSites(8)) {
      if (quick.length >= 8) break;
      if (!quick.any((q) => hostOf(q.$2) == s.host)) quick.add((_label(s.host), s.url));
    }
    for (final d in _defaults) {
      if (quick.length >= 8) break;
      if (!quick.any((q) => hostOf(q.$2) == hostOf(d.$2))) quick.add(d);
    }

    final marks = Store.bookmarks.take(5).toList();
    final seen = <String>{};
    final recent = <Entry>[];
    for (final e in Store.history) {
      if (seen.add(e.url)) recent.add(e);
      if (recent.length >= 4) break;
    }

    Widget title(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(t, style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        );

    Widget listCard(List<Entry> items) => Material(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final e in items)
                ListTile(
                  dense: true,
                  leading: Favicon(url: e.url, size: 30),
                  title: Text(e.title.isEmpty ? e.url : e.title,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(e.host, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => onOpen(e.url),
                ),
            ],
          ),
        );

    return Container(
      color: cs.surface,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
        children: [
          Row(
            children: [
              LanfaLogo(size: 54, incognito: incognito),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(incognito ? 'Mode privat' : _greeting(),
                        style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                    Text.rich(TextSpan(children: [
                      TextSpan(
                          text: 'Lanfa',
                          style: tt.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -.5)),
                      TextSpan(
                          text: ' Browser',
                          style: tt.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w400, color: cs.onSurfaceVariant)),
                    ])),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          InkWell(
            borderRadius: BorderRadius.circular(28),
            onTap: onSearchTap,
            child: Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(28),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, color: cs.onSurfaceVariant),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('Cari atau ketik alamat web',
                        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 15)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(Store.engineName,
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: cs.onPrimaryContainer)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 28),
          if (incognito)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF120C18),
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Kamu berada di tab privat',
                      style: TextStyle(
                          color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                  SizedBox(height: 8),
                  Text(
                    'Riwayat penelusuran dari tab ini tidak disimpan di Lanfa Browser. '
                    'Cookie situs dipakai bersama tab biasa selama tab privat terbuka. Setelah '
                    'tab privat terakhir ditutup, cookie yang dibuat sesi privat dihapus '
                    '(cookie pihak ketiga dan localStorage tidak). Aktivitasmu masih bisa '
                    'terlihat oleh situs, jaringan, atau penyedia internet.',
                    style: TextStyle(color: Colors.white70, height: 1.4),
                  ),
                ],
              ),
            )
          else ...[
            title('Akses cepat'),
            GridView.count(
              crossAxisCount: 4,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 14,
              crossAxisSpacing: 8,
              childAspectRatio: .82,
              children: [
                for (var qi = 0; qi < quick.length; qi++)
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => onOpen(quick[qi].$2),
                    onLongPress: () => _dialMenu(quick[qi], qi < pinnedCount),
                    child: Column(
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Favicon(url: quick[qi].$2, size: 30),
                        ),
                        const SizedBox(height: 6),
                        Text(quick[qi].$1,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  ),
                InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: _addDial,
                  child: Column(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Icon(Icons.add_rounded, color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 6),
                      const Text('Tambah', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
            if (marks.isNotEmpty) ...[
              const SizedBox(height: 26),
              title('Bookmark'),
              listCard(marks),
            ],
            if (recent.isNotEmpty) ...[
              const SizedBox(height: 26),
              title('Terakhir dibuka'),
              listCard(recent),
            ],
          ],
        ],
      ),
    );
  }
}

class ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const ErrorView({super.key, required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      color: cs.surface,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.cloud_off_rounded, size: 72, color: cs.onSurfaceVariant),
          const SizedBox(height: 16),
          Text('Halaman tidak dapat dimuat',
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(message,
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 4),
          Text('Periksa koneksi internet atau alamat situs.',
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Coba lagi'),
          ),
        ],
      ),
    );
  }
}
