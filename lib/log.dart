import 'dart:developer' as dev;

/// Satu catatan error.
class LogEntry {
  final DateTime time;
  final String where;
  final String message;
  final String stack;
  LogEntry(this.time, this.where, this.message, this.stack);
}

final List<LogEntry> _buf = [];
const int _maxLogs = 200;

/// Catatan terbaru (terbaru di atas), tersimpan di memori selama aplikasi hidup.
List<LogEntry> get recentLogs => _buf.reversed.toList();

void clearLogs() => _buf.clear();

/// Mencatat error yang sebelumnya ditelan diam-diam (`catch (_) {}`).
/// Aplikasi tetap berjalan seperti biasa; catatan muncul di Pengaturan →
/// Fitur tambahan → Log error, dan di `adb logcat`.
void logErr(Object error, [StackTrace? stack, String? where]) {
  final msg = '$error';
  dev.log(
    where == null ? msg : '[$where] $msg',
    name: 'Lanfa',
    error: error,
    stackTrace: stack,
  );
  _buf.add(LogEntry(DateTime.now(), where ?? '', msg, stack?.toString() ?? ''));
  if (_buf.length > _maxLogs) _buf.removeRange(0, _buf.length - _maxLogs);
}
