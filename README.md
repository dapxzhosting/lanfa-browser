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
