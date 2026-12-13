# Lanfa Browser (Flutter + Android WebView)

Browser ringan: engine = WebView bawaan Android (`webview_flutter_android`).

## Fitur (v1.1.0)
- Multi-tab, grid tab switcher, **tab privat** (riwayat tidak disimpan), sesi tab dipulihkan saat app dibuka lagi
- Address bar pintar + **saran dari bookmark & riwayat**, indikator HTTPS, progress bar
- Beranda baru: sapaan, akses cepat (situs paling sering dikunjungi + favicon), bookmark, terakhir dibuka
- **Cari di halaman**, mode desktop, **mode gelap web**, **blokir iklan dasar**, ukuran teks web
- Bookmark (bintang di address bar) & riwayat dikelompokkan per hari
- Halaman error saat offline dengan tombol "Coba lagi"
- Unduhan (apk, pdf, zip, dll) dan link `intent:`/`mailto:`/`tel:` diteruskan ke aplikasi/pengunduh sistem
- Halaman Pengaturan: tema (sistem/terang/gelap), mesin pencari, privasi (hapus riwayat/bookmark/cache/cookie)
- Share & salin link

## Cara pakai
```bash
bash setup.sh        # generate folder android + patch manifest + pub get
flutter run
flutter build apk --release
```

## Build release lewat GitHub Actions
Workflow: `.github/workflows/build-apk.yml`
- Push ke `main` atau jalankan manual (Actions → Run workflow): APK muncul di **Artifacts**.
- Push tag `v*` → APK otomatis masuk **Releases**:
  ```bash
  git tag v1.0.0 && git push origin v1.0.0
  ```
- Hasil: APK per arsitektur (`arm64-v8a` untuk hampir semua HP modern).
- APK ditandatangani debug key (bisa langsung diinstal). Untuk Play Store perlu keystore sendiri.

## Ekstensi (v1.2.0)
Menu → **Ekstensi**. Berupa *user script* (JS/CSS) seperti Tampermonkey:
- Tulis sendiri, **impor dari URL** `.user.js` (header `@name`, `@match`, `@include` dibaca otomatis), atau pasang dari **katalog bawaan**.
- Pola URL gaya Chrome, mis. `*://*.github.com/*`. Pola kosong = hanya dijalankan manual (tombol ▶).
- Script berjalan setelah halaman selesai dimuat. Tersedia `GM_addStyle()` dan `GM_log()`.
- Ekstensi Chrome (`.crx`) tidak didukung oleh WebView Android.

## DevTools (v1.2.0)
Menu → **DevTools**:
- **Konsol**: log `console.*` + REPL JavaScript
- **Elemen**: pilih elemen di halaman (selector, ukuran, warna, font, outerHTML), lihat HTML DOM, muat **Eruda**
- **Jaringan**: daftar resource (Resource Timing API): tipe, durasi, ukuran, status
- **Storage**: localStorage, sessionStorage, cookie (+ hapus)
- **Alat**: ganti User-Agent, designMode, outline elemen, USB debugging (`chrome://inspect`), info halaman

## Ekstensi Chrome & fitur ala Chrome (v1.3.0)
- **Ekstensi Chrome Web Store**: buka store dari Menu → Ekstensi, atau kunjungi halaman ekstensi lalu ketuk **Pasang** di banner. Lanfa mengunduh CRX, membaca `manifest.json`, dan menjalankan *content script* (JS/CSS) + shim `chrome.storage / runtime / i18n`.
  - Tidak didukung WebView Android: background/service worker, popup, halaman opsi, `webRequest`/`declarativeNetRequest` (adblock penuh).
- Menu tekan-lama pada link/gambar: buka di tab baru/privat, salin, bagikan, buka di app lain
- Halaman beranda kustom, terjemahkan halaman (Google Translate), buka di app lain, mode layar penuh

## Perbaikan v1.4.0
- **Popup & halaman opsi ekstensi Chrome**: tombol *Buka* / *Opsi* di Menu → Ekstensi → Chrome Web Store (disajikan lewat server lokal 127.0.0.1 + shim `chrome.*`). Background script tetap tidak dijalankan.
- **Login Google**: User-Agent bersih bergaya Chrome (tanpa `wv`) + cookie pihak ketiga diaktifkan.
- **Favicon & pratinjau tab**: ikon dari halaman → Google → DuckDuckGo; pratinjau tab diambil dari tangkapan layar halaman.
- **Performa**: progress bar terpisah, rebuild UI dibatasi, hanya tab aktif yang dirender, data bookmark/riwayat di-cache.
- **Unduhan**: memakai DownloadManager Android (notifikasi, folder Download, halaman Unduhan). Patch native: `bash tool/apply_native.sh` (otomatis lewat setup.sh dan workflow).
- **Dialog konfirmasi** untuk semua aksi destruktif/berisiko (hapus riwayat/bookmark/cache, tutup semua tab, hapus ekstensi, unduh, buka aplikasi lain, pasang ekstensi).

## v1.5.0 — mesin tab baru (flutter_inappwebview)
Tetap memakai Android WebView bawaan, tetapi lewat `flutter_inappwebview` agar fitur ala Chrome bisa jalan:
- **Popup / window.open** menjadi tab baru dengan hubungan opener yang benar → login Google/Firebase (`signInWithPopup`) bisa selesai
- Unduhan dideteksi dari header server (Content-Disposition / tipe file), bukan hanya dari ekstensi URL
- Pratinjau tab dari tangkapan layar native, favicon native
- Maks. 6 WebView hidup sekaligus; tab lama dibuang dan dimuat ulang saat dipilih
- **Popup ekstensi Chrome** tampil sebagai **jendela mengambang** (geser, ubah ukuran, tutup)
- **DevTools menempel di bawah halaman** dengan tampilan mirip Chrome: Elemen (pohon DOM, Styles/Computed/Layout, edit), Konsol, Sumber, Jaringan (header, preview, timing), Aplikasi (storage & cookie)
- **Terjemahan** memakai translate.goog dengan banner "Tampilkan asli" yang bisa ditutup

## Fitur v1.6.0
- **Filter iklan (EasyList/ABPindo/EasyPrivacy)**: Pengaturan → Filter iklan. Daftar diunduh, dikonversi ke aturan blokir native (`ContentBlocker`, ~250 domain per aturan) + aturan sembunyikan elemen, diperbarui otomatis tiap 5 hari. Bisa menambah daftar kustom (URL `.txt`). Hanya aturan `||domain^` dan `##selector` sederhana yang dipakai.
- **Mode baca**: Menu → Mode baca. Mengekstrak isi artikel (heuristik ala Readability), pilihan ukuran teks, tema (terang/sepia/gelap), dan font (serif/sans).
- **Kunci tab privat**: Pengaturan → Privasi. Sidik jari/wajah/PIN perangkat (`local_auth`) diminta saat membuka tab privat dan setiap kembali ke app. Opsi blokir screenshot + pratinjau recents (`FLAG_SECURE`) untuk tab privat.
- **Pengelola unduhan baru**: jeda/lanjut (HTTP Range, tetap bisa dilanjutkan setelah app ditutup), pilih folder tujuan (pemilih folder Android/SAF), ubah nama berkas sebelum unduh, buka file langsung, notifikasi progres + service latar belakang. Unduhan lama (DownloadManager) tetap tampil di bagian "Unduhan lama".
  - Catatan: unduhan berhenti jika app digeser dari recents; tinggal tekan Lanjutkan.

## Desain
Palet **Senja** (`lib/theme.dart`) dan logo lentera menyala (`lib/logo.dart`, sumber SVG di `assets/logo/`). Ikon launcher (legacy + adaptive + monochrome) ada di `native/res` dan otomatis disalin oleh `tool/apply_native.sh`.

## Browsing harian (v1.9.0)
Semua logika baru ada di `lib/daily.dart` dan `lib/daily_prefs.dart`; file lama hanya disambungkan seperlunya.
- **Grup tab**: di pengelola tab, ketuk **Grup baru** atau tekan lama kartu tab untuk memasukkannya ke grup (nama + warna). Chip di atas menyaring tab per grup; tekan lama chip untuk ubah nama/warna, tutup semua tab grup, atau hapus grup. Grup tersimpan dan ikut dipulihkan bersama sesi tab.
- **Tab ditutup**: tombol **Urungkan** muncul setelah menutup tab; tekan lama tombol hitungan tab (bar bawah) atau pakai Menu → *Tab ditutup* / chip *Tab ditutup* untuk membuka lagi (15 terakhir, tab privat tidak dicatat).
- **Gestur**: geser dari tepi kiri/kanan = mundur/maju; geser address bar ke kiri/kanan = pindah tab; tarik ke bawah = muat ulang. Semuanya bisa dimatikan di Pengaturan → *Browsing harian*.
- **Suara & QR**: ikon mik dan pemindai QR di address bar (beranda / saat mengetik) dan di Menu. Tautan dari QR selalu dikonfirmasi dulu sebelum dibuka.
- **Bilah tab**: di layar lebar (≥ 600 dp) atau landscape muncul bilah tab horizontal di bawah address bar (tekan lama = atur grup).
- Baru: izin `RECORD_AUDIO` dan `CAMERA` (ditambahkan otomatis oleh `tool/apply_native.sh`), paket `speech_to_text` dan `mobile_scanner`. Jalankan ulang `bash setup.sh` (atau `bash tool/apply_native.sh` + `flutter pub get`).

## Privasi & keamanan (v1.10.0)
Logika di `lib/security_store.dart`, tampilan di `lib/security_ui.dart`.
- **Kata sandi**: login yang terdeteksi ditawarkan untuk disimpan (hanya di halaman https, tidak di tab privat). Disimpan terenkripsi (Android Keystore lewat `flutter_secure_storage`); mengisi/melihat butuh sidik jari/wajah/PIN. Isi otomatis selalu lewat ketukan tombol "Isi" (tidak diam-diam) dan hanya jika host halaman sama persis. Kelola di Pengaturan → Kata sandi tersimpan.
- **Izin per situs**: kamera, mikrofon, lokasi (Tanya / Izinkan / Blokir) lewat ikon gembok → Info situs. Dialog muncul saat situs meminta; izin Android diminta otomatis.
- **HTTPS saja** (Pengaturan → Keamanan): http di-upgrade ke https; kalau gagal muncul peringatan dengan opsi lanjut. Sertifikat tidak valid juga memunculkan halaman peringatan.
- **Situs berbahaya**: daftar malware URLhaus (abuse.ch) diunduh otomatis tiap 3 hari, dicocokkan per host persis (domain populer tidak pernah ditandai). Juga mendeteksi URL penyamar `https://google.com@situs-lain.com`.
- **Pelacak**: ikon perisai + jumlah domain pelacak/iklan di address bar; daftar di Info situs; total kumulatif di Pengaturan.
- **Per situs**: web gelap, mode desktop, ukuran teks; plus "Hapus cookie & data situs".
- Baru: paket `flutter_secure_storage`, `permission_handler`; izin lokasi (`apply_native.sh`). Jalankan ulang `bash setup.sh`.

## Konten & offline (v1.11.0)
Modul baru: `lib/offline.dart`, `lib/page_export.dart`, `lib/media_tools.dart`, `lib/reader_plus.dart`.
- **Simpan offline & Baca nanti**: Menu → *Simpan halaman*. Halaman disimpan sebagai MHTML (`saveWebArchive`) di folder privat app; daftar ada di Menu → *Offline* (tab Baca nanti / Offline), bisa dibagikan sebagai `.mht`. Tab privat tidak menyimpan halaman.
- **PDF & screenshot penuh**: PDF lewat dialog cetak Android ("Simpan sebagai PDF"). Screenshot penuh menggulir halaman, menyambung potongan, lalu menyimpan PNG ke Unduhan (maks ~16.000 px).
- **Pemutar media** (Menu → *Media*): daftar video/audio di halaman, kecepatan 0.5x–3x, picture-in-picture, putar di latar belakang (service + notifikasi), dan unduh (link langsung atau blob; HLS/MSE tidak didukung).
- **Mode baca lanjut**: baca keras (`flutter_tts`, ID/EN, kecepatan, lompat paragraf), sorot teks lewat menu seleksi (tersimpan per artikel), ekspor artikel ke PDF. Kelas `ReaderPage` lama di `reader.dart` tidak diubah.
- Baru: paket `flutter_tts`; `apply_native.sh` menambah service media, PiP, dan izin `FOREGROUND_SERVICE_MEDIA_PLAYBACK`. Jalankan ulang `bash setup.sh`.

## Menu berkelompok & fitur pintar (v1.12.0)
- **Menu dibagi per kategori** (chip di atas): Tab, Halaman, Simpan, Media, Pintar, Lainnya. Tinggi menu tetap, tidak lagi memenuhi layar. Ikon kaca pembesar membuka **pencarian menu**: ketik nama aksi, atau ketik alamat/kata pencarian untuk langsung membuka.
- **Ringkas halaman** (`lib/smart.dart`): ringkasan ekstraktif di perangkat (Singkat/Sedang/Lengkap), kata kunci, waktu baca; tanpa internet dan tanpa AI eksternal, jadi kualitasnya heuristik.
- **Ekstrak info**: email, nomor telepon (format Indonesia), dan tautan di halaman; ketuk untuk menyalin/membuka.
- **Tab pintar**: tutup tab duplikat, tutup tab tidak aktif >30 menit, dan lepas memori tab di latar.

## v1.13.0
- Saran Mode baca otomatis untuk artikel panjang (bisa dimatikan: Menu → Pintar → Saran baca).
- Daftar offline: kolom pencarian. Bilah alamat menampilkan "Salinan offline (MHTML)" untuk file offline.
- Mode baca: melanjutkan dari posisi baca terakhir per artikel, ekspor sorotan ke Markdown (bagikan).
