// Tampilan fitur privasi & keamanan (v1.10). Logika ada di security_store.dart.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'adblock.dart';
import 'applock.dart';
import 'browser_tab.dart';
import 'security_store.dart';
import 'store.dart';
import 'password_tools.dart';
import 'privacy_stats.dart';
import 'ui.dart';
import 'widgets.dart';

// =====================================================================
// Banner kata sandi
// =====================================================================
class PwPending {
  final BrowserTab tab;
  final String host;
  final String user;
  final String pass;
  final DateTime at = DateTime.now();
  PwPending(this.tab, this.host, this.user, this.pass);
}

class PwSaveOffer {
  final PwPending p;
  final bool update;
  PwSaveOffer(this.p, {required this.update});
}

class PwFillOffer {
  final BrowserTab tab;
  final String host;
  final List<Cred> creds;
  PwFillOffer(this.tab, this.host, this.creds);
}

class SecBanner extends StatelessWidget {
  final IconData icon;
  final String text;
  final List<Widget> actions;
  final Color? color;
  const SecBanner({
    super.key,
    required this.icon,
    required this.text,
    required this.actions,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Material(
        color: color ?? cs.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 20, color: cs.onSecondaryContainer),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: cs.onSecondaryContainer, fontSize: 13.5)),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(spacing: 4, children: actions),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =====================================================================
// Halaman peringatan (situs berbahaya, sertifikat, HTTP)
// =====================================================================
class WarnView extends StatelessWidget {
  final SecWarn warn;
  final VoidCallback onLeave;
  final VoidCallback onProceed;
  const WarnView({super.key, required this.warn, required this.onLeave, required this.onProceed});

  @override
  Widget build(BuildContext context) {
    final danger = warn.kind != 'http';
    final bg = danger ? const Color(0xFF3A0D14) : const Color(0xFF3A2A0D);
    final accent = danger ? const Color(0xFFF0566A) : const Color(0xFFFFC15E);
    final proceed = warn.kind == 'http'
        ? 'Lanjutkan ke HTTP (tidak aman)'
        : (warn.kind == 'cert' ? 'Lanjutkan (tidak aman)' : 'Tetap buka (berisiko)');
    return Container(
      color: bg,
      width: double.infinity,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(danger ? Icons.gpp_bad_rounded : Icons.lock_open_rounded,
                    size: 76, color: accent),
                const SizedBox(height: 16),
                Text(warn.title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                Text(warn.detail,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 14.5, height: 1.4)),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(warn.url,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: Colors.white60, fontSize: 12.5, fontFamily: 'monospace')),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: Colors.white, foregroundColor: Colors.black87),
                    onPressed: onLeave,
                    icon: const Icon(Icons.arrow_back_rounded),
                    label: const Text('Kembali ke aman'),
                  ),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: onProceed,
                  child: Text(proceed, style: TextStyle(color: accent)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =====================================================================
// Dialog izin situs
// =====================================================================
Future<({bool allow, bool remember})?> askPermission(
  BuildContext context,
  String host,
  List<String> kinds, {
  required bool canRemember,
}) {
  String label(String k) => k == 'cam' ? 'kamera' : (k == 'mic' ? 'mikrofon' : 'lokasi');
  IconData icon(String k) =>
      k == 'cam' ? Icons.videocam_outlined : (k == 'mic' ? Icons.mic_none_rounded : Icons.place_outlined);
  var remember = false;
  return showDialog<({bool allow, bool remember})>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        icon: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [for (final k in kinds) Padding(padding: const EdgeInsets.all(4), child: Icon(icon(k)))],
        ),
        title: Text('$host ingin memakai ${kinds.map(label).join(' dan ')}'),
        content: canRemember
            ? CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: remember,
                onChanged: (v) => set(() => remember = v ?? false),
                title: const Text('Ingat pilihanku untuk situs ini'),
              )
            : const Text('Tab privat: pilihan tidak disimpan.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, (allow: false, remember: remember)),
            child: const Text('Blokir'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, (allow: true, remember: remember)),
            child: const Text('Izinkan'),
          ),
        ],
      ),
    ),
  );
}

// =====================================================================
// Info situs (ikon gembok): koneksi, pelacak, izin, tampilan per situs
// =====================================================================
Future<void> showSiteInfo(
  BuildContext context,
  BrowserTab t, {
  required VoidCallback onChanged,
}) {
  final host = hostOf(t.url);
  final secure = t.url.startsWith('https://');
  var cfg = SitePrefs.get(host);
  final certFuture = secure ? t.certInfo() : Future<Map<String, String>?>.value(null);

  void commit(StateSetter set, VoidCallback change) {
    set(change);
    SitePrefs.save(host, cfg);
    t.applySitePrefs();
    onChanged();
  }

  Widget seg3(StateSetter set, String title, IconData icon, int value, ValueChanged<int> on) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      trailing: SegmentedButton<int>(
        showSelectedIcon: false,
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        segments: const [
          ButtonSegment(value: 0, label: Text('Tanya')),
          ButtonSegment(value: 1, label: Text('Izin')),
          ButtonSegment(value: 2, label: Text('Blokir')),
        ],
        selected: {value},
        onSelectionChanged: (s) => commit(set, () => on(s.first)),
      ),
    );
  }

  Widget segFollow(StateSetter set, String title, IconData icon, int? value, ValueChanged<int?> on) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      trailing: SegmentedButton<int>(
        showSelectedIcon: false,
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        segments: const [
          ButtonSegment(value: -1, label: Text('Ikuti')),
          ButtonSegment(value: 0, label: Text('Mati')),
          ButtonSegment(value: 1, label: Text('Hidup')),
        ],
        selected: {value ?? -1},
        onSelectionChanged: (s) => commit(set, () => on(s.first == -1 ? null : s.first)),
      ),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final cs = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .88),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Favicon(url: t.url, iconUrl: t.favicon, iconBytes: t.iconBytes, size: 30),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(host,
                                style: Theme.of(ctx)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w800)),
                            Row(
                              children: [
                                Icon(secure ? Icons.lock_rounded : Icons.warning_amber_rounded,
                                    size: 15, color: secure ? cs.primary : Colors.orange),
                                const SizedBox(width: 4),
                                Text(secure ? 'Koneksi aman (HTTPS)' : 'Koneksi tidak aman (HTTP)',
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: secure ? cs.onSurfaceVariant : Colors.orange)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  FutureBuilder<Map<String, String>?>(
                    future: certFuture,
                    builder: (_, s) {
                      final c = s.data;
                      if (c == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('Sertifikat oleh ${c['issuer']} • berlaku sampai ${c['until']}',
                            style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                      );
                    },
                  ),
                  const SizedBox(height: 14),

                  // ---- Pelacak ----
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.shield_outlined),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                t.trackers == 0
                                    ? 'Tidak ada pelacak/iklan terdeteksi di halaman ini'
                                    : (Store.adBlock
                                        ? '${t.trackers} domain pelacak/iklan diblokir di halaman ini'
                                        : '${t.trackers} domain pelacak/iklan terdeteksi (belum diblokir)'),
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                        if (t.trackers > 0)
                          ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            title: const Text('Lihat daftar domain', style: TextStyle(fontSize: 13)),
                            children: [
                              for (final h in t.trackerHosts)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2),
                                    child: Text(h, style: const TextStyle(fontSize: 12.5)),
                                  ),
                                ),
                            ],
                          ),
                        if (!Store.adBlock && t.trackers > 0)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () async {
                                Store.setAdBlock(true);
                                await AdBlock.ensureLists();
                                if (ctx.mounted) Navigator.pop(ctx);
                                t.reloadPage();
                                onChanged();
                              },
                              child: const Text('Aktifkan blokir iklan'),
                            ),
                          ),
                        if (SecPrefs.trackerTotal > 0)
                          Text('Total diblokir sejak dipasang: ${SecPrefs.trackerTotal}',
                              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // ---- Izin ----
                  Text('Izin situs',
                      style: Theme.of(ctx)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  seg3(set, 'Kamera', Icons.videocam_outlined, cfg.cam, (v) => cfg.cam = v),
                  seg3(set, 'Mikrofon', Icons.mic_none_rounded, cfg.mic, (v) => cfg.mic = v),
                  seg3(set, 'Lokasi', Icons.place_outlined, cfg.loc, (v) => cfg.loc = v),
                  const SizedBox(height: 8),

                  // ---- Tampilan per situs ----
                  Text('Tampilan situs ini',
                      style: Theme.of(ctx)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  segFollow(set, 'Web gelap', Icons.contrast, cfg.dark, (v) => cfg.dark = v),
                  segFollow(set, 'Mode desktop', Icons.desktop_windows_outlined, cfg.desktop,
                      (v) => cfg.desktop = v),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.format_size_rounded),
                    title: Text(cfg.text == null ? 'Ukuran teks (ikuti default)' : 'Ukuran teks ${cfg.text}%'),
                    subtitle: Slider(
                      min: 50,
                      max: 200,
                      divisions: 15,
                      value: (cfg.text ?? Store.textSize).toDouble().clamp(50, 200).toDouble(),
                      onChanged: (v) => set(() => cfg.text = v.round()),
                      onChangeEnd: (v) => commit(set, () => cfg.text = v.round()),
                    ),
                    trailing: cfg.text == null
                        ? null
                        : IconButton(
                            tooltip: 'Ikuti default',
                            icon: const Icon(Icons.restart_alt_rounded),
                            onPressed: () => commit(set, () => cfg.text = null),
                          ),
                  ),
                  const Divider(height: 24),

                  // ---- Tindakan ----
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.cookie_outlined),
                    title: const Text('Hapus cookie & data situs ini'),
                    subtitle: const Text('Kamu akan keluar (logout) dari situs ini'),
                    onTap: () async {
                      final ok = await confirm(ctx,
                          title: 'Hapus data $host?',
                          message: 'Cookie, localStorage, dan sessionStorage situs ini dihapus.',
                          confirmText: 'Hapus',
                          destructive: true);
                      if (!ok) return;
                      await t.clearSiteData();
                      if (ctx.mounted) Navigator.pop(ctx);
                      t.reloadPage();
                    },
                  ),
                  if (!cfg.isDefault)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.restart_alt_rounded),
                      title: const Text('Atur ulang pengaturan situs ini'),
                      onTap: () {
                        cfg = SiteCfg();
                        commit(set, () {});
                      },
                    ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

// =====================================================================
// Halaman kata sandi tersimpan
// =====================================================================
class PasswordsPage extends StatefulWidget {
  const PasswordsPage({super.key});
  @override
  State<PasswordsPage> createState() => _PasswordsPageState();
}

class _PasswordsPageState extends State<PasswordsPage> {
  List<Cred> _all = [];
  bool _ready = false;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    final ok = await PasswordStore.unlock('Buka kata sandi tersimpan');
    if (!ok) {
      if (mounted) Navigator.pop(context);
      return;
    }
    await _reload();
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _reload() async {
    _all = await PasswordStore.all();
    if (mounted) setState(() {});
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 2)));
  }

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    _snack('$what disalin');
    // Bersihkan clipboard setelah 30 detik kalau isinya masih sama.
    Timer(const Duration(seconds: 30), () async {
      final d = await Clipboard.getData('text/plain');
      if (d?.text == text) Clipboard.setData(const ClipboardData(text: ''));
    });
  }

  Future<void> _menu(String v) async {
    if (v == 'audit') {
      final c = await Navigator.push<Cred>(
          context, MaterialPageRoute(builder: (_) => PasswordAuditPage(all: _all)));
      if (c != null && mounted) _edit(c);
    } else if (v == 'export') {
      await PasswordTools.exportCsv(context);
    } else if (v == 'import') {
      final msg = await PasswordTools.importDialog(context);
      await _reload();
      if (msg != null) _snack(msg);
    }
  }

  Future<void> _edit([Cred? c]) async {
    final host = TextEditingController(text: c?.host ?? '');
    final user = TextEditingController(text: c?.user ?? '');
    final pass = TextEditingController(text: c?.pass ?? '');
    var hide = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(c == null ? 'Tambah kata sandi' : 'Ubah kata sandi'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: host,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Situs (mis. github.com)'),
              ),
              TextField(
                controller: user,
                decoration: const InputDecoration(labelText: 'Nama pengguna / email'),
              ),
              TextField(
                controller: pass,
                obscureText: hide,
                decoration: InputDecoration(
                  labelText: 'Kata sandi',
                  suffixIcon: IconButton(
                    icon: Icon(hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => set(() => hide = !hide),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Simpan')),
          ],
        ),
      ),
    );
    final h0 = host.text.trim();
    final u = user.text.trim();
    final p = pass.text;
    host.dispose();
    user.dispose();
    pass.dispose();
    if (ok != true || h0.isEmpty || p.isEmpty) return;
    final h = hostOf(h0.contains('://') ? h0 : 'https://$h0');
    if (h.isEmpty) {
      _snack('Alamat situs tidak valid');
      return;
    }
    final saved = c == null
        ? await PasswordStore.save(h, u, p)
        : await PasswordStore.replace(c, h, u, p);
    _snack(saved ? 'Tersimpan' : 'Penyimpanan aman tidak tersedia');
    await _reload();
  }

  Future<void> _detail(Cred c) async {
    var show = false;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Favicon(url: 'https://${c.host}', size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(c.host,
                          style: Theme.of(ctx)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800))),
                ]),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(c.user.isEmpty ? '(tanpa nama pengguna)' : c.user),
                  subtitle: const Text('Nama pengguna'),
                  trailing: IconButton(
                    icon: const Icon(Icons.copy_rounded),
                    onPressed: c.user.isEmpty ? null : () => _copy(c.user, 'Nama pengguna'),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(show ? c.pass : '••••••••••'),
                  subtitle: const Text('Kata sandi'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(show ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                        onPressed: () => set(() => show = !show),
                      ),
                      IconButton(
                        icon: const Icon(Icons.copy_rounded),
                        onPressed: () => _copy(c.pass, 'Kata sandi'),
                      ),
                    ],
                  ),
                ),
                Row(
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Ubah'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _edit(c);
                      },
                    ),
                    TextButton.icon(
                      icon: Icon(Icons.delete_outline_rounded, color: Theme.of(ctx).colorScheme.error),
                      label: Text('Hapus', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                      onPressed: () async {
                        final ok = await confirm(ctx,
                            title: 'Hapus kata sandi ini?',
                            message: '${c.user.isEmpty ? '(tanpa nama)' : c.user} di ${c.host}',
                            confirmText: 'Hapus',
                            destructive: true);
                        if (!ok) return;
                        await PasswordStore.delete(c);
                        if (ctx.mounted) Navigator.pop(ctx);
                        _reload();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _all
        .where((c) => _q.isEmpty || c.host.contains(_q) || c.user.toLowerCase().contains(_q))
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kata sandi'),
        actions: [
          if (_ready)
            PopupMenuButton<String>(
              onSelected: _menu,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'audit', child: Text('Audit kata sandi')),
                PopupMenuItem(value: 'export', child: Text('Ekspor CSV')),
                PopupMenuItem(value: 'import', child: Text('Impor CSV')),
              ],
            ),
        ],
      ),
      floatingActionButton:
          _ready ? FloatingActionButton(onPressed: () => _edit(), child: const Icon(Icons.add_rounded)) : null,
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: TextField(
                    onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                    decoration: InputDecoration(
                      hintText: 'Cari situs atau nama pengguna',
                      prefixIcon: const Icon(Icons.search_rounded),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                      isDense: true,
                    ),
                  ),
                ),
                Expanded(
                  child: list.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Text(
                              _all.isEmpty
                                  ? 'Belum ada kata sandi tersimpan.\nSetelah login, Lanfa akan menawarkan untuk menyimpannya.'
                                  : 'Tidak ada hasil.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : ListView(
                          children: [
                            for (final c in list)
                              ListTile(
                                leading: Favicon(url: 'https://${c.host}', size: 28),
                                title: Text(c.host),
                                subtitle: Text(c.user.isEmpty ? '(tanpa nama pengguna)' : c.user),
                                onTap: () => _detail(c),
                              ),
                            if (PasswordStore.neverList.isNotEmpty)
                              ListTile(
                                leading: const Icon(Icons.block_rounded),
                                title: const Text('Situs "jangan simpan"'),
                                subtitle: Text('${PasswordStore.neverList.length} situs • ketuk untuk mengosongkan'),
                                onTap: () {
                                  PasswordStore.clearNever();
                                  setState(() {});
                                  _snack('Daftar dikosongkan');
                                },
                              ),
                            const SizedBox(height: 80),
                          ],
                        ),
                ),
              ],
            ),
    );
  }
}

// =====================================================================
// Pengaturan & izin per situs
// =====================================================================
class SiteSettingsPage extends StatefulWidget {
  const SiteSettingsPage({super.key});
  @override
  State<SiteSettingsPage> createState() => _SiteSettingsPageState();
}

class _SiteSettingsPageState extends State<SiteSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final list = SitePrefs.entries;
    return Scaffold(
      appBar: AppBar(title: const Text('Pengaturan & izin situs')),
      body: list.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Belum ada pengaturan khusus.\nKetuk ikon gembok di address bar untuk mengatur izin, tema, dan ukuran teks per situs.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              children: [
                for (final e in list)
                  ListTile(
                    leading: Favicon(url: 'https://${e.key}', size: 28),
                    title: Text(e.key),
                    subtitle: Text(e.value.summary),
                    trailing: IconButton(
                      tooltip: 'Atur ulang',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        final ok = await confirm(context,
                            title: 'Atur ulang ${e.key}?',
                            message: 'Izin dan pengaturan tampilan situs ini dikembalikan ke default.',
                            confirmText: 'Atur ulang',
                            destructive: true);
                        if (!ok) return;
                        SitePrefs.remove(e.key);
                        setState(() {});
                      },
                    ),
                  ),
              ],
            ),
    );
  }
}

// =====================================================================
// Bagian di halaman Pengaturan
// =====================================================================
class SecuritySettings {
  static List<Widget> tiles(BuildContext context, VoidCallback refresh) {
    return [
      SwitchListTile(
        secondary: const Icon(Icons.https_outlined),
        title: const Text('Mode HTTPS saja'),
        subtitle: const Text('Alamat http diubah ke https otomatis; kamu diperingatkan kalau situs tidak mendukungnya'),
        value: SecPrefs.httpsOnly,
        onChanged: (v) {
          SecPrefs.setHttpsOnly(v);
          refresh();
        },
      ),
      SwitchListTile(
        secondary: const Icon(Icons.gpp_maybe_outlined),
        title: const Text('Peringatan situs berbahaya'),
        subtitle: ValueListenableBuilder<bool>(
          valueListenable: SecGuard.busy,
          builder: (_, busy, __) => Text(busy
              ? 'Memperbarui daftar…'
              : (SecGuard.count == 0
                  ? 'Daftar belum diunduh'
                  : '${SecGuard.count} situs malware (URLhaus) • diperbarui ${_ago(SecGuard.updated)}')),
        ),
        value: SecPrefs.safeBrowse,
        onChanged: (v) {
          SecPrefs.setSafeBrowse(v);
          if (v) SecGuard.update();
          refresh();
        },
      ),
      ListTile(
        leading: const Icon(Icons.sync_rounded),
        title: const Text('Perbarui daftar situs berbahaya'),
        onTap: () async {
          final m = ScaffoldMessenger.of(context);
          final ok = await SecGuard.update();
          m.showSnackBar(SnackBar(
              content: Text(ok ? 'Daftar diperbarui (${SecGuard.count} situs)' : 'Gagal memperbarui daftar')));
          refresh();
        },
      ),
      SwitchListTile(
        secondary: const Icon(Icons.key_outlined),
        title: const Text('Tawarkan menyimpan kata sandi'),
        value: SecPrefs.offerSave,
        onChanged: (v) {
          SecPrefs.setOfferSave(v);
          refresh();
        },
      ),
      SwitchListTile(
        secondary: const Icon(Icons.fingerprint_rounded),
        title: const Text('Kunci kata sandi'),
        subtitle: const Text('Minta sidik jari, wajah, atau PIN sebelum mengisi / melihat kata sandi'),
        value: SecPrefs.pwLock,
        onChanged: (v) async {
          if (!v && SecPrefs.pwLock && await AppLock.supported()) {
            final ok = await AppLock.authenticate('Matikan kunci kata sandi');
            if (!ok) return;
          }
          SecPrefs.setPwLock(v);
          refresh();
        },
      ),
      ListTile(
        leading: const Icon(Icons.password_rounded),
        title: const Text('Kata sandi tersimpan'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => const PasswordsPage())),
      ),
      ListTile(
        leading: const Icon(Icons.tune_rounded),
        title: const Text('Pengaturan & izin situs'),
        subtitle: Text('${SitePrefs.entries.length} situs punya pengaturan khusus'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          await Navigator.push(
              context, MaterialPageRoute(builder: (_) => const SiteSettingsPage()));
          refresh();
        },
      ),
      ListTile(
        leading: const Icon(Icons.shield_outlined),
        title: Text('Pelacak & iklan diblokir: ${SecPrefs.trackerTotal}'),
        subtitle: const Text('Dihitung per domain saat blokir iklan aktif • ketuk untuk dasbor privasi'),
        onTap: () async {
          await Navigator.push(
              context, MaterialPageRoute(builder: (_) => const PrivacyDashboardPage()));
          refresh();
        },
      ),
    ];
  }

  static String _ago(DateTime? t) {
    if (t == null) return 'belum pernah';
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'baru saja';
    if (d.inHours < 1) return '${d.inMinutes} menit lalu';
    if (d.inDays < 1) return '${d.inHours} jam lalu';
    return '${d.inDays} hari lalu';
  }
}
