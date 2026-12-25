#!/usr/bin/env bash
set -eu
test "$GITHUB_ACTIONS" = true
mkdir -p android/app/src/debug/kotlin/com/airplane/scheduler
cp tool/switching/Lab.kt android/app/src/debug/kotlin/com/airplane/scheduler/
sed -i '/<application>/a\        <receiver android:name=".Lab" android:permission="android.permission.DUMP" android:exported="true"/>\n        <activity android:name=".LabConsent" android:permission="android.permission.DUMP" android:exported="true"/>' android/app/src/debug/AndroidManifest.xml
sed -i '/<application>/i\        <uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>\n        <uses-permission android:name="android.permission.CHANGE_WIFI_STATE"/>' android/app/src/debug/AndroidManifest.xml
curl -fsSL --retry 2 https://github.com/kerneldroid/Nightzuku/releases/download/v13.7.1-r67-hotfix/nightzuku-v13.7.1-r67-hotfix-release.apk -o manager.apk
curl -fsSL --retry 2 https://github.com/kerneldroid/Nightzuku/releases/download/v13.7.1-r67-hotfix/nightzuku-stub-v13.7.1-r67-hotfix.apk -o stub.apk
sha256sum -c <<'HASH'
fc3674de9feb13f38e7d4bc12b697b911d489c0622edf7a116e3b512a0f65ef4  manager.apk
730fccd12c683d97cb257616021dc13e65457f7013fc4323ffbdb1b4ac0418c7  stub.apk
HASH
