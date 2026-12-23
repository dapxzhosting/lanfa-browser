import 'package:flutter/material.dart';
import 'adblock.dart';
import 'adblock_page.dart';
import 'applock.dart';
import 'download_settings_page.dart';
import 'downloader.dart';
import 'daily.dart';
import 'extras_ui.dart';
import 'onboarding.dart';
import 'security_ui.dart';
import 'store.dart';
import 'ui.dart';

class SettingsPage extends StatefulWidget {
  final Future<void> Function() onClearData;
  const SettingsPage({super.key, required this.onClearData});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _changed = false; // true kalau ada pengaturan web yang berubah -> halaman dimuat ulang

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _editHome() async {
    final ctl = TextEditingController(text: Store.homepage);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Halaman beranda'),
        content: TextField(
          controller: ctl,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
              hintText: 'https://contoh.com (kosong = beranda Lanfa)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('Simpan')),
        ],
      ),
    );
    if (r == null) return;
    setState(() {
      Store.setHomepage(r.isEmpty || r.contains('://') ? r : 'https://$r');
    });
  }

  Widget _section(String title, List<Widget> children) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Text(title,
                style: TextStyle(
                    color: cs.primary, fontWeight: FontWeight.w700, fontSize: 13)),
          ),
          Material(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: Column(children: children),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Pengaturan')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _section('Tampilan', [
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(
                          value: ThemeMode.system,
                          label: Text('Sistem'),
                          icon: Icon(Icons.brightness_auto)),
                      ButtonSegment(
                          value: ThemeMode.light,
                          label: Text('Terang'),
                          icon: Icon(Icons.light_mode_outlined)),
                      ButtonSegment(
                          value: ThemeMode.dark,
                          label: Text('Gelap'),
                          icon: Icon(Icons.dark_mode_outlined)),
                    ],
                    selected: {Store.themeMode.value},
                    onSelectionChanged: (s) {
                      setState(() {
                        Store.setThemeMode(s.first);
                      });
                    },
                  ),
                ),
              ),
              ListTile(
                title: Text('Ukuran teks web (${Store.textSize}%)'),
                subtitle: Slider(
                  value: Store.textSize.toDouble(),
                  min: 80,
                  max: 150,
                  divisions: 7,
                  label: '${Store.textSize}%',
                  onChanged: (v) {
                    setState(() {
                      Store.setTextSize(v.round());
                      _changed = true;
                    });
                  },
                ),
              ),
            ]),
            _section('Pencarian', [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final n in Store.engines.keys)
                      ChoiceChip(
                        label: Text(n),
                        selected: Store.engineName == n,
                        onSelected: (_) {
                          setState(() {
                            Store.setEngine(n);
                          });
                        },
                      ),
                  ],
                ),
              ),
            ]),
            _section('Penjelajahan', [
              SwitchListTile(
                secondary: const Icon(Icons.desktop_windows_outlined),
                title: const Text('Mode desktop untuk tab baru'),
                value: Store.desktopDefault,
                onChanged: (v) {
                  setState(() {
                    Store.setDesktopDefault(v);
                  });
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.contrast),
                title: const Text('Mode gelap untuk web'),
                subtitle: const Text('Membalik warna halaman (gambar tetap normal)'),
                value: Store.webDark,
                onChanged: (v) {
                  setState(() {
                    Store.setWebDark(v);
                    _changed = true;
                  });
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.shield_outlined),
                title: const Text('Blokir iklan dasar'),
                subtitle: const Text('Menyembunyikan iklan umum dan memblokir domain iklan'),
                value: Store.adBlock,
                onChanged: (v) {
                  setState(() {
                    Store.setAdBlock(v);
                    _changed = true;
                  });
                  if (v) AdBlock.ensureLists();
                },
              ),
              ListTile(
                leading: const Icon(Icons.filter_alt_outlined),
                title: const Text('Filter iklan'),
                subtitle: const Text('EasyList, ABPindo, EasyPrivacy, daftar kustom'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AdBlockPage()),
                  );
                  if (mounted) setState(() => _changed = true);
                },
              ),
            ]),
            _section('Unduhan', [
              ListTile(
                leading: const Icon(Icons.speed_rounded),
                title: const Text('Pengaturan unduhan'),
                subtitle: const Text('Koneksi, batas kecepatan, Wi-Fi saja, jadwal'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const DownloadSettingsPage()),
                  );
                  if (mounted) setState(() {});
                },
              ),
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: const Text('Folder unduhan'),
                subtitle: Text(Store.dlFolder.isEmpty ? 'Download (bawaan)' : Store.dlFolderName),
                trailing: Store.dlFolder.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Kembali ke Download',
                        icon: const Icon(Icons.restart_alt_rounded),
                        onPressed: () async {
                          await Store.setDlFolder('', '');
                          if (mounted) setState(() {});
                        },
                      ),
                onTap: () async {
                  final r = await Downloader.pickFolder();
                  if (r == null) return;
                  await Store.setDlFolder(r.uri, r.name);
                  if (mounted) setState(() {});
                },
              ),
            ]),
            _section('Beranda', [
              ListTile(
                leading: const Icon(Icons.home_outlined),
                title: const Text('Halaman beranda'),
                subtitle: Text(Store.homepage.isEmpty
                    ? 'Beranda Lanfa (default)'
                    : Store.homepage),
                onTap: _editHome,
              ),
            ]),
            _section('Privasi', [
              SwitchListTile(
                secondary: const Icon(Icons.fingerprint_rounded),
                title: const Text('Kunci tab privat'),
                subtitle: const Text('Minta sidik jari, wajah, atau PIN untuk membuka tab privat'),
                value: Store.lockPrivate,
                onChanged: (v) async {
                  if (!await AppLock.supported()) {
                    _snack('Atur kunci layar (PIN/pola/sidik jari) di Pengaturan Android dulu');
                    return;
                  }
                  final ok = await AppLock.authenticate(v
                      ? 'Konfirmasi untuk mengaktifkan kunci tab privat'
                      : 'Konfirmasi untuk mematikan kunci tab privat');
                  if (!ok || !mounted) return;
                  setState(() => Store.setLockPrivate(v));
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.screenshot_monitor_outlined),
                title: const Text('Blokir screenshot di tab privat'),
                subtitle: const Text('Juga menyembunyikan pratinjau di daftar aplikasi terbaru'),
                value: Store.blockShots,
                onChanged: (v) => setState(() => Store.setBlockShots(v)),
              ),
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('Hapus riwayat'),
                onTap: () async {
                  final ok = await confirm(context,
                      title: 'Hapus semua riwayat?',
                      message: 'Tindakan ini tidak bisa dibatalkan.',
                      confirmText: 'Hapus',
                      destructive: true);
                  if (!ok) return;
                  await Store.clearHistory();
                  _snack('Riwayat dihapus');
                },
              ),
              ListTile(
                leading: const Icon(Icons.bookmark_remove_outlined),
                title: const Text('Hapus semua bookmark'),
                onTap: () async {
                  final ok = await confirm(context,
                      title: 'Hapus semua bookmark?',
                      message: 'Tindakan ini tidak bisa dibatalkan.',
                      confirmText: 'Hapus',
                      destructive: true);
                  if (!ok) return;
                  await Store.clearBookmarks();
                  _snack('Bookmark dihapus');
                },
              ),
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text('Hapus cache & cookie'),
                onTap: () async {
                  final ok = await confirm(context,
                      title: 'Hapus cache & cookie?',
                      message: 'Kamu akan keluar (logout) dari situs yang sedang login.',
                      confirmText: 'Hapus',
                      destructive: true);
                  if (!ok) return;
                  await widget.onClearData();
                  _snack('Cache & cookie dibersihkan');
                },
              ),
            ]),
            _section('Browsing harian', DailySettings.tiles(() => setState(() {}))),
            _section('Keamanan & privasi', SecuritySettings.tiles(context, () => setState(() {}))),
            _section('Fitur tambahan', ExtraSettings.tiles(context, () => setState(() {}))),
            _section('Tentang', [
              ListTile(
                leading: const Icon(Icons.explore_outlined),
                title: const Text('Lihat panduan'),
                subtitle: const Text('Pengenalan singkat fitur utama'),
                onTap: () => Onboarding.show(context, replay: true),
              ),
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Lanfa Browser 1.0.0'),
                subtitle: Text('Flutter • Engine: Android WebView'),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
