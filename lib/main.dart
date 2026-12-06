import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'browser_page.dart';
import 'chrome_ext.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.init();
  await ChromeExtStore.init();
  try {
    final ua = await WebViewController().getUserAgent();
    if (ua != null && ua.contains('Chrome/')) {
      Store.cleanUA = ua
          .replaceAll('; wv', '')
          .replaceAll(RegExp(r'\sBuild/[^;)]+'), '')
          .replaceAll(RegExp(r'Version/\d+(\.\d+)*\s'), '');
    }
  } catch (_) {}
  if (Store.usbDebug) {
    try {
      await AndroidWebViewController.enableDebugging(true);
    } catch (_) {}
  }
  runApp(const LanfaBrowserApp());
}

ThemeData _theme(Brightness b) => ThemeData(
      useMaterial3: true,
      colorSchemeSeed: const Color(0xFF6C5CE7),
      brightness: b,
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    );

class LanfaBrowserApp extends StatelessWidget {
  const LanfaBrowserApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: Store.themeMode,
      builder: (_, mode, __) => MaterialApp(
        title: 'Lanfa Browser',
        debugShowCheckedModeBanner: false,
        themeMode: mode,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: const BrowserPage(),
      ),
    );
  }
}
