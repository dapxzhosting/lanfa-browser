// Konten & offline (v1.11): mode baca lanjut.
// Baca keras (text-to-speech), sorot teks yang tersimpan per artikel, dan
// ekspor artikel ke PDF. Memakai ekstraksi artikel dari reader.dart.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:share_plus/share_plus.dart';
import 'reader.dart';
import 'store.dart';
import 'log.dart';

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

const _bgOf = {'light': Color(0xFFFFFFFF), 'sepia': Color(0xFFF4ECD8), 'dark': Color(0xFF121212)};
const _fgOf = {'light': Color(0xFF1B1B1B), 'sepia': Color(0xFF3B2F1E), 'dark': Color(0xFFD8D8D8)};
const _hlColors = {'y': Color(0xFFFFF176), 'g': Color(0xFFA5D6A7), 'p': Color(0xFFF8BBD0)};

/// JS di dalam halaman baca: daftar paragraf, sorotan, dan penanda baca keras.
const _readJs = r'''(function(){
var A=document.getElementById("lx-art");
window.setPrefs=function(s,t,f){var h=document.documentElement;h.style.setProperty("--fs",s+"px");h.setAttribute("data-theme",t);h.setAttribute("data-font",f);};
function paras(){var all=A.querySelectorAll("p,h2,h3,h4,h5,h6,li,pre,figcaption,blockquote,td,th"),out=[];
for(var i=0;i<all.length;i++){var e=all[i];
if(e.querySelector("p,li,blockquote,pre,h2,h3,h4,h5,h6,figcaption,td,th"))continue;
var t=(e.textContent||"").replace(/\s+/g," ").trim();if(t.length<2)continue;out.push(e);}
return out;}
window.lxParas=function(){window.__lxP=paras();
return JSON.stringify(window.__lxP.map(function(e){return (e.textContent||"").replace(/\s+/g," ").trim();}));};
window.lxSay=function(i){var p=document.querySelectorAll(".tts-now");for(var k=0;k<p.length;k++)p[k].classList.remove("tts-now");
var e=window.__lxP&&window.__lxP[i];if(!e)return 0;e.classList.add("tts-now");
try{e.scrollIntoView({block:"center",behavior:"smooth"});}catch(x){e.scrollIntoView();}return 1;};
function tn(){var w=document.createTreeWalker(A,NodeFilter.SHOW_TEXT,null),a=[],n;while((n=w.nextNode()))a.push(n);return a;}
function offs(node,off){var r=document.createRange();r.selectNodeContents(A);r.setEnd(node,off);return r.toString().length;}
function wrap(s,e,c,id){var nodes=tn(),pos=0;
for(var i=0;i<nodes.length;i++){var n=nodes[i],L=n.nodeValue.length,a=pos,b=pos+L;pos=b;
if(b<=s||a>=e)continue;
var from=Math.max(s,a)-a,to=Math.min(e,b)-a;if(to<=from)continue;
var mid=n;if(from>0)mid=n.splitText(from);
if(to-from<mid.nodeValue.length)mid.splitText(to-from);
var m=document.createElement("mark");m.className="hl-"+c;m.setAttribute("data-h",id);
mid.parentNode.insertBefore(m,mid);m.appendChild(mid);}}
window.lxHl=function(c){var sel=window.getSelection();
if(!sel||sel.rangeCount===0||sel.isCollapsed)return null;
var r=sel.getRangeAt(0);if(!A.contains(r.commonAncestorContainer))return null;
var s=offs(r.startContainer,r.startOffset),e=offs(r.endContainer,r.endOffset);
var t=sel.toString().replace(/\s+/g," ").trim();if(e<=s||!t)return null;
var id="h"+Date.now().toString(36)+Math.floor(Math.random()*1000);
wrap(s,e,c,id);sel.removeAllRanges();
return JSON.stringify({id:id,s:s,e:e,t:t.slice(0,300),c:c});};
window.lxApply=function(list){var len=A.textContent.length;
for(var i=0;i<list.length;i++){var h=list[i];if(h.e>len||h.s>=h.e)continue;
var seg=A.textContent.substring(h.s,h.e).replace(/\s+/g," ").trim();
if(seg.slice(0,40)!==(h.t||"").slice(0,40))continue;
wrap(h.s,h.e,h.c,h.id);}};
window.lxRemove=function(id){var ms=document.querySelectorAll('mark[data-h="'+id+'"]');
for(var i=0;i<ms.length;i++){var m=ms[i],p=m.parentNode;while(m.firstChild)p.insertBefore(m.firstChild,m);p.removeChild(m);p.normalize();}};
window.lxGoto=function(id){var m=document.querySelector('mark[data-h="'+id+'"]');if(!m)return 0;
try{m.scrollIntoView({block:"center",behavior:"smooth"});}catch(x){m.scrollIntoView();}return 1;};
A.addEventListener("click",function(ev){var t=ev.target;var m=t&&t.closest?t.closest("mark[data-h]"):null;
if(m&&window.flutter_inappwebview){window.flutter_inappwebview.callHandler("LanfaRead",{t:"mark",id:m.getAttribute("data-h")});}});
})();''';

class _Hl {
  final String id;
  final int s;
  final int e;
  final String t;
  final String c;
  _Hl(this.id, this.s, this.e, this.t, this.c);

  Map<String, dynamic> toJson() => {'id': id, 's': s, 'e': e, 't': t, 'c': c};

  factory _Hl.fromJson(Map<String, dynamic> j) => _Hl(
        (j['id'] ?? '') as String,
        (j['s'] as num).toInt(),
        (j['e'] as num).toInt(),
        (j['t'] ?? '') as String,
        (j['c'] ?? 'y') as String,
      );
}

String _hash(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16);
}

class ReaderPlusPage extends StatefulWidget {
  final ReaderArticle article;
  final String url;
  final void Function(String url) onOpenLink;
  const ReaderPlusPage({super.key, required this.article, required this.url, required this.onOpenLink});

  @override
  State<ReaderPlusPage> createState() => _ReaderPlusPageState();
}

class _ReaderPlusPageState extends State<ReaderPlusPage> {
  late int _size = Reader.size;
  late String _theme = Reader.theme;
  late String _font = Reader.font;
  InAppWebViewController? _c;
  bool _loaded = false;

  // Baca keras
  final FlutterTts _tts = FlutterTts();
  List<String> _paras = [];
  bool _bar = false;
  bool _speaking = false;
  int _idx = -1; // -1 = judul
  int _gen = 0;
  double _speed = 1.0;
  late String _lang = _guessLang();
  static const _speeds = <double>[0.75, 1.0, 1.25, 1.5, 2.0];

  int _scrollY = 0;
  String get _posKey => 'rp_${_hash(widget.url.split('#').first)}';

  // Sorotan
  List<_Hl> _hl = [];
  String get _hlKey => 'hl_${_hash(widget.url.split('#').first)}';

  @override
  void initState() {
    super.initState();
    _hl = _loadHl();
    _initTts();
  }

  @override
  void dispose() {
    _gen++;
    if (_scrollY > 40) Store.putRaw(_posKey, '$_scrollY');
    try {
      _tts.stop();
    } catch (e, s) { logErr(e, s); }
    super.dispose();
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 3)));
  }

  // ---------- HTML ----------
  String _html() {
    final a = widget.article;
    final meta = [
      if (a.byline.isNotEmpty) a.byline,
      if (a.date.isNotEmpty) a.date,
      '${a.minutes} mnt baca',
    ].map(_esc).join(' • ');
    return '''<!DOCTYPE html><html data-theme="$_theme" data-font="$_font" style="--fs:${_size}px">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<style>
:root{--bg:#fff;--fg:#1b1b1b;--mut:#6b6b6b;--lnk:#1a5fd0;--bd:#e3e3e3}
[data-theme=sepia]{--bg:#f4ecd8;--fg:#3b2f1e;--mut:#7a6a52;--lnk:#8a4b08;--bd:#dccfae}
[data-theme=dark]{--bg:#121212;--fg:#d8d8d8;--mut:#9a9a9a;--lnk:#8ab4f8;--bd:#2c2c2c}
html{background:var(--bg)}
body{margin:0;padding:20px 18px 64px;max-width:720px;margin-inline:auto;color:var(--fg);background:var(--bg);font-size:var(--fs);line-height:1.7;word-wrap:break-word;overflow-wrap:anywhere}
[data-font=serif] body{font-family:Georgia,'Noto Serif',serif}
[data-font=sans] body{font-family:system-ui,Roboto,'Helvetica Neue',sans-serif}
h1.t{font-size:1.5em;line-height:1.25;margin:.2em 0 .4em}
.m{color:var(--mut);font-size:.72em;margin-bottom:1.6em;padding-bottom:1em;border-bottom:1px solid var(--bd)}
.s{color:var(--mut);font-size:.7em;letter-spacing:.04em;text-transform:uppercase}
h2,h3,h4{line-height:1.3;margin:1.5em 0 .5em}
a{color:var(--lnk)}img,video{max-width:100%;height:auto;border-radius:8px}
figure{margin:1.2em 0}figcaption{color:var(--mut);font-size:.8em}
blockquote{margin:1em 0;padding:.1em 1em;border-left:3px solid var(--bd);color:var(--mut)}
pre,code{font-family:ui-monospace,Menlo,monospace;font-size:.85em}pre{overflow-x:auto;background:rgba(127,127,127,.12);padding:12px;border-radius:8px}
table{border-collapse:collapse;display:block;overflow-x:auto}td,th{border:1px solid var(--bd);padding:6px 10px}
mark{color:#111;border-radius:3px;padding:0 1px;-webkit-print-color-adjust:exact;print-color-adjust:exact}
mark.hl-y{background:#fff176}mark.hl-g{background:#a5d6a7}mark.hl-p{background:#f8bbd0}
.tts-now{background:rgba(255,193,7,.22);box-shadow:0 0 0 4px rgba(255,193,7,.22);border-radius:4px}
.src{display:none}
@media print{
html[data-theme]{--bg:#fff;--fg:#111;--mut:#555;--lnk:#111;--bd:#ccc}
body{max-width:none;padding:0 4px}
.tts-now{background:none;box-shadow:none}
.src{display:block;margin-top:2em;padding-top:.6em;border-top:1px solid #ccc;color:#555;font-size:.7em;word-break:break-all}
a{text-decoration:none}
}
</style></head><body>
<div class="s">${_esc(a.site)}</div>
<h1 class="t">${_esc(a.title)}</h1>
<div class="m">$meta</div>
<article id="lx-art">${a.html}</article>
<div class="src">Sumber: ${_esc(widget.url)}</div>
<script>$_readJs</script>
</body></html>''';
  }

  void _apply() {
    Reader.save(_size, _theme, _font);
    _c?.evaluateJavascript(source: "setPrefs($_size,'$_theme','$_font')");
    setState(() {});
  }

  // ---------- Sorotan ----------
  List<_Hl> _loadHl() {
    try {
      final raw = jsonDecode(Store.getRaw(_hlKey) ?? '[]') as List;
      return raw.map((e) => _Hl.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {
      return <_Hl>[];
    }
  }

  Future<void> _saveHl() async {
    if (_hl.isEmpty) {
      await Store.putRaw(_hlKey, '[]');
    } else {
      await Store.putRaw(_hlKey, jsonEncode(_hl.map((e) => e.toJson()).toList()));
    }
  }

  Future<void> _highlight(String color) async {
    final r = await _c?.evaluateJavascript(source: 'lxHl("$color")');
    if (r == null || r.toString() == 'null' || r.toString().isEmpty) {
      _snack('Pilih teks artikel dulu, lalu pilih Sorot');
      return;
    }
    try {
      final m = Map<String, dynamic>.from(jsonDecode(r.toString()) as Map);
      _hl.add(_Hl.fromJson(m));
      await _saveHl();
      if (mounted) setState(() {});
    } catch (e, s) { logErr(e, s); }
  }

  Future<void> _removeHl(String id) async {
    await _c?.evaluateJavascript(source: 'lxRemove("$id")');
    _hl.removeWhere((e) => e.id == id);
    await _saveHl();
    if (mounted) setState(() {});
  }

  void _exportHl() {
    if (_hl.isEmpty) {
      _snack('Belum ada sorotan');
      return;
    }
    final a = widget.article;
    final b = StringBuffer('# ${a.title}\n\nSumber: ${widget.url}\n\n');
    for (final h in _hl) {
      b.writeln('> ${h.t}\n');
    }
    Share.share(b.toString(), subject: a.title);
  }

  Future<void> _clearHl() async {
    for (final h in List<_Hl>.from(_hl)) {
      await _c?.evaluateJavascript(source: 'lxRemove("${h.id}")');
    }
    _hl.clear();
    await _saveHl();
    if (mounted) setState(() {});
  }

  void _markSheet(String id) {
    _Hl? h;
    for (final e in _hl) {
      if (e.id == id) h = e;
    }
    if (h == null || !mounted) return;
    final hh = h;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(hh.t, maxLines: 6, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 12),
              Row(children: [
                TextButton.icon(
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Salin'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: hh.t));
                    Navigator.pop(ctx);
                    _snack('Teks disalin');
                  },
                ),
                TextButton.icon(
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Hapus sorotan'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _removeHl(hh.id);
                  },
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  void _hlSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
                  child: Row(children: [
                    Expanded(
                      child: Text('Sorotan (${_hl.length})',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    ),
                    if (_hl.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _hl.map((e) => e.t).join('\n\n')));
                          Navigator.pop(ctx);
                          _snack('Semua sorotan disalin');
                        },
                        child: const Text('Salin semua'),
                      ),
                  ]),
                ),
                if (_hl.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(28),
                    child: Text(
                      'Belum ada sorotan.\nBlok teks di artikel lalu pilih "Sorot" di menu yang muncul.',
                      textAlign: TextAlign.center,
                    ),
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final h in _hl)
                          ListTile(
                            leading: CircleAvatar(radius: 7, backgroundColor: _hlColors[h.c] ?? _hlColors['y']),
                            title: Text(h.t, maxLines: 3, overflow: TextOverflow.ellipsis),
                            onTap: () {
                              Navigator.pop(ctx);
                              _c?.evaluateJavascript(source: 'lxGoto("${h.id}")');
                            },
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline_rounded),
                              onPressed: () async {
                                await _removeHl(h.id);
                                setS(() {});
                              },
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
    );
  }

  // ---------- Baca keras ----------
  String _guessLang() {
    final plain = widget.article.html.replaceAll(RegExp(r'<[^>]*>'), ' ');
    var sample = '${widget.article.title} $plain'.toLowerCase();
    if (sample.length > 1500) sample = sample.substring(0, 1500);
    const idw = {'yang', 'dan', 'di', 'dengan', 'untuk', 'dari', 'ini', 'itu', 'pada', 'adalah', 'tidak', 'akan', 'dalam', 'juga', 'atau'};
    const enw = {'the', 'and', 'of', 'to', 'is', 'in', 'that', 'for', 'with', 'are', 'was', 'this', 'it', 'on', 'as'};
    var a = 0;
    var b = 0;
    for (final m in RegExp(r'[a-z]+').allMatches(sample)) {
      final w = m.group(0)!;
      if (idw.contains(w)) a++;
      if (enw.contains(w)) b++;
    }
    return a >= b ? 'id-ID' : 'en-US';
  }

  double get _rate => (0.5 * _speed).clamp(0.2, 1.0).toDouble();

  String get _intro {
    final a = widget.article;
    return a.byline.isEmpty ? '${a.title}.' : '${a.title}. ${a.byline}.';
  }

  Future<void> _initTts() async {
    try {
      await _tts.awaitSpeakCompletion(true);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
    } catch (e, s) { logErr(e, s); }
  }

  Future<void> _ensureParas() async {
    if (_paras.isNotEmpty) return;
    try {
      final raw = await _c?.evaluateJavascript(source: 'lxParas()');
      if (raw != null) {
        final l = jsonDecode(raw.toString()) as List;
        _paras = l.map((e) => e.toString()).toList();
      }
    } catch (e, s) { logErr(e, s); }
  }

  List<String> _chunks(String t) {
    const max = 3000;
    if (t.length <= max) return [t];
    final out = <String>[];
    var rest = t;
    while (rest.length > max) {
      var cut = [
        rest.lastIndexOf('. ', max),
        rest.lastIndexOf('! ', max),
        rest.lastIndexOf('? ', max),
        rest.lastIndexOf(', ', max),
      ].reduce((a, b) => a > b ? a : b);
      if (cut < max ~/ 2) cut = rest.lastIndexOf(' ', max);
      if (cut < 1) cut = max;
      out.add(rest.substring(0, cut + 1).trim());
      rest = rest.substring(cut + 1).trim();
    }
    if (rest.isNotEmpty) out.add(rest);
    return out;
  }

  Future<void> _speakFrom(int start) async {
    if (!_loaded) {
      _snack('Halaman masih dimuat');
      return;
    }
    await _ensureParas();
    if (!mounted) return;
    if (_paras.isEmpty) {
      _snack('Tidak ada teks yang bisa dibaca');
      return;
    }
    final gen = ++_gen;
    try {
      await _tts.stop();
      final ok = await _tts.setLanguage(_lang);
      if (ok != 1 && ok != true) {
        _snack('Suara ${_lang == 'id-ID' ? 'Indonesia' : 'Inggris'} belum terpasang, memakai suara bawaan');
      }
      await _tts.setSpeechRate(_rate);
    } catch (e, s) { logErr(e, s); }
    if (!mounted || gen != _gen) return;
    setState(() {
      _speaking = true;
      _bar = true;
    });
    try {
      for (var i = start; i < _paras.length; i++) {
        if (gen != _gen || !mounted) return;
        setState(() => _idx = i);
        String text;
        if (i < 0) {
          text = _intro;
        } else {
          await _c?.evaluateJavascript(source: 'lxSay($i)');
          text = _paras[i];
        }
        for (final chunk in _chunks(text)) {
          if (gen != _gen || !mounted) return;
          await _tts.speak(chunk).timeout(const Duration(minutes: 8), onTimeout: () => 0);
        }
      }
      if (gen == _gen && mounted) {
        await _c?.evaluateJavascript(source: 'lxSay(-1)');
        setState(() {
          _speaking = false;
          _idx = -1;
        });
      }
    } catch (_) {
      if (gen == _gen && mounted) setState(() => _speaking = false);
    }
  }

  Future<void> _pause() async {
    _gen++;
    try {
      await _tts.stop();
    } catch (e, s) { logErr(e, s); }
    if (mounted) setState(() => _speaking = false);
  }

  Future<void> _toggleSpeak() async {
    if (_speaking) {
      await _pause();
    } else {
      await _speakFrom(_idx);
    }
  }

  Future<void> _skip(int d) async {
    await _ensureParas();
    if (_paras.isEmpty) return;
    var n = _idx + d;
    if (n < -1) n = -1;
    if (n > _paras.length - 1) n = _paras.length - 1;
    if (_speaking) {
      await _speakFrom(n);
    } else {
      setState(() => _idx = n);
      _c?.evaluateJavascript(source: 'lxSay($n)');
    }
  }

  Future<void> _setSpeed(double v) async {
    _speed = v;
    try {
      await _tts.setSpeechRate(_rate);
    } catch (e, s) { logErr(e, s); }
    if (_speaking) {
      await _speakFrom(_idx);
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _setLang(String v) async {
    _lang = v;
    if (_speaking) {
      await _speakFrom(_idx);
    } else if (mounted) {
      setState(() {});
    }
  }

  String _speedLabel(double s) => s == s.roundToDouble() ? '${s.toInt()}x' : '${s}x';

  Widget _ttsBar(Color bg, Color fg) {
    final progress = _paras.isEmpty
        ? 'Siap membaca'
        : (_idx < 0 ? 'Judul' : 'Paragraf ${_idx + 1} dari ${_paras.length}');
    return Material(
      color: bg,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Sebelumnya',
                icon: Icon(Icons.skip_previous_rounded, color: fg),
                onPressed: () => _skip(-1),
              ),
              IconButton.filled(
                tooltip: _speaking ? 'Jeda' : 'Putar',
                icon: Icon(_speaking ? Icons.pause_rounded : Icons.play_arrow_rounded),
                onPressed: _toggleSpeak,
              ),
              IconButton(
                tooltip: 'Berikutnya',
                icon: Icon(Icons.skip_next_rounded, color: fg),
                onPressed: () => _skip(1),
              ),
              Expanded(
                child: Text(progress,
                    textAlign: TextAlign.center, style: TextStyle(color: fg, fontSize: 12)),
              ),
              PopupMenuButton<double>(
                tooltip: 'Kecepatan baca',
                initialValue: _speed,
                onSelected: _setSpeed,
                itemBuilder: (_) => [
                  for (final s in _speeds) PopupMenuItem<double>(value: s, child: Text(_speedLabel(s))),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  child: Text(_speedLabel(_speed),
                      style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Bahasa suara',
                initialValue: _lang,
                onSelected: _setLang,
                itemBuilder: (_) => const [
                  PopupMenuItem<String>(value: 'id-ID', child: Text('Indonesia')),
                  PopupMenuItem<String>(value: 'en-US', child: Text('English')),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  child: Text(_lang == 'id-ID' ? 'ID' : 'EN',
                      style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- Ekspor PDF ----------
  Future<void> _exportPdf() async {
    try {
      await _c?.evaluateJavascript(source: 'lxSay(-1)');
      await _c?.printCurrentPage();
      _snack('Di dialog cetak, pilih "Simpan sebagai PDF"');
    } catch (_) {
      _snack('Gagal membuka dialog cetak');
    }
  }

  // ---------- Tampilan ----------
  void _openPrefs() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Ukuran teks ($_size)', style: const TextStyle(fontWeight: FontWeight.w600)),
                Slider(
                  value: _size.toDouble(),
                  min: 14,
                  max: 30,
                  divisions: 16,
                  onChanged: (v) {
                    _size = v.round();
                    setS(() {});
                    _apply();
                  },
                ),
                const SizedBox(height: 8),
                const Text('Tema', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'light', label: Text('Terang')),
                    ButtonSegment(value: 'sepia', label: Text('Sepia')),
                    ButtonSegment(value: 'dark', label: Text('Gelap')),
                  ],
                  selected: {_theme},
                  onSelectionChanged: (s) {
                    _theme = s.first;
                    setS(() {});
                    _apply();
                  },
                ),
                const SizedBox(height: 16),
                const Text('Font', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'serif', label: Text('Serif')),
                    ButtonSegment(value: 'sans', label: Text('Sans')),
                  ],
                  selected: {_font},
                  onSelectionChanged: (s) {
                    _font = s.first;
                    setS(() {});
                    _apply();
                  },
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
    final bg = _bgOf[_theme] ?? Colors.white;
    final fg = _fgOf[_theme] ?? Colors.black;
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        foregroundColor: fg,
        surfaceTintColor: Colors.transparent,
        title: Text(widget.article.site, style: const TextStyle(fontSize: 16)),
        actions: [
          IconButton(
            tooltip: _bar ? 'Tutup baca keras' : 'Baca keras',
            icon: Icon(Icons.headphones_rounded,
                color: _bar ? Theme.of(context).colorScheme.primary : null),
            onPressed: () {
              if (_bar) {
                _pause();
                setState(() => _bar = false);
              } else {
                setState(() => _bar = true);
                _speakFrom(_idx);
              }
            },
          ),
          IconButton(tooltip: 'Tampilan', icon: const Icon(Icons.text_fields_rounded), onPressed: _openPrefs),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'pdf') _exportPdf();
              if (v == 'hl') _hlSheet();
              if (v == 'clr') _clearHl();
              if (v == 'md') _exportHl();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'pdf', child: Text('Ekspor ke PDF')),
              PopupMenuItem(value: 'hl', child: Text('Daftar sorotan (${_hl.length})')),
              if (_hl.isNotEmpty) const PopupMenuItem(value: 'md', child: Text('Ekspor sorotan (Markdown)')),
              if (_hl.isNotEmpty) const PopupMenuItem(value: 'clr', child: Text('Hapus semua sorotan')),
            ],
          ),
          IconButton(
            tooltip: 'Tutup mode baca',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      bottomNavigationBar: _bar ? _ttsBar(bg, fg) : null,
      body: InAppWebView(
        initialData: InAppWebViewInitialData(
          data: _html(),
          baseUrl: WebUri(widget.url),
          mimeType: 'text/html',
          encoding: 'utf-8',
        ),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          useShouldOverrideUrlLoading: true,
          supportZoom: false,
          transparentBackground: true,
        ),
        contextMenu: ContextMenu(
          menuItems: [
            ContextMenuItem(id: 1, title: 'Sorot kuning', action: () => _highlight('y')),
            ContextMenuItem(id: 2, title: 'Sorot hijau', action: () => _highlight('g')),
            ContextMenuItem(id: 3, title: 'Sorot merah muda', action: () => _highlight('p')),
          ],
        ),
        onWebViewCreated: (c) {
          _c = c;
          c.addJavaScriptHandler(
            handlerName: 'LanfaRead',
            callback: (args) {
              if (args.isNotEmpty && args[0] is Map) {
                final m = Map<String, dynamic>.from(args[0] as Map);
                if (m['t'] == 'mark') _markSheet((m['id'] ?? '').toString());
              }
              return null;
            },
          );
        },
        onScrollChanged: (c, x, y) {
          _scrollY = y;
        },
        onLoadStop: (c, u) async {
          _loaded = true;
          if (_hl.isNotEmpty) {
            await c.evaluateJavascript(
                source: 'lxApply(${jsonEncode(_hl.map((e) => e.toJson()).toList())})');
          }
          final saved = int.tryParse(Store.getRaw(_posKey) ?? '') ?? 0;
          if (saved > 40) {
            await Future.delayed(const Duration(milliseconds: 250));
            await c.scrollTo(x: 0, y: saved);
          }
        },
        shouldOverrideUrlLoading: (c, a) async {
          final u = a.request.url?.toString() ?? '';
          if (!_loaded || u.startsWith('data:') || u == 'about:blank') {
            return NavigationActionPolicy.ALLOW;
          }
          if (u.startsWith('http')) {
            Navigator.pop(context);
            widget.onOpenLink(u);
          }
          return NavigationActionPolicy.CANCEL;
        },
      ),
    );
  }
}
