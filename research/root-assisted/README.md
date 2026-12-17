# Phase 9 lab

[Decision and results](REPORT.md) · [Platform sources](PLATFORM.md) · [Measurements](evidence/)

This directory builds an **isolated read-only observer** under org.goairplane.rootlab. The disposable host changes emulator settings, issues input, controls test processes, can reboot the AVD and may reset the lab's battery statistics. Never point these scripts at a personal device. There is no switch command in the lab app, no Flutter, no release signing and no CI delivery step.

## Reproduction

Use a fresh disposable Ubuntu runner with KVM, JDK 17, Android SDK, current NDK, adb, no other devices and Python 3. Use the [pinned workflow](../../.github/workflows/root-assisted-research.yml) at the commit for the desired experiment. For direct execution from the repo root set ANDROID_HOME, ANDROID_NDK_HOME and an empty RUNNER_TEMP, then run one mode on one image at a time.

```sh
ANDROID_API=35 LONG_WAIT=cycles bash research/root-assisted/emulator.sh
python3 research/root-assisted/evidence/metrics.py
```

Use API 36 for Android 16. Modes at the final revision are deadline (freeze, cancellation and five-minute alarms), cycles, compare (freeze, cold and native), cold, no (short matched trials) and yes (91 minutes). The workflow's push filter only runs on this branch for lab source or workflow changes. It has read access to the repository. Dispatch from a research-only workflow may be unavailable depending on default-branch configuration. No default-branch change is needed to run locally.

* [build.sh](build.sh) pins libsu and builds with a disposable certificate. [AndroidManifest.xml](AndroidManifest.xml) limits the entry activity to a shell-level permission. Job services require BIND_JOB_SERVICE. The result receiver and client receiver are private.
* [RootLab.java](RootLab.java) contains the content-job, minimum alarm, non-daemon binding, matched special-use service and read-only receiver. The root child gets one immutable, one-shot callback. The receiving process owns its private request state. An observed result never authorizes switching.
* [run.py](run.py) contains host-side process sampling, key events and the fixed userdebug bootstrap. libsu prepares the binding. The host runs the pinned service entry point with the lab class name and test UID. This replaces the superuser manager handshake only in the lab. The child is independently time-limited. Its context can't be treated as an Android app context. ADB host observation is instrumentation only.
* [deadline.py](deadline.py) samples cgroup freezer flags and runs forced-idle alarms. [cold.py](cold.py) starts from a real setting transition with a cold app. The lab does one interruption per trial and never reuses a ticket to supply another live opportunity. [cycles.py](cycles.py) re-arms successive independent tickets. [floor.c](floor.c) and [floor_probe.py](floor_probe.py) measure a synthetic native wait.
* The workflow stores records under RUNNER_TEMP/lifetime-evidence. The checked-in [evidence](evidence/) keeps the host JSON, environment, PHASE9 lines and selected app-specific stats under each run ID. Unrelated process lines and emulator logs are excluded. Original workflow artifacts can expire. The summary script reads this tree without network access and checks duplicate and early acceptances.

## Reading the data

Clock units are milliseconds since device boot with suspend included unless marked uptime or CPU. A negative closed-after value means the observer stopped before the stimulus. Host event timestamps sample /proc/uptime at 10 ms granularity **before** the input or connectivity command. Results include transport, display transition and process startup. A receipt is the receiver's decision after fresh reads. A sent marker follows dispatch. IPC concurrency can reorder markers. 'closed' means listener cleanup requested, 'destroyed' is a service callback. An Android process remaining after service stop can be cached.

A PID sample reads user plus kernel ticks and smaps_rollup PSS. Samples are sequential. A missing sample isn't zero. Before and preEvent arrays are ordered client or control, then UID 0 helper. The synthetic floor has a single process. The host polls for lab markers at setup and after an event, never to keep a waiting observer alive. Raw launch failures remain in the denominator where applicable. Pending means the observation window ended. System jobs, CPU ticks, screen inputs and actual suspend exits are distinct.
