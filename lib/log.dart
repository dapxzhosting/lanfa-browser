import 'dart:developer' as dev;

/// Mencatat error yang sebelumnya ditelan diam-diam (`catch (_) {}`).
/// Aplikasi tetap berjalan seperti biasa; hanya muncul di log
/// (`flutter logs` / `adb logcat`) supaya bug mudah dilacak.
void logErr(Object error, [StackTrace? stack, String? where]) {
  dev.log(
    where == null ? '$error' : '[$where] $error',
    name: 'Lanfa',
    error: error,
    stackTrace: stack,
  );
}
