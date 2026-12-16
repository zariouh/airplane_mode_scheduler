#!/usr/bin/env bash
# Run the same pure Kotlin JUnit tests used by the Android module.
set -euo pipefail

gradle_lib=${1:?Pass the lib directory from an installed Gradle 8.14 distribution}
source_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

shopt -s nullglob
stdlib=("$gradle_lib"/kotlin-stdlib-*.jar)
junit=("$gradle_lib"/junit-4.13.2.jar)
if (( ${#stdlib[@]} != 1 || ${#junit[@]} != 1 )); then
  printf '%s\n' 'The Gradle lib directory must contain Kotlin stdlib and JUnit 4.13.2.' >&2
  exit 2
fi

java_command=java
if [[ -n ${JAVA_HOME:-} ]]; then
  java_command=$JAVA_HOME/bin/java
fi
output=$(mktemp -d)
trap 'rm -rf -- "$output"' EXIT
native_src=$source_root/android/app/src/main/kotlin/com/airplane/scheduler
native_tests=$source_root/android/app/src/test/kotlin/com/airplane/scheduler

# Compile the real types referenced by the planner and observer. Android SDK
# stubs supply signatures only. The tests below must not call Android APIs.
sdk_jar="${ANDROID_HOME:?Set ANDROID_HOME to an Android SDK}/platforms/android-36/android.jar"
# The edge reducer shares a file with the Android service trace. Compile the
# reducer verbatim without importing the service and AndroidX dependency tree.
sed -n '1p; /^internal class LockEdges {$/,/^}$/p' "$native_src/ObserverEvents.kt" > "$output/LockEdges.kt"
test_classes=()
test_sources=()
for suite in SchedulePlanner SchedulerEngine SessionObservation AutomaticResume ObserverReliability NotificationState TemporarySchedules SchedulePreset; do
    test_classes+=("com.airplane.scheduler.${suite}Test")
    test_sources+=("$native_tests/${suite}Test.kt")
done

"$java_command" -cp "$gradle_lib/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler \
  -no-stdlib -no-reflect -jvm-target 17 \
  -classpath "${stdlib[0]}:${junit[0]}:$sdk_jar" -d "$output/tests.jar" \
  "$native_src"/{SchedulePlanner,SchedulerEngine,SessionObservation,AutomaticResume,SchedulePreset,NotificationState,TemporarySchedules,TemporaryChange}.kt \
  "$output/LockEdges.kt" "${test_sources[@]}"

"$java_command" -cp "$output/tests.jar:$gradle_lib/*:$sdk_jar" org.junit.runner.JUnitCore "${test_classes[@]}"
