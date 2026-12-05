# Lanfa Browser (Flutter + Android WebView)

Browser ringan: engine = WebView bawaan Android (`webview_flutter_android`).

## Fitur
- Multi-tab + tab switcher
- Address bar pintar (URL / pencarian), indikator HTTPS, progress bar
- Back / forward / reload / stop / home
- Bookmark & riwayat (tersimpan lokal)
- Mode desktop (ganti user-agent), mode gelap
- Pilihan mesin pencari (Google, DuckDuckGo, Bing, Brave)
- Share & salin link, hapus cache/cookie
- Link `intent:`, `mailto:`, `tel:`, dll dibuka di aplikasi eksternal
- Tombol back sistem ikut navigasi halaman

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
