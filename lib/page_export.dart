// Konten & offline (v1.11): ekspor halaman ke PDF dan screenshot halaman penuh.
// Dipakai juga oleh pemutar media dan halaman offline untuk menyimpan berkas
// ke folder Unduhan (memakai mesin 'publish' yang sama dengan pengelola unduhan).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';
import 'browser_tab.dart';
import 'store.dart';
import 'log.dart';

/// Nama berkas aman dari judul halaman.
String safeFileName(String s, {int max = 60}) {
  var t = s.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.isEmpty) t = 'halaman';
  if (t.length > max) t = t.substring(0, max).trim();
  return t;
}

String stamp([DateTime? d]) {
  final n = d ?? DateTime.now();
  String p(int v) => v.toString().padLeft(2, '0');
  return '${n.year}${p(n.month)}${p(n.day)}_${p(n.hour)}${p(n.minute)}${p(n.second)}';
}

String fmtBytes(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  if (b < 1024 * 1024 * 1024) return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(b / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

class FileOut {
  static const _ch = MethodChannel('lanfa/dl2');

  /// Salin berkas ke folder Unduhan (atau folder tujuan pilihan). Hasil: URI.
  static Future<String?> publish(String src, String name, String mime) async {
    try {
      await _ch.invokeMethod('perms');
    } catch (e, s) { logErr(e, s); }
    return _ch.invokeMethod<String>('publish', {
      'src': src,
      'name': name,
      'mime': mime,
      'tree': Store.dlFolder,
    });
  }

  static Future<bool> open(String uri, String mime) async {
    try {
      return (await _ch.invokeMethod<bool>('open', {'uri': uri, 'mime': mime})) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<File> temp(String name) async {
    final d = await getTemporaryDirectory();
    return File('${d.path}/$name');
  }
}

/// Dialog kemajuan sederhana untuk pekerjaan yang butuh beberapa detik.
Future<T?> runWithProgress<T>(
  BuildContext context,
  String title,
  Future<T> Function(ValueNotifier<String> status) job,
) async {
  final status = ValueNotifier<String>('Mempersiapkan…');
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(title),
        content: ValueListenableBuilder<String>(
          valueListenable: status,
          builder: (_, s, __) => Row(
            children: [
              const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3)),
              const SizedBox(width: 16),
              Expanded(child: Text(s)),
            ],
          ),
        ),
      ),
    ),
  );
  T? out;
  try {
    out = await job(status);
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
  return out;
}

class PageExport {
  /// PDF: membuka dialog cetak Android -> pilih "Simpan sebagai PDF".
  static Future<bool> printPdf(BrowserTab t) async {
    final c = t.ctrl;
    if (c == null || t.isHome) return false;
    try {
      await c.printCurrentPage();
      return true;
    } catch (_) {
      return false;
    }
  }

  static const _hideFixedJs =
      r'''(function(){var a=document.querySelectorAll('*'),n=0;for(var i=0;i<a.length;i++){var e=a[i],p='';try{p=getComputedStyle(e).position;}catch(x){}if(p==='fixed'||p==='sticky'){e.setAttribute('data-lx-v',e.style.visibility||'-');e.style.setProperty('visibility','hidden','important');n++;}}return n;})()''';

  static const _showFixedJs =
      r'''(function(){var a=document.querySelectorAll('[data-lx-v]');for(var i=0;i<a.length;i++){var e=a[i],v=e.getAttribute('data-lx-v');e.style.removeProperty('visibility');if(v!=='-')e.style.visibility=v;e.removeAttribute('data-lx-v');}return a.length;})()''';

  static Future<ui.Image> _decode(Uint8List b) async {
    final codec = await ui.instantiateImageCodec(b);
    final f = await codec.getNextFrame();
    codec.dispose();
    return f.image;
  }

  /// Screenshot seluruh halaman dengan menggulir & menyambung potongan layar.
  /// Hasil: PNG (lebar 720 px). null = gagal.
  static Future<Uint8List?> fullShot(BrowserTab t, ValueNotifier<String> status) async {
    final c = t.ctrl;
    if (c == null || t.isHome) return null;

    Map<String, dynamic> dims;
    try {
      final raw = await c.evaluateJavascript(
          source: 'JSON.stringify({w:window.innerWidth,h:window.innerHeight,'
              'H:Math.max(document.documentElement.scrollHeight,document.body?document.body.scrollHeight:0),'
              'y:window.scrollY||0})');
      dims = jsonDecode(raw.toString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
    final vw = (dims['w'] as num).toDouble();
    final vh = (dims['h'] as num).toDouble();
    final origY = (dims['y'] as num).toDouble();
    var total = (dims['H'] as num).toDouble();
    if (vw <= 0 || vh <= 0) return null;

    // Batas tinggi hasil ~16.000 px supaya tidak kehabisan memori.
    const outWidth = 720.0;
    final k0 = outWidth / vw;
    final maxCss = 16000 / k0;
    if (total > maxCss) total = maxCss;
    if (total < vh) total = vh;

    final ys = <double>[];
    var y = 0.0;
    while (y < total - 1 && ys.length < 40) {
      ys.add(y);
      y += vh;
    }
    if (ys.isEmpty) ys.add(0);

    final slices = <(double, Uint8List)>[];
    var hidden = false;
    try {
      await c.evaluateJavascript(source: "document.documentElement.style.scrollBehavior='auto';");
      for (var i = 0; i < ys.length; i++) {
        status.value = 'Mengambil bagian ${i + 1} dari ${ys.length}…';
        final double target = ys[i] > total - vh ? total - vh : ys[i];
        await c.evaluateJavascript(source: 'window.scrollTo(0,$target);');
        await Future.delayed(const Duration(milliseconds: 380));
        final real = await c.evaluateJavascript(source: 'window.scrollY||0');
        final double actual = real is num ? real.toDouble() : (double.tryParse('$real') ?? target);
        if (i == 1 && !hidden) {
          // Elemen fixed/sticky hanya ditampilkan di potongan pertama.
          hidden = true;
          await c.evaluateJavascript(source: _hideFixedJs);
          await Future.delayed(const Duration(milliseconds: 120));
        }
        final b = await c.takeScreenshot(
          screenshotConfiguration: ScreenshotConfiguration(snapshotWidth: outWidth),
        );
        if (b == null) continue;
        slices.add((actual, b));
      }
    } catch (_) {
      // lanjut ke penyusunan dengan potongan yang sudah ada
    } finally {
      try {
        if (hidden) await c.evaluateJavascript(source: _showFixedJs);
        await c.evaluateJavascript(
            source: "window.scrollTo(0,$origY);document.documentElement.style.scrollBehavior='';");
      } catch (e, s) { logErr(e, s); }
    }
    if (slices.isEmpty) return null;

    status.value = 'Menyusun gambar…';
    final first = await _decode(slices.first.$2);
    final k = first.width / vw;
    final outW = first.width;
    var outH = (total * k).ceil();
    if (outH < first.height) outH = first.height;
    final rec = ui.PictureRecorder();
    final cv = Canvas(rec);
    cv.drawColor(const Color(0xFFFFFFFF), BlendMode.src);
    cv.drawImage(first, Offset(0, slices.first.$1 * k), Paint());
    first.dispose();
    for (var i = 1; i < slices.length; i++) {
      final im = await _decode(slices[i].$2);
      cv.drawImage(im, Offset(0, slices[i].$1 * k), Paint());
      im.dispose();
    }
    final pic = rec.endRecording();
    final img = await pic.toImage(outW, outH);
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    pic.dispose();
    if (bd == null) return null;
    return bd.buffer.asUint8List();
  }

  /// Ambil screenshot penuh lalu simpan ke Unduhan. Hasil: URI atau null.
  static Future<String?> saveFullShot(BrowserTab t, ValueNotifier<String> status) async {
    final png = await fullShot(t, status);
    if (png == null) return null;
    status.value = 'Menyimpan…';
    final name = '${safeFileName(t.title)}_${stamp()}.png';
    final f = await FileOut.temp('shot_${DateTime.now().millisecondsSinceEpoch}.png');
    await f.writeAsBytes(png, flush: true);
    try {
      return await FileOut.publish(f.path, name, 'image/png');
    } finally {
      try {
        await f.delete();
      } catch (e, s) { logErr(e, s); }
    }
  }
}
