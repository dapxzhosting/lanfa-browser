#!/usr/bin/env bash
# Jalankan SEKALI di folder lanfa_browser ini:  bash setup.sh
set -e
flutter create . --project-name lanfa_browser --org com.lanfa --platforms android

M=android/app/src/main/AndroidManifest.xml
# Izin internet
grep -q 'android.permission.INTERNET' "$M" || \
  sed -i 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <application#' "$M"
# Nama aplikasi + izinkan http
sed -i 's#android:label="[^"]*"#android:label="Lanfa Browser"#' "$M"
grep -q usesCleartextTraffic "$M" || \
  sed -i 's#<application#<application android:usesCleartextTraffic="true"#' "$M"

# minSdk 21 (kebutuhan webview_flutter_android)
G=android/app/build.gradle
[ -f "$G" ] || G=android/app/build.gradle.kts
sed -i 's/minSdk = flutter.minSdkVersion/minSdk = 21/; s/minSdkVersion flutter.minSdkVersion/minSdkVersion 21/' "$G"

bash tool/apply_native.sh
flutter pub get
echo "Selesai. Jalankan: flutter run   |   build APK: flutter build apk --release"
