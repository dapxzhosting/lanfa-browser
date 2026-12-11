import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' hide Favicon;
import 'store.dart';

/// JS ringan ala Readability: cari blok teks utama, bersihkan, kembalikan JSON.
const _extractJs = r'''(function(){
try{
var D=document,base=location.href;
function txt(e){return(e.textContent||'').replace(/\s+/g,' ').trim();}
function cls(e){var c=e.className;return (typeof c==='string'?c:'')+' '+(e.id||'');}
var NEG=/comment|combx|disqus|footer|footnote|masthead|outbrain|promo|related|scroll|share|shoutbox|sidebar|sponsor|shopping|tags|widget|nav|menu|breadcrumb|social|subscribe|newsletter|popup|modal|cookie|banner|advert|\bads?\b/i;
var POS=/article|body|content|entry|hentry|main|page|post|text|blog|story|paragraph/i;
var STRONG=/comment|footer|share|social|related|sidebar|sponsor|newsletter|subscribe|popup|modal|cookie|advert|promo|outbrain|taboola|breadcrumb|widget|toolbar|pagination/i;
function linkLen(e){var n=0,a=e.querySelectorAll('a');for(var i=0;i<a.length;i++)n+=txt(a[i]).length;return n;}
var scores=new Map();
function init(e){if(!scores.has(e)){var s=0,c=cls(e);if(NEG.test(c))s-=25;if(POS.test(c))s+=25;var t=e.tagName;
if(t==='ARTICLE'||t==='MAIN')s+=15;else if(t==='DIV'||t==='SECTION')s+=5;else if(/^(BLOCKQUOTE|FORM|UL|OL|NAV|ASIDE|HEADER|FOOTER)$/.test(t))s-=5;scores.set(e,s);}return scores.get(e);}
var ps=D.querySelectorAll('p,pre');
for(var i=0;i<ps.length;i++){var t=txt(ps[i]);if(t.length<25)continue;var pa=ps[i].parentElement;if(!pa)continue;
var v=1+(t.split(/[,\u3001\uFF0C]/).length-1)+Math.min(Math.floor(t.length/100),3);
init(pa);scores.set(pa,scores.get(pa)+v);var gp=pa.parentElement;if(gp&&gp!==D.documentElement){init(gp);scores.set(gp,scores.get(gp)+v/2);}}
var best=null,bs=-1e9;
scores.forEach(function(s,e){var L=txt(e).length||1;s=s*(1-Math.min(linkLen(e)/L,1));if(s>bs){bs=s;best=e;}});
if(!best||txt(best).length<250)return null;
var c=best.cloneNode(true);
var kill=c.querySelectorAll('script,style,noscript,iframe,form,nav,aside,footer,button,input,select,textarea,svg,canvas,object,embed,link,meta,dialog,[hidden],[aria-hidden=true]');
for(var i=0;i<kill.length;i++){if(kill[i].parentNode)kill[i].parentNode.removeChild(kill[i]);}
var all=c.querySelectorAll('*');
for(var i=0;i<all.length;i++){var e=all[i];if(!e.parentNode)continue;if(STRONG.test(cls(e))){var L=txt(e).length;if(L<500||linkLen(e)/(L||1)>0.5){e.parentNode.removeChild(e);}}}
function abs(u){try{return new URL(u,base).href;}catch(x){return '';}}
var imgs=c.querySelectorAll('img,source');
for(var i=0;i<imgs.length;i++){var im=imgs[i];var s=im.getAttribute('src')||'';
var lz=im.getAttribute('data-src')||im.getAttribute('data-original')||im.getAttribute('data-lazy-src')||'';
if((!s||/^data:/.test(s))&&lz)s=lz;
if(!s){var ss=im.getAttribute('srcset')||im.getAttribute('data-srcset')||'';if(ss)s=ss.split(',')[0].trim().split(/\s+/)[0];}
if(im.tagName==='SOURCE'){if(im.parentNode)im.parentNode.removeChild(im);continue;}
if(!s){im.parentNode.removeChild(im);continue;}
im.setAttribute('src',abs(s));}
var as=c.querySelectorAll('a[href]');
for(var i=0;i<as.length;i++){var h=as[i].getAttribute('href')||'';if(/^\s*javascript:/i.test(h)||h.charAt(0)==='#'){as[i].removeAttribute('href');}else{as[i].setAttribute('href',abs(h));}}
var el=c.querySelectorAll('*');
for(var i=0;i<el.length;i++){var e=el[i],keep={};var tn=e.tagName;
var names=[];for(var j=0;j<e.attributes.length;j++)names.push(e.attributes[j].name);
for(var j=0;j<names.length;j++){var n=names[j];var ok=(n==='href'&&tn==='A')||(n==='src'&&tn==='IMG')||(n==='alt'&&tn==='IMG')||((n==='colspan'||n==='rowspan')&&(tn==='TD'||tn==='TH'));if(!ok)e.removeAttribute(n);}}
function meta(n){var m=D.querySelector('meta[property="'+n+'"],meta[name="'+n+'"]');return m?(m.getAttribute('content')||'').trim():'';}
var h1=D.querySelector('h1');
var title=meta('og:title')||(h1?txt(h1):'')||D.title||'';
var hs=c.querySelectorAll('h1');for(var i=0;i<hs.length;i++){if(txt(hs[i])===title||txt(hs[i]).length>0){hs[i].parentNode.removeChild(hs[i]);break;}}
var by=meta('author')||meta('article:author');
if(!by){var b=D.querySelector('[rel=author],[itemprop=author],.byline,.author');if(b)by=txt(b);}
if(by.length>80||/^https?:/i.test(by))by='';
var dt='',raw=meta('article:published_time')||meta('og:article:published_time')||meta('date');
if(raw){var d=new Date(raw);if(!isNaN(d.getTime()))dt=d.toLocaleDateString('id-ID',{year:'numeric',month:'long',day:'numeric'});}
var text=txt(c);
if(text.length<200)return null;
return JSON.stringify({title:title,byline:by,site:meta('og:site_name')||location.hostname.replace(/^www\./,''),date:dt,html:c.innerHTML,words:text.split(' ').length});
}catch(e){return null;}
})()''';

class ReaderArticle {
  final String title;
  final String byline;
  final String site;
  final String date;
  final String html;
  final int words;
  ReaderArticle(this.title, this.byline, this.site, this.date, this.html, this.words);

  int get minutes => (words / 200).round().clamp(1, 999).toInt();
}

class Reader {
  /// Ekstrak artikel dari halaman yang sedang terbuka. null = tidak bisa dibaca.
  static Future<ReaderArticle?> extract(InAppWebViewController c) async {
    try {
      final r = await c.evaluateJavascript(source: _extractJs);
      if (r == null) return null;
      final s = r.toString();
      if (s.isEmpty || s == 'null') return null;
      final m = jsonDecode(s) as Map<String, dynamic>;
      return ReaderArticle(
        (m['title'] ?? '') as String,
        (m['byline'] ?? '') as String,
        (m['site'] ?? '') as String,
        (m['date'] ?? '') as String,
        (m['html'] ?? '') as String,
        ((m['words'] ?? 0) as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }

  // Preferensi (disimpan sebagai string lewat Store.getRaw/putRaw)
  static int get size => int.tryParse(Store.getRaw('reader_size') ?? '') ?? 19;
  static String get theme => Store.getRaw('reader_theme') ?? 'light';
  static String get font => Store.getRaw('reader_font') ?? 'serif';
  static void save(int size, String theme, String font) {
    Store.putRaw('reader_size', '$size');
    Store.putRaw('reader_theme', theme);
    Store.putRaw('reader_font', font);
  }
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

const _bgOf = {'light': Color(0xFFFFFFFF), 'sepia': Color(0xFFF4ECD8), 'dark': Color(0xFF121212)};
const _fgOf = {'light': Color(0xFF1B1B1B), 'sepia': Color(0xFF3B2F1E), 'dark': Color(0xFFD8D8D8)};

class ReaderPage extends StatefulWidget {
  final ReaderArticle article;
  final String url;
  final void Function(String url) onOpenLink;
  const ReaderPage({super.key, required this.article, required this.url, required this.onOpenLink});

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  late int _size = Reader.size;
  late String _theme = Reader.theme;
  late String _font = Reader.font;
  InAppWebViewController? _c;
  bool _loaded = false;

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
</style></head><body>
<div class="s">${_esc(a.site)}</div>
<h1 class="t">${_esc(a.title)}</h1>
<div class="m">$meta</div>
${a.html}
<script>function setPrefs(s,t,f){var h=document.documentElement;h.style.setProperty('--fs',s+'px');h.setAttribute('data-theme',t);h.setAttribute('data-font',f);}</script>
</body></html>''';
  }

  void _apply() {
    Reader.save(_size, _theme, _font);
    _c?.evaluateJavascript(source: "setPrefs($_size,'$_theme','$_font')");
    setState(() {});
  }

  void _openPrefs() {
    showModalBottomSheet(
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
              tooltip: 'Tampilan',
              icon: const Icon(Icons.text_fields_rounded),
              onPressed: _openPrefs),
          IconButton(
            tooltip: 'Tutup mode baca',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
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
        onWebViewCreated: (c) => _c = c,
        onLoadStop: (c, u) => _loaded = true,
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
