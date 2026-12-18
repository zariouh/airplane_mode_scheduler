# Adaptive on-demand observation • 1.16.0

Only a new Smart Resume pause using the experimental observer can open a grant. The scheduler takes the merged OFF instant and subtracts 20% of the full effective duration, rounded up to milliseconds and clamped to 5–60 minutes. A 00:10–09:10 session therefore always cuts off at 08:10. A 30-minute session reserves six minutes. A 180-minute fixed grant would restart at every pause, spend more time observing short sessions and still miss late locks during long use.

The existing window stores one additional timestamp for the first active member's start. This preserves the anchor when an earlier member ends, even with delayed ON confirmation. The planner already merges future overlaps into nextOff. On upgrade the confirmation time is the fallback if the original occurrence cannot be recovered. Current members can supply an earlier start. An existing 1.15.0 observerUntil remains authoritative, including during process recovery. No new preferences or database migration.

Only a new pause projects the cutoff onto elapsed time. There is no listener if the minimum reaches or exceeds the cutoff. A relevant schedule edit or changed OFF invalidates pending work under the existing scheduler policy. It does not silently reauthorize a paused request. Subsequent eligible requests use the revised union. Time changes and reboot retain the old invalidation fences. A continually covered plan without a finite OFF cannot establish a new observation window. A finite request cannot slide with the planning horizon. The independent five-minute switching guard remains in force for all paths.

The existing specialUse foreground service is subject to [background start restrictions](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start). Android's [six-hour limits](https://developer.android.com/develop/background-work/services/fgs/timeout) concern dataSync and mediaProcessing. They do not guarantee the survival of specialUse services. Android can deny admission or reclaim processes. Grant expiry is checked on receipt and before command execution even if suspend delays handler cleanup. The service removes its listener and foreground notification on termination. Android-managed checks remain available. No new timer, root operation, wake lock, polling, permission or observer process.

## Historical evidence, independently checked

[Run 50173469688](https://github.com/zariouh/airplane_mode_scheduler/actions/runs/50173469688) used [a read-only test service](https://github.com/zariouh/airplane_mode_scheduler/blob/3456649/research/native/long.py) and a real five-minute minimum. Seven samples at 0, 5, 15, 30, 60, 90 and 121 minutes showed the same observer PID and an awake screen per device. The minimum alarm started a main process that rejected the interactive phone. The host removed that process at minute 15. No main PID was sampled from minute 30 through 121. Each lock started a new evaluator. Neither trial exited early.

| API | PID | Input to edge | Input to eligible receipt | Observer PSS at 121 min | CPU ticks, minute 5 → 121 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 35 | 4286 | 1233 ms | 1455 ms | 21192 KiB | 23 → 23 |
| 36 | 4611 | 1365 ms | 1627 ms | 13806 KiB | 30 → 30 |

The previous policy would have stopped dedicated observation by minute 90. For this use pattern the new policy can add 31 foreground minutes through lock, provided the session permits it. For a one-hour session it ends by minute 48 even if the phone remains in use. These are lifecycle comparisons. The historical tests did not measure physical wakeups, handset power or radio switching. The Android instrumentation uses shortened synthetic grants for expiry and cancellation, plus a real admission check against a six-hour schedule. Only disposable debug fixtures alter timing.
