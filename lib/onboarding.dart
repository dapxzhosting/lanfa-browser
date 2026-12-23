import 'package:flutter/material.dart';
import 'adblock.dart';
import 'log.dart';
import 'store.dart';

/// Panduan singkat yang tampil sekali saat app pertama dibuka.
/// Bisa dibuka lagi dari Pengaturan → Tentang → "Lihat panduan".
class Onboarding {
  static const _key = 'onboarded_v1';

  static bool get seen => Store.getRaw(_key) != null;

  /// [replay] true = dibuka manual dari Pengaturan (tidak mengubah status "sudah tampil").
  static Future<void> show(BuildContext context, {bool replay = false}) async {
    // Ditandai sejak dibuka: menutup lewat tombol kembali pun dihitung selesai.
    if (!replay) await Store.putRaw(_key, '1');
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const OnboardingPage()),
    );
  }
}

class _Slide {
  final IconData icon;
  final String title;
  final String body;
  const _Slide(this.icon, this.title, this.body);
}

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});
  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  static const _slides = <_Slide>[
    _Slide(
      Icons.public_rounded,
      'Selamat datang di Lanfa Browser',
      'Browser ringan dengan kontrol privasi di tanganmu. Ada beberapa hal penting dulu, '
          'tidak sampai satu menit.',
    ),
    _Slide(
      Icons.search_rounded,
      'Satu kolom untuk semuanya',
      'Ketik alamat atau kata kunci. Saran muncul dari bookmark, riwayat, dan tab yang sedang '
          'terbuka. Ada juga pemindai QR dan pencarian suara.',
    ),
    _Slide(
      Icons.shield_outlined,
      'Privasi yang bisa kamu lihat',
      'Blokir iklan dan pelacak, penghalang spanduk cookie, dan dasbor privasi untuk melihat apa '
          'yang diblokir. Tab privat tidak menyimpan riwayat, dan cookie sesinya dibersihkan '
          'setelah tab privat terakhir ditutup.',
    ),
    _Slide(
      Icons.tab_rounded,
      'Tab dan unduhan yang rapi',
      'Kelompokkan tab, geser dari tepi layar untuk kembali, dan unduh file besar dengan beberapa '
          'koneksi sekaligus. Unduhan bisa dijeda dan dilanjutkan.',
    ),
  ];

  final _ctl = PageController();
  int _i = 0;
  bool _ad = Store.adBlock;

  int get _count => _slides.length + 1; // + halaman pengaturan terakhir
  bool get _last => _i == _count - 1;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _finish() => Navigator.of(context).pop();

  void _next() {
    if (_last) {
      _finish();
    } else {
      _ctl.nextPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
    }
  }

  Future<void> _toggleAd(bool v) async {
    setState(() => _ad = v);
    Store.setAdBlock(v);
    if (v) {
      try {
        await AdBlock.ensureLists();
      } catch (e, s) {
        logErr(e, s);
      }
    }
  }

  Widget _page(ColorScheme cs, TextTheme tt, IconData icon, String title, Widget body) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 112,
              height: 112,
              decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle),
              child: Icon(icon, size: 52, color: cs.onPrimaryContainer),
            ),
            const SizedBox(height: 32),
            Text(title, textAlign: TextAlign.center, style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            body,
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    TextStyle? bodyStyle() => tt.bodyLarge?.copyWith(color: cs.onSurfaceVariant, height: 1.45);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 52,
              child: Align(
                alignment: Alignment.centerRight,
                child: _last
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: TextButton(onPressed: _finish, child: const Text('Lewati')),
                      ),
              ),
            ),
            Expanded(
              child: PageView(
                controller: _ctl,
                onPageChanged: (i) => setState(() => _i = i),
                children: [
                  for (final s in _slides)
                    _page(cs, tt, s.icon, s.title, Text(s.body, textAlign: TextAlign.center, style: bodyStyle())),
                  _page(
                    cs,
                    tt,
                    Icons.check_circle_outline_rounded,
                    'Siap digunakan',
                    Column(
                      children: [
                        Text('Satu langkah terakhir. Semua bisa diubah kapan saja di Pengaturan.',
                            textAlign: TextAlign.center, style: bodyStyle()),
                        const SizedBox(height: 20),
                        Card(
                          margin: EdgeInsets.zero,
                          child: SwitchListTile(
                            value: _ad,
                            onChanged: _toggleAd,
                            title: const Text('Blokir iklan & pelacak'),
                            subtitle: const Text('Daftar filter diunduh saat pertama diaktifkan'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var d = 0; d < _count; d++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: d == _i ? 22 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: d == _i ? cs.primary : cs.outlineVariant,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(onPressed: _next, child: Text(_last ? 'Mulai menjelajah' : 'Lanjut')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
