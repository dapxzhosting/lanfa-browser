import 'store.dart';

/// Pengaturan fitur "Browsing harian" (gestur, bilah tab, dll).
/// Disimpan lewat Store.getRaw / putRaw supaya Store lama tidak diubah.
class DailyPrefs {
  static bool _b(String k, bool d) {
    final v = Store.getRaw(k);
    return v == null ? d : v == '1';
  }

  static void _set(String k, bool v) => Store.putRaw(k, v ? '1' : '0');

  /// Geser dari tepi layar: mundur / maju.
  static bool get edgeSwipe => _b('daily_edge', true);
  static void setEdgeSwipe(bool v) => _set('daily_edge', v);

  /// Geser address bar ke kiri/kanan: pindah tab.
  static bool get barSwipe => _b('daily_barswipe', true);
  static void setBarSwipe(bool v) => _set('daily_barswipe', v);

  /// Tarik ke bawah untuk memuat ulang (berlaku untuk tab baru).
  static bool get pull => _b('daily_pull', true);
  static void setPull(bool v) => _set('daily_pull', v);

  /// Bilah tab horizontal di layar lebar / landscape.
  static bool get tabStrip => _b('daily_strip', true);
  static void setTabStrip(bool v) => _set('daily_strip', v);
}
