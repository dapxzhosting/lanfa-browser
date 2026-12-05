import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'browser_tab.dart';
import 'store.dart';

class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key});

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  final List<BrowserTab> _tabs = [];
  int _current = 0;
  int _nextId = 1;
  final _addr = TextEditingController();
  final _addrFocus = FocusNode();

  BrowserTab get tab => _tabs[_current];

  @override
  void initState() {
    super.initState();
    _newTab();
    _addrFocus.addListener(() {
      if (_addrFocus.hasFocus) {
        _addr.selection = TextSelection(baseOffset: 0, extentOffset: _addr.text.length);
      } else {
        _syncAddr();
      }
    });
  }

  @override
  void dispose() {
    _addr.dispose();
    _addrFocus.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {});
    _syncAddr();
  }

  void _syncAddr() {
    if (_addrFocus.hasFocus) return;
    _addr.text = tab.isHome ? '' : tab.url;
  }

  void _newTab({String? url}) {
    final t = BrowserTab(_nextId++, onChanged: _refresh, initialUrl: url);
    setState(() {
      _tabs.add(t);
      _current = _tabs.length - 1;
    });
    _syncAddr();
  }

  void _closeTab(int i) {
    if (_tabs.length == 1) {
      _tabs[0].goHome();
      return;
    }
    setState(() {
      _tabs.removeAt(i);
      if (_current >= _tabs.length) _current = _tabs.length - 1;
    });
    _syncAddr();
  }

  void _submit(String v) {
    _addrFocus.unfocus();
    tab.open(v);
  }

  Future<void> _onBack() async {
    if (!tab.isHome && await tab.controller.canGoBack()) {
      await tab.controller.goBack();
    } else if (!tab.isHome) {
      tab.goHome();
    } else if (_tabs.length > 1) {
      _closeTab(_current);
    } else {
      SystemNavigator.pop();
    }
  }

  void _snack(String m) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 2)));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              _buildAddressBar(cs),
              SizedBox(
                height: 3,
                child: (tab.loading && !tab.isHome)
                    ? LinearProgressIndicator(value: tab.progress / 100)
                    : const SizedBox.shrink(),
              ),
              Expanded(
                child: IndexedStack(
                  index: _current,
                  children: [
                    for (final t in _tabs)
                      t.isHome
                          ? _HomeView(onOpen: (u) => t.open(u))
                          : WebViewWidget(
                              key: ValueKey('wv_${t.id}'),
                              controller: t.controller,
                            ),
                  ],
                ),
              ),
              _buildBottomBar(cs),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAddressBar(ColorScheme cs) {
    final secure = tab.url.startsWith('https://');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 14, right: 6),
              child: Icon(
                tab.isHome ? Icons.search : (secure ? Icons.lock_outline : Icons.lock_open),
                size: 18,
                color: cs.onSurfaceVariant,
              ),
            ),
            Expanded(
              child: TextField(
                controller: _addr,
                focusNode: _addrFocus,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onSubmitted: _submit,
                decoration: const InputDecoration(
                  hintText: 'Cari atau ketik alamat web',
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
            IconButton(
              icon: Icon(tab.loading ? Icons.close : Icons.refresh, size: 20),
              onPressed: tab.isHome
                  ? null
                  : () => tab.loading ? tab.controller.loadRequest(Uri.parse('about:blank')) : tab.controller.reload(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(ColorScheme cs) {
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outlineVariant.withOpacity(.5))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: (!tab.isHome && tab.canBack) ? () => tab.controller.goBack() : null,
          ),
          IconButton(
            icon: const Icon(Icons.arrow_forward),
            onPressed: (!tab.isHome && tab.canForward) ? () => tab.controller.goForward() : null,
          ),
          IconButton(icon: const Icon(Icons.home_outlined), onPressed: tab.goHome),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: _showTabs,
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: cs.onSurface, width: 2),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text('${_tabs.length}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
            ),
          ),
          IconButton(icon: const Icon(Icons.more_vert), onPressed: _showMenu),
        ],
      ),
    );
  }

  // ---------- Tab switcher ----------
  void _showTabs() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Text('${_tabs.length} tab',
                          style: Theme.of(ctx).textTheme.titleMedium),
                      const Spacer(),
                      FilledButton.tonalIcon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _newTab();
                        },
                        icon: const Icon(Icons.add),
                        label: const Text('Tab baru'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _tabs.length,
                    itemBuilder: (_, i) {
                      final t = _tabs[i];
                      return ListTile(
                        selected: i == _current,
                        leading: const Icon(Icons.public),
                        title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(t.isHome ? 'Beranda' : t.url,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _closeTab(i);
                            if (_tabs.isEmpty) return;
                            setSheet(() {});
                          },
                        ),
                        onTap: () {
                          setState(() => _current = i);
                          _syncAddr();
                          Navigator.pop(ctx);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------- Menu ----------
  void _showMenu() {
    final marked = Store.isBookmarked(tab.url);
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _item(ctx, Icons.add_box_outlined, 'Tab baru', () => _newTab()),
              if (!tab.isHome) ...[
                _item(ctx, marked ? Icons.star : Icons.star_border,
                    marked ? 'Hapus bookmark' : 'Tambah bookmark', () async {
                  final added = await Store.toggleBookmark(tab.title, tab.url);
                  _snack(added ? 'Bookmark ditambahkan' : 'Bookmark dihapus');
                }),
                _item(ctx, Icons.share_outlined, 'Bagikan', () => Share.share(tab.url)),
                _item(ctx, Icons.copy, 'Salin link', () {
                  Clipboard.setData(ClipboardData(text: tab.url));
                  _snack('Link disalin');
                }),
              ],
              _item(ctx, Icons.bookmarks_outlined, 'Bookmark', () => _showList('Bookmark', true)),
              _item(ctx, Icons.history, 'Riwayat', () => _showList('Riwayat', false)),
              SwitchListTile(
                secondary: const Icon(Icons.desktop_windows_outlined),
                title: const Text('Mode desktop'),
                value: tab.desktop,
                onChanged: (v) {
                  Navigator.pop(ctx);
                  tab.setDesktop(v);
                },
              ),
              ValueListenableBuilder<bool>(
                valueListenable: Store.dark,
                builder: (_, d, __) => SwitchListTile(
                  secondary: const Icon(Icons.dark_mode_outlined),
                  title: const Text('Mode gelap'),
                  value: d,
                  onChanged: Store.setDark,
                ),
              ),
              _item(ctx, Icons.travel_explore, 'Mesin pencari: ${Store.engineName}', _pickEngine),
              _item(ctx, Icons.cleaning_services_outlined, 'Hapus cache & cookie', () async {
                await tab.controller.clearCache();
                await tab.controller.clearLocalStorage();
                await WebViewCookieManager().clearCookies();
                _snack('Cache & cookie dibersihkan');
              }),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(BuildContext ctx, IconData i, String t, VoidCallback f) => ListTile(
        leading: Icon(i),
        title: Text(t),
        onTap: () {
          Navigator.pop(ctx);
          f();
        },
      );

  void _pickEngine() {
    showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Mesin pencari'),
        children: [
          for (final n in Store.engines.keys)
            RadioListTile<String>(
              title: Text(n),
              value: n,
              groupValue: Store.engineName,
              onChanged: (v) async {
                await Store.setEngine(v!);
                if (ctx.mounted) Navigator.pop(ctx);
                setState(() {});
              },
            ),
        ],
      ),
    );
  }

  void _showList(String title, bool bookmark) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final items = bookmark ? Store.bookmarks : Store.history;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .75),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Text(title, style: Theme.of(ctx).textTheme.titleMedium),
                        const Spacer(),
                        if (!bookmark && items.isNotEmpty)
                          TextButton(
                            onPressed: () async {
                              await Store.clearHistory();
                              setSheet(() {});
                            },
                            child: const Text('Hapus semua'),
                          ),
                      ],
                    ),
                  ),
                  if (items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('Belum ada data'),
                    )
                  else
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: items.length,
                        itemBuilder: (_, i) {
                          final e = items[i];
                          return ListTile(
                            leading: Icon(bookmark ? Icons.star : Icons.history),
                            title: Text(e.title.isEmpty ? e.url : e.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(e.url, maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: bookmark
                                ? IconButton(
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      await Store.removeBookmark(e.url);
                                      setSheet(() {});
                                    },
                                  )
                                : null,
                            onTap: () {
                              Navigator.pop(ctx);
                              tab.open(e.url);
                            },
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// ---------- Beranda ----------
class _HomeView extends StatelessWidget {
  final void Function(String url) onOpen;
  const _HomeView({required this.onOpen});

  static const _shortcuts = <(String, IconData, String)>[
    ('Google', Icons.search, 'https://www.google.com'),
    ('YouTube', Icons.play_circle_outline, 'https://m.youtube.com'),
    ('GitHub', Icons.code, 'https://github.com'),
    ('Wikipedia', Icons.menu_book_outlined, 'https://id.wikipedia.org'),
    ('Tokopedia', Icons.shopping_bag_outlined, 'https://www.tokopedia.com'),
    ('Detik', Icons.newspaper, 'https://www.detik.com'),
    ('Claude', Icons.auto_awesome, 'https://claude.ai'),
    ('WhatsApp', Icons.chat_bubble_outline, 'https://web.whatsapp.com'),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final marks = Store.bookmarks.take(8).toList();
    return Container(
      color: cs.surface,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const SizedBox(height: 32),
          Center(
            child: Column(
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                        colors: [Color(0xFF6C5CE7), Color(0xFF00B894)]),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: const Icon(Icons.public, color: Colors.white, size: 40),
                ),
                const SizedBox(height: 14),
                Text('Lanfa Browser',
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('Cepat, ringan, dan simpel',
                    style: TextStyle(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(height: 32),
          _grid(context, [
            for (final s in _shortcuts) (s.$1, s.$2, s.$3),
          ]),
          if (marks.isNotEmpty) ...[
            const SizedBox(height: 28),
            Text('Bookmark', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 12),
            _grid(context, [
              for (final m in marks) (m.title.isEmpty ? m.url : m.title, Icons.star_outline, m.url),
            ]),
          ],
        ],
      ),
    );
  }

  Widget _grid(BuildContext context, List<(String, IconData, String)> items) {
    final cs = Theme.of(context).colorScheme;
    return GridView.count(
      crossAxisCount: 4,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 12,
      crossAxisSpacing: 8,
      childAspectRatio: .85,
      children: [
        for (final it in items)
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => onOpen(it.$3),
            child: Column(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(it.$2, color: cs.onSecondaryContainer),
                ),
                const SizedBox(height: 6),
                Text(it.$1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
      ],
    );
  }
}
