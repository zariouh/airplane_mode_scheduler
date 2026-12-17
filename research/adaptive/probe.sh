#!/usr/bin/env bash
# Disposable GitHub runner or an equivalent hardware-accelerated Android host.
set -euo pipefail
sdk="${ANDROID_HOME:?}"
api="${ANDROID_API:?}"
out="${RUNNER_TEMP:?}/evidence"
name="lifetime-$api"
export ANDROID_AVD_HOME="$RUNNER_TEMP/lifetime-avds"
export PATH="$sdk/platform-tools:$sdk/emulator:$PATH"
mkdir -p "$out" "$ANDROID_AVD_HOME"
manager=$(find "$sdk/cmdline-tools" -path '*/bin/sdkmanager' | sort | tail -1)
image="system-images;android-$api;google_apis;x86_64"
"$manager" --install 'platforms;android-36' 'build-tools;36.0.0' emulator "$image"
echo no | "$(dirname "$manager")/avdmanager" create avd -f -n "$name" -k "$image" --device pixel_6
sudo chmod a+rw /dev/kvm
cp "$(dirname "$0")"/{AndroidManifest.xml,Probe.java,../precision/build.sh} "$RUNNER_TEMP/"
bash "$RUNNER_TEMP/build.sh" "$RUNNER_TEMP/lifetime-apk"
"$sdk/emulator/emulator" -avd "$name" -port 5554 -no-window -no-audio -no-boot-anim \
  -no-snapshot -no-metrics -memory 2048 -cores 2 -gpu swiftshader_indirect > "$out/emulator.log" 2>&1 &
emu=$!
trap 'kill "$emu" 2>/dev/null || true' EXIT
for _ in {1..120}; do
    kill -0 "$emu"
    if [[ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then break; fi
    sleep 2
done
test "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1
adb shell settings put global device_provisioned 1
adb shell settings put secure user_setup_complete 1
adb shell cmd statusbar disable-for-setup false
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
here="$(dirname "$0")"
pkg=org.goairplane.precision
adb install "$RUNNER_TEMP/lifetime-apk/root/lab.apk"
adb shell appops set --uid "$pkg" SCHEDULE_EXACT_ALARM allow
adb shell locksettings set-disabled false
adb shell settings put system screen_off_timeout 1800000
adb shell dumpsys battery unplug
test "$(adb shell getprop ro.kernel.qemu)" = 1
exec > >(tee "$out/result.txt") 2>&1
echo "API=$api mode=$MODE"
adb shell device_config override alarm_manager allow_while_idle_quota 1
adb shell device_config put alarm_manager allow_while_idle_quota 1
sleep 14
adb shell cmd power set-mode 1
snapshot(){
    adb shell cat /proc/uptime
    adb shell cmd deviceidle get deep
    adb shell dumpsys alarm | grep -E -A3 'allow_while_idle_quota=|WAKEUP #.*org.goairplane.precision' || true
}
start(){ adb shell am start -W -n "$pkg/.Probe" --es mode "$1"; }
adb shell logcat -c
start "$MODE"
sleep 2
adb shell run-as "$pkg" kill -15 "$(adb shell pidof "$pkg")"
adb shell input keyevent KEYCODE_SLEEP
adb shell cmd deviceidle force-idle || echo "idle refused rc=$?"
snapshot
sleep 39
snapshot
adb shell cmd deviceidle force-idle || echo "idle refused rc=$?"
sleep 51
snapshot
adb shell logcat -d -s DualOff:I
adb shell cmd deviceidle unforce
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
adb shell logcat -c
start access
snapshot
adb shell appops set --uid "$pkg" SCHEDULE_EXACT_ALARM deny
sleep 3
snapshot
start access
adb shell logcat -d -s DualOff:I
