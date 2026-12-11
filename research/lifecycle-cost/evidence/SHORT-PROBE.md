# Short split-observer probe

The radio setting is changed once by the test host to fire the content job. The observer only submits a private read-only ticket.

| API | Entry and case | Admission | Request to service start | Pre-lock main / observer PID | Lock to evaluation | Decision to service stop |
| --- | --- | --- | ---: | --- | ---: | ---: |
| 35 | exactsplit | Entered foreground | 77 ms | absent / 4881 | 1326 ms | 12 ms |
| 35 | exactcap | Entered foreground | 59 ms | 4893 / 4906 | — | — |
| 35 | contentsplit | Denied | — | 4526 / absent | — | — |
| 35 | contentexempt | Entered foreground | 215 ms | absent / 4555 | 1193 ms | 14 ms |
| 36 | exactsplit | No exact-alarm access | — | absent / absent | — | — |
| 36 | exactcap | Entered foreground | 96 ms | 5142 / 5156 | — | — |
| 36 | contentsplit | Denied | — | 4412 / absent | — | — |
| 36 | contentexempt | Entered foreground | 231 ms | absent / 4455 | 2276 ms | 7 ms |

## API 35

The first locked-state sample was 10.07 seconds after the input.

```text
26.92	awake calibration	Awake	false
49.50	awake calibration	Awake	false
51.23	lock calibration	Asleep	true
53.44	before arming	Awake	false
194.22	before measured lock	Awake	false
204.29	measured lock	Asleep	true
```

### exactsplit

```text
56499 up=56499 cpu=94 start=55699 pid=4017 arm_start source=exact exactAccess=true exempt=false
146596 up=146596 cpu=64 start=146575 pid=4866 fgs_request source=exact
146598 up=146598 cpu=67 start=146575 pid=4866 fgs_api_accepted
146673 up=146673 cpu=66 start=146639 pid=4881 listening
146673 up=146673 cpu=67 start=146639 pid=4881 service_started
195250 up=195250 cpu=167 start=146639 pid=4881 event interactive=false locked=true
195553 up=195553 cpu=69 start=195504 pid=5108 check live interactive=false locked=true enough=true
195556 up=195556 cpu=70 start=195504 pid=5108 eligible live
195560 up=195560 cpu=73 start=195504 pid=5108 cleanup
195568 up=195568 cpu=170 start=146639 pid=4881 service_stopped
```

### exactcap

```text
59112 up=59112 cpu=161 start=58806 pid=4095 arm_start source=exact exactAccess=true exempt=false
149177 up=149177 cpu=64 start=149160 pid=4893 fgs_request source=exact
149179 up=149179 cpu=66 start=149160 pid=4893 fgs_api_accepted
149236 up=149236 cpu=53 start=149219 pid=4906 listening
149236 up=149236 cpu=54 start=149219 pid=4906 service_started
169202 up=169202 cpu=153 start=149219 pid=4906 service_stopped
```

The observer reached service destruction 19966 ms after start without a live evaluation.

### contentsplit

```text
61106 up=61106 cpu=94 start=60948 pid=4171 arm_start source=content exactAccess=true exempt=false
61112 up=61112 cpu=99 start=60948 pid=4171 content_job_result=1
95478 up=95478 cpu=42 start=95442 pid=4526 fgs_request source=content
95481 up=95481 cpu=43 start=95442 pid=4526 fgs_api_rejected android.app.ForegroundServiceStartNotAllowedException: startForegroundService() not allowed due to mAllowStartForeground false: service org.goairplane.contentsplit/org.goairplane.optimal.Probe$Split
```

### contentexempt

```text
63165 up=63165 cpu=175 start=62782 pid=4225 arm_start source=content exactAccess=true exempt=true
63194 up=63194 cpu=184 start=62782 pid=4225 content_job_result=1
95463 up=95463 cpu=54 start=95433 pid=4527 fgs_request source=content
95471 up=95471 cpu=59 start=95433 pid=4527 fgs_api_accepted
95677 up=95677 cpu=51 start=95628 pid=4555 listening
95678 up=95678 cpu=51 start=95628 pid=4555 service_started
195248 up=195248 cpu=189 start=95628 pid=4555 event interactive=false locked=true
195421 up=195421 cpu=81 start=195373 pid=5088 check live interactive=false locked=true enough=true
195423 up=195423 cpu=84 start=195373 pid=5088 eligible live
195436 up=195436 cpu=93 start=195373 pid=5088 cleanup
195437 up=195437 cpu=192 start=95628 pid=4555 service_stopped
```

### Available facility checks

```text
36	android.hardware.power.stats.IPowerStats/default: []
210	powerstats: [android.os.IPowerStatsService]
252	suspend_control: []
253	suspend_control_internal: []
Can't find service: suspend_control_internal
```

## API 36

The first locked-state sample was 10.14 seconds after the input.

```text
59.81	awake calibration	Awake	false
68.45	lock calibration	Asleep	true
75.99	before arming	Awake	false
227.84	before measured lock	Awake	false
237.97	measured lock	Asleep	true
```

### exactsplit

```text
81543 up=81543 cpu=341 start=80885 pid=2940 arm_start source=exact exactAccess=false exempt=false
81556 up=81556 cpu=346 start=80885 pid=2940 missing_exact_access
```

### exactcap

```text
85397 up=85397 cpu=128 start=85004 pid=3123 arm_start source=exact exactAccess=true exempt=false
175517 up=175517 cpu=127 start=175483 pid=5142 fgs_request source=exact
175522 up=175522 cpu=132 start=175483 pid=5142 fgs_api_accepted
175613 up=175613 cpu=115 start=175570 pid=5156 listening
175613 up=175613 cpu=116 start=175570 pid=5156 service_started
195534 up=195534 cpu=334 start=175570 pid=5156 service_stopped
```

The observer reached service destruction 19921 ms after start without a live evaluation.

### contentsplit

```text
91396 up=91396 cpu=170 start=91263 pid=3366 arm_start source=content exactAccess=false exempt=false
91610 up=91610 cpu=306 start=91263 pid=3366 content_job_result=1
129062 up=129062 cpu=145 start=128784 pid=4412 fgs_request source=content
129071 up=129071 cpu=149 start=128784 pid=4412 fgs_api_rejected android.app.ForegroundServiceStartNotAllowedException: startForegroundService() not allowed due to mAllowStartForeground false: service org.goairplane.contentsplit/org.goairplane.optimal.Probe$Split
```

### contentexempt

```text
96007 up=96007 cpu=214 start=95813 pid=3479 arm_start source=content exactAccess=true exempt=true
96016 up=96016 cpu=220 start=95813 pid=3479 content_job_result=1
128904 up=128904 cpu=73 start=128783 pid=4418 fgs_request source=content
128938 up=128938 cpu=93 start=128783 pid=4418 fgs_api_accepted
129131 up=129131 cpu=75 start=129038 pid=4455 listening
129135 up=129135 cpu=76 start=129038 pid=4455 service_started
229023 up=229023 cpu=362 start=129038 pid=4455 event interactive=false locked=false
230123 up=230123 cpu=105 start=230088 pid=5680 check live interactive=false locked=true enough=true
230126 up=230126 cpu=109 start=230088 pid=5680 eligible live
230131 up=230131 cpu=114 start=230088 pid=5680 cleanup
230133 up=230133 cpu=368 start=129038 pid=4455 service_stopped
```

### Available facility checks

```text
40	android.hardware.power.stats.IPowerStats/default: []
226	powerstats: [android.os.IPowerStatsService]
270	suspend_control: []
271	suspend_control_internal: []
Can't find service: suspend_control_internal
```
