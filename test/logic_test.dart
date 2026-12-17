import 'package:flutter_test/flutter_test.dart';
import 'package:lanfa_browser/adblock.dart';
import 'package:lanfa_browser/smart.dart';

void main() {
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
