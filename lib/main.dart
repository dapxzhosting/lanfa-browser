import 'package:flutter/material.dart';
import 'browser_page.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.init();
  runApp(const LanfaBrowserApp());
}

class LanfaBrowserApp extends StatelessWidget {
  const LanfaBrowserApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: Store.dark,
      builder: (_, dark, __) => MaterialApp(
        title: 'Lanfa Browser',
        debugShowCheckedModeBanner: false,
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        theme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: const Color(0xFF6C5CE7),
          brightness: Brightness.light,
        ),
        darkTheme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: const Color(0xFF6C5CE7),
          brightness: Brightness.dark,
        ),
        home: const BrowserPage(),
      ),
    );
  }
}
