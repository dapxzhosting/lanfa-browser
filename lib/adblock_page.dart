import 'package:flutter/material.dart';
import 'adblock.dart';
import 'store.dart';
import 'ui.dart';

/// Pengaturan daftar filter iklan (EasyList, ABPindo, dll).
class AdBlockPage extends StatefulWidget {
  const AdBlockPage({super.key});

  @override
  State<AdBlockPage> createState() => _AdBlockPageState();
}

class _AdBlockPageState extends State<AdBlockPage> {
  final Set<String> _working = {};

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _refresh(FilterList f) async {
    setState(() => _working.add(f.id));
    try {
      await AdBlock.update(f);
      _snack('${f.name} diperbarui');
    } catch (e) {
      _snack('Gagal memperbarui ${f.name}: $e');
    } finally {
      if (mounted) setState(() => _working.remove(f.id));
    }
  }

  Future<void> _refreshAll() async {
    final lists = AdBlock.allLists.where((f) => AdBlock.isEnabled(f.id)).toList();
    if (lists.isEmpty) {
      _snack('Belum ada daftar yang aktif');
      return;
    }
    var fail = 0;
    for (final f in lists) {
      setState(() => _working.add(f.id));
      try {
        await AdBlock.update(f);
      } catch (_) {
        fail++;
      }
      if (mounted) setState(() => _working.remove(f.id));
    }
    _snack(fail == 0 ? 'Semua daftar diperbarui' : '$fail daftar gagal diperbarui');
  }

  Future<void> _addCustom() async {
    final url = TextEditingController();
    final name = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah daftar filter'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'URL daftar (.txt)'),
            ),
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Nama (opsional)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Tambah')),
        ],
      ),
    );
    if (ok != true) return;
    final u = url.text.trim();
    final uri = Uri.tryParse(u);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
      _snack('URL tidak valid');
      return;
    }
    final f = await AdBlock.addCustom(u, name.text.trim());
    if (mounted) setState(() {});
    await _refresh(f);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lists = AdBlock.allLists;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Filter iklan'),
        actions: [
          IconButton(
            tooltip: 'Perbarui semua',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _working.isEmpty ? _refreshAll : null,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addCustom,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Daftar kustom'),
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: AdBlock.version,
        builder: (_, __, ___) => ListView(
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 96),
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.shield_outlined),
              title: const Text('Blokir iklan'),
              subtitle: Text('${AdBlock.hostCount} domain iklan/pelacak diblokir • '
                  '${AdBlock.cosmeticCount} aturan sembunyikan elemen'),
              value: Store.adBlock,
              onChanged: (v) {
                setState(() => Store.setAdBlock(v));
                if (v) AdBlock.ensureLists();
              },
            ),
            const Divider(),
            for (final f in lists)
              ListTile(
                leading: Checkbox(
                  value: AdBlock.isEnabled(f.id),
                  onChanged: _working.contains(f.id)
                      ? null
                      : (v) async {
                          setState(() => _working.add(f.id));
                          try {
                            await AdBlock.setEnabled(f.id, v ?? false);
                          } catch (e) {
                            _snack('Gagal mengunduh ${f.name}: $e');
                          }
                          if (mounted) setState(() => _working.remove(f.id));
                        },
                ),
                title: Text(f.name),
                subtitle: Text('${f.desc}\n${AdBlock.status(f.id)}'),
                isThreeLine: true,
                trailing: _working.contains(f.id)
                    ? const SizedBox(
                        width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : f.custom
                        ? IconButton(
                            tooltip: 'Hapus',
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () async {
                              final ok = await confirm(context,
                                  title: 'Hapus daftar ini?',
                                  message: f.name,
                                  confirmText: 'Hapus',
                                  destructive: true);
                              if (!ok) return;
                              await AdBlock.removeCustom(f.id);
                              if (mounted) setState(() {});
                            },
                          )
                        : IconButton(
                            tooltip: 'Perbarui',
                            icon: const Icon(Icons.refresh_rounded),
                            onPressed: AdBlock.isEnabled(f.id) ? () => _refresh(f) : null,
                          ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text(
                'Daftar diperbarui otomatis tiap 5 hari saat pemblokir iklan aktif. '
                'Perubahan berlaku di tab baru atau setelah halaman dimuat ulang. '
                'Hanya aturan domain (||domain^) dan aturan sembunyikan elemen sederhana '
                'yang dipakai; aturan lain dilewati.',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
