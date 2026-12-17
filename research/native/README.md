# Reproducing the Phase 9.3 and 9.4 experiments

[Findings](REPORT.md) · [Previous fixture](../root-assisted/RootLab.java) · [Host protocol](../root-assisted/run.py) · [Native gate](gate.c) · [Build transformations](prepare.py)

Use **disposable x86_64 Google APIs userdebug AVDs only**. These scripts create a fresh emulator, install a throwaway test package, exercise Android settings and process controls, and shut the AVD down. Use one runner per image with no personal devices attached. Follow the five workflows for prerequisites including hardware virtualization and SDK with NDK. No production key or app is needed. The emulator grants the test host UID 0. The Android app cannot itself start su here. No real root manager is installed. The earlier experiments use the same pinned libsu AAR hashes. Leave SELinux enforcing.

The branch descends from 99fe0af, itself based on 8bab59f. Only research and workflow files differ from production. No alarm precision work is merged. Generation copies the old lab outside the tree, checks every patch anchor and replaces only fixture text. This keeps the original evidence and sources intact. The old runner contains unrelated scenarios. The workflows only select the following. Read the expanded temporary files to audit the exact test APK.

| Workflow | Generator argument after destination | LONG_WAIT | Other inputs |
| --- | --- | --- | --- |
| [Boundary](../../.github/workflows/boundary.yml) | omit | yes | STABILIZE 0 or 55 seconds |
| [Comparison](../../.github/workflows/screen.yml) | screen | screen | separate API 35/36 runners |
| [Reclaim and relock](../../.github/workflows/stress.yml) | stress | stress | same |
| [Bounded allocation](../../.github/workflows/load.yml) | load | load | unprivileged emulator process only |
| [Extended](../../.github/workflows/long.yml) | long | long | same, expensive, only after short admission test |

Example on a fresh runner with ANDROID_HOME, Java 17 and RUNNER_TEMP set, from the repository root

```sh
export ANDROID_API=35 LONG_WAIT=screen
python3 research/native/prepare.py "$RUNNER_TEMP/lab" screen
bash "$RUNNER_TEMP/lab/emulator.sh"
```

The workflows trigger only on a push changing their own YAML on the research branch. Download the listed run artifacts with `gh run download RUN_ID -D /tmp/RUN_ID`. Evidence here omits emulator startup logs and trims trailing whitespace. [Boundary snapshots](boundary.inc) read process state and diagnostic buffers from the host. No calls into the client to keep it bound. Logs are scoped to disposable images. Avoid harvesting general device logs on handsets.

From this directory use the following fast offline checks. The C assertions use real Linux boottime and timerfd. They do not simulate Android lifecycle.

```sh
gcc -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/linux" check.c -o /tmp/native-check
/tmp/native-check
python3 metrics.py | cmp - measurements.csv
```

The summary population comprises only quiet, lock and saver trials. Other rows are stress or independent lifetime tests. A negative input-to-close means the observer was already gone. Rows without an event or surviving process have blank metrics. Resource counters before host stimuli may have already disappeared for the injected kills. Combined RSS double-counts shared pages. USS approximates private clean and dirty pages. PSS is proportional charged memory at a sample. The initial main was removed and there is no resident observation component in the inactive control. Incremental system-wide allocation cannot be inferred by subtracting PSS from zero. Cold main evaluation, transient su/timeout/bootstrap, system services and the profiling host are outside observer PSS. Startup includes host launch and binding. Input time is the host sample before issuing KEYCODE_SLEEP, not a hardware button timestamp. Logged ticks are user plus system from proc stat and each image reports CLK_TCK. PHASE9 cpu is the process CPU clock in milliseconds. Wall-time gaps and CPU ticks cannot count electrical wakeups.
