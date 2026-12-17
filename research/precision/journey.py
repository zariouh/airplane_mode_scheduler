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
swap(p,'start.plusMinutes(12)','start.plusMinutes(24)')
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
swap(p,'automatic ON $attempt confirmed",15','automatic ON $attempt confirmed",150')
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
