import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:lanfa_browser/adblock.dart';
import 'package:lanfa_browser/browser_tab.dart';
import 'package:lanfa_browser/diagnose.dart';
import 'package:lanfa_browser/error_page.dart';
import 'package:lanfa_browser/extras.dart';
import 'package:lanfa_browser/smart.dart';

void main() {
  extrasTests();
  errorTests();
  diagTests();
  group('parseFilterText', () {
    test('aturan jaringan || menjadi host terblokir', () {
      final r = parseFilterText('||ads.example.com^');
      expect(r['hosts'], contains('ads.example.com'));
    });

    test('aturan pengecualian @@ masuk daftar allow', () {
      final r = parseFilterText('@@||ok.example.com^');
      expect(r['allow'], contains('ok.example.com'));
      expect(r['hosts'], isEmpty);
    });

    test('komentar dan header dilewati', () {
      final r = parseFilterText('! komentar\n[Adblock Plus 2.0]\n');
      expect(r['hosts'], isEmpty);
      expect(r['generic'], isEmpty);
    });

    test('selector kosmetik umum dan per-domain', () {
      final r = parseFilterText('##.banner\nexample.com##.iklan');
      expect(r['generic'], contains('.banner'));
      expect((r['per'] as Map)['example.com'], contains('.iklan'));
    });

    test('selector yang tidak didukung dilewati', () {
      final r = parseFilterText('##div:has-text(iklan)');
      expect(r['generic'], isEmpty);
    });

    test('opsi yang tidak didukung dilewati', () {
      final r = parseFilterText('||x.example.com^\$script');
      expect(r['hosts'], isEmpty);
    });
  });

  group('Summarizer', () {
    test('teks kosong menghasilkan ringkasan kosong', () {
      final s = Summarizer.build('');
      expect(s.points, isEmpty);
      expect(s.words, 0);
      expect(s.minutes, 1);
    });

    test('estimasi waktu baca ~200 kata per menit', () {
      final s = Summarizer.build('kata ' * 400);
      expect(s.words, 400);
      expect(s.minutes, 2);
    });
  });
}

// ---- Fitur tambahan ----
void extrasTests() {
  group('AppLinks', () {
    test('mengenali situs aplikasi dan subdomain', () {
      expect(AppLinks.match('www.youtube.com'), 'YouTube');
      expect(AppLinks.match('m.instagram.com'), 'Instagram');
      expect(AppLinks.match('youtu.be'), 'YouTube');
    });
    test('situs biasa dan WhatsApp Web tidak dialihkan', () {
      expect(AppLinks.match('example.com'), isNull);
      expect(AppLinks.match('web.whatsapp.com'), isNull);
      expect(AppLinks.match('notyoutube.com'), isNull);
    });
  });

  group('SpeedDial.normalize', () {
    test('menambah https bila tanpa skema', () {
      expect(SpeedDial.normalize('contoh.com'), 'https://contoh.com');
      expect(SpeedDial.normalize(' http://a.b '), 'http://a.b');
      expect(SpeedDial.normalize('  '), '');
    });
  });

  group('Backup.parse', () {
    test('menolak teks yang bukan cadangan Lanfa', () {
      expect(Backup.parse('bukan json'), isNull);
      expect(Backup.parse('{"app":"lain"}'), isNull);
    });
    test('menerima cadangan Lanfa dan menghitung isinya', () {
      final m = Backup.parse(
          '{"app":"lanfa-browser","version":1,"bookmarks":[{"t":"A","u":"https://a.com","d":1}],"prefs":{"x":1}}');
      expect(m, isNotNull);
      expect(Backup.countBookmarks(m!), 1);
      expect(Backup.countHistory(m), 0);
      expect(Backup.countPrefs(m), 1);
    });
  });
}

void errorTests() {
  group('classifyNetError', () {
    test('mengenali jenis error umum', () {
      expect(classifyNetError('net::ERR_NAME_NOT_RESOLVED').kind, NetErrorKind.dns);
      expect(classifyNetError('net::ERR_CONNECTION_RESET').kind, NetErrorKind.reset);
      expect(classifyNetError('net::ERR_CONNECTION_TIMED_OUT').kind, NetErrorKind.timeout);
      expect(classifyNetError('net::ERR_INTERNET_DISCONNECTED').kind, NetErrorKind.offline);
      expect(classifyNetError('net::ERR_CERT_DATE_INVALID').kind, NetErrorKind.ssl);
      expect(classifyNetError('sesuatu yang aneh').kind, NetErrorKind.unknown);
    });
    test('mengambil kode error', () {
      expect(classifyNetError('net::ERR_CONNECTION_REFUSED').code, 'ERR_CONNECTION_REFUSED');
    });
  });

  group('BrowserTab.resolve', () {
    test('memperbaiki koma salah ketik menjadi titik', () {
      expect(BrowserTab.resolve('contoh,com'), 'https://contoh.com');
      expect(BrowserTab.resolve('situs,co.id'), 'https://situs.co.id');
    });
    test('alamat biasa tetap', () {
      expect(BrowserTab.resolve('contoh.com'), 'https://contoh.com');
    });
    test('localhost dan IP lokal memakai http', () {
      expect(BrowserTab.resolve('localhost:3000'), 'http://localhost:3000');
      expect(BrowserTab.resolve('192.168.1.5:8080'), 'http://192.168.1.5:8080');
      expect(BrowserTab.resolve('8.8.8.8'), 'https://8.8.8.8');
    });
    test('nama berkas dan angka bukan alamat', () {
      expect(BrowserTab.isSearch('file.txt'), isTrue);
      expect(BrowserTab.isSearch('3.14'), isTrue);
      expect(BrowserTab.isSearch('laporan.pdf'), isTrue);
    });
    test('javascript:// tidak dijalankan, dijadikan pencarian', () {
      expect(BrowserTab.isSearch('javascript://%0Aalert(1)'), isTrue);
    });
  });
}

void diagTests() {
  test('isBogusAddress mengenali alamat tidak wajar', () {
    expect(isBogusAddress(InternetAddress('10.1.2.3')), isTrue);
    expect(isBogusAddress(InternetAddress('127.0.0.1')), isTrue);
    expect(isBogusAddress(InternetAddress('192.168.0.9')), isTrue);
    expect(isBogusAddress(InternetAddress('8.8.8.8')), isFalse);
  });
}
