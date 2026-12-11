# Verified interactive cohorts

Each included cohort passed an actual awake/unlocked and asleep/swipe-keyguard calibration **before** enrollment. The host checked that the phone was awake/unlocked after arming and just before its one measured lock, then confirmed asleep or dozing with keyguard showing. The data include the foreground and non-foreground controls on the same AVD. A dash means that no post-lock eligibility decision appeared before the observation ended. Times include Android input delivery.

| API | Experiment | Time observed after lock | Candidate | Lock to read-only eligibility | Delivery source |
| --- | --- | ---: | --- | ---: | --- |
| 36 | cold main and observer PIDs | 2592.8 s | control | — | — |
| 36 | cold main and observer PIDs | 2592.8 s | retained | — | — |
| 36 | cold main and observer PIDs | 2592.8 s | gated | 2345.917 s | idle |
| 36 | cold main and observer PIDs | 2592.8 s | coldgate | 2346.091 s | idle |
| 36 | cold main and observer PIDs | 2592.8 s | idleonly | 2346.191 s | idle |
| 36 | cold main and observer PIDs | 2592.8 s | standard | 783.719 s | next |
| 36 | cold main and observer PIDs | 2592.8 s | hybrid | 2346.201 s | idle |
| 35 | lock after minimum | 133.0 s | control | — | — |
| 35 | lock after minimum | 133.0 s | retained | 1.393 s | live |
| 35 | lock after minimum | 133.0 s | gated | 1.424 s | live |
| 35 | lock after minimum | 133.0 s | coldgate | 12.375 s | live |
| 35 | lock after minimum | 133.0 s | idleonly | — | — |
| 35 | lock after minimum | 133.0 s | standard | — | — |
| 35 | lock after minimum | 133.0 s | hybrid | 12.351 s | live |
| 36 | 120 min interactive | 14.0 s | control | — | — |
| 36 | 120 min interactive | 14.0 s | standard | — | — |
| 36 | 120 min interactive | 14.0 s | hybrid | — | — |
| 36 | 120 min interactive | 14.0 s | early | — | — |
| 36 | 120 min interactive | 14.0 s | exempt | — | — |
| 36 | 120 min interactive | 14.0 s | retained | 1.100 s | live |
| 36 | 120 min interactive | 14.0 s | split | 1.153 s | live |
| 36 | 120 min interactive | 14.0 s | display | 1.095 s | live |
| 36 | 30 min interactive | 13.5 s | control | — | — |
| 36 | 30 min interactive | 13.5 s | standard | — | — |
| 36 | 30 min interactive | 13.5 s | hybrid | — | — |
| 36 | 30 min interactive | 13.5 s | early | — | — |
| 36 | 30 min interactive | 13.5 s | exempt | — | — |
| 36 | 30 min interactive | 13.5 s | retained | 0.990 s | live |
| 36 | 30 min interactive | 13.5 s | split | 1.077 s | live |
| 36 | 30 min interactive | 13.5 s | display | 1.883 s | live |

## Foreground observer cleanup

Elapsed time from the read-only eligibility decision to the service’s own destruction record. For the separate observer the two records come from different PIDs on the same boot. The Android process may remain cached after the service stops.

| API | Interactive wait | Observer | Decision to service stop |
| --- | --- | --- | ---: |
| 36 | 30 min | retained | 46 ms |
| 36 | 30 min | split | 21 ms |
| 36 | 120 min | retained | 51 ms |
| 36 | 120 min | split | 21 ms |

## Device-side checks

calibrated-cold-api36-minutes0

```text
67.41	awake calibration	Awake	false
73.91	lock calibration	Asleep	true
79.93	before arming	Awake	false
117.22	launch completed	Awake	false
551.71	before lock	Awake	false
564.56	measured lock	Asleep	true
```

calibrated-late-api35-minutes0

```text
33.36	awake calibration	Awake	false
55.82	awake calibration	Awake	false
58.02	lock calibration	Asleep	true
60.73	before arming	Awake	false
80.87	launch completed	Awake	false
505.49	before lock	Awake	false
518.52	measured lock	Asleep	true
```

calibrated-parallel-api36-minutes120

```text
50.84	awake calibration	Awake	false
57.14	lock calibration	Asleep	true
63.19	before arming	Awake	false
105.91	launch completed	Awake	false
7309.01	before lock	Awake	false
7321.91	measured lock	Asleep	true
```

verified-parallel-api36-minutes30

```text
41.81	awake calibration	Awake	false
48.83	lock calibration	Asleep	true
51.27	before arming	Awake	false
91.73	launch completed	Awake	false
1896.41	before lock	Awake	false
1909.06	measured lock	Asleep	true
```

The valid reruns are distinct from the excluded original Android 16 intervals in which the emulator was already asleep. The idle-job horizon is intentionally much longer than the prompt-lock horizon. Read the [main report](../REPORT.md) and [raw event excerpts](conditional.txt) for interpretation.
