// Konten & offline (v1.11): pemutar media.
// Deteksi <video>/<audio> di halaman, kecepatan putar, picture-in-picture,
// putar di latar belakang, dan unduh video langsung dari halaman.
// Sisi native (PiP + service latar belakang) ada di native/MainActivity.kt.tpl
// dan native/MediaService.kt.tpl.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'browser_tab.dart';
import 'page_export.dart';
import 'log.dart';

class MediaItem {
  final int index;
  final String tag;
  final String src;
  final double duration;
  final bool paused;
  final int w;
  final int h;

  MediaItem(this.index, this.tag, this.src, this.duration, this.paused, this.w, this.h);

  factory MediaItem.fromJson(Map<String, dynamic> j) => MediaItem(
        (j['i'] as num).toInt(),
        (j['tag'] ?? 'video') as String,
        (j['src'] ?? '') as String,
        (j['dur'] as num?)?.toDouble() ?? 0,
        (j['paused'] ?? true) as bool,
        (j['w'] as num?)?.toInt() ?? 0,
        (j['h'] as num?)?.toInt() ?? 0,
      );

  bool get isAudio => tag == 'audio';
  bool get isBlob => src.startsWith('blob:');
  bool get isStream {
    final s = src.toLowerCase();
    return s.contains('.m3u8') || s.contains('.mpd');
  }

  bool get isDirect => (src.startsWith('http://') || src.startsWith('https://')) && !isStream;
}

String _fmtDur(double s) {
  if (s <= 0 || s.isInfinite || s.isNaN) return '-';
  final t = s.round();
  final h = t ~/ 3600;
  final m = (t % 3600) ~/ 60;
  final sec = t % 60;
  String p(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${p(m)}:${p(sec)}' : '${p(m)}:${p(sec)}';
}

class _Life with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => MediaTools._onLife(state);
}

class MediaTools {
  static const _ch = MethodChannel('lanfa/media');
  static bool _wired = false;

  /// Putar di latar belakang aktif?
  static final ValueNotifier<bool> bg = ValueNotifier<bool>(false);
  static double rate = 1.0;

  static BrowserTab? _bgTab;
  static BrowserTab? _pipTab;
  static VoidCallback? _onPipExit;
  static Timer? _keep;
  static _Life? _life;

  // ---------- JavaScript ----------
  static const _scanJs =
      r'''(function(){try{var out=[],els=document.querySelectorAll("video,audio");
function abs(u){try{return new URL(u,location.href).href}catch(e){return ""}}
for(var i=0;i<els.length;i++){var v=els[i],src=v.currentSrc||v.src||"";
if(!src){var s=v.querySelector("source[src]");if(s)src=s.src||"";}
v.setAttribute("data-lx-m",String(i));
out.push({i:i,tag:v.tagName.toLowerCase(),src:abs(src),dur:isFinite(v.duration)?v.duration:0,paused:v.paused,w:v.videoWidth||0,h:v.videoHeight||0});}
return JSON.stringify(out);}catch(e){return "[]";}})()''';

  static const _rateJs =
      r'''function(r){window.__lxRate=r;
if(!window.__lxRateHook){window.__lxRateHook=1;
var f=function(e){var t=e.target;if(t&&(t.tagName==="VIDEO"||t.tagName==="AUDIO")&&window.__lxRate&&t.playbackRate!==window.__lxRate)t.playbackRate=window.__lxRate;};
document.addEventListener("play",f,true);document.addEventListener("loadedmetadata",f,true);}
var a=document.querySelectorAll("video,audio");for(var i=0;i<a.length;i++)a[i].playbackRate=r;return a.length;}''';

  static const _toggleOneJs =
      r'''function(i){var v=document.querySelector('[data-lx-m="'+i+'"]');if(!v)return "no";
window.__lxUser=Date.now();if(v.paused){try{v.play();}catch(e){}return "playing";}v.pause();return "paused";}''';

  static const _pipOnJs =
      r'''function(i){var v=document.querySelector('[data-lx-m="'+i+'"]');if(!v)return "no";
var o=document.getElementById("lx-pip-style");
if(!o){o=document.createElement("style");o.id="lx-pip-style";
o.textContent=".lx-pip-on{position:fixed!important;left:0!important;top:0!important;right:0!important;bottom:0!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;min-width:0!important;min-height:0!important;margin:0!important;padding:0!important;z-index:2147483647!important;background:#000!important;object-fit:contain!important;transform:none!important}html.lx-pip-html,html.lx-pip-html body{overflow:hidden!important}";
(document.head||document.documentElement).appendChild(o);}
var p=document.querySelectorAll(".lx-pip-on");for(var k=0;k<p.length;k++)p[k].classList.remove("lx-pip-on");
v.classList.add("lx-pip-on");document.documentElement.classList.add("lx-pip-html");
if(v.paused){try{v.play();}catch(e){}}
return "ok";}''';

  static const _pipOffJs =
      r'''(function(){var p=document.querySelectorAll(".lx-pip-on");for(var k=0;k<p.length;k++)p[k].classList.remove("lx-pip-on");
document.documentElement.classList.remove("lx-pip-html");var o=document.getElementById("lx-pip-style");if(o)o.remove();})()''';

  static const _bgOnJs =
      r'''(function(){if(window.__lxBg)return;window.__lxBg=1;
try{Object.defineProperty(document,"hidden",{get:function(){return false},configurable:true});
Object.defineProperty(document,"visibilityState",{get:function(){return "visible"},configurable:true});}catch(e){}
window.__lxVis=function(e){e.stopImmediatePropagation();};
document.addEventListener("visibilitychange",window.__lxVis,true);
window.__lxPlay=function(e){var t=e.target;if(t&&(t.tagName==="VIDEO"||t.tagName==="AUDIO"))window.__lxLast=t;};
document.addEventListener("play",window.__lxPlay,true);
window.__lxPause=function(e){var t=e.target;if(!t||!window.__lxAway||t.ended)return;
if(Date.now()-(window.__lxUser||0)<2500)return;
if(!window.__lxWas||window.__lxWas.indexOf(t)<0)return;
setTimeout(function(){try{if(window.__lxAway&&t.paused&&!t.ended)t.play();}catch(x){}},120);};
document.addEventListener("pause",window.__lxPause,true);
var a=document.querySelectorAll("video,audio");for(var i=0;i<a.length;i++){if(!a[i].paused)window.__lxLast=a[i];}})()''';

  static const _bgOffJs =
      r'''(function(){if(!window.__lxBg)return;window.__lxBg=0;
try{delete document.hidden;delete document.visibilityState;}catch(e){}
document.removeEventListener("visibilitychange",window.__lxVis,true);
document.removeEventListener("play",window.__lxPlay,true);
document.removeEventListener("pause",window.__lxPause,true);
window.__lxAway=false;window.__lxWas=[];})()''';

  static const _awayJs =
      r'''(function(){if(window.__lxAway)return;var a=document.querySelectorAll("video,audio"),w=[];
for(var i=0;i<a.length;i++){if(!a[i].paused&&!a[i].ended)w.push(a[i]);}
window.__lxWas=w;window.__lxAway=true;})()''';

  static const _backJs = r'''(function(){window.__lxAway=false;})()''';

  static const _kickJs =
      r'''(function(){var w=window.__lxWas||[];for(var i=0;i<w.length;i++){var t=w[i];
if(t&&t.paused&&!t.ended&&Date.now()-(window.__lxUser||0)>2500){try{t.play();}catch(e){}}}})()''';

  static const _toggleBgJs =
      r'''(function(){var a=document.querySelectorAll("video,audio"),any=false;window.__lxUser=Date.now();
for(var i=0;i<a.length;i++){if(!a[i].paused){any=true;a[i].pause();}}
if(any){window.__lxWas=[];return "paused";}
var l=window.__lxLast;if(l){window.__lxWas=[l];try{l.play();}catch(e){}}return "playing";})()''';

  static const _blobJs =
      r'''try{
var v=document.querySelector('[data-lx-m="'+i+'"]');if(!v)return "Error: elemen tidak ditemukan";
var src=v.currentSrc||v.src;var r=await fetch(src);if(!r.ok)return "Error: HTTP "+r.status;
var b=await r.blob();if(b.size>314572800)return "big";
var N=393216,n=Math.ceil(b.size/N);
await window.flutter_inappwebview.callHandler("LanfaMedia",{t:"start",id:id,size:b.size,type:b.type||"",n:n});
for(var k=0;k<n;k++){var buf=await b.slice(k*N,(k+1)*N).arrayBuffer();var u=new Uint8Array(buf);var s="";
for(var j=0;j<u.length;j+=32768){s+=String.fromCharCode.apply(null,u.subarray(j,j+32768));}
await window.flutter_inappwebview.callHandler("LanfaMedia",{t:"chunk",id:id,k:k,d:btoa(s)});}
return "ok";}catch(e){return "Error: "+e;}''';

  // ---------- Saluran native ----------
  static void _wire() {
    if (_wired) return;
    _wired = true;
    _ch.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'pip':
          if (call.arguments != true) _exitPipUi();
          break;
        case 'bgAction':
          final a = '${call.arguments}';
          if (a == 'toggle') {
            _bgTab?.runScript(_toggleBgJs);
          } else if (a == 'stop') {
            await setBackground(false, null);
          }
          break;
      }
      return null;
    });
  }

  // ---------- Deteksi & kontrol ----------
  static Future<List<MediaItem>> scan(BrowserTab t) async {
    final raw = await t.evalString(_scanJs);
    try {
      final l = jsonDecode(raw) as List;
      return l.map((e) => MediaItem.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {
      return <MediaItem>[];
    }
  }

  static Future<void> setRate(BrowserTab t, double r) async {
    rate = r;
    await t.runScript('($_rateJs)($r)');
  }

  static Future<String> toggleOne(BrowserTab t, MediaItem m) => t.evalString('($_toggleOneJs)(${m.index})');

  // ---------- Picture-in-picture ----------
  static Future<bool> pipSupported() async {
    _wire();
    try {
      return (await _ch.invokeMethod<bool>('pipSupported')) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Membawa video ke layar penuh lalu masuk PiP Android.
  /// Hasil: '' kalau berhasil, selain itu pesan kesalahan.
  static Future<String> enterPip(BrowserTab t, MediaItem m, VoidCallback onExit) async {
    _wire();
    if (!await pipSupported()) return 'Perangkat ini tidak mendukung picture-in-picture';
    final r = await t.evalString('($_pipOnJs)(${m.index})');
    if (r != 'ok') return 'Video tidak ditemukan lagi di halaman';
    _pipTab = t;
    _onPipExit = onExit;
    await Future.delayed(const Duration(milliseconds: 250));
    var ok = false;
    try {
      ok = (await _ch.invokeMethod<bool>('pip', {
            'w': m.w > 0 ? m.w : 16,
            'h': m.h > 0 ? m.h : 9,
          })) ??
          false;
    } catch (e, s) { logErr(e, s); }
    if (!ok) {
      _exitPipUi();
      return 'Gagal masuk picture-in-picture';
    }
    return '';
  }

  static void _exitPipUi() {
    _pipTab?.runScript(_pipOffJs);
    _pipTab = null;
    final cb = _onPipExit;
    _onPipExit = null;
    cb?.call();
  }

  // ---------- Putar di latar belakang ----------
  static Future<void> setBackground(bool on, BrowserTab? t) async {
    _wire();
    if (on && t != null) {
      try {
        await const MethodChannel('lanfa/dl2').invokeMethod('perms');
      } catch (e, s) { logErr(e, s); }
      try {
        await _ch.invokeMethod('bgStart', {'title': t.title});
      } catch (e, s) { logErr(e, s); }
      _bgTab = t;
      bg.value = true;
      _life ??= _Life();
      WidgetsBinding.instance.removeObserver(_life!);
      WidgetsBinding.instance.addObserver(_life!);
      await t.runScript(_bgOnJs);
    } else {
      bg.value = false;
      _keep?.cancel();
      _keep = null;
      final bt = _bgTab;
      _bgTab = null;
      try {
        await _ch.invokeMethod('bgStop');
      } catch (e, s) { logErr(e, s); }
      final l = _life;
      if (l != null) WidgetsBinding.instance.removeObserver(l);
      await bt?.runScript(_bgOffJs);
    }
  }

  /// Dipanggil setelah halaman dimuat ulang saat mode latar belakang aktif.
  static Future<void> reapply(BrowserTab t) async {
    if (bg.value && identical(_bgTab, t)) await t.runScript(_bgOnJs);
  }

  static void _onLife(AppLifecycleState s) {
    final t = _bgTab;
    if (!bg.value || t == null) return;
    final away = s == AppLifecycleState.inactive ||
        s == AppLifecycleState.paused ||
        s == AppLifecycleState.hidden;
    if (away) {
      t.runScript(_awayJs);
      _keep ??= Timer.periodic(const Duration(seconds: 2), (_) {
        final bt = _bgTab;
        if (!bg.value || bt == null) {
          _keep?.cancel();
          _keep = null;
          return;
        }
        try {
          bt.ctrl?.resumeTimers();
        } catch (e, s) { logErr(e, s); }
        bt.runScript(_kickJs);
      });
    } else if (s == AppLifecycleState.resumed) {
      _keep?.cancel();
      _keep = null;
      t.runScript(_backJs);
    }
  }

  // ---------- Unduh ----------
  static String _extFor(String mime, bool audio) {
    final m = mime.toLowerCase();
    if (m.contains('webm')) return audio ? '.weba' : '.webm';
    if (m.contains('ogg')) return audio ? '.ogg' : '.ogv';
    if (m.contains('mpeg') && audio) return '.mp3';
    if (m.contains('mp4') && audio) return '.m4a';
    if (m.contains('quicktime')) return '.mov';
    if (m.contains('wav')) return '.wav';
    return audio ? '.mp3' : '.mp4';
  }

  /// Video berupa blob: dibaca lewat fetch() di halaman lalu disalin ke
  /// Unduhan. Tidak bisa untuk video streaming MSE/HLS.
  /// Hasil: (uri, pesan kesalahan).
  static Future<(String?, String?)> saveBlob(
      BrowserTab t, MediaItem m, ValueNotifier<String> status) async {
    final c = t.ctrl;
    if (c == null) return (null, 'Halaman belum siap');
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final tmp = await FileOut.temp('blob_$id.bin');
    IOSink? sink;
    var size = 0;
    var got = 0;
    var type = '';

    try {
      c.removeJavaScriptHandler(handlerName: 'LanfaMedia');
    } catch (e, s) { logErr(e, s); }
    c.addJavaScriptHandler(
      handlerName: 'LanfaMedia',
      callback: (args) {
        if (args.isEmpty || args[0] is! Map) return null;
        final a = Map<String, dynamic>.from(args[0] as Map);
        if (a['t'] == 'start') {
          size = (a['size'] as num?)?.toInt() ?? 0;
          type = (a['type'] ?? '').toString();
          sink = tmp.openWrite();
        } else if (a['t'] == 'chunk') {
          final d = base64Decode((a['d'] ?? '') as String);
          sink?.add(d);
          got += d.length;
          status.value = 'Menyalin ${size > 0 ? (got * 100 ~/ size) : 0}% (${fmtBytes(got)})';
        }
        return null;
      },
    );

    String? res;
    String? err;
    try {
      final r = await c.callAsyncJavaScript(
        functionBody: _blobJs,
        arguments: {'i': m.index, 'id': id},
      );
      res = r?.value?.toString();
      err = r?.error;
    } catch (e) {
      err = e.toString();
    }
    try {
      await sink?.close();
    } catch (e, s) { logErr(e, s); }
    try {
      c.removeJavaScriptHandler(handlerName: 'LanfaMedia');
    } catch (e, s) { logErr(e, s); }

    Future<void> cleanup() async {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (e, s) { logErr(e, s); }
    }

    if (res == 'big') {
      await cleanup();
      return (null, 'Video lebih dari 300 MB, terlalu besar untuk disalin dari halaman');
    }
    if (res != 'ok' || got == 0) {
      await cleanup();
      final why = (err ?? res ?? '').toString();
      if (why.contains('Failed to fetch') || got == 0) {
        return (null, 'Video ini memakai streaming (MSE/HLS) sehingga tidak bisa diunduh langsung dari halaman.');
      }
      return (null, 'Gagal membaca video: $why');
    }
    status.value = 'Menyimpan…';
    final name = '${safeFileName(t.title)}_${stamp()}${_extFor(type, m.isAudio)}';
    try {
      final mime = type.isNotEmpty ? type : (m.isAudio ? 'audio/mpeg' : 'video/mp4');
      final uri = await FileOut.publish(tmp.path, name, mime);
      return (uri, null);
    } catch (e) {
      return (null, 'Gagal menyimpan: $e');
    } finally {
      await cleanup();
    }
  }
}

/// Lembar "Pemutar media" untuk halaman yang sedang dibuka.
Future<void> showMediaSheet(
  BuildContext context, {
  required BrowserTab tab,
  required void Function(DlRequest r) onDownload,
  required Future<void> Function(MediaItem m) onPip,
  required void Function(String msg) onMessage,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _MediaSheet(tab: tab, onDownload: onDownload, onPip: onPip, onMessage: onMessage),
  );
}

class _MediaSheet extends StatefulWidget {
  final BrowserTab tab;
  final void Function(DlRequest r) onDownload;
  final Future<void> Function(MediaItem m) onPip;
  final void Function(String msg) onMessage;
  const _MediaSheet({
    required this.tab,
    required this.onDownload,
    required this.onPip,
    required this.onMessage,
  });

  @override
  State<_MediaSheet> createState() => _MediaSheetState();
}

class _MediaSheetState extends State<_MediaSheet> {
  List<MediaItem>? _items;
  double _rate = MediaTools.rate;

  static const _rates = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

  @override
  void initState() {
    super.initState();
    MediaTools.reapply(widget.tab);
    _scan();
  }

  Future<void> _scan() async {
    final l = await MediaTools.scan(widget.tab);
    if (!mounted) return;
    setState(() => _items = l);
  }

  String _rateLabel(double r) => r == r.roundToDouble() ? '${r.toInt()}x' : '${r}x';

  Future<void> _download(MediaItem m) async {
    if (m.isDirect) {
      Navigator.pop(context);
      widget.onDownload(DlRequest(m.src));
      return;
    }
    if (m.isStream) {
      widget.onMessage('Video streaming (HLS/DASH) tidak bisa diunduh langsung.');
      return;
    }
    if (m.isBlob) {
      final r = await runWithProgress<(String?, String?)>(
        context,
        'Menyimpan video',
        (st) => MediaTools.saveBlob(widget.tab, m, st),
      );
      if (!mounted) return;
      Navigator.pop(context);
      if (r == null) return;
      widget.onMessage(r.$1 != null ? 'Tersimpan di Unduhan' : (r.$2 ?? 'Gagal menyimpan'));
      return;
    }
    widget.onMessage('Sumber video tidak dikenali.');
  }

  Widget _row(MediaItem m) {
    final cs = Theme.of(context).colorScheme;
    final host = m.src.isEmpty ? '' : (Uri.tryParse(m.src)?.host ?? '');
    final info = <String>[
      if (!m.isAudio && m.w > 0) '${m.w}×${m.h}',
      _fmtDur(m.duration),
      m.paused ? 'dijeda' : 'diputar',
      if (m.isBlob) 'blob' else if (m.isStream) 'streaming' else if (host.isNotEmpty) host,
    ].join(' • ');
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(m.isAudio ? Icons.audiotrack_rounded : Icons.movie_rounded, size: 20, color: cs.primary),
              const SizedBox(width: 8),
              Text('${m.isAudio ? 'Audio' : 'Video'} ${m.index + 1}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ]),
            const SizedBox(height: 2),
            Text(info, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.outline)),
            Row(
              children: [
                IconButton(
                  tooltip: m.paused ? 'Putar' : 'Jeda',
                  icon: Icon(m.paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                  onPressed: () async {
                    await MediaTools.toggleOne(widget.tab, m);
                    await Future.delayed(const Duration(milliseconds: 200));
                    _scan();
                  },
                ),
                if (!m.isAudio)
                  IconButton(
                    tooltip: 'Picture-in-picture',
                    icon: const Icon(Icons.picture_in_picture_alt_rounded),
                    onPressed: () async {
                      Navigator.pop(context);
                      await widget.onPip(m);
                    },
                  ),
                IconButton(
                  tooltip: 'Unduh',
                  icon: const Icon(Icons.download_rounded),
                  onPressed: m.src.isEmpty ? null : () => _download(m),
                ),
                IconButton(
                  tooltip: 'Salin link',
                  icon: const Icon(Icons.link_rounded),
                  onPressed: (m.src.isEmpty || m.isBlob)
                      ? null
                      : () {
                          Clipboard.setData(ClipboardData(text: m.src));
                          widget.onMessage('Link media disalin');
                        },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    final items = _items;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: h * 0.8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Row(children: [
              const Expanded(
                child: Text('Pemutar media', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              IconButton(tooltip: 'Segarkan', icon: const Icon(Icons.refresh_rounded), onPressed: _scan),
            ]),
            const SizedBox(height: 4),
            const Text('Kecepatan putar', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final r in _rates)
                  ChoiceChip(
                    label: Text(_rateLabel(r)),
                    selected: _rate == r,
                    onSelected: (_) async {
                      setState(() => _rate = r);
                      await MediaTools.setRate(widget.tab, r);
                    },
                  ),
              ],
            ),
            ValueListenableBuilder<bool>(
              valueListenable: MediaTools.bg,
              builder: (_, on, __) => SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Putar di latar belakang'),
                subtitle: const Text('Lanjutkan audio/video saat app diminimalkan (tampil notifikasi)'),
                value: on,
                onChanged: (v) async {
                  await MediaTools.setBackground(v, widget.tab);
                },
              ),
            ),
            const Divider(),
            if (items == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Tidak ada video atau audio ditemukan di halaman ini.\nPutar medianya dulu, lalu tekan Segarkan.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.outline),
                ),
              )
            else
              for (final m in items) _row(m),
          ],
        ),
      ),
    );
  }
}
