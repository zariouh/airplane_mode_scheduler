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
            .putString("interruptionDetection", DetectionMode.ANDROID_MANAGED.wire)
            .putString("smartResumeFollowUp", SmartFollowUp.ON_DEMAND.wire).putInt("interruptionDelay",5).commit())
        LabTransport.write = { on ->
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
            shell("cmd connectivity airplane-mode disable")
            waitFor("interruption detected",40) { window().optJSONObject("resumeRequest") != null && read()==0 }
            val req = window().getJSONObject("resumeRequest")
            check(req.getLong("earliest") - req.getLong("detected") == 12_000L)
            waitFor("separate observer entered foreground", 12) { SmartResumeObserver.running(ctx) && trace().contains("listener registered") }
            SystemClock.sleep((req.getLong("earliest") - SystemClock.elapsedRealtime()).coerceAtLeast(0) + 700)
            check(read()==0 && p.getLong("alarm.restore.at",0)==deadline && PhoneRest.read(ctx).interactive==true)
            android.util.Log.i("REAL_SESSION","lock elapsed=${SystemClock.elapsedRealtime()} deadline=$deadline")
            shell("input keyevent KEYCODE_SLEEP")
            waitFor("automatic ON confirmed",15) { read()==1 && window().optBoolean("autoAttempted") && p.getBoolean("owned",false) }
            check(p.getLong("alarm.restore.at",0)==deadline)
            waitFor("separate service stopped and content observation rearmed", 12) {
                !SmartResumeObserver.running(ctx) && window().optBoolean("contentArmed")
            }
            check("observer lock accepted" in trace())
            // Advance the disposable device clock to just before the original
            // appointment. AlarmManager delivers the real registered OFF.
            shell("su 0 cmd alarm set-time ${deadline - 5_000}")
            check(deadline - System.currentTimeMillis() in 0..6_000)
            check(read()==1)
            waitFor("protected OFF confirmed and ownership released",45) { read()==0 && !p.getBoolean("owned",true) }
            check("source=opportunity" in trace() || "source=settling" in trace())
            check("Auto-resume command".toRegex().findAll(trace()).count()==1)
        } finally {
            android.util.Log.i("REAL_SESSION","final setting=${read()} restore=${p.getLong("alarm.restore.at",0)}")
            LabTransport.write = null
            shell("cmd deviceidle whitelist -${ctx.packageName}")
            shell("cmd connectivity airplane-mode disable")
        }
    }
}
