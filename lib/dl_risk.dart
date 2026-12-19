/// Pemeriksaan sederhana (heuristik) sebelum mengunduh. Bukan antivirus.
class DlRisk {
  final List<String> notes;
  final bool severe;
  const DlRisk(this.notes, this.severe);
  bool get any => notes.isNotEmpty;
}

const _exec = {
  'apk', 'apks', 'xapk', 'exe', 'msi', 'bat', 'cmd', 'scr', 'com', 'jar', 'dex', 'vbs', 'ps1', 'sh', 'dmg', 'pkg', 'appimage',
};
const _decoy = {
  'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'jpg', 'jpeg', 'png', 'gif', 'mp4', 'mp3', 'txt', 'zip', 'rar', 'mkv',
};

String _ext(String name) {
  final i = name.lastIndexOf('.');
  return i < 0 || i == name.length - 1 ? '' : name.substring(i + 1).toLowerCase();
}

DlRisk assessDownload(String url, String name) {
  final notes = <String>[];
  var severe = false;
  final uri = Uri.tryParse(url);
  final host = uri?.host ?? '';
  final n = name.trim().toLowerCase();
  final ext = _ext(n);
  final isExec = _exec.contains(ext);

  if (isExec) {
    notes.add(ext.startsWith('apk') || ext == 'xapk'
        ? 'Berkas aplikasi Android (.$ext). Pasang hanya dari sumber yang kamu percaya.'
        : 'Berkas program (.$ext) yang bisa menjalankan kode.');
  }
  final parts = n.split('.');
  if (parts.length >= 3 && isExec && _decoy.contains(parts[parts.length - 2])) {
    notes.add('Ekstensi ganda mencurigakan: berkas tampak seperti .${parts[parts.length - 2]} padahal program.');
    severe = true;
  }
  if (isExec && uri != null && uri.scheme == 'http') {
    notes.add('Diunduh lewat koneksi tidak terenkripsi (http), isinya bisa disusupi.');
    severe = true;
  }
  if (isExec && RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) {
    notes.add('Server berupa alamat IP, bukan nama situs.');
    severe = true;
  }
  if (host.split('.').any((p) => p.startsWith('xn--'))) {
    notes.add('Nama situs memakai karakter yang bisa menyerupai situs lain.');
    severe = true;
  }
  return DlRisk(notes, severe);
}
