#!/usr/bin/env bash
set -euo pipefail
sdk="${ANDROID_HOME:?}"
export ANDROID_AVD_HOME="$RUNNER_TEMP/launch-avds"
export PATH="$sdk/platform-tools:$sdk/emulator:$PATH"
manager="$sdk/cmdline-tools/19.0/bin/sdkmanager"
image='system-images;android-35;google_apis;x86_64'
"$manager" --install emulator "$image"
mkdir -p "$ANDROID_AVD_HOME"
echo no | "$sdk/cmdline-tools/19.0/bin/avdmanager" create avd -f -n launch35 -k "$image" --device pixel_6
sed -i '/^disk.dataPartition.size=/d' "$ANDROID_AVD_HOME/launch35.avd/config.ini"
echo 'disk.dataPartition.size=2G' >> "$ANDROID_AVD_HOME/launch35.avd/config.ini"
sudo apt-get -o Acquire::Retries=3 update
sudo apt-get -o Acquire::Retries=3 install -y --no-install-recommends libpulse0 libgl1 libegl1 libnss3 libxkbcommon-x11-0 libxcb-cursor0
sudo chmod a+rw /dev/kvm
adb start-server
"$sdk/emulator/emulator" -avd launch35 -port 5554 -no-window -no-audio -no-boot-anim \
    -no-snapshot -no-metrics -memory 2048 -cores 2 -gpu software > "$RUNNER_TEMP/launch-emulator.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for _ in {1..120}; do
    kill -0 "$pid" || { tail -30 "$RUNNER_TEMP/launch-emulator.log"; exit 1; }
    if [[ "$(adb -s emulator-5554 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then break; fi
    sleep 2
done
test "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1
adb shell settings put global device_provisioned 1
adb shell settings put secure user_setup_complete 1
adb shell cmd statusbar disable-for-setup false
adb shell wm dismiss-keyguard
adb shell input keyevent KEYCODE_WAKEUP
for apk in "$@"; do
    python3 "$GITHUB_WORKSPACE/tool/launch_benchmark/sample.py" "$apk" "${apk%.apk}.json"
done
if [[ "$#" == 2 ]]; then
    python3 "$GITHUB_WORKSPACE/tool/launch_benchmark/upgrade.py" "$1" "$2" "$RUNNER_TEMP/upgrade.json"
fi
