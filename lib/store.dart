import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Entry {
  final String title;
  final String url;
  Entry(this.title, this.url);
  Map<String, dynamic> toJson() => {'t': title, 'u': url};
  factory Entry.fromJson(Map<String, dynamic> j) =>
      Entry((j['t'] ?? '') as String, (j['u'] ?? '') as String);
}

class Store {
  static late SharedPreferences _p;
  static final ValueNotifier<bool> dark = ValueNotifier(false);

  static const engines = <String, String>{
    'Google': 'https://www.google.com/search?q=',
    'DuckDuckGo': 'https://duckduckgo.com/?q=',
    'Bing': 'https://www.bing.com/search?q=',
    'Brave': 'https://search.brave.com/search?q=',
  };

  static Future<void> init() async {
    _p = await SharedPreferences.getInstance();
    dark.value = _p.getBool('dark') ?? false;
  }

  static Future<void> setDark(bool v) async {
    dark.value = v;
    await _p.setBool('dark', v);
  }

  static String get engineName => _p.getString('engine') ?? 'Google';
  static String get engineUrl => engines[engineName] ?? engines['Google']!;
  static Future<void> setEngine(String n) => _p.setString('engine', n);

  static List<Entry> _load(String k) {
    try {
      final raw = jsonDecode(_p.getString(k) ?? '[]') as List;
      return raw
          .map((e) => Entry.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _save(String k, List<Entry> l) =>
      _p.setString(k, jsonEncode(l.map((e) => e.toJson()).toList()));

  // Bookmark
  static List<Entry> get bookmarks => _load('bookmarks');
  static bool isBookmarked(String url) => bookmarks.any((e) => e.url == url);

  static Future<bool> toggleBookmark(String title, String url) async {
    final l = bookmarks;
    final i = l.indexWhere((e) => e.url == url);
    if (i >= 0) {
      l.removeAt(i);
      await _save('bookmarks', l);
      return false;
    }
    l.insert(0, Entry(title, url));
    await _save('bookmarks', l);
    return true;
  }

  static Future<void> removeBookmark(String url) async {
    final l = bookmarks..removeWhere((e) => e.url == url);
    await _save('bookmarks', l);
  }

  // Riwayat
  static List<Entry> get history => _load('history');

  static Future<void> addHistory(String title, String url) async {
    if (url.isEmpty || url == 'about:blank') return;
    final l = history;
    if (l.isNotEmpty && l.first.url == url) return;
    l.insert(0, Entry(title, url));
    if (l.length > 300) l.removeRange(300, l.length);
    await _save('history', l);
  }

  static Future<void> clearHistory() => _p.remove('history');
}
