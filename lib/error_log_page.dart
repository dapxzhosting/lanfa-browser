// Layar log error: menampilkan catatan error terbaru agar mudah disalin
// dan dikirim saat ada masalah.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'log.dart';
import 'secure_dns.dart';

class ErrorLogPage extends StatefulWidget {
  const ErrorLogPage({super.key});

  @override
  State<ErrorLogPage> createState() => _ErrorLogPageState();
}

class _ErrorLogPageState extends State<ErrorLogPage> {
  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _time(DateTime t) =>
      '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

  String _all(List<LogEntry> l) {
    final b = StringBuffer()
      ..writeln('Lanfa Browser 1.0.0 — log error (${l.length} catatan)')
      ..writeln('DNS aman: ${SecureDns.active ? 'aktif' : 'mati'}')
      ..writeln();
    for (final e in l) {
      b.writeln('[${_time(e.time)}]${e.where.isEmpty ? '' : ' (${e.where})'} ${e.message}');
      if (e.stack.isNotEmpty) {
        b.writeln(e.stack.split('\n').take(6).join('\n'));
      }
      b.writeln();
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final logs = recentLogs;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Log error'),
        actions: [
          IconButton(
            tooltip: 'Salin semua',
            icon: const Icon(Icons.copy_rounded),
            onPressed: logs.isEmpty
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: _all(logs)));
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(const SnackBar(content: Text('Log disalin')));
                  },
          ),
          IconButton(
            tooltip: 'Hapus',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: logs.isEmpty
                ? null
                : () {
                    clearLogs();
                    setState(() {});
                  },
          ),
        ],
      ),
      body: logs.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check_circle_outline_rounded, size: 56, color: cs.primary),
                    const SizedBox(height: 12),
                    const Text('Belum ada error tercatat', style: TextStyle(fontSize: 16)),
                    const SizedBox(height: 6),
                    Text(
                      'Catatan hanya disimpan selama aplikasi terbuka.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              itemCount: logs.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final e = logs[i];
                final first = e.message.split('\n').first;
                return ExpansionTile(
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: Text(first, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${_time(e.time)}${e.where.isEmpty ? '' : '  •  ${e.where}'}'),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      e.message + (e.stack.isEmpty ? '' : '\n\n${e.stack}'),
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.4),
                    ),
                  ],
                );
              },
            ),
    );
  }
}
