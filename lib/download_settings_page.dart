import 'package:flutter/material.dart';
import 'downloader.dart';
import 'store.dart';

/// Pengaturan khusus unduhan: kecepatan, jaringan, jadwal, penyimpanan.
class DownloadSettingsPage extends StatefulWidget {
  const DownloadSettingsPage({super.key});

  @override
  State<DownloadSettingsPage> createState() => _DownloadSettingsPageState();
}

class _DownloadSettingsPageState extends State<DownloadSettingsPage> {
  static const _limits = <(int, String)>[
    (0, 'Tanpa batas'),
    (512, '512 KB/dtk'),
    (1024, '1 MB/dtk'),
    (2048, '2 MB/dtk'),
    (5120, '5 MB/dtk'),
  ];

  Widget _section(String title, List<Widget> children) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Text(title, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700, fontSize: 13)),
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

  String _hm(int m) =>
      '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  Future<void> _pickTime(bool from) async {
    final cur = from ? Store.dlSchedFrom : Store.dlSchedTo;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60));
    if (t == null) return;
    final m = t.hour * 60 + t.minute;
    await Store.setDlSchedWindow(from ? m : Store.dlSchedFrom, from ? Store.dlSchedTo : m);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ms = Downloader.i.monthStats;
    return Scaffold(
      appBar: AppBar(title: const Text('Pengaturan unduhan')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _section('Kecepatan', [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Koneksi per unduhan', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                    'Lebih banyak koneksi = lebih cepat di server yang mendukung. '
                    'Jika sering gagal di situs tertentu, turunkan ke 4 atau 1.',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      emptySelectionAllowed: true,
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 1, label: Text('1')),
                        ButtonSegment(value: 4, label: Text('4')),
                        ButtonSegment(value: 8, label: Text('8')),
                        ButtonSegment(value: 16, label: Text('16')),
                      ],
                      selected: {Store.dlConn},
                      onSelectionChanged: (s) async {
                        if (s.isEmpty) return;
                        await Store.setDlConn(s.first);
                        if (mounted) setState(() {});
                      },
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                children: [
                  const Expanded(child: Text('Unduhan bersamaan', style: TextStyle(fontWeight: FontWeight.w600))),
                  Text('${Store.dlParallel}', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            Slider(
              min: 1,
              max: 5,
              divisions: 4,
              value: Store.dlParallel.toDouble(),
              label: '${Store.dlParallel}',
              onChanged: (v) async {
                await Store.setDlParallel(v.round());
                if (mounted) setState(() {});
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Batas kecepatan total', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('Sisakan jaringan untuk browsing saat mengunduh.',
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final l in _limits)
                        ChoiceChip(
                          label: Text(l.$2),
                          selected: Store.dlLimitKb == l.$1,
                          onSelected: (_) async {
                            await Store.setDlLimitKb(l.$1);
                            if (mounted) setState(() {});
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ]),
          _section('Jaringan & daya', [
            SwitchListTile(
              secondary: const Icon(Icons.wifi_rounded),
              title: const Text('Hanya lewat Wi-Fi'),
              subtitle: const Text('Unduhan menunggu saat memakai data seluler'),
              value: Store.dlWifiOnly,
              onChanged: (v) async {
                await Store.setDlWifiOnly(v);
                if (mounted) setState(() {});
              },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.battery_charging_full_rounded),
              title: const Text('Hanya saat mengisi daya'),
              subtitle: const Text('Cocok untuk file besar semalaman'),
              value: Store.dlChargingOnly,
              onChanged: (v) async {
                await Store.setDlChargingOnly(v);
                if (mounted) setState(() {});
              },
            ),
          ]),
          _section('Jadwal', [
            SwitchListTile(
              secondary: const Icon(Icons.schedule_rounded),
              title: const Text('Jadwalkan unduhan'),
              subtitle: const Text('Di luar jam ini unduhan menunggu. "Mulai sekarang" di kartu tetap bisa dipakai.'),
              value: Store.dlSchedule,
              onChanged: (v) async {
                await Store.setDlSchedule(v);
                if (mounted) setState(() {});
              },
            ),
            if (Store.dlSchedule) ...[
              ListTile(
                leading: const SizedBox(width: 24),
                title: const Text('Mulai'),
                trailing: Text(_hm(Store.dlSchedFrom), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
                onTap: () => _pickTime(true),
              ),
              ListTile(
                leading: const SizedBox(width: 24),
                title: const Text('Selesai'),
                trailing: Text(_hm(Store.dlSchedTo), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
                onTap: () => _pickTime(false),
              ),
            ],
          ]),
          _section('Penyimpanan & keamanan', [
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
            SwitchListTile(
              secondary: const Icon(Icons.verified_outlined),
              title: const Text('Hitung SHA-256 setelah selesai'),
              subtitle: const Text('Untuk mencocokkan dengan hash dari situs. Menambah waktu pada file besar.'),
              value: Store.dlHash,
              onChanged: (v) async {
                await Store.setDlHash(v);
                if (mounted) setState(() {});
              },
            ),
          ]),
          _section('Statistik', [
            ListTile(
              leading: const Icon(Icons.bar_chart_rounded),
              title: const Text('Bulan ini'),
              subtitle: Text('${ms.files} berkas • ${ms.bytes > 0 ? fmtBytes(ms.bytes) : '0 B'}'),
            ),
          ]),
        ],
      ),
    );
  }
}
