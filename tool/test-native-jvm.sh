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

"$java_command" -cp "$gradle_lib/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler \
  -no-stdlib -no-reflect -jvm-target 17 \
  -classpath "${stdlib[0]}:${junit[0]}" -d "$output/tests.jar" \
  "$native_src/SchedulePlanner.kt" "$native_src/SchedulerEngine.kt" "$native_tests"/*.kt

"$java_command" -cp "$output/tests.jar:$gradle_lib/*" org.junit.runner.JUnitCore \
  com.airplane.scheduler.SchedulePlannerTest com.airplane.scheduler.SchedulerEngineTest
