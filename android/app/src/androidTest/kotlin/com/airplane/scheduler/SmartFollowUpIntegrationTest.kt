package com.airplane.scheduler

import android.app.AlarmManager
import android.app.KeyguardManager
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
import java.util.concurrent.atomic.AtomicBoolean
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
        val screenFixtures = setOf("opportunity", "settling", "live-cycles", "screen-on", "stay-paused", "cold")
        assumeTrue(fixture in screenFixtures + setOf("standard", "missing", "unsuitable", "convert"))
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
                val legacy = first.encode().put("opportunityUsed", true).put("evaluations", 2).apply {
                    remove("liveOpportunities")
                    remove("settlingChecks")
                }
                val migrated = requireNotNull(ResumeRequest.read(legacy))
                assertEquals(1, migrated.liveOpportunities)
                assertEquals(0, migrated.settlingChecks)
                assertEquals(first.deferredGeneration, migrated.deferredGeneration)
                assertEquals(2, migrated.evaluations)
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
                } else if (fixture in screenFixtures) {
                    verifyScreenOff(fixture, off, ticket)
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
        if (fixture !in setOf("opportunity", "settling")) {
            assertTrue(call("diagnosticReport")["report"].toString().contains("root switching jobs=0"))
        }
    }

    private fun verifyScreenOff(fixture: String?, off: Long, ticket: DeferredResumeTicket) {
        val originalReader = runtime.readPhoneRest
        val swipeKeyguard = fixture !in setOf("live-cycles", "cold")
        assertFalse("Use a disposable emulator with no secure credential",
            context.getSystemService(KeyguardManager::class.java)!!.isDeviceSecure)
        shell("locksettings set-disabled ${!swipeKeyguard}")
        assertEquals((!swipeKeyguard).toString(), shell("locksettings get-disabled").trim().substringAfterLast(' '))
        // Keep actual power events in both trials. The settling fixture delays the
        // first keyguard sample only. The command guard still reads the real keyguard.
        val firstScreenOff = AtomicBoolean(true)
        if (fixture in setOf("settling", "screen-on", "stay-paused")) runtime.readPhoneRest = {
            val actual = PhoneRest.read(context)
            if (actual.interactive == false && firstScreenOff.getAndSet(false)) actual.copy(keyguard = false) else actual
        }
        try {
            val cycles = if (fixture == "live-cycles") MAX_LIVE_OPPORTUNITIES else 1
            for (index in 1..cycles) {
                if (fixture == "live-cycles") {
                    // Exercise separate real sleep events without power-button
                    // gesture suppression immediately after an injected wake.
                    shell("input keyevent KEYCODE_SLEEP")
                    val deadline = SystemClock.elapsedRealtime() + 1_000
                    while (PhoneRest.read(context).interactive == true && SystemClock.elapsedRealtime() < deadline) {
                        SystemClock.sleep(75)
                    }
                    if (PhoneRest.read(context).interactive == true) shell("input keyevent KEYCODE_SLEEP")
                } else shell("input keyevent KEYCODE_POWER")
                waitFor("power-button screen-off opportunity $index") {
                    trace().contains("screen-off opportunity=$index/$MAX_LIVE_OPPORTUNITIES") &&
                        (trace().contains("Auto-resume command") || request()?.liveOpportunities == index)
                }
                when (fixture) {
                    "opportunity" -> {
                        // Capture Android's actual ordering here, even if its first sample
                        // is unready. The explicit delayed-keyguard fixture tests recovery.
                        waitFor("natural power-button phone state") { trace().lineSequence().any {
                            "source=opportunity" in it && "interactive=false" in it
                        } }
                        val immediate = trace().lineSequence().any {
                            "source=opportunity" in it && "interactive=false keyguard=true" in it
                        }
                        if (immediate) {
                            waitFor("immediate authorization") { trace().contains("Auto-resume command") }
                            assertFalse(trace().contains("settling scheduled"))
                            verifyUnprivilegedCommand()
                        }
                    }
                    "screen-on" -> {
                        waitFor("settling scheduled") { trace().contains("settling scheduled") }
                        shell("input keyevent KEYCODE_WAKEUP")
                        waitFor("settling cancelled on wake") { trace().contains("settling cancelled reason=screen on") }
                        SystemClock.sleep(KEYGUARD_SETTLE_MS + 200)
                        assertFalse(trace().contains("settling delivered"))
                        assertEquals(1, request()?.liveOpportunities)
                        assertEquals(0, request()?.settlingChecks)
                        assertEquals(ticket, SmartResumeJob.ticket(job()))
                        assertFalse(window().optBoolean("autoAttempted"))
                    }
                    "stay-paused" -> {
                        waitFor("settling scheduled") { trace().contains("settling scheduled") }
                        call("stayPaused", mapOf("session" to ticket.session, "pause" to ticket.pause))
                        waitFor("settling and job cancelled by Stay paused") {
                            trace().contains("settling cancelled reason=request no longer eligible") && job() == null
                        }
                        SystemClock.sleep(KEYGUARD_SETTLE_MS + 200)
                        assertFalse(trace().contains("settling delivered"))
                        assertNull(request())
                        assertTrue(window().optBoolean("stayPaused"))
                        assertFalse(window().optBoolean("autoAttempted"))
                    }
                    "settling" -> {
                        waitFor("successful keyguard settling") {
                            trace().contains("source=settling decision=handed to scheduler") &&
                                trace().contains("Auto-resume command")
                        }
                        assertTrue(trace().contains("source=opportunity decision=keyguard not engaged"))
                        verifyUnprivilegedCommand()
                        assertNull(job())
                    }
                    "live-cycles", "cold" -> {
                        waitFor("unsuccessful settling $index") { request()?.settlingChecks == index }
                        assertFalse(window().optBoolean("autoAttempted"))
                        assertEquals(1, request()?.evaluations)
                        assertEquals(ticket, SmartResumeJob.ticket(job()))
                        shell("input keyevent KEYCODE_WAKEUP")
                        waitFor("screen on after cycle $index") {
                            PhoneRest.read(context).interactive == true &&
                                (index == cycles || "action=android.intent.action.SCREEN_ON".toRegex().findAll(trace()).count() >= index)
                        }
                    }
                }
            }
            if (fixture == "live-cycles") {
                waitFor("screen-state listener removed at live limit") {
                    trace().contains("screen-state listener registered=false liveUsed=$MAX_LIVE_OPPORTUNITIES")
                }
                val saved = requireNotNull(request())
                assertFalse(saved.canUseOpportunity(SystemClock.elapsedRealtime()))
                assertEquals(MAX_LIVE_OPPORTUNITIES, saved.liveOpportunities)
                assertTrue(shell("cmd jobscheduler run -f com.airplane.scheduler ${SmartResumeJob.ID}").contains("Running job"))
                waitFor("idle job can still evaluate after all live opportunities") {
                    request() == null && job() == null && trace().contains("source=idle_job decision=phone interactive")
                }
            }
            assertEquals(off, prefs.getLong("alarm.restore.at", 0))
            assertNull(prefs.getString("resumeAlarmToken", null))
            assertEquals(1, "Auto-resume wakeup registered".toRegex().findAll(trace()).count())
            assertEquals(1, "Smart Resume deferred job registered".toRegex().findAll(trace()).count())
        } finally {
            runtime.readPhoneRest = originalReader
            shell("input keyevent KEYCODE_WAKEUP")
            shell("wm dismiss-keyguard")
            shell("locksettings set-disabled false")
        }
    }

    private fun verifyUnprivilegedCommand() {
        // These hosted AVDs provide shell control for fixtures but deny root to
        // the application. Exercise submission and the normal failure path.
        waitFor("single command handled without app root") {
            trace().lineSequence().any { "Consumed completion" in it && "outcome=UNSUPPORTED after=false" in it }
        }
        assertEquals(0, window().getInt("automaticAttempts"))
        assertTrue(trace().contains("reservation released before dispatch"))
        assertEquals(1, "Auto-resume command".toRegex().findAll(trace()).count())
        assertFalse(PhoneRest.read(context).interactive ?: true)
        assertTrue(PhoneRest.read(context).keyguard ?: false)
    }
}
