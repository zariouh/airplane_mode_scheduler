package com.airplane.scheduler

import android.app.AlarmManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.time.Clock
import java.time.ZonedDateTime
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SmartFollowUpIntegrationTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val prefs get() = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
    private val jobs get() = requireNotNull(context.getSystemService(JobScheduler::class.java))
    private val runtime get() = SchedulerRuntime.get(context)

    private fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(
        instrumentation.uiAutomation.executeShellCommand(command),
    ).bufferedReader().use { it.readText() }

    private fun call(method: String, args: Map<String, Any?> = emptyMap()): Map<String, Any?> {
        val response = CompletableFuture<Map<String, Any?>>()
        runtime.call(method, args) { response.complete(it) }
        return response.get(10, TimeUnit.SECONDS).also { assertNull(it.toString(), it["error"]) }
    }

    private fun window() = JSONObject(prefs.getString("observationWindow", null)!!)
    private fun request() = window().optJSONObject("resumeRequest")?.let(ResumeRequest::read)
    private fun trace() = prefs.getString("boundedDiagnosticTrace", "").orEmpty()
    private fun job() = jobs.getPendingJob(SmartResumeJob.ID)

    private fun waitFor(label: String, condition: () -> Boolean) {
        val until = SystemClock.elapsedRealtime() + 16_000
        while (!condition()) {
            check(SystemClock.elapsedRealtime() < until) { "$label: ${trace()}" }
            SystemClock.sleep(75)
        }
    }

    @Test fun interactiveFirstCheckThenStandardOrExperimental() {
        val fixture = InstrumentationRegistry.getArguments().getString("smartFollowUpFixture")
        assumeTrue(fixture in setOf("standard", "missing", "unsuitable", "convert", "opportunity", "cold"))
        require(Build.HARDWARE in setOf("ranchu", "goldfish"))
        requireFixturePermissions(context)
        shell("input keyevent KEYCODE_WAKEUP")
        shell("wm dismiss-keyguard")
        shell("cmd connectivity airplane-mode disable")
        waitFor("interactive display") { PhoneRest.read(context).interactive == true }
        val now = ZonedDateTime.now()
        fun time(t: ZonedDateTime) = """{"hour":${t.hour},"minute":${t.minute}}"""
        val plan = DatabaseHelper(context).use { db ->
            assertTrue(db.schedules().isEmpty())
            db.save(SchedulePreset.WIND_DOWN.defaults() + mapOf("enableTime" to time(now.minusHours(2)),
                "disableTime" to time(now.plusHours(5))), now.toInstant())
            SchedulePlanner(Clock.systemDefaultZone()).plan(db.schedules().mapNotNull(DatabaseHelper::parseRule))
        }
        val off = requireNotNull(plan.nextOff).toEpochMilli()
        SessionMonitor(context, prefs) {}.confirmed("follow-up-window", plan, now.toInstant())
        val json = window()
        val due = SystemClock.elapsedRealtime() + 1500L
        val mode = if (fixture == "standard") SmartFollowUp.STANDARD else SmartFollowUp.ANDROID_MANAGED
        val initial = ResumeRequest(ResumePolicy.SMART, "follow-up-pause", json.getInt("boot"),
            due - 5 * RESUME_MINUTE, due, due, followUp = mode)
        json.put("pause", initial.pause).put("resumeRequest", initial.encode())
        check(prefs.edit().putString("observationWindow", json.toString())
            .putBoolean("owned", true).putBoolean("observed", false).putBoolean("rootAllowed", true)
            .putLong("manualUntil", off).putString("overrideReason", "ANDROID_OFF")
            .putString("interruptionPolicy", "smart").putInt("interruptionDelay", 5)
            .putString("smartResumeFollowUp", mode.wire).commit())
        call("snapshot")
        assertEquals(off, context.getSystemService(AlarmManager::class.java)!!.nextAlarmClock.triggerTime)
        assertNull(job())
        val uri = Uri.Builder().scheme("scheduler-session").authority(context.packageName)
            .appendPath("follow-up-window").appendPath("${initial.pause}:$due").build()
        val wakeup = requireNotNull(PendingIntent.getBroadcast(context, 0,
            Intent(context, SessionActionReceiver::class.java).setAction(SessionMonitor.AUTO_RESUME).setData(uri),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_NO_CREATE))
        SystemClock.sleep((due - SystemClock.elapsedRealtime()).coerceAtLeast(0) + 250)
        // Android batches inexact wakeups. Deliver the already registered secured PendingIntent
        // to deterministically exercise one slightly late first alarm with the screen still on.
        if (request()?.evaluations == 0) wakeup.send()
        waitFor("first check") {
            val current = request()
            val alarmToken = prefs.getString("resumeAlarmToken", null)
            current?.evaluations == 1 && if (fixture == "standard") {
                alarmToken == "${current.pause}:${current.next}"
            } else current.deferredRegistered && alarmToken == null
        }
        assertTrue(trace().contains("decision=phone interactive"))
        assertFalse(window().optBoolean("autoAttempted"))
        val first = requireNotNull(request())
        assertEquals(initial.earliest, first.earliest)
        assertTrue(first.next!! >= due + 15 * RESUME_MINUTE)
        when (fixture) {
            "standard" -> {
                assertNull(job())
                assertEquals("${first.pause}:${first.next}", prefs.getString("resumeAlarmToken", null))
            }
            else -> {
                val pending = requireNotNull(job())
                assertTrue(pending.isRequireDeviceIdle)
                assertFalse(pending.isPersisted)
                assertEquals(JobInfo.NETWORK_TYPE_NONE, pending.networkType)
                assertEquals(0L, pending.maxExecutionDelayMillis)
                assertNull(prefs.getString("resumeAlarmToken", null))
                assertEquals("android_opportunity", call("snapshot")["autoResumeWait"])
                assertEquals(1, "Auto-resume wakeup registered".toRegex().findAll(trace()).count())
                val ticket = requireNotNull(SmartResumeJob.ticket(pending))
                if (fixture == "missing") {
                    jobs.cancel(SmartResumeJob.ID)
                    assertEquals(true, call("snapshot")["smartResumeFollowUpFallback"])
                    assertEquals(first.next, request()?.alarmAt)
                    assertEquals(initial.earliest, request()?.earliest)
                    assertNull(job())
                } else if (fixture == "convert") {
                    val standard = call("smartResumeFollowUp", mapOf("mode" to "standard"))
                    assertEquals("standard", standard["smartResumeFollowUpEffective"])
                    assertNull(job())
                    assertEquals(first.next, request()?.alarmAt)
                    assertEquals(initial.detectedElapsed, request()?.detectedElapsed)
                    val managed = call("smartResumeFollowUp", mapOf("mode" to "android_managed"))
                    assertEquals("android_managed", managed["smartResumeFollowUp"])
                    assertEquals("standard", managed["smartResumeFollowUpEffective"])
                    assertEquals(ticket.pause, request()?.pause)
                    assertFalse(window().optBoolean("autoAttempted"))
                    assertNull(job())
                    call("interruptionPreferences", mapOf("policy" to "smart", "minutes" to 10))
                    assertEquals(ticket.pause, window().getString("pause"))
                    assertNull(request())
                    assertNull(prefs.getString("resumeAlarmToken", null))
                } else if (fixture == "opportunity") {
                    shell("locksettings set-disabled false")
                    try {
                        shell("input keyevent KEYCODE_SLEEP")
                        waitFor("live screen-off observation") { trace().contains("Auto-resume check source=opportunity") }
                        waitFor("live evaluation settled") {
                            window().optBoolean("autoAttempted") || request()?.opportunityUsed == true
                        }
                        assertTrue(trace().contains("interactive=false"))
                        assertEquals(off, prefs.getLong("alarm.restore.at", 0))
                        assertNull(prefs.getString("resumeAlarmToken", null))
                    } finally {
                        shell("input keyevent KEYCODE_WAKEUP")
                        shell("wm dismiss-keyguard")
                    }
                } else if (fixture == "unsuitable") {
                    assertTrue(shell("cmd jobscheduler run -f com.airplane.scheduler ${SmartResumeJob.ID}").contains("Running job"))
                    waitFor("unsuitable one-shot job") { request()?.deferredFinished == true && job() == null }
                    assertEquals(2, request()?.evaluations)
                    assertTrue(requireNotNull(request()).canUseOpportunity(SystemClock.elapsedRealtime()))
                    assertNull(prefs.getString("resumeAlarmToken", null))
                    assertFalse(window().optBoolean("autoAttempted"))
                    call("stayPaused", mapOf("session" to ticket.session, "pause" to ticket.pause))
                    val complete = CompletableFuture<Unit>()
                    runtime.deferredResume(DeferredResumeDelivery(ticket)) { complete.complete(Unit) }
                    complete.get(10, TimeUnit.SECONDS)
                    assertTrue(trace().contains("ignored reason=stale request"))
                    assertNull(request())
                }
            }
        }
        assertEquals(off, prefs.getLong("alarm.restore.at", 0))
        if (fixture != "opportunity") {
            assertTrue(call("diagnosticReport")["report"].toString().contains("root switching jobs=0"))
        }
    }
}
