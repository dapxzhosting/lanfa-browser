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
{ echo "package $PKG"; cat native/MediaService.kt.tpl; } > "$KDIR/MediaService.kt"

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
add_perm android.permission.RECORD_AUDIO ""
add_perm android.permission.CAMERA ""
add_perm android.permission.MODIFY_AUDIO_SETTINGS ""
add_perm android.permission.ACCESS_COARSE_LOCATION ""
add_perm android.permission.ACCESS_FINE_LOCATION ""
add_perm android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK ""

# Kamera tidak wajib (app tetap bisa dipasang di perangkat tanpa kamera)
grep -q 'android.hardware.camera' "$M" || \
  sed -i 's#<application#<uses-feature android:name="android.hardware.camera" android:required="false"/>\n    <application#' "$M"

# Pencarian suara (speech_to_text) perlu visibilitas RecognitionService di Android 11+
if ! grep -q 'RecognitionService' "$M"; then
  if grep -q '</queries>' "$M"; then
    sed -i 's#</queries>#    <intent><action android:name="android.speech.RecognitionService"/></intent>\n    </queries>#' "$M"
  else
    sed -i 's#</manifest>#    <queries>\n        <intent><action android:name="android.speech.RecognitionService"/></intent>\n    </queries>\n</manifest>#' "$M"
  fi
fi

# Service foreground untuk unduhan di latar belakang
grep -q 'DownloadService' "$M" || \
  sed -i 's#</application>#    <service android:name=".DownloadService" android:stopWithTask="true" android:exported="false" android:foregroundServiceType="dataSync"/>\n    </application>#' "$M"

# Putar media di latar belakang (service foreground tipe mediaPlayback)
grep -q 'MediaService' "$M" || \
  sed -i 's#</application>#    <service android:name=".MediaService" android:exported="false" android:foregroundServiceType="mediaPlayback"/>\n    </application>#' "$M"

# Picture-in-picture untuk pemutar media
grep -q 'supportsPictureInPicture' "$M" || \
  sed -i 's#<activity#<activity android:supportsPictureInPicture="true"#' "$M"

# Baca keras (flutter_tts) perlu visibilitas mesin TTS di Android 11+
if ! grep -q 'TTS_SERVICE' "$M"; then
  if grep -q '</queries>' "$M"; then
    sed -i 's#</queries>#    <intent><action android:name="android.intent.action.TTS_SERVICE"/></intent>\n    </queries>#' "$M"
  else
    sed -i 's#</manifest>#    <queries>\n        <intent><action android:name="android.intent.action.TTS_SERVICE"/></intent>\n    </queries>\n</manifest>#' "$M"
  fi
fi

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

# ---------------------------------------------------------------------------
# Tanda tangan rilis (opsional). Jika android/key.properties ada, APK release
# ditandatangani dengan kunci itu; jika tidak, memakai kunci debug (seperti dulu).
# Aman dijalankan berulang kali (ditandai LANFA_SIGNING).
# ---------------------------------------------------------------------------
python3 - <<'PY'
import os, re
for g in ("android/app/build.gradle.kts", "android/app/build.gradle"):
    if not os.path.isfile(g):
        continue
    s = open(g).read()
    kts = g.endswith(".kts")
    if "LANFA_SIGNING" in s:
        # Perbaiki patch lama yang memakai java.util.Properties() (gagal di Kotlin DSL).
        if kts and "java.util.Properties()" in s:
            s = s.replace("java.util.Properties()", "Properties()")
            if not s.lstrip().startswith("import java.util.Properties"):
                s = "import java.util.Properties\n" + s
            open(g, "w").write(s)
            print("Signing diperbaiki di", g)
        else:
            print("Signing sudah dipasang di", g)
        continue
    if kts:
        pre = '''// LANFA_SIGNING
val keystoreProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

'''
        block = '''    signingConfigs {
        create("release") {
            if (keystoreProps.containsKey("storeFile")) {
                storeFile = file(keystoreProps.getProperty("storeFile"))
                storePassword = keystoreProps.getProperty("storePassword")
                keyAlias = keystoreProps.getProperty("keyAlias")
                keyPassword = keystoreProps.getProperty("keyPassword")
            }
        }
    }
'''
        s = re.sub(r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
                   'signingConfig = if (keystoreProps.containsKey("storeFile")) signingConfigs.getByName("release") else signingConfigs.getByName("debug")', s)
    else:
        pre = '''// LANFA_SIGNING
def keystoreProps = new Properties()
def keystoreFile = rootProject.file("key.properties")
if (keystoreFile.exists()) { keystoreFile.withInputStream { keystoreProps.load(it) } }

'''
        block = '''    signingConfigs {
        release {
            if (keystoreProps.containsKey("storeFile")) {
                storeFile file(keystoreProps["storeFile"])
                storePassword keystoreProps["storePassword"]
                keyAlias keystoreProps["keyAlias"]
                keyPassword keystoreProps["keyPassword"]
            }
        }
    }
'''
        s = re.sub(r'signingConfig\s+signingConfigs\.debug',
                   'signingConfig keystoreProps.containsKey("storeFile") ? signingConfigs.release : signingConfigs.debug', s)
    if kts and not s.lstrip().startswith("import java.util.Properties"):
        s = "import java.util.Properties\n" + s
    m = re.search(r'^android\s*\{', s, re.M)
    if not m:
        print("Blok android { tidak ditemukan di", g, "- signing dilewati")
        continue
    s = s[:m.start()] + pre + s[m.start():]
    m = re.search(r'^android\s*\{\n', s, re.M)
    s = s[:m.end()] + block + s[m.end():]
    open(g, "w").write(s)
    print("Signing dipasang di", g)
PY
