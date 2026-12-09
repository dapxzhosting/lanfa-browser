#!/usr/bin/env bash
# Menerapkan kode native (download manager) ke proyek android hasil `flutter create`.
# Aman dijalankan berulang kali. Jalankan dari root proyek.
set -e
KT=$(find android/app/src/main -name MainActivity.kt 2>/dev/null | head -n1)
if [ -z "$KT" ]; then
  echo "MainActivity.kt tidak ditemukan. Jalankan 'bash setup.sh' dulu." >&2
  exit 1
fi
PKG=$(grep -m1 '^package ' "$KT" | sed 's/^package //; s/\r//')
{ echo "package $PKG"; cat native/MainActivity.kt.tpl; } > "$KT"

M=android/app/src/main/AndroidManifest.xml
add_perm() {
  grep -q "$1" "$M" || sed -i "s#<application#<uses-permission android:name=\"$1\"$2/>\n    <application#" "$M"
}
add_perm android.permission.INTERNET ""
add_perm android.permission.REQUEST_INSTALL_PACKAGES ""
add_perm android.permission.WRITE_EXTERNAL_STORAGE ' android:maxSdkVersion="28"'
echo "Patch native diterapkan ($PKG)"

# compileSdk eksplisit (hindari peringatan compileSdk 2147483647 dari plugin)
for G in android/app/build.gradle android/app/build.gradle.kts; do
  [ -f "$G" ] && sed -i 's/compileSdk = flutter.compileSdkVersion/compileSdk = 36/; s/compileSdkVersion flutter.compileSdkVersion/compileSdkVersion 36/' "$G"
done
