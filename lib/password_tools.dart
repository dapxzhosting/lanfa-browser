import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'applock.dart';
import 'security_store.dart';
import 'store.dart';
import 'ui.dart';

class PwImportResult {
  int added = 0, updated = 0, same = 0, failed = 0, skipped = 0;
  String get summary {
    final p = <String>[
      if (added > 0) '$added ditambahkan',
      if (updated > 0) '$updated diperbarui',
      if (same > 0) '$same sudah ada',
      if (skipped > 0) '$skipped dilewati',
      if (failed > 0) '$failed gagal disimpan',
    ];
    return p.isEmpty ? 'Tidak ada data yang diimpor' : p.join(' • ');
  }
}

class PwAudit {
  final int total;
  final List<List<Cred>> reused;
  final List<Cred> weak;
  final List<Cred> old;
  PwAudit(this.total, this.reused, this.weak, this.old);

  int get flagged {
    final s = <Cred>{...weak, ...old, for (final g in reused) ...g};
    return s.length;
  }

  /// Persentase entri tanpa masalah.
  int get score => total == 0 ? 100 : ((total - flagged) * 100 ~/ total);
}

class PasswordTools {
  static const _common = <String>{
    '123456', '12345678', '123456789', '1234567890', '12345', '1234', '111111', '000000',
    '123123', 'password', 'password1', 'passw0rd', 'p@ssw0rd', 'qwerty', 'qwerty123',
    'abc123', 'admin', 'admin123', 'welcome', 'letmein', 'iloveyou', 'dragon', 'monkey',
    'sandi', 'rahasia', 'indonesia', 'bismillah',
  };

  // ---------- CSV ----------
  static String _q(String s) =>
      (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r'))
          ? '"${s.replaceAll('"', '""')}"'
          : s;

  static String toCsv(List<Cred> l) {
    final b = StringBuffer('name,url,username,password\n');
    for (final c in l) {
      b.writeln([c.host, 'https://${c.host}', c.user, c.pass].map(_q).join(','));
    }
    return b.toString();
  }

  static List<List<String>> _rows(String text) {
    final s = text.replaceFirst('\uFEFF', '');
    final rows = <List<String>>[];
    var row = <String>[];
    final f = StringBuffer();
    var q = false;
    var any = false;
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (q) {
        if (c == '"') {
          if (i + 1 < s.length && s[i + 1] == '"') {
            f.write('"');
            i++;
          } else {
            q = false;
          }
        } else {
          f.write(c);
        }
      } else if (c == '"') {
        q = true;
        any = true;
      } else if (c == ',') {
        row.add(f.toString());
        f.clear();
        any = true;
      } else if (c == '\n' || c == '\r') {
        if (c == '\r' && i + 1 < s.length && s[i + 1] == '\n') i++;
        if (any || f.isNotEmpty || row.isNotEmpty) {
          row.add(f.toString());
          rows.add(row);
        }
        row = <String>[];
        f.clear();
        any = false;
      } else {
        f.write(c);
        any = true;
      }
    }
    if (any || f.isNotEmpty || row.isNotEmpty) {
      row.add(f.toString());
      rows.add(row);
    }
    return rows;
  }

  static String _hostOfField(String v) {
    final t = v.trim();
    if (t.isEmpty) return '';
    final h = hostOf(t.contains('://') ? t : 'https://$t');
    return h.toLowerCase();
  }

  /// Mengenali format Chrome (name,url,username,password,note), Bitwarden
  /// (login_uri, login_username, login_password) dan format ekspor Lanfa.
  /// Melempar [FormatException] jika kolom tidak dikenali.
  static List<Cred> parseCsv(String text) {
    final rows = _rows(text);
    if (rows.length < 2) throw const FormatException('Data kosong atau tidak ada baris isi');
    final head = [for (final h in rows.first) h.trim().toLowerCase()];
    int col(List<String> names) {
      for (final n in names) {
        final i = head.indexOf(n);
        if (i >= 0) return i;
      }
      return -1;
    }

    final iUrl = col(['url', 'login_uri', 'origin', 'website', 'site', 'web site']);
    final iName = col(['name', 'title']);
    final iUser = col(['username', 'login_username', 'user', 'login', 'email', 'user name']);
    final iPass = col(['password', 'login_password', 'pass']);
    if (iPass < 0 || (iUrl < 0 && iName < 0)) {
      throw const FormatException('Kolom tidak dikenali. Butuh kolom url (atau name) dan password');
    }
    String at(List<String> r, int i) => (i >= 0 && i < r.length) ? r[i] : '';
    final out = <Cred>[];
    for (final r in rows.skip(1)) {
      final pass = at(r, iPass);
      var host = _hostOfField(at(r, iUrl));
      if (host.isEmpty) host = _hostOfField(at(r, iName));
      if (pass.isEmpty || host.isEmpty || !host.contains('.')) continue;
      out.add(Cred(host, at(r, iUser).trim(), pass));
    }
    return out;
  }

  static Future<PwImportResult> importCsv(String text) async {
    final creds = parseCsv(text);
    final res = PwImportResult();
    final rowsTotal = _rows(text).length - 1;
    res.skipped = rowsTotal - creds.length;
    for (final c in creds) {
      final r = await PasswordStore.compare(c.host, c.user, c.pass);
      if (r == PwCompare.same) {
        res.same++;
        continue;
      }
      if (await PasswordStore.save(c.host, c.user, c.pass)) {
        r == PwCompare.fresh ? res.added++ : res.updated++;
      } else {
        res.failed++;
      }
    }
    return res;
  }

  // ---------- Audit ----------
  static String? weakReason(Cred c) {
    final p = c.pass;
    if (p.length < 8) return 'Terlalu pendek (${p.length} karakter)';
    if (_common.contains(p.toLowerCase())) return 'Sandi yang sangat umum';
    if (c.user.isNotEmpty && p.toLowerCase() == c.user.toLowerCase()) return 'Sama dengan nama pengguna';
    if (p.split('').toSet().length == 1) return 'Satu karakter berulang';
    if (RegExp(r'^\d+$').hasMatch(p) && p.length < 12) return 'Hanya angka';
    return null;
  }

  static PwAudit audit(List<Cred> all) {
    final byPass = <String, List<Cred>>{};
    for (final c in all) {
      if (c.pass.isEmpty) continue;
      (byPass[c.pass] ??= <Cred>[]).add(c);
    }
    final reused = byPass.values.where((l) => l.length > 1).toList();
    final yearAgo = DateTime.now().subtract(const Duration(days: 365)).millisecondsSinceEpoch;
    return PwAudit(
      all.length,
      reused,
      all.where((c) => weakReason(c) != null).toList(),
      all.where((c) => c.time < yearAgo).toList(),
    );
  }

  // ---------- UI ----------
  static Future<void> exportCsv(BuildContext context) async {
    final ok = await confirm(
      context,
      title: 'Ekspor kata sandi?',
      message: 'File CSV berisi semua kata sandi dalam teks biasa (tidak terenkripsi). '
          'Hapus setelah dipakai dan jangan kirim ke tempat yang tidak kamu percayai.',
      confirmText: 'Ekspor',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    if (await AppLock.supported()) {
      if (!await AppLock.authenticate('Ekspor kata sandi')) return;
    }
    final all = await PasswordStore.all();
    if (all.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Belum ada kata sandi')));
      }
      return;
    }
    final dir = await getTemporaryDirectory();
    final d = DateTime.now();
    final stamp = '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    final f = File('${dir.path}/lanfa-sandi-$stamp.csv');
    await f.writeAsString(toCsv(all), flush: true);
    await Share.shareXFiles([XFile(f.path)], subject: 'Kata sandi Lanfa Browser');
    // Hapus salinan sementara setelah 2 menit.
    Future.delayed(const Duration(minutes: 2), () {
      try {
        f.deleteSync();
      } catch (_) {}
    });
  }

  /// Mengembalikan pesan hasil untuk ditampilkan, atau null jika dibatalkan.
  static Future<String?> importDialog(BuildContext context) async {
    final ctl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Impor dari CSV'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Buka berkas CSV (dari Chrome, Bitwarden, dll.) di pengelola berkas, '
                  'salin seluruh isinya, lalu tempel di sini. Kolom yang dikenali: url atau name, '
                  'username, password.'),
              const SizedBox(height: 12),
              TextField(
                controller: ctl,
                minLines: 3,
                maxLines: 6,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'name,url,username,password',
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: const Text('Tempel'),
                  onPressed: () async {
                    final d = await Clipboard.getData('text/plain');
                    ctl.text = d?.text ?? '';
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Impor')),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty) return null;
    try {
      final res = await importCsv(text);
      // Bersihkan clipboard jika masih berisi data yang baru ditempel.
      final d = await Clipboard.getData('text/plain');
      if (d?.text == text) await Clipboard.setData(const ClipboardData(text: ''));
      return res.summary;
    } on FormatException catch (e) {
      return 'Gagal impor: ${e.message}';
    }
  }
}

class PasswordAuditPage extends StatelessWidget {
  final List<Cred> all;
  const PasswordAuditPage({super.key, required this.all});

  Widget _head(ColorScheme cs, String t, int n) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text('$t ($n)', style: TextStyle(fontWeight: FontWeight.w600, color: cs.primary)),
      );

  Widget _tile(BuildContext context, Cred c, String why) => ListTile(
        dense: true,
        leading: const Icon(Icons.key_rounded),
        title: Text(c.host, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(c.user.isEmpty ? why : '${c.user} • $why', maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.pop(context, c),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final a = PasswordTools.audit(all);
    final good = a.score >= 80;
    return Scaffold(
      appBar: AppBar(title: const Text('Audit kata sandi')),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Text('${a.score}%',
                        style: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, color: good ? cs.primary : cs.error)),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        a.total == 0
                            ? 'Belum ada kata sandi untuk diperiksa.'
                            : '${a.total - a.flagged} dari ${a.total} entri tidak bermasalah. '
                                'Pemeriksaan dilakukan di perangkat; sandi tidak dikirim ke mana pun.',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (a.reused.isNotEmpty) _head(cs, 'Dipakai di lebih dari satu entri', a.reused.fold(0, (s, g) => s + g.length)),
          for (final g in a.reused)
            for (final c in g) _tile(context, c, 'Sandi sama dengan ${g.length - 1} entri lain'),
          if (a.weak.isNotEmpty) _head(cs, 'Lemah', a.weak.length),
          for (final c in a.weak) _tile(context, c, PasswordTools.weakReason(c) ?? 'Lemah'),
          if (a.old.isNotEmpty) _head(cs, 'Belum diganti lebih dari 1 tahun', a.old.length),
          for (final c in a.old) _tile(context, c, 'Terakhir diubah ${_ago(c.time)}'),
          if (a.total > 0 && a.flagged == 0)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Semua entri terlihat baik.'))),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  static String _ago(int ms) {
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms)).inDays;
    return d >= 365 ? '${d ~/ 365} tahun lalu' : '$d hari lalu';
  }
}
