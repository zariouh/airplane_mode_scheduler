"""Edit the disposable CI debug checkout only. Run before observer_e2e/run.sh."""
from pathlib import Path
import os
lab = Path('tool/observer_e2e')
native = Path('android/app/src/main/kotlin/com/airplane/scheduler')
def swap(path,a,b):
    s=path.read_text()
    assert s.count(a)==1, a
    path.write_text(s.replace(a,b))

def section(path,a,b,body):
    s=path.read_text()
    swap(path,s[s.index(a):s.index(b,s.index(a))],body)

section(lab/'prepare.py','# The disposable fixture','# Instrumentation','')
swap(lab/'run.sh','journey uninterrupted scheduled managed observer','journey')
p=lab/'RealSession.kt'
swap(p,'start.plusMinutes(12)','start.plusMinutes(30)')
section(p,'                    check(req.getLong("earliest")','                    waitFor("automatic ON $attempt', '''                    val due = req.getLong("earliest")
                    check(due-req.getLong("detected")==300000L)
                    stamp("pause=$attempt due=$due offWall=$deadline")
                    waitFor("observer $attempt active", 15) { SmartResumeObserver.running(ctx) }
                    val lockAt = due + when(attempt){ 1 -> -180000L; 2 -> 120000L; else -> 0L }
                    SystemClock.sleep((lockAt-SystemClock.elapsedRealtime()).coerceAtLeast(0))
                    check(read()==0 && window().getInt("automaticAttempts")==attempt-1)
                    stamp("lock $attempt")
                    shell("input keyevent KEYCODE_SLEEP")
                    if(attempt==1) {
                        SystemClock.sleep((due-SystemClock.elapsedRealtime()-2000L).coerceAtLeast(0))
                        check(read()==0)
                    }
''')
swap(p,'automatic ON $attempt confirmed",15','automatic ON $attempt confirmed",390')
section(p,'                    if (attempt == 2)', '                    check(session ==','')
section(p,'                check("observer lock accepted"', '                check("session automatic','')
section(p,'            // Advance','            check(read()==1)', '''            stamp("waiting original OFF wall="+System.currentTimeMillis())
            SystemClock.sleep((deadline-System.currentTimeMillis()-5000L).coerceAtLeast(0))
''')
swap(p,'stamp("dispatch target=$on")','stamp("dispatch target=$on wall="+System.currentTimeMillis())')
swap(native/'MonitorComponents.kt','        SchedulerRuntime.get(context)', '''        android.util.Log.i("REAL_SESSION","receiver "+intent.action+" elapsed="+android.os.SystemClock.elapsedRealtime())
        SchedulerRuntime.get(context)''')
swap(native/'SchedulerRuntime.kt','if (monitor.validResumeAlarm(path[0], path[1])) {','''if (monitor.validResumeAlarm(path[0], path[1])) {
                                    android.util.Log.i("REAL_SESSION","validate elapsed="+SystemClock.elapsedRealtime())''')
if os.environ['MODE']=='exact':
    swap(native/'SessionMonitor.kt','alarms.setAndAllowWhileIdle(', 'alarms.setExactAndAllowWhileIdle(')
if os.environ.get("PROFILE")=="protected":
    swap(p,'start.plusMinutes(30)','start.plusMinutes(11)')
    swap(p,'ResumePolicy.SMART.wire','ResumePolicy.TIMED.wire')
    swap(p,'shell("cmd deviceidle whitelist +${ctx.packageName}")','shell("cmd deviceidle whitelist -${ctx.packageName}")')
    section(p,'                val tokens =','            } else if (variant != "uninterrupted")', '''                shell("cmd connectivity airplane-mode disable")
                waitFor("pause detected",30) { window().has("resumeRequest") }
                val request=window().getJSONObject("resumeRequest")
                val due=request.getLong("earliest")
                check(due-request.getLong("detected")==300000L)
                stamp("due=$due offWall=$deadline")
                shell("dumpsys battery unplug")
                stamp("quota="+shell("dumpsys alarm | grep allow_while_idle_quota"))
                shell("input keyevent KEYCODE_SLEEP")
                stamp(shell("cmd deviceidle force-idle"))
                SystemClock.sleep((due-SystemClock.elapsedRealtime()-1000L).coerceAtLeast(0))
                check(read()==0 && window().getInt("automaticAttempts")==0)
                SystemClock.sleep(10000)
                stamp("after minimum setting="+read()+" idle="+shell("cmd deviceidle get deep"))
                stamp(shell("dumpsys alarm | grep -A3 'RTC_WAKEUP .*com.airplane.scheduler' | head -20"))
                check(p.getLong("alarm.restore.at",0)==deadline)
                // Ensure the restoration control actually has an ON setting if the
                // minimum arrived with too little time left for automatic resume.
                if(read()==0) {
                    stamp("late window, manual resume")
                    call("resumeAutomation")
                    waitFor("manual ON",20) { read()==1 }
                }
''')
    swap(lab/'run.sh','failed=0','''adb shell device_config override alarm_manager allow_while_idle_quota 1
adb shell device_config put alarm_manager allow_while_idle_quota 1
adb shell device_config get alarm_manager allow_while_idle_quota
failed=0''')
    swap(native/'AlarmReceiver.kt','        SchedulerRuntime.get(context)', '''        android.util.Log.i("REAL_SESSION","alarm "+intent.data?.pathSegments?.take(2)+" wall="+System.currentTimeMillis())
        SchedulerRuntime.get(context)''')
