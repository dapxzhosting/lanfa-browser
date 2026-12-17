// Fitur "Browsing harian" (v1.9): grup tab, pulihkan tab ditutup, gestur,
// pencarian suara + scan QR, dan bilah tab untuk layar lebar.
// Semua ditaruh di file ini supaya kode lama tidak banyak tersentuh.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'browser_tab.dart';
import 'daily_prefs.dart';
import 'store.dart';
import 'ui.dart';
import 'widgets.dart';
import 'log.dart';

const _incBg = Color(0xFF120C18);

// =====================================================================
// 1) GRUP TAB
// =====================================================================
const kGroupColors = <Color>[
  Color(0xFFE5484D),
  Color(0xFFFF8A3D),
  Color(0xFFFFC15E),
  Color(0xFF3FB950),
  Color(0xFF14B8A6),
  Color(0xFF3B82F6),
  Color(0xFF8B5CF6),
  Color(0xFFEC4899),
];

class TabGroup {
  final int id;
  String name;
  int color;
  TabGroup(this.id, this.name, this.color);
  Color get c => kGroupColors[color.clamp(0, kGroupColors.length - 1).toInt()];
  Map<String, dynamic> toJson() => {'i': id, 'n': name, 'c': color};
}

class TabGroups {
  static final List<TabGroup> groups = [];
  static final Expando<int> _of = Expando<int>('tabGroup');
  static int _next = 1;

  static void load() {
    groups.clear();
    try {
      final raw = jsonDecode(Store.getRaw('daily_groups') ?? '[]') as List;
      for (final e in raw) {
        final m = Map<String, dynamic>.from(e as Map);
        final g = TabGroup(
          (m['i'] as num).toInt(),
          (m['n'] ?? 'Grup') as String,
          (m['c'] as num?)?.toInt() ?? 0,
        );
        groups.add(g);
        if (g.id >= _next) _next = g.id + 1;
      }
    } catch (e, s) { logErr(e, s); }
  }

  static Future<void> _save() async {
    await Store.putRaw('daily_groups', jsonEncode(groups.map((g) => g.toJson()).toList()));
  }

  static TabGroup? byId(int? id) {
    if (id == null) return null;
    for (final g in groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  static int? of(BrowserTab t) => _of[t];
  static TabGroup? groupOf(BrowserTab t) => byId(_of[t]);

  static void assign(BrowserTab t, int? gid) => _of[t] = gid;

  static TabGroup create(String name, int color) {
    final g = TabGroup(_next++, name, color);
    groups.add(g);
    _save();
    return g;
  }

  static void update(TabGroup g, String name, int color) {
    g.name = name;
    g.color = color;
    _save();
  }

  /// Hapus grup (tab-nya tetap ada, hanya lepas dari grup).
  static void remove(TabGroup g, Iterable<BrowserTab> tabs) {
    for (final t in tabs) {
      if (_of[t] == g.id) _of[t] = null;
    }
    groups.removeWhere((x) => x.id == g.id);
    _save();
  }

  // Penetapan grup per-tab disimpan sejajar dengan daftar tab yang disimpan.
  static void saveAssignments(List<BrowserTab> persisted) {
    final list = persisted.map((t) => _of[t]).toList();
    Store.putRaw('daily_tabgroups', jsonEncode(list));
  }

  static void restoreAssignments(List<BrowserTab> tabs) {
    try {
      final raw = jsonDecode(Store.getRaw('daily_tabgroups') ?? '[]') as List;
      for (var i = 0; i < tabs.length && i < raw.length; i++) {
        final id = (raw[i] as num?)?.toInt();
        if (byId(id) != null) _of[tabs[i]] = id;
      }
    } catch (e, s) { logErr(e, s); }
  }
}

class _GroupDialog extends StatefulWidget {
  final TabGroup? edit;
  const _GroupDialog({this.edit});
  @override
  State<_GroupDialog> createState() => _GroupDialogState();
}

class _GroupDialogState extends State<_GroupDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.edit?.name ?? '');
  late int _color = widget.edit?.color ?? (TabGroups.groups.length % kGroupColors.length);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.edit == null ? 'Grup baru' : 'Ubah grup'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nama grup (mis. Kerja)'),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < kGroupColors.length; i++)
                GestureDetector(
                  onTap: () => setState(() => _color = i),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: kGroupColors[i],
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: i == _color
                            ? Theme.of(context).colorScheme.onSurface
                            : Colors.transparent,
                        width: 3,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(
          onPressed: () {
            final n = _name.text.trim();
            if (n.isEmpty) return;
            if (widget.edit != null) {
              TabGroups.update(widget.edit!, n, _color);
              Navigator.pop(context, widget.edit);
            } else {
              Navigator.pop(context, TabGroups.create(n, _color));
            }
          },
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}

Future<TabGroup?> promptGroup(BuildContext context, {TabGroup? edit}) {
  return showDialog<TabGroup>(context: context, builder: (_) => _GroupDialog(edit: edit));
}

/// Pilih grup untuk sebuah tab (atau buat grup baru).
Future<void> showGroupPicker(
  BuildContext context,
  BrowserTab t, {
  required VoidCallback onChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final cur = TabGroups.of(t);
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Masukkan tab ke grup',
                    style: Theme.of(ctx)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.layers_clear_outlined),
                      title: const Text('Tanpa grup'),
                      trailing: cur == null ? const Icon(Icons.check_rounded) : null,
                      onTap: () {
                        TabGroups.assign(t, null);
                        onChanged();
                        Navigator.pop(ctx);
                      },
                    ),
                    for (final g in TabGroups.groups)
                      ListTile(
                        leading: CircleAvatar(radius: 10, backgroundColor: g.c),
                        title: Text(g.name),
                        trailing: cur == g.id ? const Icon(Icons.check_rounded) : null,
                        onTap: () {
                          TabGroups.assign(t, g.id);
                          onChanged();
                          Navigator.pop(ctx);
                        },
                      ),
                    ListTile(
                      leading: const Icon(Icons.add_circle_outline_rounded),
                      title: const Text('Grup baru…'),
                      onTap: () async {
                        final g = await promptGroup(ctx);
                        if (g == null) return;
                        TabGroups.assign(t, g.id);
                        onChanged();
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Menu grup: ubah nama/warna, tutup semua tab di grup, hapus grup.
Future<void> showGroupMenu(
  BuildContext context,
  TabGroup g, {
  required int tabCount,
  required VoidCallback onCloseTabs,
  required VoidCallback onDelete,
  required VoidCallback onChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: CircleAvatar(radius: 10, backgroundColor: g.c),
            title: Text(g.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('$tabCount tab'),
          ),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Ubah nama & warna'),
            onTap: () async {
              Navigator.pop(ctx);
              await promptGroup(context, edit: g);
              onChanged();
            },
          ),
          ListTile(
            leading: const Icon(Icons.close_rounded),
            title: Text('Tutup semua tab di grup ($tabCount)'),
            enabled: tabCount > 0,
            onTap: () async {
              Navigator.pop(ctx);
              final ok = await confirm(
                context,
                title: 'Tutup tab di grup "${g.name}"?',
                message: '$tabCount tab akan ditutup. Kamu masih bisa memulihkannya dari "Tab ditutup".',
                confirmText: 'Tutup',
                destructive: true,
              );
              if (ok) onCloseTabs();
            },
          ),
          ListTile(
            leading: const Icon(Icons.folder_off_outlined),
            title: const Text('Hapus grup (tab tetap ada)'),
            onTap: () async {
              Navigator.pop(ctx);
              final ok = await confirm(
                context,
                title: 'Hapus grup "${g.name}"?',
                message: 'Tab di dalamnya tidak ditutup, hanya dilepas dari grup.',
                confirmText: 'Hapus grup',
                destructive: true,
              );
              if (ok) onDelete();
            },
          ),
        ],
      ),
    ),
  );
}

/// Baris chip filter grup untuk tab switcher.
class GroupChips extends StatelessWidget {
  final List<BrowserTab> tabs;
  final int? selected; // null = semua
  final ValueChanged<int?> onSelect;
  final ValueChanged<TabGroup> onLongPress;
  final VoidCallback onNew;
  final VoidCallback onClosed;
  const GroupChips({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelect,
    required this.onLongPress,
    required this.onNew,
    required this.onClosed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text('Semua (${tabs.length})'),
              selected: selected == null,
              onSelected: (_) => onSelect(null),
            ),
          ),
          for (final g in TabGroups.groups)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                onLongPress: () => onLongPress(g),
                child: ChoiceChip(
                  avatar: CircleAvatar(radius: 6, backgroundColor: g.c),
                  label: Text('${g.name} (${tabs.where((t) => TabGroups.of(t) == g.id).length})'),
                  selected: selected == g.id,
                  onSelected: (_) => onSelect(g.id),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ActionChip(
              avatar: const Icon(Icons.create_new_folder_outlined, size: 18),
              label: const Text('Grup baru'),
              onPressed: onNew,
            ),
          ),
          ActionChip(
            avatar: const Icon(Icons.restore_from_trash_outlined, size: 18),
            label: Text(ClosedTabs.isEmpty ? 'Tab ditutup' : 'Tab ditutup (${ClosedTabs.all.length})'),
            onPressed: onClosed,
          ),
        ],
      ),
    );
  }
}

// =====================================================================
// 2) TAB YANG BARU DITUTUP
// =====================================================================
class ClosedTab {
  final String url;
  final String title;
  final int? group;
  ClosedTab(this.url, this.title, this.group);
  Map<String, dynamic> toJson() => {'u': url, 't': title, 'g': group};
}

class ClosedTabs {
  static const _max = 15;
  static final List<ClosedTab> _l = [];

  static List<ClosedTab> get all => List.unmodifiable(_l);
  static bool get isEmpty => _l.isEmpty;
  static ClosedTab? get last => _l.isEmpty ? null : _l.first;

  static void load() {
    _l.clear();
    try {
      final raw = jsonDecode(Store.getRaw('daily_closed') ?? '[]') as List;
      for (final e in raw) {
        final m = Map<String, dynamic>.from(e as Map);
        _l.add(ClosedTab((m['u'] ?? '') as String, (m['t'] ?? '') as String,
            (m['g'] as num?)?.toInt()));
      }
    } catch (e, s) { logErr(e, s); }
  }

  static void _save() =>
      Store.putRaw('daily_closed', jsonEncode(_l.map((c) => c.toJson()).toList()));

  /// Catat tab yang ditutup. Tab privat / beranda kosong tidak dicatat.
  static bool push(BrowserTab t) {
    if (t.incognito || t.isHome || t.windowId != null || t.url.isEmpty) return false;
    _l.removeWhere((c) => c.url == t.url);
    _l.insert(0, ClosedTab(t.url, t.title, TabGroups.of(t)));
    while (_l.length > _max) {
      _l.removeLast();
    }
    _save();
    return true;
  }

  static void remove(ClosedTab c) {
    _l.remove(c);
    _save();
  }

  static void clear() {
    _l.clear();
    _save();
  }
}

Future<void> showClosedTabs(
  BuildContext context, {
  required void Function(ClosedTab) onReopen,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final list = ClosedTabs.all;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .75),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('Tab ditutup',
                            style: Theme.of(ctx)
                                .textTheme
                                .titleLarge
                                ?.copyWith(fontWeight: FontWeight.w700)),
                      ),
                      if (list.isNotEmpty)
                        TextButton(
                          onPressed: () {
                            ClosedTabs.clear();
                            set(() {});
                          },
                          child: const Text('Kosongkan'),
                        ),
                    ],
                  ),
                ),
                if (list.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('Belum ada tab yang ditutup.'),
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final c in list)
                          ListTile(
                            leading: Favicon(url: c.url, size: 24),
                            title: Text(c.title.isEmpty ? hostOf(c.url) : c.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(hostOf(c.url), maxLines: 1),
                            trailing: IconButton(
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                ClosedTabs.remove(c);
                                set(() {});
                              },
                            ),
                            onTap: () {
                              Navigator.pop(ctx);
                              onReopen(c);
                            },
                          ),
                      ],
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

// =====================================================================
// 3) GESTUR
// =====================================================================

/// Geser dari tepi kiri = mundur, dari tepi kanan = maju.
class EdgeSwipe extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final bool canBack;
  final bool canForward;
  final VoidCallback onBack;
  final VoidCallback onForward;
  const EdgeSwipe({
    super.key,
    required this.child,
    required this.enabled,
    required this.canBack,
    required this.canForward,
    required this.onBack,
    required this.onForward,
  });

  @override
  State<EdgeSwipe> createState() => _EdgeSwipeState();
}

class _EdgeSwipeState extends State<EdgeSwipe> {
  static const _trigger = 80.0;
  int _side = 0; // -1 = tepi kiri (mundur), 1 = tepi kanan (maju)
  double _p = 0; // jarak geser (selalu positif)

  bool _allowed(int side) => side < 0 ? widget.canBack : widget.canForward;

  Widget _strip(int side) {
    return Positioned(
      left: side < 0 ? 0 : null,
      right: side > 0 ? 0 : null,
      top: 0,
      bottom: 0,
      width: 18,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => setState(() {
          _side = side;
          _p = 0;
        }),
        onHorizontalDragUpdate: (d) {
          final delta = side < 0 ? d.delta.dx : -d.delta.dx;
          setState(() => _p = (_p + delta).clamp(0.0, 140.0).toDouble());
        },
        onHorizontalDragEnd: (d) {
          final fast = (side < 0 ? d.primaryVelocity ?? 0 : -(d.primaryVelocity ?? 0)) > 700;
          final go = (_p >= _trigger || fast) && _allowed(side);
          setState(() {
            _side = 0;
            _p = 0;
          });
          if (go) {
            if (side < 0) {
              widget.onBack();
            } else {
              widget.onForward();
            }
          }
        },
        onHorizontalDragCancel: () => setState(() {
          _side = 0;
          _p = 0;
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final cs = Theme.of(context).colorScheme;
    final ready = _p >= _trigger && _side != 0 && _allowed(_side);
    return Stack(
      children: [
        widget.child,
        _strip(-1),
        _strip(1),
        if (_side != 0 && _p > 6)
          Positioned(
            left: _side < 0 ? (_p - 44).clamp(-44.0, 60.0).toDouble() : null,
            right: _side > 0 ? (_p - 44).clamp(-44.0, 60.0).toDouble() : null,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: !_allowed(_side)
                        ? cs.surfaceContainerHighest
                        : (ready ? cs.primary : cs.surfaceContainerHigh),
                    shape: BoxShape.circle,
                    boxShadow: const [BoxShadow(blurRadius: 6, color: Colors.black26)],
                  ),
                  child: Icon(
                    _side < 0 ? Icons.arrow_back_rounded : Icons.arrow_forward_rounded,
                    size: 22,
                    color: ready
                        ? cs.onPrimary
                        : cs.onSurface.withValues(alpha: _allowed(_side) ? 1 : .35),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Geser address bar ke kiri/kanan untuk pindah tab.
class SwipeTabs extends StatelessWidget {
  final Widget child;
  final bool enabled;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  const SwipeTabs({
    super.key,
    required this.child,
    required this.enabled,
    required this.onPrev,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -350) {
          onNext();
        } else if (v > 350) {
          onPrev();
        }
      },
      child: child,
    );
  }
}

// =====================================================================
// 5) BILAH TAB (layar lebar / landscape)
// =====================================================================
bool useTabStrip(BuildContext context) =>
    DailyPrefs.tabStrip && MediaQuery.of(context).size.width >= 600;

class TabStrip extends StatefulWidget {
  final List<BrowserTab> tabs;
  final int current;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onClose;
  final VoidCallback onNew;
  final ValueChanged<BrowserTab> onLongPress;
  const TabStrip({
    super.key,
    required this.tabs,
    required this.current,
    required this.onSelect,
    required this.onClose,
    required this.onNew,
    required this.onLongPress,
  });

  @override
  State<TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<TabStrip> {
  static const _w = 176.0;
  final _sc = ScrollController();

  @override
  void didUpdateWidget(covariant TabStrip old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current || old.tabs.length != widget.tabs.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_sc.hasClients) return;
        final target = (widget.current * (_w + 6) - 120)
            .clamp(0.0, _sc.position.maxScrollExtent)
            .toDouble();
        _sc.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      });
    }
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 42,
      child: Row(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _sc,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 12),
              itemCount: widget.tabs.length,
              itemBuilder: (_, i) {
                final t = widget.tabs[i];
                final sel = i == widget.current;
                final g = TabGroups.groupOf(t);
                final fg = t.incognito ? Colors.white : cs.onSurface;
                return Padding(
                  padding: const EdgeInsets.only(right: 6, top: 4, bottom: 4),
                  child: Material(
                    color: t.incognito
                        ? _incBg
                        : (sel ? cs.surfaceContainerHighest : cs.surfaceContainer),
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => widget.onSelect(i),
                      onLongPress: () => widget.onLongPress(t),
                      child: Container(
                        width: _w,
                        padding: const EdgeInsets.only(left: 10, right: 2),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: g?.c ?? (sel ? cs.primary : Colors.transparent),
                              width: 3,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            if (t.incognito)
                              Icon(Icons.visibility_off_outlined, size: 14, color: fg)
                            else if (t.isHome)
                              Icon(Icons.home_rounded, size: 14, color: fg)
                            else
                              Favicon(
                                  url: t.url, iconUrl: t.favicon, iconBytes: t.iconBytes, size: 14),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                t.isHome ? 'Beranda' : t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: fg,
                                  fontSize: 12.5,
                                  fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: () => widget.onClose(i),
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(Icons.close_rounded, size: 14, color: fg),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Tab baru',
            icon: const Icon(Icons.add_rounded),
            onPressed: widget.onNew,
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

// =====================================================================
// 4) PENCARIAN SUARA + SCAN QR
// =====================================================================
Future<String?> voiceSearch(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _VoiceSheet(),
  );
}

class _VoiceSheet extends StatefulWidget {
  const _VoiceSheet();
  @override
  State<_VoiceSheet> createState() => _VoiceSheetState();
}

class _VoiceSheetState extends State<_VoiceSheet> with SingleTickerProviderStateMixin {
  final _stt = SpeechToText();
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  String _text = '';
  String _status = 'Menyiapkan…';
  bool _listening = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _pulse.repeat(reverse: true);
    _start();
  }

  void _finish(String text) {
    if (_done || !mounted) return;
    final t = text.trim();
    if (t.isEmpty) return;
    _done = true;
    Navigator.pop(context, t);
  }

  Future<void> _start() async {
    setState(() {
      _text = '';
      _listening = false;
      _status = 'Menyiapkan…';
    });
    bool ok = false;
    try {
      ok = await _stt.initialize(
        onError: (e) {
          if (!mounted || _done) return;
          final quiet =
              e.errorMsg == 'error_no_match' || e.errorMsg == 'error_speech_timeout';
          setState(() {
            _listening = false;
            _status = quiet
                ? 'Tidak terdengar. Ketuk mik untuk coba lagi.'
                : 'Gagal mendengar (${e.errorMsg}). Ketuk mik untuk coba lagi.';
          });
        },
        onStatus: (s) {
          if (!mounted || _done) return;
          if (s == 'done' || s == 'notListening') {
            setState(() => _listening = false);
            if (_text.trim().isNotEmpty) _finish(_text);
          }
        },
      );
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (!ok) {
      setState(() => _status =
          'Pengenalan suara tidak tersedia atau izin mikrofon ditolak. Cek izin di pengaturan aplikasi.');
      return;
    }
    setState(() {
      _listening = true;
      _status = 'Silakan bicara…';
    });
    await _stt.listen(
      onResult: (r) {
        if (!mounted) return;
        setState(() => _text = r.recognizedWords);
        if (r.finalResult) _finish(r.recognizedWords);
      },
      listenFor: const Duration(seconds: 25),
      pauseFor: const Duration(seconds: 3),
      listenOptions: SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        listenMode: ListenMode.search,
      ),
    );
  }

  @override
  void dispose() {
    _pulse.dispose();
    _stt.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Cari dengan suara',
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 20),
            GestureDetector(
              onTap: _listening ? null : _start,
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (_, __) {
                  final s = _listening ? 1 + _pulse.value * .18 : 1.0;
                  return Transform.scale(
                    scale: s,
                    child: Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        color: _listening ? cs.primary : cs.surfaceContainerHighest,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.mic_rounded,
                        size: 38,
                        color: _listening ? cs.onPrimary : cs.onSurface,
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 18),
            Text(
              _text.isEmpty ? _status : _text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: _text.isEmpty ? 14 : 20,
                fontWeight: _text.isEmpty ? FontWeight.w400 : FontWeight.w600,
                color: _text.isEmpty ? cs.onSurfaceVariant : cs.onSurface,
              ),
            ),
            if (_text.isNotEmpty && !_listening) ...[
              const SizedBox(height: 14),
              FilledButton.icon(
                icon: const Icon(Icons.search_rounded),
                label: const Text('Cari'),
                onPressed: () => _finish(_text),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<String?> scanQr(BuildContext context) {
  return Navigator.of(context)
      .push<String>(MaterialPageRoute(builder: (_) => const QrScanPage()));
}

class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key});
  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  final _c = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _done = false;
  bool _torch = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text('Pindai kode QR'),
        actions: [
          IconButton(
            tooltip: 'Senter',
            icon: Icon(_torch ? Icons.flash_on_rounded : Icons.flash_off_rounded),
            onPressed: () {
              _c.toggleTorch();
              setState(() => _torch = !_torch);
            },
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _c,
            onDetect: (cap) {
              if (_done) return;
              for (final b in cap.barcodes) {
                final v = b.rawValue;
                if (v != null && v.trim().isNotEmpty) {
                  _done = true;
                  Navigator.pop(context, v.trim());
                  return;
                }
              }
            },
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 3),
                borderRadius: BorderRadius.circular(24),
              ),
            ),
          ),
          const Positioned(
            left: 0,
            right: 0,
            bottom: 72,
            child: Text(
              'Arahkan kamera ke kode QR',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }
}

// =====================================================================
// PENGATURAN
// =====================================================================
class DailySettings {
  static List<Widget> tiles(VoidCallback refresh) => [
        SwitchListTile(
          secondary: const Icon(Icons.swipe_right_alt_rounded),
          title: const Text('Geser dari tepi layar'),
          subtitle: const Text('Tepi kiri = mundur, tepi kanan = maju'),
          value: DailyPrefs.edgeSwipe,
          onChanged: (v) {
            DailyPrefs.setEdgeSwipe(v);
            refresh();
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.swap_horiz_rounded),
          title: const Text('Geser address bar untuk pindah tab'),
          value: DailyPrefs.barSwipe,
          onChanged: (v) {
            DailyPrefs.setBarSwipe(v);
            refresh();
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.refresh_rounded),
          title: const Text('Tarik ke bawah untuk memuat ulang'),
          subtitle: const Text('Berlaku untuk tab yang baru dibuka'),
          value: DailyPrefs.pull,
          onChanged: (v) {
            DailyPrefs.setPull(v);
            refresh();
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.tab_rounded),
          title: const Text('Bilah tab di layar lebar'),
          subtitle: const Text('Tampil otomatis di tablet / landscape'),
          value: DailyPrefs.tabStrip,
          onChanged: (v) {
            DailyPrefs.setTabStrip(v);
            refresh();
          },
        ),
      ];
}
