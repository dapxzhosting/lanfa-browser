#!/usr/bin/env bash
# Menerapkan kode native (unduhan, kunci tab privat) ke proyek android hasil `flutter create`.
# Aman dijalankan berulang kali. Jalankan dari root proyek.
set -e
KT=$(find android/app/src/main -name MainActivity.kt 2>/dev/null | head -n1)
if [ -z "$KT" ]; then
  echo "MainActivity.kt tidak ditemukan. Jalankan 'bash setup.sh' dulu." >&2
  exit 1
fi
PKG=$(grep -m1 '^package ' "$KT" | sed 's/^package //; s/\r//')
KDIR=$(dirname "$KT")
{ echo "package $PKG"; cat native/MainActivity.kt.tpl; } > "$KT"
{ echo "package $PKG"; cat native/DownloadService.kt.tpl; } > "$KDIR/DownloadService.kt"

M=android/app/src/main/AndroidManifest.xml
add_perm() {
  grep -q "$1" "$M" || sed -i "s#<application#<uses-permission android:name=\"$1\"$2/>\n    <application#" "$M"
}
add_perm android.permission.INTERNET ""
add_perm android.permission.REQUEST_INSTALL_PACKAGES ""
add_perm android.permission.WRITE_EXTERNAL_STORAGE ' android:maxSdkVersion="28"'
add_perm android.permission.USE_BIOMETRIC ""
add_perm android.permission.FOREGROUND_SERVICE ""
add_perm android.permission.FOREGROUND_SERVICE_DATA_SYNC ""
add_perm android.permission.POST_NOTIFICATIONS ""

# Service foreground untuk unduhan di latar belakang
grep -q 'DownloadService' "$M" || \
  sed -i 's#</application>#    <service android:name=".DownloadService" android:exported="false" android:foregroundServiceType="dataSync"/>\n    </application>#' "$M"

# local_auth: tema Activity harus turunan Theme.AppCompat (Android 8 ke bawah)
for S in android/app/src/main/res/values*/styles.xml; do
  [ -f "$S" ] || continue
  sed -i 's#parent="@android:style/Theme.Light.NoTitleBar"#parent="Theme.AppCompat.Light.NoActionBar"#; s#parent="@android:style/Theme.Black.NoTitleBar"#parent="Theme.AppCompat.NoActionBar"#' "$S"
done

for G in android/app/build.gradle android/app/build.gradle.kts; do
  [ -f "$G" ] || continue
  # compileSdk minimal 36 (tidak pernah menurunkan nilai bawaan Flutter)
  case "$G" in
    *.kts) sed -i 's/compileSdk = flutter.compileSdkVersion/compileSdk = maxOf(36, flutter.compileSdkVersion)/' "$G" ;;
    *)     sed -i 's/compileSdk = flutter.compileSdkVersion/compileSdk = Math.max(36, flutter.compileSdkVersion)/; s/compileSdkVersion flutter.compileSdkVersion/compileSdkVersion Math.max(36, flutter.compileSdkVersion)/' "$G" ;;
  esac
  # AppCompat dibutuhkan tema di atas
  grep -q 'androidx.appcompat:appcompat' "$G" || \
    printf '\ndependencies {\n    implementation("androidx.appcompat:appcompat:1.7.0")\n}\n' >> "$G"
done
# Ikon aplikasi Lanfa (legacy + adaptive)
if [ -d native/res ]; then
  cp -r native/res/. android/app/src/main/res/
fi
echo "Patch native diterapkan ($PKG)"
