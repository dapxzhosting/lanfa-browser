import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' hide Favicon;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'adblock.dart';
import 'applock.dart';
import 'browser_tab.dart';
import 'chrome_ext.dart';
import 'daily.dart';
import 'daily_prefs.dart';
import 'security_store.dart';
import 'security_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'devtools.dart';
import 'downloader.dart';
import 'downloads.dart';
import 'ext_popup.dart';
import 'extensions.dart';
import 'extensions_page.dart';
import 'reader.dart';
import 'media_tools.dart';
import 'offline.dart';
import 'page_export.dart';
import 'reader_plus.dart';
import 'settings_page.dart';
import 'smart.dart';
import 'store.dart';
import 'ui.dart';
import 'widgets.dart';
import 'log.dart';
import 'extras.dart';
import 'error_page.dart';
import 'secure_dns.dart';
import 'onboarding.dart';
import 'private_session.dart';

const _incognitoBg = Color(0xFF120C18);
const _maxLiveTabs = 6;

class _Sug {
  final IconData icon;
  final String title;
  final String sub;
  final String target;
  final int? tab; // jika diisi: pindah ke tab ini, bukan membuka alamat
  const _Sug(this.icon, this.title, this.sub, this.target, [this.tab]);
}

class _Act {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool enabled;
  const _Act(this.icon, this.label, this.onTap, {this.active = false, this.enabled = true});
}

class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key});

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> with WidgetsBindingObserver {
  final List<BrowserTab> _tabs = [];
  int _current = 0;
  int _nextId = 1;
  final _addr = TextEditingController();
  final _addrFocus = FocusNode();
  final _findCtl = TextEditingController();
  bool _finding = false;
  bool _fullscreen = false;
  Timer? _tick;
  bool _pend = false;
  String _sig = '';

  // DevTools (menempel di bawah halaman)
  bool _devOpen = false;
  double _devH = 340;

  // Jendela mengambang ekstensi
  ChromeExt? _fExt;
  String _fPath = '';

  // Kunci tab privat & blokir screenshot
  bool _privOk = false; // kunci sudah dibuka sejak app terakhir ke latar belakang
  bool _authBusy = false;
  bool _secureOn = false;
  int _promptFor = -1; // id tab yang sudah diminta autentikasi

  BrowserTab get tab => _tabs[_current];

  bool get _locked => Store.lockPrivate && _tabs.isNotEmpty && tab.incognito && !_privOk;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_authBusy) {
      _privOk = false;
      _promptFor = -1;
    } else if (state == AppLifecycleState.resumed && mounted) {
      setState(() {});
    }
  }

  Future<void> _unlock() async {
    if (_authBusy) return;
    _authBusy = true;
    final ok = await AppLock.authenticate('Buka kunci tab privat');
    _authBusy = false;
    if (!mounted) return;
    if (ok) _privOk = true;
    setState(() {});
  }

  void _leavePrivate() {
    final i = _tabs.indexWhere((t) => !t.incognito);
    if (i >= 0) {
      _select(i);
    } else {
      _newTab();
    }
  }

  Widget _lockCover(ColorScheme cs) {
    return Positioned.fill(
      child: Container(
        color: _incognitoBg,
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline_rounded, size: 56, color: Colors.white70),
            const SizedBox(height: 14),
            const Text('Tab privat terkunci',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _unlock,
              icon: const Icon(Icons.fingerprint_rounded),
              label: const Text('Buka kunci'),
            ),
            TextButton(
              onPressed: _leavePrivate,
              child: const Text('Ke tab biasa', style: TextStyle(color: Colors.white70)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SecureDns.notice.addListener(_dnsNotice);
    _addr.addListener(() {
      if (_addrFocus.hasFocus && mounted) setState(() {});
    });
    _addrFocus.addListener(_onFocus);
    TabGroups.load();
    ClosedTabs.load();

    final saved = Store.savedTabs;
    if (saved.isEmpty) {
      _newTab();
    } else {
      for (final u in saved.take(10)) {
        _tabs.add(_mk(restore: u));
      }
      TabGroups.restoreAssignments(_tabs);
      _current = Store.savedIndex.clamp(0, _tabs.length - 1).toInt();
      final stale = TabMemory.restoreAndFindStale(_tabs, _current);
      if (stale.isNotEmpty) {
        final cur = _tabs[_current];
        for (final i in stale.reversed) {
          _tabs.removeAt(i);
        }
        _current = _tabs.indexOf(cur);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _snack('${stale.length} tab tidak aktif ditutup otomatis');
          _persist();
        });
      }
      tab.ensureLoaded();
      _syncAddr();
    }
    _schedulePurge(); // sisa sesi privat dari app yang mati mendadak
    // Panduan singkat saat app pertama kali dibuka.
    if (!Onboarding.seen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Onboarding.show(context);
      });
    }
  }

  void _dnsNotice() {
    final m = SecureDns.notice.value;
    if (m == null) return;
    SecureDns.notice.value = null;
    if (mounted) _snack(m);
  }

  @override
  void dispose() {
    SecureDns.notice.removeListener(_dnsNotice);
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _addr.dispose();
    _addrFocus.dispose();
    _findCtl.dispose();
    super.dispose();
  }

  BrowserTab _mk({String? url, String? restore, bool incognito = false, int? windowId}) {
    return BrowserTab(
      _nextId++,
      onChanged: _refresh,
      onMessage: _snack,
      onDownload: _download,
      onExternal: _confirmExternal,
      onLoaded: _onLoaded,
      onContextMenu: _onContext,
      onInspected: _onInspected,
      onPopup: _onPopup,
      onCloseRequest: _onCloseRequest,
      onPassword: _onPassword,
      onPermission: _onPermission,
      onGeo: _onGeo,
      incognito: incognito,
      windowId: windowId,
      initialUrl: url,
      restoreUrl: restore,
    );
  }

  // ---------- State helpers ----------
  void _onFocus() {
    if (_addrFocus.hasFocus) {
      _addr.text = tab.isHome ? '' : tab.url;
      _addr.selection = TextSelection(baseOffset: 0, extentOffset: _addr.text.length);
    } else {
      _syncAddr();
    }
    if (mounted) setState(() {});
  }

  String _pretty(String url) {
    if (url.startsWith('file:')) return 'Salinan offline (MHTML)';
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return url;
    return hostOf(url);
  }

  void _syncAddr() {
    if (_addrFocus.hasFocus || _tabs.isEmpty) return;
    _addr.text = tab.isHome ? '' : _pretty(tab.url);
  }

  void _refresh() {
    if (!mounted || _tabs.isEmpty) return;
    if (_tick?.isActive ?? false) {
      _pend = true;
      return;
    }
    _applyRefresh();
    _tick = Timer(const Duration(milliseconds: 100), () {
      if (_pend && mounted) {
        _pend = false;
        _applyRefresh();
      }
    });
  }

  void _applyRefresh() {
    setState(() {});
    _syncAddr();
    final sig = '${_tabs.map((t) => t.incognito ? '' : t.url).join('|')}#$_current';
    if (sig != _sig) {
      _sig = sig;
      _persist();
    }
  }

  /// Bersihkan cookie sesi privat setelah tab privat terakhir ditutup.
  void _schedulePurge() {
    if (!PrivateSession.pending || _tabs.any((t) => t.incognito)) return;
    Future.delayed(const Duration(milliseconds: 600), () {
      if (_tabs.any((t) => t.incognito)) return;
      PrivateSession.purge();
    });
  }

  void _persist() {
    _schedulePurge();
    final list = _tabs.where((t) => !t.incognito && t.windowId == null).toList();
    if (list.isEmpty) {
      Store.saveTabs([], 0);
      return;
    }
    var idx = list.indexOf(tab);
    if (idx < 0) idx = 0;
    Store.saveTabs(list.map((t) => t.isHome ? '' : t.url).toList(), idx);
    TabGroups.saveAssignments(list);
    TabMemory.save(list);
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 2)));
  }

  // ---------- Tab ----------
  void _newTab({String? url, bool incognito = false}) {
    final t = _mk(
      url: url ?? ((incognito || Store.homepage.isEmpty) ? null : Store.homepage),
      incognito: incognito,
    );
    if (_tabs.isNotEmpty) {
      tab.lastUsed = DateTime.now();
      tab.capture();
    }
    setState(() {
      _tabs.add(t);
      _current = _tabs.length - 1;
    });
    _syncAddr();
    _trimLive();
    _persist();
  }

  /// Dipanggil WebView saat halaman membuka popup (window.open / login Google).
  BrowserTab? _onPopup(int windowId, String? url, BrowserTab opener) {
    if (!mounted) return null;
    final t = _mk(windowId: windowId, incognito: opener.incognito);
    if (_tabs.isNotEmpty) tab.capture();
    setState(() {
      _tabs.add(t);
      _current = _tabs.length - 1;
    });
    _syncAddr();
    _trimLive();
    return t;
  }

  void _onCloseRequest(BrowserTab t) {
    if (!mounted) return;
    final i = _tabs.indexOf(t);
    if (i >= 0) _closeTab(i);
  }

  void _select(int i) {
    tab.lastUsed = DateTime.now(); // tab yang ditinggalkan = baru saja dipakai
    tab.capture();
    setState(() => _current = i);
    tab.ensureLoaded();
    _trimLive();
    _syncAddr();
    _persist();
  }

  /// Batasi jumlah WebView yang hidup: tab paling lama tidak dipakai dibuang.
  void _trimLive() {
    final live = _tabs.where((t) => t.started && !t.discarded && !t.isHome).toList();
    var n = live.length;
    if (n <= _maxLiveTabs) return;
    live.sort((a, b) => a.lastUsed.compareTo(b.lastUsed));
    for (final t in live) {
      if (n <= _maxLiveTabs) break;
      if (identical(t, tab)) continue;
      t.discard();
      if (t.discarded) n--;
    }
    if (mounted) setState(() {});
  }

  void _closeTab(int i, {bool undo = true}) {
    final closing = _tabs[i];
    final recorded = ClosedTabs.push(closing);
    if (recorded && undo) _undoSnack(closing.title);
    if (_tabs.length == 1) {
      _tabs.clear();
      _newTab();
      return;
    }
    setState(() {
      _tabs.removeAt(i);
      if (i < _current) {
        _current--;
      } else if (_current >= _tabs.length) {
        _current = _tabs.length - 1;
      }
    });
    tab.ensureLoaded();
    _syncAddr();
    _persist();
  }

  void _submit(String v) {
    _addrFocus.unfocus();
    tab.open(v);
  }

  // ---------- Browsing harian: tab ditutup, grup, gestur, suara/QR ----------
  // ---------- Privasi & keamanan ----------
  PwPending? _pwPend;
  PwSaveOffer? _saveOffer;
  PwFillOffer? _fillOffer;

  void _siteInfo() {
    if (tab.isHome) return;
    showSiteInfo(context, tab, onChanged: () {
      if (mounted) setState(() {});
    });
  }

  void _openPasswords() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const PasswordsPage()));
  }

  Widget _trackerChip(BrowserTab t, Color fg) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: _siteInfo,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shield_outlined, size: 17, color: Store.adBlock ? Colors.green : fg.withValues(alpha: .7)),
            const SizedBox(width: 2),
            Text('${t.trackers}', style: TextStyle(fontSize: 12, color: fg, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  void _onPassword(BrowserTab t, Map<String, dynamic> m) {
    if (!mounted) return;
    final type = m['t'];
    if (type == 'seen') {
      _offerFill(t);
      return;
    }
    if (type != 'save' || t.incognito || !SecPrefs.offerSave) return;
    // Host diambil dari URL tab (bukan dari kiriman halaman) supaya tidak bisa dipalsukan.
    final host = hostOf(t.url);
    if (host.isEmpty || !t.url.startsWith('https://')) return;
    final user = (m['u'] ?? '').toString();
    final pass = (m['p'] ?? '').toString();
    if (pass.isEmpty || pass.length > 256 || user.length > 256) return;
    _pwPend = PwPending(t, host, user, pass);
    Future.delayed(const Duration(milliseconds: 2500), () => _checkPending(t));
  }

  Future<void> _checkPending(BrowserTab t) async {
    final p = _pwPend;
    if (p == null || !identical(p.tab, t) || !mounted) return;
    if (DateTime.now().difference(p.at).inSeconds > 25) {
      _pwPend = null;
      return;
    }
    // Form login masih tampil = kemungkinan gagal / belum selesai: tunggu halaman berikutnya.
    if (await t.hasPasswordField()) return;
    if (!identical(_pwPend, p) || !mounted) return;
    _pwPend = null;
    if (hostOf(t.url).isEmpty || await PasswordStore.isNever(p.host)) return;
    final r = await PasswordStore.compare(p.host, p.user, p.pass);
    if (r == PwCompare.same || !mounted) return;
    setState(() => _saveOffer = PwSaveOffer(p, update: r == PwCompare.update));
  }

  Future<void> _offerFill(BrowserTab t) async {
    final host = hostOf(t.url);
    if (host.isEmpty || !t.url.startsWith('https://')) return;
    final creds = await PasswordStore.forHost(host);
    if (creds.isEmpty || !mounted) return;
    if (!await t.hasPasswordField()) return;
    if (!mounted) return;
    setState(() => _fillOffer = PwFillOffer(t, host, creds));
  }

  Future<void> _doFill(PwFillOffer o, Cred c) async {
    if (!await PasswordStore.unlock('Isi kata sandi untuk ${o.host}')) return;
    if (hostOf(o.tab.url) != o.host) return;
    final r = await o.tab.fillCredentials(o.host, c.user, c.pass);
    if (!mounted) return;
    setState(() => _fillOffer = null);
    if (r != 'ok') _snack('Form login tidak ditemukan di halaman ini');
  }

  List<Widget> _secBanners(ColorScheme cs, BrowserTab t) {
    final out = <Widget>[];
    final so = _saveOffer;
    if (so != null && identical(so.p.tab, t)) {
      final who = so.p.user.isEmpty ? so.p.host : '${so.p.user} di ${so.p.host}';
      out.add(SecBanner(
        icon: Icons.key_rounded,
        text: so.update ? 'Perbarui kata sandi untuk $who?' : 'Simpan kata sandi untuk $who?',
        actions: [
          TextButton(onPressed: () => setState(() => _saveOffer = null), child: const Text('Nanti')),
          TextButton(
            onPressed: () {
              PasswordStore.addNever(so.p.host);
              setState(() => _saveOffer = null);
            },
            child: const Text('Jangan'),
          ),
          FilledButton(
            onPressed: () async {
              final ok = await PasswordStore.save(so.p.host, so.p.user, so.p.pass);
              if (!mounted) return;
              setState(() => _saveOffer = null);
              _snack(ok ? 'Kata sandi disimpan' : 'Penyimpanan aman tidak tersedia');
            },
            child: Text(so.update ? 'Perbarui' : 'Simpan'),
          ),
        ],
      ));
    }
    final fo = _fillOffer;
    if (fo != null && identical(fo.tab, t) && hostOf(t.url) == fo.host) {
      out.add(SecBanner(
        icon: Icons.password_rounded,
        text: fo.creds.length == 1
            ? 'Isi otomatis ${fo.creds.first.user.isEmpty ? 'akun tersimpan' : fo.creds.first.user}?'
            : 'Ada ${fo.creds.length} akun tersimpan untuk ${fo.host}',
        actions: [
          TextButton(onPressed: () => setState(() => _fillOffer = null), child: const Text('Tutup')),
          if (fo.creds.length == 1)
            FilledButton(onPressed: () => _doFill(fo, fo.creds.first), child: const Text('Isi'))
          else
            PopupMenuButton<Cred>(
              onSelected: (c) => _doFill(fo, c),
              itemBuilder: (_) => [
                for (final c in fo.creds)
                  PopupMenuItem(value: c, child: Text(c.user.isEmpty ? '(tanpa nama)' : c.user)),
              ],
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text('Pilih akun', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
        ],
      ));
    }
    return out;
  }

  Future<List<PermissionResourceType>> _onPermission(
      BrowserTab t, String origin, List<PermissionResourceType> res) async {
    final out = <PermissionResourceType>[];
    if (res.contains(PermissionResourceType.PROTECTED_MEDIA_ID)) {
      out.add(PermissionResourceType.PROTECTED_MEDIA_ID);
    }
    final both = res.contains(PermissionResourceType.CAMERA_AND_MICROPHONE);
    final wantCam = both || res.contains(PermissionResourceType.CAMERA);
    final wantMic = both || res.contains(PermissionResourceType.MICROPHONE);
    if (!wantCam && !wantMic) return out;
    // Hanya tab yang sedang dilihat yang boleh bertanya.
    if (!mounted || !identical(t, tab)) return out;
    final host = hostOf(origin);
    final cfg = SitePrefs.get(host);
    final ask = <String>[];
    var cam = false, mic = false;
    if (wantCam) {
      if (cfg.cam == 1) {
        cam = true;
      } else if (cfg.cam == 0) {
        ask.add('cam');
      }
    }
    if (wantMic) {
      if (cfg.mic == 1) {
        mic = true;
      } else if (cfg.mic == 0) {
        ask.add('mic');
      }
    }
    if (ask.isNotEmpty) {
      final r = await askPermission(context, host, ask, canRemember: !t.incognito);
      final allow = r?.allow ?? false;
      if (ask.contains('cam')) cam = allow;
      if (ask.contains('mic')) mic = allow;
      if (r != null && r.remember && !t.incognito) {
        final c = SitePrefs.get(host);
        if (ask.contains('cam')) c.cam = allow ? 1 : 2;
        if (ask.contains('mic')) c.mic = allow ? 1 : 2;
        SitePrefs.save(host, c);
      }
    }
    if (cam && !(await Permission.camera.request()).isGranted) {
      cam = false;
      _snack('Izin kamera untuk Lanfa ditolak di pengaturan Android');
    }
    if (mic && !(await Permission.microphone.request()).isGranted) {
      mic = false;
      _snack('Izin mikrofon untuk Lanfa ditolak di pengaturan Android');
    }
    if (cam) out.add(PermissionResourceType.CAMERA);
    if (mic) out.add(PermissionResourceType.MICROPHONE);
    return out;
  }

  Future<bool> _onGeo(BrowserTab t, String origin) async {
    if (!mounted || !identical(t, tab)) return false;
    final host = hostOf(origin);
    final cfg = SitePrefs.get(host);
    var allow = false;
    if (cfg.loc == 1) {
      allow = true;
    } else if (cfg.loc == 0) {
      final r = await askPermission(context, host, ['loc'], canRemember: !t.incognito);
      allow = r?.allow ?? false;
      if (r != null && r.remember && !t.incognito) {
        final c = SitePrefs.get(host);
        c.loc = allow ? 1 : 2;
        SitePrefs.save(host, c);
      }
    }
    if (allow && !(await Permission.locationWhenInUse.request()).isGranted) {
      _snack('Izin lokasi untuk Lanfa ditolak di pengaturan Android');
      return false;
    }
    return allow;
  }

  void _undoSnack(String title) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('Tab ditutup'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(label: 'Urungkan', onPressed: _reopenLast),
      ));
  }

  void _reopen(ClosedTab c) {
    ClosedTabs.remove(c);
    _newTab(url: c.url);
    final g = TabGroups.byId(c.group);
    if (g != null) {
      TabGroups.assign(tab, g.id);
      _persist();
      if (mounted) setState(() {});
    }
  }

  void _reopenLast() {
    final c = ClosedTabs.last;
    if (c == null) {
      _snack('Belum ada tab yang ditutup');
      return;
    }
    _reopen(c);
  }

  void _openClosed() {
    showClosedTabs(context, onReopen: _reopen);
  }

  void _closeGroup(int gid) {
    final cur = tab;
    final victims = _tabs.where((t) => TabGroups.of(t) == gid).toList();
    if (victims.isEmpty) return;
    for (final t in victims.reversed) {
      ClosedTabs.push(t);
    }
    setState(() => _tabs.removeWhere((t) => TabGroups.of(t) == gid));
    if (_tabs.isEmpty) {
      _newTab();
      return;
    }
    final idx = _tabs.indexOf(cur);
    setState(() => _current = idx >= 0 ? idx : _current.clamp(0, _tabs.length - 1).toInt());
    tab.ensureLoaded();
    _syncAddr();
    _persist();
  }

  void _switchBy(int d) {
    final n = _current + d;
    if (n < 0 || n >= _tabs.length) return;
    HapticFeedback.selectionClick();
    _select(n);
  }

  Future<void> _voice() async {
    _addrFocus.unfocus();
    final q = await voiceSearch(context);
    if (q == null || !mounted) return;
    tab.open(q);
  }

  Future<void> _qr() async {
    _addrFocus.unfocus();
    final v = await scanQr(context);
    if (v == null || !mounted) return;
    final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(v);
    final isUrl = RegExp(r'^https?://', caseSensitive: false).hasMatch(v) ||
        (!hasScheme && !BrowserTab.isSearch(v));
    final ok = await confirm(
      context,
      title: isUrl ? 'Buka tautan dari QR?' : 'Cari teks dari QR?',
      message: v,
      confirmText: isUrl ? 'Buka' : 'Cari',
    );
    if (!ok || !mounted) return;
    // Skema selain http(s) (file://, intent://, javascript://) tidak dibuka dari QR.
    tab.open(isUrl ? v : Store.engineUrl + Uri.encodeQueryComponent(v));
  }

  Future<void> _onBack() async {
    if (_locked) {
      _leavePrivate();
      return;
    }
    if (_fExt != null) {
      setState(() => _fExt = null);
      return;
    }
    if (_fullscreen) {
      _toggleFullscreen();
      return;
    }
    if (_addrFocus.hasFocus) {
      _addrFocus.unfocus();
      return;
    }
    if (_finding) {
      _closeFind();
      return;
    }
    final t = tab;
    final canBack = t.started && !t.isHome && ((await t.ctrl?.canGoBack()) ?? false);
    if (canBack) {
      await t.goBack();
    } else if (t.windowId != null) {
      _closeTab(_current);
    } else if (!t.isHome) {
      t.goHome();
    } else if (_tabs.length > 1) {
      _closeTab(_current);
    } else {
      SystemNavigator.pop();
    }
  }

  // ---------- Unduhan, konfirmasi, popup ----------
  String _fileName(String url) {
    final segs = Uri.tryParse(url)?.pathSegments ?? const <String>[];
    final last = segs.isNotEmpty ? segs.last : '';
    return last.isEmpty ? hostOf(url) : Uri.decodeComponent(last);
  }

  Future<void> _download(DlRequest r) async {
    if (!mounted) return;
    if (!r.url.startsWith('http')) {
      _snack('Jenis link ini belum didukung untuk diunduh');
      return;
    }
    final name = Downloader.suggestName(r.url, r.filename);
    final choice = await showDownloadDialog(context, name: name, host: hostOf(r.url), url: r.url);
    if (choice == null || !mounted) return;
    var cookie = '';
    try {
      final cs = await CookieManager.instance().getCookies(
        url: WebUri(r.url),
        webViewController: tab.ctrl,
      );
      cookie = cs.map((c) => '${c.name}=${c.value}').join('; ');
    } catch (e, s) { logErr(e, s); }
    try {
      await Downloader.i.add(
        url: r.url,
        name: choice.name,
        nameAuto: choice.name == name && (r.filename == null || r.filename!.isEmpty),
        mime: r.mime ?? '',
        headers: {
          'User-Agent': r.ua ?? tab.currentUA,
          if (cookie.isNotEmpty) 'Cookie': cookie,
          if (!tab.isHome) 'Referer': tab.url,
        },
        folder: choice.folder,
        folderName: choice.folderName,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text('Mengunduh ${choice.name}'),
          action: SnackBarAction(label: 'Lihat', onPressed: _openDownloads),
        ));
    } catch (e) {
      _snack('Gagal mengunduh: $e');
    }
  }

  Future<void> _openReader() async {
    final c = tab.ctrl;
    if (c == null || tab.isHome) return;
    final a = await Reader.extract(c);
    if (!mounted) return;
    if (a == null) {
      _snack('Halaman ini tidak cocok untuk mode baca');
      return;
    }
    final t = tab;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReaderPlusPage(article: a, url: t.url, onOpenLink: (u) => t.open(u)),
      ),
    );
  }

  Future<bool> _confirmExternal(String url) async {
    if (!mounted) return false;
    final shown = url.length > 120 ? '${url.substring(0, 120)}…' : url;
    return confirm(
      context,
      title: 'Buka di aplikasi lain?',
      message: 'Situs ini ingin membuka aplikasi lain:\n$shown',
      confirmText: 'Buka',
    );
  }

  void _onLoaded(BrowserTab t) {
    if (!mounted) return;
    _checkPending(t);
    _suggestReader(t);
    Future.delayed(const Duration(milliseconds: 800), () {
      if (mounted && identical(t, tab)) t.capture();
    });
  }

  void _openDownloads() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const DownloadsPage()));
  }

  void _openExternal(String url) {
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((_) => false);
  }

  // ---------- Terjemahan ----------
  bool _isTranslated(String u) => Uri.tryParse(u)?.host.endsWith('.translate.goog') ?? false;

  String _translateUrl(String url) {
    final u = Uri.parse(url);
    final host = u.host.replaceAll('-', '--').replaceAll('.', '-');
    final q = Map<String, String>.from(u.queryParameters)
      ..['_x_tr_sl'] = 'auto'
      ..['_x_tr_tl'] = 'id'
      ..['_x_tr_hl'] = 'id'
      ..['_x_tr_pto'] = 'wapp';
    return Uri(
      scheme: 'https',
      host: '$host.translate.goog',
      port: u.hasPort ? u.port : null,
      path: u.path.isEmpty ? '/' : u.path,
      queryParameters: q,
      fragment: u.fragment.isEmpty ? null : u.fragment,
    ).toString();
  }

  String? _origFromTranslate(String url) {
    final u = Uri.tryParse(url);
    if (u == null || !u.host.endsWith('.translate.goog')) return null;
    var h = u.host.substring(0, u.host.length - '.translate.goog'.length);
    h = h.replaceAll('--', '\u0000').replaceAll('-', '.').replaceAll('\u0000', '-');
    final q = Map<String, String>.from(u.queryParameters)
      ..removeWhere((k, _) => k.startsWith('_x_tr_'));
    return Uri(
      scheme: 'https',
      host: h,
      path: u.path,
      queryParameters: q.isEmpty ? null : q,
    ).toString();
  }

  void _translate() {
    final t = tab;
    if (t.isHome) return;
    if (_isTranslated(t.url)) {
      _showOriginal();
    } else {
      t.translateDismissed = false;
      t.open(_translateUrl(t.url));
    }
  }

  void _showOriginal() {
    final o = _origFromTranslate(tab.url);
    if (o != null) tab.open(o);
  }

  // ---------- Fitur ala Chrome ----------
  void _toggleFullscreen() {
    setState(() => _fullscreen = !_fullscreen);
    SystemChrome.setEnabledSystemUIMode(
        _fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  }

  void _goHome() {
    final h = Store.homepage;
    if (h.isNotEmpty) {
      tab.open(h);
    } else {
      tab.goHome();
    }
  }

  void _onContext(Map<String, dynamic> m) {
    if (!mounted) return;
    final href = (m['href'] ?? '').toString();
    final img = (m['img'] ?? '').toString();
    if (href.isEmpty && img.isEmpty) return;
    final target = href.isNotEmpty ? href : img;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget item(IconData i, String t, VoidCallback f) => ListTile(
              leading: Icon(i),
              title: Text(t),
              onTap: () {
                Navigator.pop(ctx);
                f();
              },
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(target,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
              ),
              if (href.isNotEmpty) ...[
                item(Icons.open_in_new_rounded, 'Buka di tab baru', () => _newTab(url: href)),
                item(Icons.visibility_off_outlined, 'Buka di tab privat',
                    () => _newTab(url: href, incognito: true)),
                item(Icons.link_rounded, 'Salin link', () {
                  Clipboard.setData(ClipboardData(text: href));
                  _snack('Link disalin');
                }),
                item(Icons.share_outlined, 'Bagikan link', () => Share.share(href)),
                item(Icons.download_rounded, 'Unduh link', () => _download(DlRequest(href))),
              ],
              if (img.isNotEmpty) ...[
                item(Icons.image_outlined, 'Buka gambar di tab baru', () => _newTab(url: img)),
                item(Icons.save_alt_rounded, 'Simpan gambar', () => _download(DlRequest(img))),
                item(Icons.copy, 'Salin URL gambar', () {
                  Clipboard.setData(ClipboardData(text: img));
                  _snack('URL gambar disalin');
                }),
              ],
              item(Icons.launch_rounded, 'Buka di aplikasi lain', () => _openExternal(target)),
            ],
          ),
        );
      },
    );
  }

  Future<void> _installFromStore(String id) async {
    await installWithDialog(context, id);
    if (mounted) setState(() {});
  }

  // ---------- Ekstensi & DevTools ----------
  void _onInspected() {
    if (mounted && !_devOpen) setState(() => _devOpen = true);
  }

  void _toggleDev() {
    if (tab.isHome) {
      _snack('Buka halaman web dulu');
      return;
    }
    setState(() => _devOpen = !_devOpen);
  }

  void _showFloating(ChromeExt e, String path) {
    setState(() {
      _fExt = e;
      _fPath = path;
    });
  }

  Future<void> _openExtensions() async {
    (ChromeExt, String)? pendingFloat;
    String? openUrl;
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ExtensionsPage(
          currentUrl: tab.isHome ? '' : tab.url,
          onRun: (s) => tab.runScript(ExtStore.manualCode(s)),
          onOpenUrl: (u) => openUrl = u,
          onExtPage: (e, p) => pendingFloat = (e, p),
        ),
      ),
    );
    if (!mounted) return;
    final pf = pendingFloat;
    if (pf != null) {
      _showFloating(pf.$1, pf.$2);
      return;
    }
    if (openUrl != null) {
      _newTab(url: openUrl);
      return;
    }
    if (changed == true && !tab.isHome) tab.reloadPage();
  }

  // ---------- Cari di halaman ----------
  void _openFind() => setState(() => _finding = true);

  void _closeFind() {
    tab.clearFind();
    _findCtl.clear();
    setState(() => _finding = false);
  }

  // ---------- Build ----------
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final t = tab;
    final showSug = _addrFocus.hasFocus && _addr.text.trim().isNotEmpty;
    final storeId = (!t.isHome) ? ChromeExtStore.idFrom(t.url) : null;
    final translated = !t.isHome && _isTranslated(t.url) && !t.translateDismissed;

    // Blokir screenshot di tab privat
    final wantSecure = Store.blockShots && t.incognito;
    if (wantSecure != _secureOn) {
      _secureOn = wantSecure;
      AppLock.setSecure(wantSecure);
    }
    // Kunci tab privat: minta autentikasi sekali per tab / per kembali ke app
    final locked = _locked;
    if (locked && !_authBusy && _promptFor != t.id) {
      _promptFor = t.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _unlock();
      });
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        systemNavigationBarColor: cs.surface,
        systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      ),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _onBack();
        },
        child: Scaffold(
          backgroundColor: cs.surface,
          body: Stack(fit: StackFit.expand, children: [
          SafeArea(
            top: !_fullscreen,
            bottom: !_fullscreen,
            child: Column(
              children: [
                if (!_fullscreen)
                  SwipeTabs(
                    enabled: DailyPrefs.barSwipe && !_addrFocus.hasFocus && _tabs.length > 1,
                    onPrev: () => _switchBy(-1),
                    onNext: () => _switchBy(1),
                    child: _topBar(cs, t),
                  ),
                if (!_fullscreen && useTabStrip(context))
                  TabStrip(
                    tabs: _tabs,
                    current: _current,
                    onSelect: _select,
                    onClose: (i) => _closeTab(i),
                    onNew: _newTab,
                    onLongPress: (x) => showGroupPicker(context, x, onChanged: () {
                      setState(() {});
                      _persist();
                    }),
                  ),
                SizedBox(
                  height: 3,
                  child: (t.loading && !t.isHome)
                      ? ValueListenableBuilder<int>(
                          valueListenable: t.progressN,
                          builder: (_, p, __) => LinearProgressIndicator(
                            value: p / 100,
                            minHeight: 3,
                            backgroundColor: Colors.transparent,
                          ),
                        )
                      : null,
                ),
                if (_finding && !_fullscreen) _findBar(cs, t),
                if (!_fullscreen && storeId != null) _storeBanner(cs, storeId),
                if (!_fullscreen && translated) _translateBanner(cs, t),
                if (!_fullscreen) ..._secBanners(cs, t),
                Expanded(
                  child: LayoutBuilder(
                    builder: (ctx, cons) => Stack(
                      children: [
                        Positioned.fill(
                          child: EdgeSwipe(
                            enabled: DailyPrefs.edgeSwipe && !_fullscreen,
                            canBack: !t.isHome && t.canBack,
                            canForward: !t.isHome && t.canForward,
                            onBack: () => t.goBack(),
                            onForward: () => t.goForward(),
                            child: IndexedStack(
                              index: _current,
                              children: [
                                // Key per tab: tanpa ini, menutup tab di tengah menggeser posisi dan
                                // semua WebView sesudahnya dibuat ulang (kembali ke URL awal).
                                for (final x in _tabs)
                                  KeyedSubtree(
                                    key: ObjectKey(x),
                                    child: (x.live || identical(x, t)) ? _body(x) : const SizedBox.shrink(),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (showSug) Positioned.fill(child: _suggestions(cs)),
                        if (_fullscreen)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: IconButton.filledTonal(
                              icon: const Icon(Icons.fullscreen_exit_rounded),
                              onPressed: _toggleFullscreen,
                            ),
                          ),
                        if (_fExt != null)
                          FloatingExtWindow(
                            key: ValueKey('fx_${_fExt!.id}_$_fPath'),
                            ext: _fExt!,
                            path: _fPath,
                            tabUrl: t.isHome ? '' : t.url,
                            tabTitle: t.isHome ? '' : t.title,
                            area: Size(cons.maxWidth, cons.maxHeight),
                            onOpenTab: (u) => _newTab(url: u),
                            execInTab: (c) => t.evalString(c),
                            onClose: () => setState(() => _fExt = null),
                          ),
                      ],
                    ),
                  ),
                ),
                if (_devOpen && !_fullscreen)
                  DevToolsPanel(
                    key: ValueKey('dev_${t.id}'),
                    tab: t,
                    height: _devH,
                    onResize: (dy) => setState(() {
                      _devH = (_devH + dy)
                          .clamp(160.0, MediaQuery.of(context).size.height * .75)
                          .toDouble();
                    }),
                    onClose: () => setState(() => _devOpen = false),
                  ),
                if (!_fullscreen) _bottomBar(cs, t),
              ],
            ),
          ),
          if (locked) _lockCover(cs),
          ]),
        ),
      ),
    );
  }

  Widget _body(BrowserTab t) {
    return Stack(
      children: [
        if (t.started && !t.discarded) Positioned.fill(child: t.view()),
        if (t.isHome)
          Positioned.fill(
            child: HomeView(
              incognito: t.incognito,
              onOpen: (u) => t.open(u),
              onSearchTap: () => _addrFocus.requestFocus(),
            ),
          ),
        if (t.hasError && !t.isHome)
          Positioned.fill(
            child: ErrorPage(
              key: ValueKey('err_${t.id}_${t.url}_${t.errorText}'),
              url: t.url,
              description: t.errorText,
              onRetry: t.reloadPage,
              onHome: _goHome,
              onSearch: (q) => t.open(Store.engineUrl + Uri.encodeQueryComponent(q)),
              onRetrySecureDns: () async {
                final ok = await SecureDns.setEnabled(true);
                if (!mounted) return;
                if (ok) {
                  t.reloadPage();
                } else {
                  _snack('DNS aman tidak bisa diaktifkan di perangkat ini');
                }
              },
            ),
          ),
        if (t.warn != null)
          Positioned.fill(
            child: WarnView(
              warn: t.warn!,
              onLeave: t.leaveWarn,
              onProceed: t.proceedWarn,
            ),
          ),
      ],
    );
  }

  // ---------- Banner ----------
  Widget _storeBanner(ColorScheme cs, String id) {
    final installed = ChromeExtStore.isInstalled(id);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      decoration: BoxDecoration(
        color: cs.tertiaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.extension_rounded, color: cs.onTertiaryContainer, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              installed ? 'Ekstensi ini sudah terpasang di Lanfa' : 'Ekstensi Chrome terdeteksi',
              style: TextStyle(color: cs.onTertiaryContainer, fontSize: 13),
            ),
          ),
          if (!installed)
            FilledButton.tonal(
              onPressed: () => _installFromStore(id),
              child: const Text('Pasang'),
            ),
        ],
      ),
    );
  }

  Widget _translateBanner(ColorScheme cs, BrowserTab t) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      padding: const EdgeInsets.fromLTRB(14, 2, 2, 2),
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.translate_rounded, color: cs.onSecondaryContainer, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Halaman diterjemahkan',
                style: TextStyle(color: cs.onSecondaryContainer, fontSize: 13)),
          ),
          TextButton(onPressed: _showOriginal, child: const Text('Tampilkan asli')),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Tutup',
            icon: Icon(Icons.close_rounded, size: 20, color: cs.onSecondaryContainer),
            onPressed: () {
              t.translateDismissed = true;
              setState(() {});
            },
          ),
        ],
      ),
    );
  }

  // ---------- Top bar ----------
  Widget _topBar(ColorScheme cs, BrowserTab t) {
    final inc = t.incognito;
    final bg = inc ? _incognitoBg : cs.surfaceContainerHigh;
    final fg = inc ? Colors.white : cs.onSurface;
    final certBad = t.warn != null || SecGuard.sslAllowed.contains((Uri.tryParse(t.url)?.host ?? '').toLowerCase());
    final secure = t.url.startsWith('https://') && !certBad;
    final marked = !t.isHome && Store.isBookmarked(t.url);
    final typing = _addrFocus.hasFocus;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Container(
        height: 50,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(26)),
        child: Row(
          children: [
            const SizedBox(width: 14),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: t.isHome ? null : _siteInfo,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Icon(
                  t.isHome
                      ? (inc ? Icons.visibility_off_outlined : Icons.search_rounded)
                      : (secure ? Icons.lock_outline_rounded : Icons.warning_amber_rounded),
                  size: 18,
                  color: (!t.isHome && !secure) ? Colors.orange : fg.withValues(alpha: .7),
                ),
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: SecureDns.activeNotifier,
              builder: (_, on, __) => on
                  ? Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Icon(Icons.dns_outlined,
                          size: 16, color: Theme.of(context).colorScheme.primary),
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _addr,
                focusNode: _addrFocus,
                style: TextStyle(color: fg, fontSize: 15),
                cursorColor: fg,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onSubmitted: _submit,
                decoration: InputDecoration(
                  hintText: inc ? 'Penelusuran privat' : 'Cari atau ketik alamat web',
                  hintStyle: TextStyle(color: fg.withValues(alpha: .5)),
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
            if (typing && _addr.text.isNotEmpty)
              IconButton(
                icon: Icon(Icons.close_rounded, size: 20, color: fg),
                onPressed: () => _addr.clear(),
              )
            else if (!t.isHome && !typing) ...[
              if (t.trackers > 0) _trackerChip(t, fg),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  marked ? Icons.star_rounded : Icons.star_border_rounded,
                  color: marked ? Colors.amber : fg,
                ),
                onPressed: () async {
                  final added = await Store.toggleBookmark(t.title, t.url);
                  _snack(added ? 'Bookmark ditambahkan' : 'Bookmark dihapus');
                  setState(() {});
                },
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(t.loading ? Icons.close_rounded : Icons.refresh_rounded,
                    size: 22, color: fg),
                onPressed: () => t.loading ? t.stop() : t.reloadPage(),
              ),
            ] else if (t.isHome || typing) ...[
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Cari dengan suara',
                icon: Icon(Icons.mic_none_rounded, size: 22, color: fg),
                onPressed: _voice,
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Pindai kode QR',
                icon: Icon(Icons.qr_code_scanner_rounded, size: 22, color: fg),
                onPressed: _qr,
              ),
            ] else
              const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }

  Widget _findBar(ColorScheme cs, BrowserTab t) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: cs.secondaryContainer,
          borderRadius: BorderRadius.circular(23),
        ),
        child: Row(
          children: [
            const SizedBox(width: 16),
            Expanded(
              child: TextField(
                controller: _findCtl,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onSubmitted: (v) => t.find(v),
                decoration: const InputDecoration(
                  hintText: 'Cari di halaman',
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
            ValueListenableBuilder<String>(
              valueListenable: t.findInfo,
              builder: (_, v, __) => v.isEmpty
                  ? const SizedBox.shrink()
                  : Text(v, style: TextStyle(fontSize: 12, color: cs.onSecondaryContainer)),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              onPressed: () => t.find(_findCtl.text, backwards: true),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              onPressed: () => t.find(_findCtl.text),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close_rounded),
              onPressed: _closeFind,
            ),
          ],
        ),
      ),
    );
  }

  // ---------- Saran pencarian ----------
  Widget _suggestions(ColorScheme cs) {
    final q = _addr.text.trim();
    final ql = q.toLowerCase();
    final list = <_Sug>[
      BrowserTab.isSearch(q)
          ? _Sug(Icons.search_rounded, q, 'Cari di ${Store.engineName}', q)
          : _Sug(Icons.language_rounded, q, 'Buka alamat', q),
    ];
    final seen = <String>{};
    // Tab yang sedang terbuka (hanya yang sejenis privasinya dengan tab aktif).
    if (ql.isNotEmpty) {
      for (var i = 0; i < _tabs.length && list.length < 3; i++) {
        final x = _tabs[i];
        if (i == _current || x.isHome || x.incognito != tab.incognito) continue;
        if (!(x.url.toLowerCase().contains(ql) || x.title.toLowerCase().contains(ql))) continue;
        list.add(_Sug(Icons.tab_rounded, x.title.isEmpty ? x.url : x.title, 'Pindah ke tab', x.url, i));
      }
    }
    final pool = <(Entry, bool)>[
      for (final e in Store.bookmarks) (e, true),
      for (final e in Store.history) (e, false),
    ];
    // Urutkan: domain diawali ketikan > domain memuat > judul > URL. Sama rata: bookmark dulu.
    final ranked = <(int, int, Entry, bool)>[];
    var order = 0;
    for (final p in pool) {
      final e = p.$1;
      final h = e.host.toLowerCase();
      int r;
      if (h.startsWith(ql) || h.startsWith('www.$ql')) {
        r = 0;
      } else if (h.contains(ql)) {
        r = 1;
      } else if (e.title.toLowerCase().contains(ql)) {
        r = 2;
      } else if (e.url.toLowerCase().contains(ql)) {
        r = 3;
      } else {
        continue;
      }
      ranked.add((r, order++, e, p.$2));
    }
    ranked.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    for (final p in ranked) {
      if (list.length >= 7) break;
      final e = p.$3;
      if (!seen.add(e.url)) continue;
      list.add(_Sug(p.$4 ? Icons.star_rounded : Icons.history_rounded,
          e.title.isEmpty ? e.url : e.title, e.host, e.url));
    }
    return Material(
      color: cs.surface,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final s in list)
            ListTile(
              leading: Icon(s.icon, color: cs.onSurfaceVariant),
              title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(s.sub, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: s.tab != null
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.north_west_rounded, size: 18),
                      onPressed: () {
                        _addr.text = s.target;
                        _addr.selection = TextSelection.collapsed(offset: s.target.length);
                      },
                    ),
              onTap: () {
                final ti = s.tab;
                if (ti != null && ti < _tabs.length) {
                  _addrFocus.unfocus();
                  _select(ti);
                } else {
                  _submit(s.target);
                }
              },
            ),
        ],
      ),
    );
  }

  // ---------- Bottom bar ----------
  Widget _bottomBar(ColorScheme cs, BrowserTab t) {
    final inc = t.incognito;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Material(
        elevation: 3,
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(28),
        child: SizedBox(
          height: 56,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: (!t.isHome && t.canBack) ? () => t.goBack() : null,
              ),
              IconButton(
                icon: const Icon(Icons.arrow_forward_rounded),
                onPressed: (!t.isHome && t.canForward) ? () => t.goForward() : null,
              ),
              IconButton(
                icon: const Icon(Icons.home_rounded),
                onPressed: (t.isHome && Store.homepage.isEmpty) ? null : _goHome,
              ),
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: _showTabs,
                onLongPress: _openClosed,
                child: Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: inc ? _incognitoBg : null,
                    border: Border.all(color: inc ? _incognitoBg : cs.onSurface, width: 2),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    '${_tabs.length}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: inc ? Colors.white : cs.onSurface,
                    ),
                  ),
                ),
              ),
              IconButton(icon: const Icon(Icons.apps_rounded), onPressed: _showMenu),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- Tab switcher ----------
  Future<void> _showTabs() async {
    await tab.capture();
    if (!mounted) return;
    int? filter; // grup yang sedang disaring (null = semua)
    var q = ''; // kata pencarian tab
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          if (filter != null && TabGroups.byId(filter) == null) filter = null;
          final qq = q.trim().toLowerCase();
          final shown = [
            for (var k = 0; k < _tabs.length; k++)
              if ((filter == null || TabGroups.of(_tabs[k]) == filter) &&
                  (qq.isEmpty ||
                      _tabs[k].title.toLowerCase().contains(qq) ||
                      _tabs[k].url.toLowerCase().contains(qq)))
                k,
          ];
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * .8,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                  child: Row(
                    children: [
                      Text('${_tabs.length} tab',
                          style: Theme.of(ctx)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Tutup semua tab',
                        icon: const Icon(Icons.delete_sweep_outlined),
                        onPressed: () async {
                          final ok = await confirm(
                            ctx,
                            title: 'Tutup semua tab?',
                            message: '${_tabs.length} tab akan ditutup.',
                            confirmText: 'Tutup semua',
                            destructive: true,
                          );
                          if (!ok || !ctx.mounted) return;
                          Navigator.pop(ctx);
                          for (final x in _tabs.reversed) {
                            ClosedTabs.push(x);
                          }
                          _tabs.clear();
                          _newTab();
                        },
                      ),
                      IconButton.filledTonal(
                        tooltip: 'Tab privat',
                        icon: const Icon(Icons.visibility_off_outlined),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _newTab(incognito: true);
                        },
                      ),
                      const SizedBox(width: 6),
                      FilledButton.icon(
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Baru'),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _newTab();
                        },
                      ),
                    ],
                  ),
                ),
                if (_tabs.length >= 4)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: TextField(
                      onChanged: (v) => setSheet(() => q = v),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Cari tab…',
                        prefixIcon: const Icon(Icons.search_rounded),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                      ),
                    ),
                  ),
                GroupChips(
                  tabs: _tabs,
                  selected: filter,
                  onSelect: (g) => setSheet(() => filter = g),
                  onNew: () async {
                    final g = await promptGroup(ctx);
                    if (g == null) return;
                    TabGroups.assign(tab, g.id);
                    _persist();
                    setSheet(() => filter = g.id);
                    if (mounted) setState(() {});
                  },
                  onClosed: () {
                    Navigator.pop(ctx);
                    _openClosed();
                  },
                  onLongPress: (g) => showGroupMenu(
                    ctx,
                    g,
                    tabCount: _tabs.where((x) => TabGroups.of(x) == g.id).length,
                    onChanged: () => setSheet(() {}),
                    onCloseTabs: () {
                      _closeGroup(g.id);
                      if (ctx.mounted) setSheet(() {});
                    },
                    onDelete: () {
                      TabGroups.remove(g, _tabs);
                      _persist();
                      if (ctx.mounted) setSheet(() {});
                      if (mounted) setState(() {});
                    },
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 1.1,
                    ),
                    itemCount: shown.length,
                    itemBuilder: (_, j) {
                      final i = shown[j];
                      return Dismissible(
                        key: ObjectKey(_tabs[i]),
                        direction: DismissDirection.horizontal,
                        onDismissed: (_) {
                          _closeTab(i, undo: false);
                          setSheet(() {});
                        },
                        child: _TabCard(
                        tab: _tabs[i],
                        selected: i == _current,
                        groupColor: TabGroups.groupOf(_tabs[i])?.c,
                        onTap: () {
                          Navigator.pop(ctx);
                          _select(i);
                        },
                        onLongPress: () => showGroupPicker(ctx, _tabs[i], onChanged: () {
                          _persist();
                          setSheet(() {});
                          if (mounted) setState(() {});
                        }),
                        onClose: () {
                          _closeTab(i, undo: false);
                          setSheet(() {});
                        },
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ---------- Konten & offline (v1.11) ----------
  void _contentSnack(String m, {String? label, VoidCallback? onTap}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(m),
        duration: const Duration(seconds: 4),
        action: label == null ? null : SnackBarAction(label: label, onPressed: onTap ?? () {}),
      ));
  }

  bool _canSavePage() {
    if (tab.isHome || tab.ctrl == null) {
      _snack('Buka halaman dulu');
      return false;
    }
    return true;
  }

  void _saveSheet() {
    if (!_canSavePage()) return;
    final later = OfflineStore.isLater(tab.url);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget item(IconData icon, String title, String sub, VoidCallback f) => ListTile(
              leading: Icon(icon),
              title: Text(title),
              subtitle: Text(sub),
              onTap: () {
                Navigator.pop(ctx);
                f();
              },
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              item(Icons.offline_pin_outlined, 'Simpan offline (MHTML)', 'Buka lagi tanpa internet',
                  () => _saveOffline()),
              item(Icons.bookmark_add_outlined, later ? 'Perbarui di Baca nanti' : 'Baca nanti',
                  'Masuk daftar baca + salinan offline', () => _saveOffline(later: true)),
              item(Icons.picture_as_pdf_outlined, 'Simpan sebagai PDF', 'Lewat dialog cetak Android', _savePdf),
              item(Icons.image_outlined, 'Screenshot halaman penuh', 'Satu gambar PNG dari atas sampai bawah',
                  _saveFullShot),
              item(Icons.cloud_download_outlined, 'Daftar offline & Baca nanti', 'Buka halaman tersimpan',
                  () => _openOffline(0)),
            ],
          ),
        );
      },
    );
  }

  Future<void> _saveOffline({bool later = false}) async {
    if (!_canSavePage()) return;
    final t = tab;
    if (t.incognito) {
      _snack('Tab privat tidak menyimpan halaman');
      return;
    }
    if (!t.url.startsWith('http')) {
      _snack('Hanya halaman web (http/https) yang bisa disimpan');
      return;
    }
    SaveResult? r;
    try {
      r = await runWithProgress<SaveResult>(
        context,
        later ? 'Menambah ke Baca nanti' : 'Menyimpan halaman',
        (st) async {
          st.value = 'Membuat salinan offline…';
          return OfflineStore.savePage(t, later: later);
        },
      );
    } catch (_) {
      r = null;
    }
    if (!mounted) return;
    if (r == SaveResult.ok) {
      _contentSnack(later ? 'Masuk Baca nanti (tersedia offline)' : 'Halaman disimpan offline',
          label: 'Lihat', onTap: () => _openOffline(later ? 0 : 1));
    } else if (r == SaveResult.noFile) {
      _contentSnack('Masuk Baca nanti, tapi salinan offline gagal dibuat (butuh internet saat dibuka)');
    } else {
      _snack('Gagal menyimpan halaman');
    }
  }

  void _openOffline(int initial) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OfflinePage(
          initialTab: initial,
          onOpen: (target) {
            if (tab.isHome) {
              tab.open(target);
            } else {
              _newTab(url: target);
            }
          },
        ),
      ),
    );
  }

  Future<void> _savePdf() async {
    if (!_canSavePage()) return;
    _snack('Di dialog cetak, pilih "Simpan sebagai PDF"');
    final ok = await PageExport.printPdf(tab);
    if (!ok) _snack('Gagal membuka dialog cetak');
  }

  Future<void> _saveFullShot() async {
    if (!_canSavePage()) return;
    final t = tab;
    String? uri;
    try {
      uri = await runWithProgress<String?>(
        context,
        'Screenshot halaman penuh',
        (st) => PageExport.saveFullShot(t, st),
      );
    } catch (_) {
      uri = null;
    }
    if (!mounted) return;
    final u = uri;
    if (u == null) {
      _snack('Gagal mengambil screenshot');
      return;
    }
    _contentSnack('Screenshot tersimpan di Unduhan',
        label: 'Buka', onTap: () => FileOut.open(u, 'image/png'));
  }

  Future<void> _openMedia() async {
    if (!_canSavePage()) return;
    final t = tab;
    await showMediaSheet(
      context,
      tab: t,
      onDownload: _download,
      onPip: (m) => _pipFor(t, m),
      onMessage: _snack,
    );
  }

  /// Pilih video yang sedang diputar (atau yang pertama) dan langsung PiP.
  Future<void> _quickPip() async {
    if (!_canSavePage()) return;
    final t = tab;
    final l = (await MediaTools.scan(t)).where((e) => !e.isAudio).toList();
    if (l.isEmpty) {
      _snack('Tidak ada video di halaman ini');
      return;
    }
    final m = l.firstWhere((e) => !e.paused, orElse: () => l.first);
    await _pipFor(t, m);
  }

  /// Satu video: langsung unduh. Beberapa video: buka pemutar media untuk memilih.
  Future<void> _quickVideoDl() async {
    if (!_canSavePage()) return;
    final l = await MediaTools.scan(tab);
    if (!mounted) return;
    if (l.isEmpty) {
      _snack('Tidak ada video di halaman ini');
      return;
    }
    if (l.length == 1 && l.first.isDirect) {
      _download(DlRequest(l.first.src));
    } else {
      _openMedia();
    }
  }

  Future<void> _pipFor(BrowserTab t, MediaItem m) async {
    final wasFs = _fullscreen;
    if (!wasFs) _toggleFullscreen();
    final err = await MediaTools.enterPip(t, m, () {
      if (!wasFs && _fullscreen && mounted) _toggleFullscreen();
    });
    if (err.isNotEmpty) {
      _snack(err);
      if (!wasFs && _fullscreen && mounted) _toggleFullscreen();
    }
  }

  // Saran Mode baca otomatis (v1.0)
  final Set<String> _hinted = {};
  bool get _hintOn => Store.getRaw('hint_reader') != '0';

  void _toggleHint() {
    final on = !_hintOn;
    Store.putRaw('hint_reader', on ? '1' : '0');
    _snack(on ? 'Saran Mode baca dinyalakan' : 'Saran Mode baca dimatikan');
  }

  Future<void> _suggestReader(BrowserTab t) async {
    if (!_hintOn || !t.url.startsWith('http') || t.incognito) return;
    final key = _normUrl(t.url);
    if (_hinted.contains(key)) return;
    await Future.delayed(const Duration(milliseconds: 1500));
    if (!mounted || !identical(t, tab) || _hinted.contains(key)) return;
    final r = await t.evalString(
        '(function(){var p=document.querySelectorAll("p"),n=0;for(var i=0;i<p.length;i++){n+=(p[i].textContent||"").trim().length;}'
        'return (document.querySelector("article")?1:0)+"|"+n;})()');
    final parts = r.split('|');
    if (parts.length != 2) return;
    final hasArticle = parts[0] == '1';
    final n = int.tryParse(parts[1]) ?? 0;
    if (n >= 2500 || (hasArticle && n >= 1200)) {
      _hinted.add(key);
      _contentSnack('Ini terlihat seperti artikel panjang', label: 'Mode baca', onTap: _openReader);
    }
  }

  // ---------- Fitur pintar (v1.12) ----------
  String _menuGroup = 'Tab';

  Future<void> _summarize() async {
    if (!_canSavePage()) return;
    await showSummarySheet(context, tab);
  }

  Future<void> _extractInfo() async {
    if (!_canSavePage()) return;
    await showExtractSheet(context, tab, onOpen: (u) => _newTab(url: u));
  }

  String _normUrl(String u) {
    var x = u.split('#').first;
    if (x.endsWith('/')) x = x.substring(0, x.length - 1);
    return x;
  }

  void _closeMany(List<int> idx) {
    final l = List<int>.from(idx)..sort((a, b) => b.compareTo(a));
    for (final i in l) {
      if (i >= 0 && i < _tabs.length) _closeTab(i, undo: false);
    }
  }

  void _smartTabs() {
    final dup = <int>[];
    final seen = <String>{};
    for (var i = 0; i < _tabs.length; i++) {
      final t = _tabs[i];
      if (t.isHome || t.url.isEmpty) continue;
      final k = '${t.incognito}|${_normUrl(t.url)}';
      if (!seen.add(k) && i != _current) dup.add(i);
    }
    final now = DateTime.now();
    final idle = <int>[];
    for (var i = 0; i < _tabs.length; i++) {
      final t = _tabs[i];
      if (i == _current || t.isHome || dup.contains(i)) continue;
      if (now.difference(t.lastUsed).inMinutes >= 30) idle.add(i);
    }
    final live = <int>[];
    for (var i = 0; i < _tabs.length; i++) {
      final t = _tabs[i];
      if (i != _current && t.started && !t.discarded && !t.isHome && t.windowId == null && !t.incognito) {
        live.add(i);
      }
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget row(IconData ic, String title, String sub, int n, VoidCallback f) => ListTile(
              leading: Icon(ic),
              title: Text(title),
              subtitle: Text(sub),
              enabled: n > 0,
              trailing: Text('$n', style: const TextStyle(fontWeight: FontWeight.w700)),
              onTap: n == 0
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      f();
                    },
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Tab pintar • ${_tabs.length} tab terbuka',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              ),
              row(Icons.content_copy_rounded, 'Tutup tab duplikat', 'Alamat yang sama dengan tab lain',
                  dup.length, () {
                _closeMany(dup);
                _snack('${dup.length} tab duplikat ditutup');
              }),
              row(Icons.timer_off_outlined, 'Tutup tab lama', 'Tidak dibuka lebih dari 30 menit',
                  idle.length, () {
                _closeMany(idle);
                _snack('${idle.length} tab lama ditutup');
              }),
              row(Icons.memory_rounded, 'Hemat memori', 'Lepas halaman tab di latar (dimuat ulang saat dibuka)',
                  live.length, () {
                for (final i in live) {
                  if (i < _tabs.length) _tabs[i].discard();
                }
                setState(() {});
                _snack('Memori ${live.length} tab dilepas');
              }),
            ],
          ),
        );
      },
    );
  }

  /// Cari semua aksi menu dengan mengetik. Teks yang bukan nama menu bisa
  /// langsung dibuka / dicari.
  void _palette(Map<String, List<_Act>> groups) {
    final all = <(String, _Act)>[
      for (final e in groups.entries)
        for (final a in e.value) (e.key, a),
    ];
    var q = '';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final ql = q.trim().toLowerCase();
          final hits = ql.isEmpty
              ? <(String, _Act)>[]
              : all.where((e) => e.$2.label.toLowerCase().contains(ql) || e.$1.toLowerCase().contains(ql)).toList();
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: TextField(
                        autofocus: true,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search_rounded),
                          hintText: 'Cari menu, atau ketik alamat / kata pencarian',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onChanged: (v) => setS(() => q = v),
                        onSubmitted: (v) {
                          if (hits.isNotEmpty && hits.first.$2.enabled) {
                            Navigator.pop(ctx);
                            hits.first.$2.onTap();
                          } else if (v.trim().isNotEmpty) {
                            Navigator.pop(ctx);
                            tab.open(v);
                          }
                        },
                      ),
                    ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final h in hits)
                            ListTile(
                              leading: Icon(h.$2.icon),
                              title: Text(h.$2.label),
                              subtitle: Text(h.$1),
                              enabled: h.$2.enabled,
                              onTap: () {
                                Navigator.pop(ctx);
                                h.$2.onTap();
                              },
                            ),
                          if (q.trim().isNotEmpty)
                            ListTile(
                              leading: const Icon(Icons.public_rounded),
                              title: Text(BrowserTab.isSearch(q) ? 'Cari "${q.trim()}"' : 'Buka ${q.trim()}'),
                              onTap: () {
                                Navigator.pop(ctx);
                                tab.open(q);
                              },
                            ),
                        ],
                      ),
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

  // ---------- Menu ----------
  void _showMenu() {
    final t = tab;
    final marked = !t.isHome && Store.isBookmarked(t.url);
    final inPage = !t.isHome;
    final translated = inPage && _isTranslated(t.url);
    final exts = ChromeExtStore.all.where((e) => e.enabled && e.popup != null).toList();

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final groups = <String, List<_Act>>{
          'Tab': [
            _Act(Icons.add_box_outlined, 'Tab baru', () => _newTab()),
            _Act(Icons.visibility_off_outlined, 'Tab privat', () => _newTab(incognito: true)),
            _Act(Icons.restore_from_trash_outlined, 'Tab ditutup', _openClosed,
                enabled: !ClosedTabs.isEmpty),
            _Act(Icons.auto_awesome_rounded, 'Tab pintar', _smartTabs),
            _Act(Icons.mic_none_rounded, 'Cari suara', _voice),
            _Act(Icons.qr_code_scanner_rounded, 'Pindai QR', _qr),
          ],
          'Halaman': [
            _Act(Icons.info_outline_rounded, 'Info situs', _siteInfo, enabled: inPage),
            _Act(Icons.block_rounded, 'Izinkan pop-up', () {
              PopupGuard.allowHost(t.host);
              t.popupsBlocked = 0;
              _snack('Pop-up diizinkan untuk ${t.host}');
            }, enabled: inPage && t.popupsBlocked > 0),
          _Act(marked ? Icons.star_rounded : Icons.star_border_rounded,
              marked ? 'Hapus bookmark' : 'Bookmark', () async {
            final added = await Store.toggleBookmark(t.title, t.url);
            _snack(added ? 'Bookmark ditambahkan' : 'Bookmark dihapus');
            if (mounted) setState(() {});
          }, active: marked, enabled: inPage),
            _Act(Icons.find_in_page_outlined, 'Cari di halaman', _openFind, enabled: inPage),
            _Act(Icons.desktop_windows_outlined, 'Mode desktop', () => t.toggleDesktop(),
                active: t.desktop),
            _Act(Icons.contrast, 'Web gelap', () {
              Store.setWebDark(!Store.webDark);
              if (inPage) t.reloadPage();
            }, active: Store.webDark),
            _Act(Icons.shield_outlined, 'Blokir iklan', () async {
              Store.setAdBlock(!Store.adBlock);
              if (Store.adBlock) await AdBlock.ensureLists();
              if (inPage) t.reloadPage();
            }, active: Store.adBlock),
            _Act(Icons.translate_rounded, translated ? 'Tampilkan asli' : 'Terjemahkan', _translate,
                enabled: inPage, active: translated),
            _Act(Icons.fullscreen_rounded, 'Layar penuh', _toggleFullscreen),
            _Act(Icons.share_outlined, 'Bagikan', () => Share.share(t.url), enabled: inPage),
            _Act(Icons.link_rounded, 'Salin link', () {
              Clipboard.setData(ClipboardData(text: t.url));
              _snack('Link disalin');
            }, enabled: inPage),
            _Act(Icons.launch_rounded, 'Buka di app lain', () => _openExternal(t.url), enabled: inPage),
          ],
          'Simpan': [
            _Act(Icons.chrome_reader_mode_outlined, 'Mode baca', _openReader, enabled: inPage),
            _Act(Icons.offline_pin_outlined, 'Simpan offline', () => _saveOffline(), enabled: inPage),
            _Act(Icons.bookmark_add_outlined, 'Baca nanti', () => _saveOffline(later: true),
                enabled: inPage, active: inPage && OfflineStore.isLater(t.url)),
            _Act(Icons.cloud_download_outlined, 'Daftar offline', () => _openOffline(0)),
            _Act(Icons.picture_as_pdf_outlined, 'Simpan PDF', _savePdf, enabled: inPage),
            _Act(Icons.image_outlined, 'Screenshot penuh', _saveFullShot, enabled: inPage),
          ],
          'Media': [
            _Act(Icons.smart_display_outlined, 'Pemutar media', _openMedia, enabled: inPage),
            _Act(Icons.picture_in_picture_alt_rounded, 'PiP video', _quickPip, enabled: inPage),
            _Act(Icons.video_file_outlined, 'Unduh video', _quickVideoDl, enabled: inPage),
          ],
          'Pintar': [
            _Act(Icons.summarize_outlined, 'Ringkas halaman', _summarize, enabled: inPage),
            _Act(Icons.travel_explore_rounded, 'Ekstrak info', _extractInfo, enabled: inPage),
            _Act(Icons.auto_awesome_rounded, 'Tab pintar', _smartTabs),
            _Act(Icons.lightbulb_outline_rounded, 'Saran baca', _toggleHint, active: _hintOn),
          ],
          'Lainnya': [
            _Act(Icons.key_outlined, 'Kata sandi', _openPasswords),
            _Act(Icons.bookmarks_outlined, 'Daftar bookmark', () => _showList('Bookmark', true)),
            _Act(Icons.history_rounded, 'Riwayat', () => _showList('Riwayat', false)),
            _Act(Icons.download_rounded,
                Downloader.i.activeCount > 0 ? 'Unduhan (${Downloader.i.activeCount})' : 'Unduhan', _openDownloads),
            _Act(Icons.extension_rounded, 'Ekstensi', _openExtensions),
            _Act(Icons.bug_report_outlined, 'DevTools', _toggleDev, enabled: inPage, active: _devOpen),
            _Act(Icons.settings_outlined, 'Pengaturan', _openSettings),
          ],
        };
        return StatefulBuilder(
          builder: (ctx, setM) {
            final keys = groups.keys.toList();
            if (!groups.containsKey(_menuGroup)) _menuGroup = keys.first;
            final cur = groups[_menuGroup]!;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                if (exts.isNotEmpty) ...[
                  SizedBox(
                    height: 70,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final e in exts)
                          InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              Navigator.pop(ctx);
                              _showFloating(e, e.popup!);
                            },
                            child: Container(
                              width: 68,
                              padding: const EdgeInsets.all(6),
                              child: Column(
                                children: [
                                  e.icon != null
                                      ? ClipRRect(
                                          borderRadius: BorderRadius.circular(6),
                                          child: Image.memory(e.icon!,
                                              width: 30,
                                              height: 30,
                                              errorBuilder: (_, __, ___) =>
                                                  const Icon(Icons.extension_rounded, size: 30)),
                                        )
                                      : const Icon(Icons.extension_rounded, size: 30),
                                  const SizedBox(height: 4),
                                  Text(e.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 10.5)),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const Divider(height: 8),
                ],
                    Row(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final k in keys)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      label: Text(k),
                                      selected: k == _menuGroup,
                                      onSelected: (_) => setM(() => _menuGroup = k),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Cari menu',
                          icon: const Icon(Icons.search_rounded),
                          onPressed: () {
                            Navigator.pop(ctx);
                            _palette(groups);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 330,
                      child: GridView.count(
                        crossAxisCount: 4,
                        childAspectRatio: .8,
                        mainAxisSpacing: 8,
                        children: [
                          for (final a in cur)
                            _MenuTile(
                              a,
                              onTap: () {
                                Navigator.pop(ctx);
                                a.onTap();
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _clearData() async {
    try {
      await InAppWebViewController.clearAllCache();
    } catch (e, s) { logErr(e, s); }
    try {
      await CookieManager.instance().deleteAllCookies();
    } catch (e, s) { logErr(e, s); }
    await tab.evalString('try{localStorage.clear();sessionStorage.clear();}catch(e){}');
  }

  Future<void> _openSettings() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => SettingsPage(onClearData: _clearData)),
    );
    if (!mounted) return;
    if (changed == true && !tab.isHome) tab.reloadPage();
    setState(() {});
  }

  String _dayLabel(int ms) {
    if (ms == 0) return 'Sebelumnya';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) return 'Hari ini';
    if (diff == 1) return 'Kemarin';
    return 'Sebelumnya';
  }

  void _showList(String title, bool bookmark) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final cs = Theme.of(ctx).colorScheme;
          final items = bookmark ? Store.bookmarks : Store.history;
          final rows = <Widget>[];
          String? last;
          for (final e in items) {
            if (!bookmark) {
              final l = _dayLabel(e.time);
              if (l != last) {
                last = l;
                rows.add(Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                  child: Text(l,
                      style: TextStyle(
                          color: cs.primary, fontWeight: FontWeight.w700, fontSize: 13)),
                ));
              }
            }
            rows.add(ListTile(
              leading: Favicon(url: e.url, size: 32),
              title: Text(e.title.isEmpty ? e.url : e.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(e.host.isEmpty ? e.url : e.host,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: bookmark
                  ? IconButton(
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        final ok = await confirm(
                          ctx,
                          title: 'Hapus bookmark?',
                          message: e.title.isEmpty ? e.url : e.title,
                          confirmText: 'Hapus',
                          destructive: true,
                        );
                        if (!ok) return;
                        await Store.removeBookmark(e.url);
                        setSheet(() {});
                      },
                    )
                  : null,
              onTap: () {
                Navigator.pop(ctx);
                tab.open(e.url);
              },
            ));
          }
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * .8,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
                  child: Row(
                    children: [
                      Text(title,
                          style: Theme.of(ctx)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      const Spacer(),
                      if (!bookmark && items.isNotEmpty)
                        TextButton(
                          onPressed: () async {
                            final ok = await confirm(
                              ctx,
                              title: 'Hapus semua riwayat?',
                              message: 'Tindakan ini tidak bisa dibatalkan.',
                              confirmText: 'Hapus',
                              destructive: true,
                            );
                            if (!ok) return;
                            await Store.clearHistory();
                            setSheet(() {});
                          },
                          child: const Text('Hapus semua'),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                          child: Text('Belum ada data',
                              style: TextStyle(color: cs.onSurfaceVariant)),
                        )
                      : ListView(children: rows),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _MenuTile extends StatelessWidget {
  final _Act a;
  final VoidCallback onTap;
  const _MenuTile(this.a, {required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Opacity(
      opacity: a.enabled ? 1 : .35,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: a.enabled ? onTap : null,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: a.active ? cs.primaryContainer : cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(a.icon, color: a.active ? cs.onPrimaryContainer : cs.onSurface),
            ),
            const SizedBox(height: 6),
            Text(a.label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5)),
          ],
        ),
      ),
    );
  }
}

class _TabCard extends StatelessWidget {
  final BrowserTab tab;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final Color? groupColor;
  final VoidCallback? onLongPress;
  const _TabCard({
    required this.tab,
    required this.selected,
    required this.onTap,
    required this.onClose,
    this.groupColor,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final inc = tab.incognito;
    final bg = inc ? _incognitoBg : cs.surfaceContainerHigh;
    final fg = inc ? Colors.white : cs.onSurface;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: selected ? cs.primary : Colors.transparent, width: 2),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 2, 0),
                child: Row(
                  children: [
                    if (groupColor != null) ...[
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(color: groupColor, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 6),
                    ],
                    if (inc)
                      Icon(Icons.visibility_off_outlined, size: 16, color: fg)
                    else if (tab.isHome)
                      Icon(Icons.home_rounded, size: 16, color: fg)
                    else
                      Favicon(
                        url: tab.url,
                        iconUrl: tab.favicon,
                        iconBytes: tab.iconBytes,
                        size: 18,
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tab.isHome ? 'Beranda' : tab.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.close_rounded, size: 18, color: fg),
                      onPressed: onClose,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: double.infinity,
                      color: fg.withValues(alpha: .06),
                      child: tab.thumb != null && !inc
                          ? Image.memory(
                              tab.thumb!,
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                              gaplessPlayback: true,
                            )
                          : Center(
                              child: tab.isHome
                                  ? Icon(Icons.public, size: 38, color: fg.withValues(alpha: .35))
                                  : Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Text(
                                        hostOf(tab.url),
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: fg.withValues(alpha: .8)),
                                      ),
                                    ),
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
