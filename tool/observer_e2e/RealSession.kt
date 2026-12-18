package com.airplane.scheduler

import android.app.AlarmManager
import android.content.Context
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.Settings
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.time.ZonedDateTime
import java.time.temporal.ChronoUnit
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RealSession {
    @Test fun scheduledOnInterruptionLockAndProtectedOff() {
        val ins = InstrumentationRegistry.getInstrumentation()
        val ctx = ins.targetContext
        require(Build.HARDWARE in setOf("goldfish","ranchu"))
        requireFixturePermissions(ctx)
        val p = ctx.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
        fun shell(cmd: String) = ParcelFileDescriptor.AutoCloseInputStream(ins.uiAutomation.executeShellCommand(cmd))
            .bufferedReader().use { it.readText().trim() }
        fun read() = Settings.Global.getInt(ctx.contentResolver, Settings.Global.AIRPLANE_MODE_ON)
        fun window() = JSONObject(p.getString("observationWindow", null) ?: "{}")
        fun trace() = p.getString("boundedDiagnosticTrace", "").orEmpty()
        fun waitFor(label: String, seconds: Int, predicate: () -> Boolean) {
            val limit = SystemClock.elapsedRealtime() + seconds * 1000L
            while (!predicate()) {
                check(SystemClock.elapsedRealtime() < limit) { "$label\n${trace()}" }
                SystemClock.sleep(250)
            }
            android.util.Log.i("REAL_SESSION", "$label elapsed=${SystemClock.elapsedRealtime()} setting=${read()}")
        }
        val variant = InstrumentationRegistry.getArguments().getString("variant") ?: "journey"
        val follow = when (variant) {
            "scheduled" -> SmartFollowUp.STANDARD
            "managed" -> SmartFollowUp.ANDROID_MANAGED
            else -> SmartFollowUp.ON_DEMAND
        }
        fun stamp(stage: String) {
            android.util.Log.i("REAL_SESSION", "$variant $stage elapsed=${SystemClock.elapsedRealtime()} " +
                "pid=${android.os.Process.myPid()} cpuMs=${android.os.Process.getElapsedCpuTime()}")
        }
        fun resourceSample() {
            val pid = SmartResumeObserver.foregroundPid(ctx)
            for (id in listOfNotNull(android.os.Process.myPid(), pid)) {
                val stat = shell("cat /proc/$id/stat").substringAfterLast(") ").split(" ")
                val rss = shell("grep VmRSS /proc/$id/status")
                stamp("sample pid=$id userTicks=${stat.getOrNull(11)} kernelTicks=${stat.getOrNull(12)} $rss")
            }
        }
        if (variant == "journey") java.io.File(ctx.noBackupFilesDir, "omit-wake").createNewFile()
        check(shell("su 0 id").contains("uid=0")) { "No authorized lab root shell" }
        shell("settings put system screen_off_timeout 3600000")
        shell("svc power stayon true")
        shell("settings put global auto_time 0")
        shell("cmd deviceidle whitelist +${ctx.packageName}")
        check("false" in shell("locksettings set-disabled false"))
        shell("input keyevent KEYCODE_WAKEUP")
        shell("wm dismiss-keyguard")
        shell("input keyevent KEYCODE_SLEEP")
        waitFor("swipe lock verified",20) { PhoneRest.read(ctx).let { it.interactive==false && it.keyguard==true } }
        shell("input keyevent KEYCODE_WAKEUP")
        shell("wm dismiss-keyguard")
        shell("input swipe 500 1750 500 350 280")
        waitFor("launcher unlocked", 20) { PhoneRest.read(ctx).interactive == true && PhoneRest.read(ctx).keyguard == false }
        shell("cmd connectivity airplane-mode disable")
        check(p.edit().putBoolean("rootAllowed",true).putString("switchingCapability","supported")
            .putBoolean("sessionControls",true).putString("interruptionPolicy",ResumePolicy.SMART.wire)
            .putString("smartResumeFollowUp", follow.wire).putInt("interruptionDelay",5).commit())
        val writes = java.util.concurrent.atomic.AtomicInteger()
        LabTransport.write = { on ->
            writes.incrementAndGet()
            stamp("dispatch target=$on")
            val result = shell(if (on) "su 0 /system/bin/cmd connectivity airplane-mode enable"
                else "su 0 /system/bin/cmd connectivity airplane-mode disable")
            check(result.isBlank()) { result }
        }
        val runtime = SchedulerRuntime.get(ctx)
        fun call(method: String, args: Map<String, Any> = emptyMap()): Map<String,Any?> {
            val f = CompletableFuture<Map<String,Any?>>()
            runtime.call(method,args) { f.complete(it) }
            return f.get(15, TimeUnit.SECONDS).also { check("error" !in it) { it.toString() } }
        }
        // Align the disposable test clock before registration to avoid up to
        // a minute of startup waiting for each independent schedule.
        shell("su 0 cmd alarm set-time ${System.currentTimeMillis() / 60000 * 60000 + 45000}")
        val start = ZonedDateTime.now().truncatedTo(ChronoUnit.MINUTES).plusMinutes(1)
        val end = start.plusMinutes(12)
        val deadline = end.toInstant().toEpochMilli()
        fun time(t: ZonedDateTime) = """{"hour":${t.hour},"minute":${t.minute}}"""
        val days = (1..7).joinToString(",","[","]") { (it == start.dayOfWeek.value).toString() }
        try {
            check((call("snapshot")["schedules"] as List<*>).isEmpty())
            call("saveSchedule",mapOf("name" to "Research","enableTime" to time(start),"disableTime" to time(end),"daysOfWeek" to days))
            waitFor("scheduled ON confirmed",90) { read()==1 && window().has("id") && p.getBoolean("owned",false) }
            check(!SmartResumeObserver.running(ctx))
            waitFor("ordinary content observation registered", 10) { window().optBoolean("contentArmed") }
            check(p.getLong("alarm.restore.at",0)==deadline)
            check(!window().has("repairDue") && window().getInt("repairUsed") == 0)
            check(!p.contains("monitorAlarmId"))
            val session = window().getString("id")
            if (variant == "journey") {
                val tokens = mutableSetOf<String>()
                // The first pause returns through the system setting before
                // the lock check. The next returns at an eligible lock.
                repeat(2) { cycle ->
                    shell("cmd connectivity airplane-mode disable")
                    waitFor("external pause $cycle", 35) { window().has("resumeRequest") && SmartResumeObserver.running(ctx) }
                    val request = window().getJSONObject("resumeRequest")
                    check(tokens.add(request.getString("pause")))
                    if (cycle == 1) {
                        SystemClock.sleep((request.getLong("earliest") - SystemClock.elapsedRealtime()).coerceAtLeast(0) + 250)
                    }
                    shell("cmd connectivity airplane-mode enable")
                    if (cycle == 1) shell("input keyevent KEYCODE_SLEEP")
                    waitFor("external resume $cycle without command", 35) {
                        !window().has("pause") && !window().has("resumeRequest") && !SmartResumeObserver.running(ctx)
                    }
                    check(writes.get() == 1 && window().getInt("automaticAttempts") == 0)
                    check(p.getLong("alarm.restore.at",0)==deadline && window().optBoolean("contentArmed"))
                    shell("input keyevent KEYCODE_WAKEUP")
                    shell("wm dismiss-keyguard")
                }
                for (attempt in 1..3) {
                    shell("cmd connectivity airplane-mode disable")
                    waitFor("interruption $attempt detected",40) { window().optJSONObject("resumeRequest") != null && read()==0 }
                    val req = window().getJSONObject("resumeRequest")
                    check(tokens.add(req.getString("pause")))
                    check(req.getLong("earliest") - req.getLong("detected") == 12_000L)
                    waitFor("observer $attempt active", 12) {
                        SmartResumeObserver.running(ctx) && window().optJSONObject("resumeRequest")?.optString("observerState") == "active"
                    }
                    if (attempt == 1) {
                        shell("input keyevent KEYCODE_SLEEP")
                        waitFor("early lock observed",5) { "EARLY" in ObserverEvents(ctx).report() }
                        shell("input keyevent KEYCODE_WAKEUP")
                        shell("wm dismiss-keyguard")
                        waitFor("wake omitted from edge reducer", 5) { "Fixture omitted SCREEN_ON" in ObserverEvents(ctx).report() }
                    }
                    SystemClock.sleep((req.getLong("earliest") - SystemClock.elapsedRealtime()).coerceAtLeast(0) + 700)
                    check(read()==0 && p.getLong("alarm.restore.at",0)==deadline && PhoneRest.read(ctx).interactive==true)
                    check(window().getInt("automaticAttempts")==attempt-1)
                    if (attempt >= 2) {
                        // Deliver the real alarm ticket if Android hasn't fired it yet.
                        if (window().getJSONObject("resumeRequest").getInt("evaluations")==0) {
                            val uri = android.net.Uri.Builder().scheme("scheduler-session").authority(ctx.packageName)
                                .appendPath(session).appendPath(req.getString("pause")+":"+req.getLong("earliest")).build()
                            android.app.PendingIntent.getBroadcast(ctx, 0, android.content.Intent(ctx, SessionActionReceiver::class.java)
                                .setAction(SessionMonitor.AUTO_RESUME).setData(uri),
                                android.app.PendingIntent.FLAG_IMMUTABLE or android.app.PendingIntent.FLAG_NO_CREATE)?.send()
                        }
                        waitFor("interactive check $attempt retained idle job",8) {
                            window().getJSONObject("resumeRequest").optBoolean("jobRegistered")
                        }
                        check(window().getJSONObject("resumeRequest").getInt("liveOpportunities")==0)
                    }
                    if (attempt == 2) {
                        // Model delayed keyguard on one sample. The actual command
                        // must still pass the unmodified fresh phone-state guard.
                        val delayed = java.util.concurrent.atomic.AtomicBoolean(true)
                        runtime.readPhoneRest = {
                            val rest = PhoneRest.read(ctx)
                            if (rest.interactive == false && delayed.getAndSet(false)) rest.copy(keyguard = false) else rest
                        }
                    }
                    if (attempt == 3) {
                        ctx.stopService(android.content.Intent(ctx, SmartResumeObserver::class.java))
                        waitFor("observer loss", 5) { !SmartResumeObserver.running(ctx) }
                        check(call("snapshot")["smartResumeFollowUpEffective"]=="android_managed")
                    }
                    android.util.Log.i("REAL_SESSION","lock $attempt elapsed=${SystemClock.elapsedRealtime()} deadline=$deadline")
                    shell("input keyevent KEYCODE_SLEEP")
                    waitFor("automatic ON $attempt confirmed",15) {
                        read()==1 && window().optInt("automaticAttempts")==attempt && p.getBoolean("owned",false)
                    }
                    check(p.getLong("alarm.restore.at",0)==deadline)
                    waitFor("observer stopped and content observation rearmed", 12) {
                        !SmartResumeObserver.running(ctx) && window().optBoolean("contentArmed")
                    }
                    if (attempt == 2) {
                        check("source=settling decision=handed to scheduler" in trace())
                        android.util.Log.i("REAL_SESSION", "conditional settling confirmed after interactive first alarm")
                    }
                    check(session == window().getString("id"))
                    check(SessionMonitor(ctx,p) {}.window?.automaticAttempts == attempt)
                    shell("input keyevent KEYCODE_WAKEUP")
                    shell("wm dismiss-keyguard")
                    shell("input swipe 500 1750 500 350 280")
                }
                shell("cmd connectivity airplane-mode disable")
                waitFor("fourth interruption manual only",40) { window().has("pause") && read()==0 }
                check(!window().has("resumeRequest") && !SmartResumeObserver.running(ctx))
                check(call("snapshot")["autoResumeLimitReached"] == true)
                val report = call("diagnosticReport")["report"].toString()
                check("observer lock accepted" in report && "Listener removed" in report && "Ticket sent" in report)
                check("session automatic attempt limit reached" in report)
                shell("cmd connectivity airplane-mode enable")
                waitFor("external ON with exhausted budget", 35) { !window().has("pause") && window().optBoolean("contentArmed") }
                check(writes.get() == 4 && window().getInt("automaticAttempts")==3)
                shell("cmd connectivity airplane-mode disable")
                waitFor("manual only again", 35) { window().has("pause") && !window().has("resumeRequest") }
                call("resumeAutomation")
                waitFor("manual ON and detection restored",15) { read()==1 && window().optBoolean("contentArmed") }
                check(window().getInt("automaticAttempts")==3 && p.getLong("alarm.restore.at",0)==deadline)
            } else if (variant != "uninterrupted") {
                SystemClock.sleep(4000)
                stamp("interrupt")
                shell("cmd connectivity airplane-mode disable")
                waitFor("pause recorded", 35) { window().has("resumeRequest") }
                val request = window().getJSONObject("resumeRequest")
                check(request.getLong("earliest") - request.getLong("detected") == 12_000L)
                stamp("detected=${request.getLong("detected")}")
                fun deliver(due: Long) {
                    SystemClock.sleep((due - SystemClock.elapsedRealtime()).coerceAtLeast(0) + 150)
                    if (read() == 1) return
                    val uri = android.net.Uri.Builder().scheme("scheduler-session").authority(ctx.packageName)
                        .appendPath(session).appendPath(request.getString("pause") + ":" + due).build()
                    val alarm = android.content.Intent(ctx, SessionActionReceiver::class.java)
                        .setAction(SessionMonitor.AUTO_RESUME).setData(uri)
                    android.app.PendingIntent.getBroadcast(ctx, 0, alarm,
                        android.app.PendingIntent.FLAG_IMMUTABLE or android.app.PendingIntent.FLAG_NO_CREATE)?.send()
                }
                SystemClock.sleep(2500)
                resourceSample()
                SystemClock.sleep(5000)
                resourceSample()
                deliver(request.getLong("earliest"))
                waitFor("interactive check", 5) {
                    window().getJSONObject("resumeRequest").getInt("evaluations") == 1
                }
                SystemClock.sleep(650)
                val current = window().getJSONObject("resumeRequest")
                check(SmartResumeObserver.running(ctx) == (follow == SmartFollowUp.ON_DEMAND))
                stamp("lock")
                shell("input keyevent KEYCODE_SLEEP")
                if (follow == SmartFollowUp.STANDARD) deliver(current.getLong("next"))
                waitFor("automatic ON confirmed", 20) { read() == 1 && window().optInt("automaticAttempts") == 1 }
                waitFor("cleanup", 10) { !SmartResumeObserver.running(ctx) && !window().has("resumeRequest") }
                check(p.getLong("alarm.restore.at",0)==deadline)
                SystemClock.sleep(3400)
            } else {
                SystemClock.sleep(5000)
                check(!window().has("resumeRequest") && !SmartResumeObserver.running(ctx))
            }
            // Advance the disposable device clock to just before the original
            // appointment. AlarmManager delivers the real registered OFF.
            shell("su 0 cmd alarm set-time ${deadline - 5_000}")
            check(deadline - System.currentTimeMillis() in 0..6_000)
            check(read()==1)
            waitFor("protected OFF confirmed and ownership released",45) { read()==0 && !p.getBoolean("owned",true) }
        } finally {
            android.util.Log.i("REAL_SESSION","final setting=${read()} restore=${p.getLong("alarm.restore.at",0)}")
            LabTransport.write = null
            shell("cmd deviceidle whitelist -${ctx.packageName}")
            shell("cmd connectivity airplane-mode disable")
        }
    }
}
