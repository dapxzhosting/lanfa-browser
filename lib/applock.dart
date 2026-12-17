import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'log.dart';

/// Kunci biometrik / PIN perangkat + blokir screenshot (FLAG_SECURE).
class AppLock {
  static final _auth = LocalAuthentication();
  static const _ch = MethodChannel('lanfa/secure');

  /// Perangkat punya sidik jari / wajah / PIN / pola?
  static Future<bool> supported() async {
    try {
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(biometricOnly: false, stickyAuth: true),
      );
    } catch (_) {
      return false;
    }
  }

  /// Aktifkan/matikan FLAG_SECURE (screenshot & pratinjau recents diblokir).
  static Future<void> setSecure(bool on) async {
    try {
      await _ch.invokeMethod('secure', {'on': on});
    } catch (e, s) { logErr(e, s); }
  }
}
