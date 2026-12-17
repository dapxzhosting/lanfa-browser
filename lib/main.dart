import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'adblock.dart';
import 'browser_page.dart';
import 'chrome_ext.dart';
import 'security_store.dart';
import 'store.dart';
import 'theme.dart';
import 'log.dart';
import 'secure_dns.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.init();
  await ChromeExtStore.init();
  try {
    await SecureDns.init();
  } catch (e, st) {
    logErr(e, st);
  }
  await AdBlock.init();
  await SecGuard.init();
  try {
    // User-Agent bersih bergaya Chrome (tanpa "wv") agar login Google dll. tidak menolak.
    final ua = await InAppWebViewController.getDefaultUserAgent();
    if (ua.contains('Chrome/')) {
      Store.cleanUA = ua
          .replaceAll('; wv', '')
          .replaceAll(RegExp(r'\sBuild/[^;)]+'), '')
          .replaceAll(RegExp(r'Version/\d+(\.\d+)*\s'), '');
    }
  } catch (e, s) { logErr(e, s); }
  if (Store.usbDebug) {
    try {
      await InAppWebViewController.setWebContentsDebuggingEnabled(true);
    } catch (e, s) { logErr(e, s); }
  }
  runApp(const LanfaBrowserApp());
}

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
        theme: lanfaTheme(Brightness.light),
        darkTheme: lanfaTheme(Brightness.dark),
        home: const BrowserPage(),
      ),
    );
  }
}
