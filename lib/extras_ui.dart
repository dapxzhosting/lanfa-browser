// Tampilan untuk fitur tambahan: tile pengaturan, halaman cadangan,
// editor pintasan beranda. Logikanya ada di extras.dart.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'extras.dart';
import 'error_log_page.dart';
import 'secure_dns.dart';
import 'store.dart';
import 'log.dart';

// =====================================================================
// Bagian di halaman Pengaturan
// =====================================================================
class ExtraSettings {
  static String _daysLabel(int d) => d <= 0 ? 'Mati' : '$d hari';

  static String _appLabel(String m) =>
      m == 'always' ? 'Selalu buka' : (m == 'off' ? 'Mati' : 'Tanya dulu');

  static Future<T?> _pick<T>(
    BuildContext context,
    String title,
    List<(T, String)> options,
    T current,
  ) {
    return showDialog<T>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: [
          for (final o in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, o.$1),
              child: Row(
                children: [
                  Icon(
                    o.$1 == current
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(o.$2)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static Future<void> _allowedDialog(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final l = PopupGuard.allowed.toList()..sort();
          return AlertDialog(
            title: const Text('Situs pop-up diizinkan'),
            content: SizedBox(
              width: double.maxFinite,
              child: l.isEmpty
                  ? const Text(
                      'Belum ada. Saat pop-up diblokir, buka menu lalu pilih "Izinkan pop-up" untuk situs itu.')
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final h in l)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(h),
                            trailing: IconButton(
                              tooltip: 'Hapus',
                              icon: const Icon(Icons.delete_outline_rounded),
                              onPressed: () {
                                PopupGuard.removeHost(h);
                                setD(() {});
                              },
                            ),
                          ),
                      ],
                    ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tutup')),
            ],
          );
        },
      ),
    );
  }

  static List<Widget> tiles(BuildContext context, VoidCallback refresh) {
    return [
      SwitchListTile(
        secondary: const Icon(Icons.block_rounded),
        title: const Text('Blokir pop-up'),
        subtitle: const Text('Jendela yang dibuka halaman tanpa ketukanmu akan diblokir'),
        value: ExtraPrefs.popupBlock,
        onChanged: (v) {
          ExtraPrefs.setPopupBlock(v);
          refresh();
        },
      ),
      ListTile(
        leading: const Icon(Icons.verified_user_outlined),
        title: const Text('Situs pop-up diizinkan'),
        subtitle: Text('${PopupGuard.allowed.length} situs'),
        onTap: () async {
          await _allowedDialog(context);
          refresh();
        },
      ),
      SwitchListTile(
        secondary: const Icon(Icons.cookie_outlined),
        title: const Text('Sembunyikan banner cookie'),
        subtitle: const Text('Hanya menyembunyikan; tidak menekan tombol setuju. Penuh di tab baru'),
        value: ExtraPrefs.cookieShield,
        onChanged: (v) {
          ExtraPrefs.setCookieShield(v);
          refresh();
        },
      ),
      SwitchListTile(
        secondary: const Icon(Icons.dns_outlined),
        title: const Text('DNS aman (DoH)'),
        subtitle: const Text(
            'Nama situs diterjemahkan lewat Cloudflare/Google terenkripsi, bukan DNS jaringan. '
            'Membantu bila DNS jaringan menolak situs; tidak membantu bila dibatasi di tingkat lain'),
        value: SecureDns.enabled,
        onChanged: (v) async {
          final ok = await SecureDns.setEnabled(v);
          if (!ok && context.mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(const SnackBar(
                  content: Text('DNS aman tidak bisa diaktifkan di perangkat ini')));
          }
          refresh();
        },
      ),
      ListTile(
        leading: const Icon(Icons.open_in_new_rounded),
        title: const Text('Buka tautan di aplikasi'),
        subtitle: const Text('YouTube, Instagram, TikTok, WhatsApp, dll. bila aplikasinya terpasang'),
        trailing: Text(_appLabel(ExtraPrefs.appLink)),
        onTap: () async {
          final r = await _pick<String>(
            context,
            'Buka tautan di aplikasi',
            const [
              ('ask', 'Tanya dulu'),
              ('always', 'Selalu buka di aplikasi'),
              ('off', 'Mati (tetap di browser)'),
            ],
            ExtraPrefs.appLink,
          );
          if (r == null) return;
          ExtraPrefs.setAppLink(r);
          refresh();
        },
      ),
      ListTile(
        leading: const Icon(Icons.auto_delete_outlined),
        title: const Text('Tutup tab tidak aktif otomatis'),
        subtitle: const Text('Dicek saat aplikasi dibuka; tab yang sedang aktif tidak ikut ditutup'),
        trailing: Text(_daysLabel(ExtraPrefs.autoCloseDays)),
        onTap: () async {
          final r = await _pick<int>(
            context,
            'Tutup tab yang tidak dibuka selama',
            const [
              (0, 'Mati'),
              (3, '3 hari'),
              (7, '7 hari'),
              (14, '14 hari'),
              (30, '30 hari'),
            ],
            ExtraPrefs.autoCloseDays,
          );
          if (r == null) return;
          ExtraPrefs.setAutoCloseDays(r);
          refresh();
        },
      ),
      ListTile(
        leading: const Icon(Icons.bug_report_outlined),
        title: const Text('Log error'),
        subtitle: Text('${recentLogs.length} catatan sejak aplikasi dibuka'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ErrorLogPage()),
          );
          refresh();
        },
      ),
      ListTile(
        leading: const Icon(Icons.backup_outlined),
        title: const Text('Cadangan & pemulihan'),
        subtitle: const Text('Bookmark, riwayat, dan pengaturan ke berkas'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const BackupPage()),
        ),
      ),
    ];
  }
}

// =====================================================================
// Editor pintasan beranda
// =====================================================================
Future<DialItem?> showDialEditor(BuildContext context, {DialItem? edit}) {
  final name = TextEditingController(text: edit?.name ?? '');
  final url = TextEditingController(text: edit?.url ?? '');
  return showDialog<DialItem>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(edit == null ? 'Tambah pintasan' : 'Ubah pintasan'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: url,
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: 'Alamat', hintText: 'contoh.com'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: name,
            decoration: const InputDecoration(labelText: 'Nama (opsional)'),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
        FilledButton(
          onPressed: () {
            final u = SpeedDial.normalize(url.text);
            if (u.isEmpty) return;
            Navigator.pop(ctx, DialItem(name.text.trim(), u));
          },
          child: const Text('Simpan'),
        ),
      ],
    ),
  );
}

// =====================================================================
// Cadangan & pemulihan
// =====================================================================
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool _bm = true;
  bool _hist = true;
  bool _prefs = true;

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  String _json() => Backup.build(bookmarks: _bm, history: _hist, settings: _prefs);

  bool get _any => _bm || _hist || _prefs;

  Future<void> _share() async {
    try {
      final dir = await getTemporaryDirectory();
      final d = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final f = File('${dir.path}/lanfa-backup-${d.year}${two(d.month)}${two(d.day)}.json');
      await f.writeAsString(_json());
      await Share.shareXFiles([XFile(f.path)], subject: 'Cadangan Lanfa Browser');
    } catch (e, s) {
      logErr(e, s);
      _snack('Gagal membuat berkas cadangan');
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _json()));
    _snack('Cadangan disalin ke papan klip. Simpan di tempat aman.');
  }

  Future<void> _import() async {
    final data = await Clipboard.getData('text/plain');
    final m = Backup.parse(data?.text ?? '');
    if (m == null) {
      _snack('Papan klip tidak berisi cadangan Lanfa Browser');
      return;
    }
    if (!mounted) return;
    final nb = Backup.countBookmarks(m);
    final nh = Backup.countHistory(m);
    final np = Backup.countPrefs(m);
    final pick = [nb > 0, nh > 0, np > 0];
    final r = await showDialog<List<bool>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          Widget row(int i, String t, int n) => CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('$t ($n)'),
                value: pick[i] && n > 0,
                onChanged: n == 0 ? null : (v) => setD(() => pick[i] = v ?? false),
              );
          return AlertDialog(
            title: const Text('Pulihkan cadangan?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Dibuat: ${m['created'] ?? '-'}',
                    style: Theme.of(ctx).textTheme.bodySmall),
                const SizedBox(height: 8),
                row(0, 'Bookmark', nb),
                row(1, 'Riwayat', nh),
                row(2, 'Pengaturan & situs', np),
                const SizedBox(height: 8),
                Text(
                  'Bookmark dan riwayat digabung dengan yang sudah ada. Pengaturan ditimpa.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, [
                  pick[0] && nb > 0,
                  pick[1] && nh > 0,
                  pick[2] && np > 0,
                ]),
                child: const Text('Pulihkan'),
              ),
            ],
          );
        },
      ),
    );
    if (r == null) return;
    try {
      final msg = await Backup.restore(m, bookmarks: r[0], history: r[1], settings: r[2]);
      _snack(r[2] ? '$msg. Mulai ulang aplikasi agar semua pengaturan aktif.' : msg);
    } catch (e, s) {
      logErr(e, s);
      _snack('Gagal memulihkan cadangan');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Cadangan & pemulihan')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Buat cadangan', style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Bookmark (${Store.bookmarks.length})'),
            value: _bm,
            onChanged: (v) => setState(() => _bm = v ?? false),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Riwayat (${Store.history.length})'),
            value: _hist,
            onChanged: (v) => setState(() => _hist = v ?? false),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Pengaturan & situs'),
            subtitle: const Text('Tema, mesin pencari, adblock, izin situs, pintasan, dll.'),
            value: _prefs,
            onChanged: (v) => setState(() => _prefs = v ?? false),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _any ? _share : null,
            icon: const Icon(Icons.ios_share_rounded),
            label: const Text('Bagikan sebagai berkas'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _any ? _copy : null,
            icon: const Icon(Icons.copy_rounded),
            label: const Text('Salin ke papan klip'),
          ),
          const SizedBox(height: 28),
          Text('Pulihkan', style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            'Buka berkas cadangan (.json) di aplikasi catatan atau penampil teks, salin seluruh isinya, lalu tempel di sini.',
            style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: _import,
            icon: const Icon(Icons.content_paste_rounded),
            label: const Text('Tempel dari papan klip'),
          ),
          const SizedBox(height: 28),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              'Kata sandi tersimpan, ekstensi, dan berkas unduhan tidak ikut dicadangkan '
              '(kata sandi disimpan terenkripsi di perangkat ini). '
              'Berkas cadangan tidak dienkripsi, jadi simpan di tempat yang aman.',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
