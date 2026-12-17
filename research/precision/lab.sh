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
bash "$(dirname "$0")/build.sh" "$RUNNER_TEMP/lifetime-apk"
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
sleep 25
count=1
gap=5
case "$PROFILE" in
    restricted)
        adb shell device_config override alarm_manager allow_while_idle_quota 1 || true
        adb shell device_config put alarm_manager allow_while_idle_quota 1
        adb shell device_config get alarm_manager allow_while_idle_quota
        sleep 3
        adb shell dumpsys alarm | grep allow_while_idle_quota
        ;;
    gap*) gap=${PROFILE#gap} ;;
    repeat) count=3; gap=6 ;;
    saver) gap=9; adb shell cmd power set-mode 1 ;;
esac
sleep 3
exec > >(tee "$out/result.txt") 2>&1
echo "$api $MODE $PROFILE"
adb shell getprop ro.build.fingerprint
adb shell am start -W -n "$pkg/.Probe" --es mode "$MODE" --ei gap "$gap" --ei count "$count"
sleep 3
adb shell logcat -d -s Precision:I
pid=$(adb shell pidof "$pkg")
adb shell run-as "$pkg" kill -15 "$pid"
sleep 116
adb shell input keyevent KEYCODE_SLEEP
if [[ "$PROFILE" != saver ]];then adb shell cmd deviceidle force-idle;fi
snapshot(){
    adb shell cat /proc/uptime
    adb shell cmd deviceidle get deep
    adb shell dumpsys alarm | grep -A4 -E 'allow_while_idle_(compat_)?(quota|window)|org.goairplane.precision|^ *whenElapsed=' | grep -v 'whenElapsed=' |head -120 || true
}
snapshot
sleep 250
snapshot
sleep $(( (count-1)*310+gap*60-20 ))
snapshot
adb shell logcat -d -s Precision:I
adb shell cmd deviceidle unforce
sleep 6
echo "after idle release"
adb shell logcat -d -s Precision:I
