// Fitur pintar (v1.12): ringkasan halaman otomatis dan ekstraksi info halaman.
// Semua berjalan di perangkat (heuristik), tanpa internet dan tanpa AI eksternal.
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'browser_tab.dart';
import 'reader.dart';

class PageSummary {
  final List<String> points;
  final List<String> keywords;
  final int words;
  PageSummary(this.points, this.keywords, this.words);
  int get minutes => (words / 200).round().clamp(1, 999).toInt();
}

class Summarizer {
  static const _stop = <String>{
    // Indonesia
    'yang', 'dan', 'di', 'dengan', 'untuk', 'dari', 'ini', 'itu', 'pada', 'adalah', 'tidak', 'akan',
    'dalam', 'juga', 'atau', 'ke', 'oleh', 'sebagai', 'dapat', 'karena', 'saat', 'telah', 'sudah',
    'bisa', 'lebih', 'para', 'agar', 'mereka', 'kami', 'kita', 'saya', 'anda', 'namun', 'serta',
    'hanya', 'ada', 'sebuah', 'tersebut', 'yaitu', 'maka', 'jika', 'bila', 'setelah', 'sebelum',
    'antara', 'seperti', 'lain', 'masih', 'sangat', 'banyak', 'setiap', 'pun', 'lah', 'kan',
    // English
    'the', 'and', 'of', 'to', 'is', 'in', 'that', 'for', 'with', 'are', 'was', 'this', 'it', 'on',
    'as', 'be', 'by', 'at', 'an', 'or', 'from', 'have', 'has', 'had', 'not', 'but', 'they', 'you',
    'we', 'their', 'will', 'can', 'which', 'were', 'been', 'its', 'also', 'more', 'than', 'into',
    'about', 'there', 'when', 'what', 'who', 'would', 'his', 'her', 'she', 'him', 'one', 'all',
  };

  static final _sentSplit = RegExp(r'(?<=[.!?])\s+(?=[A-Z0-9"“(])');
  static final _wordRe = RegExp(r"[A-Za-zÀ-ÿ]{3,}");

  static PageSummary build(String text, {int maxPoints = 5}) {
    final clean = text.replaceAll('\r', '');
    final allWords = RegExp(r'\S+').allMatches(clean).length;

    final sents = <String>[];
    for (final para in clean.split('\n')) {
      final p = para.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (p.length < 30) continue;
      for (final s in p.split(_sentSplit)) {
        final t = s.trim();
        if (t.length >= 40 && t.length <= 420) sents.add(t);
      }
    }

    final freq = <String, int>{};
    for (final m in _wordRe.allMatches(clean.toLowerCase())) {
      final w = m.group(0)!;
      if (_stop.contains(w)) continue;
      freq[w] = (freq[w] ?? 0) + 1;
    }

    final kw = freq.entries.where((e) => e.value >= 2).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final keywords = kw.take(8).map((e) => e.key).toList();

    if (sents.isEmpty) return PageSummary(const [], keywords, allWords);

    final scored = <MapEntry<int, double>>[];
    for (var i = 0; i < sents.length; i++) {
      final ws = _wordRe
          .allMatches(sents[i].toLowerCase())
          .map((m) => m.group(0)!)
          .where((w) => !_stop.contains(w))
          .toList();
      if (ws.isEmpty) continue;
      var sc = 0.0;
      for (final w in ws) {
        sc += (freq[w] ?? 0).toDouble();
      }
      sc /= math.sqrt(ws.length);
      if (i < 3) sc *= 1.15; // kalimat awal biasanya penting
      scored.add(MapEntry(i, sc));
    }
    scored.sort((a, b) => b.value.compareTo(a.value));
    final pick = scored.take(maxPoints).map((e) => e.key).toList()..sort();
    return PageSummary(pick.map((i) => sents[i]).toList(), keywords, allWords);
  }

  static String _htmlToText(String html) {
    var t = html.replaceAll(RegExp(r'</(p|div|li|h[1-6]|blockquote|tr)>', caseSensitive: false), '\n');
    t = t.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    t = t.replaceAll(RegExp(r'<[^>]*>'), ' ');
    return t
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
  }

  /// Ambil judul + teks utama halaman (artikel kalau terdeteksi, kalau tidak seluruh teks).
  static Future<({String title, String text})?> pageText(BrowserTab t) async {
    final c = t.ctrl;
    if (c == null) return null;
    final a = await Reader.extract(c);
    if (a != null) {
      return (title: a.title.isEmpty ? t.title : a.title, text: _htmlToText(a.html));
    }
    final raw = await t.evalString('(document.body?document.body.innerText:"").slice(0,60000)');
    if (raw.startsWith('Error:') || raw.trim().length < 200) return null;
    return (title: t.title, text: raw);
  }
}

/// Lembar ringkasan halaman.
Future<void> showSummarySheet(BuildContext context, BrowserTab tab) async {
  final data = await Summarizer.pageText(tab);
  if (!context.mounted) return;
  if (data == null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Halaman ini tidak punya cukup teks untuk diringkas')));
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      var n = 5;
      return StatefulBuilder(builder: (ctx, setS) {
        final sum = Summarizer.build(data.text, maxPoints: n);
        final cs = Theme.of(ctx).colorScheme;
        final body = sum.points.map((p) => '• $p').join('\n\n');
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              children: [
                Text(data.title.isEmpty ? 'Ringkasan' : data.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('${sum.words} kata • ±${sum.minutes} mnt baca • ringkasan otomatis di perangkat',
                    style: TextStyle(fontSize: 12, color: cs.outline)),
                const SizedBox(height: 12),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 3, label: Text('Singkat')),
                    ButtonSegment(value: 5, label: Text('Sedang')),
                    ButtonSegment(value: 8, label: Text('Lengkap')),
                  ],
                  selected: {n},
                  onSelectionChanged: (s) => setS(() => n = s.first),
                ),
                const SizedBox(height: 14),
                if (sum.points.isEmpty)
                  const Text('Teks terlalu pendek atau tidak berbentuk kalimat utuh.')
                else
                  SelectableText(body, style: const TextStyle(height: 1.5)),
                if (sum.keywords.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text('Kata kunci', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    for (final k in sum.keywords) Chip(label: Text(k), visualDensity: VisualDensity.compact),
                  ]),
                ],
                const SizedBox(height: 10),
                if (sum.points.isNotEmpty)
                  Row(children: [
                    TextButton.icon(
                      icon: const Icon(Icons.copy_rounded),
                      label: const Text('Salin'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: '${data.title}\n\n$body'));
                        Navigator.pop(ctx);
                      },
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.share_outlined),
                      label: const Text('Bagikan'),
                      onPressed: () => Share.share('${data.title}\n\n$body\n\n${tab.url}'),
                    ),
                  ]),
              ],
            ),
          ),
        );
      });
    },
  );
}

const _extractJs =
    r'''(function(){var L=[],E={},P={},seen={};
var a=document.querySelectorAll("a[href]");
for(var i=0;i<a.length&&L.length<300;i++){var h=a[i].href||"";var t=(a[i].textContent||"").replace(/\s+/g," ").trim().slice(0,80);
if(/^mailto:/i.test(h)){E[h.slice(7).split("?")[0]]=1;continue;}
if(/^tel:/i.test(h)){P[h.slice(4)]=1;continue;}
if(!/^https?:/i.test(h)||seen[h])continue;seen[h]=1;L.push({u:h,t:t});}
var body=(document.body?document.body.innerText:"").slice(0,200000);
var em=body.match(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g)||[];for(var j=0;j<em.length;j++)E[em[j]]=1;
var ph=body.match(/(?:\+62|62|0)8[0-9][\s-]?[0-9]{3,4}[\s-]?[0-9]{3,5}/g)||[];for(var k=0;k<ph.length;k++)P[ph[k].replace(/[\s-]/g,"")]=1;
return JSON.stringify({links:L,emails:Object.keys(E),phones:Object.keys(P)});})()''';

/// Lembar "Ekstrak info": email, nomor telepon, dan tautan di halaman.
Future<void> showExtractSheet(
  BuildContext context,
  BrowserTab tab, {
  required void Function(String url) onOpen,
}) async {
  final raw = await tab.evalString(_extractJs);
  Map<String, dynamic> m;
  try {
    m = jsonDecode(raw) as Map<String, dynamic>;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Gagal membaca isi halaman')));
    }
    return;
  }
  final emails = (m['emails'] as List).map((e) => e.toString()).toList();
  final phones = (m['phones'] as List).map((e) => e.toString()).toList();
  final links = (m['links'] as List)
      .map((e) => Map<String, dynamic>.from(e as Map))
      .map((e) => (u: (e['u'] ?? '').toString(), t: (e['t'] ?? '').toString()))
      .toList();
  if (!context.mounted) return;

  Widget header(BuildContext ctx, String title, List<String> all) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
        child: Row(children: [
          Expanded(
            child: Text('$title (${all.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: all.join('\n')));
              ScaffoldMessenger.of(ctx)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text('$title disalin')));
            },
            child: const Text('Salin semua'),
          ),
        ]),
      );

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final empty = emails.isEmpty && phones.isEmpty && links.isEmpty;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: Text('Ekstrak info halaman',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              if (empty)
                const Padding(padding: EdgeInsets.all(28), child: Text('Tidak ada email, telepon, atau tautan.')),
              if (emails.isNotEmpty) ...[
                header(ctx, 'Email', emails),
                for (final e in emails)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.mail_outline_rounded),
                    title: Text(e),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: e));
                      ScaffoldMessenger.of(ctx)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(const SnackBar(content: Text('Disalin')));
                    },
                  ),
              ],
              if (phones.isNotEmpty) ...[
                header(ctx, 'Telepon', phones),
                for (final p in phones)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.phone_outlined),
                    title: Text(p),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: p));
                      ScaffoldMessenger.of(ctx)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(const SnackBar(content: Text('Disalin')));
                    },
                  ),
              ],
              if (links.isNotEmpty) ...[
                header(ctx, 'Tautan', links.map((e) => e.u).toList()),
                for (final l in links)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.link_rounded),
                    title: Text(l.t.isEmpty ? l.u : l.t, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(l.u, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () {
                      Navigator.pop(ctx);
                      onOpen(l.u);
                    },
                    onLongPress: () {
                      Clipboard.setData(ClipboardData(text: l.u));
                      ScaffoldMessenger.of(ctx)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(const SnackBar(content: Text('Link disalin')));
                    },
                  ),
              ],
            ],
          ),
        ),
      );
    },
  );
}
