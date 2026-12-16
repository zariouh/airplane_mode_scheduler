package com.airplane.scheduler

import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.Settings
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.time.Clock
import java.time.Instant
import java.time.ZonedDateTime
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ContentObservationIntegrationTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val prefs get() = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
    private val jobs get() = requireNotNull(context.getSystemService(JobScheduler::class.java))
    private val alarms get() = requireNotNull(context.getSystemService(AlarmManager::class.java))
    private val runtime get() = SchedulerRuntime.get(context)

    private fun fixture(argument: String) {
        assumeTrue(InstrumentationRegistry.getArguments().getString(argument) == "true")
        require(Build.HARDWARE in setOf("ranchu", "goldfish"))
        requireFixturePermissions(context)
    }

    private fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(
        instrumentation.uiAutomation.executeShellCommand(command),
    ).bufferedReader().use { it.readText() }

    private fun call(method: String, args: Map<String, Any?> = emptyMap()): Map<String, Any?> {
        val answer = CompletableFuture<Map<String, Any?>>()
        runtime.call(method, args) { answer.complete(it) }
        return answer.get(10, TimeUnit.SECONDS).also { assertNull(it.toString(), it["error"]) }
    }

    private fun await(label: String, condition: () -> Boolean) {
        val deadline = SystemClock.elapsedRealtime() + 20_000
        while (!condition()) {
            check(SystemClock.elapsedRealtime() < deadline) { "$label: ${prefs.getString("boundedDiagnosticTrace", "")}" }
            SystemClock.sleep(80)
        }
    }

    private fun job() = jobs.getPendingJob(SessionContentJob.ID)
    private fun ticket() = SessionContentJob.ticket(job())
    private fun window() = JSONObject(prefs.getString("observationWindow", null)!!)
    private fun androidSetting() = Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON)
    private fun trace() = prefs.getString("boundedDiagnosticTrace", "")!!
    private fun choose(mode: DetectionMode) = call("interruptionDetection", mapOf("mode" to mode.wire))

    private fun seed(policy: ResumePolicy): SchedulePlan {
        shell("cmd connectivity airplane-mode enable")
        await("Android setting ON") { androidSetting() == 1 }
        val now = ZonedDateTime.now()
        fun time(value: ZonedDateTime) = """{"hour":${value.hour},"minute":${value.minute}}"""
        val plan = DatabaseHelper(context).use { db ->
            require(db.schedules().isEmpty())
            db.save(SchedulePreset.WIND_DOWN.defaults() + mapOf("enableTime" to time(now.minusHours(1)),
                "disableTime" to time(now.plusHours(5))), now.toInstant())
            SchedulePlanner(Clock.systemDefaultZone()).plan(db.schedules().mapNotNull(DatabaseHelper::parseRule))
        }
        SessionMonitor(context, prefs) {}.confirmed("content-fixture", plan, now.toInstant())
        check(prefs.edit().putBoolean("owned", true).putBoolean("observed", true)
            .putBoolean("rootAllowed", true).putBoolean("sessionControls", true)
            .putString("interruptionPolicy", policy.wire).putInt("interruptionDelay", 15).commit())
        // Use a native snapshot to register the required OFF, without launching Flutter.
        choose(DetectionMode.ANDROID_MANAGED)
        call("snapshot")
        return plan
    }

    private fun assertContentOnly(end: Long, firstObservation: Boolean = true) {
        val pending = requireNotNull(job())
        assertEquals(listOf(JobInfo.TriggerContentUri(
            Settings.Global.getUriFor(Settings.Global.AIRPLANE_MODE_ON), 0)),
            pending.triggerContentUris!!.toList())
        assertFalse(pending.isPersisted)
        assertEquals(JobInfo.NETWORK_TYPE_NONE, pending.networkType)
        assertEquals(end, alarms.nextAlarmClock.triggerTime)
        assertNull(prefs.getString("monitorAlarmId", null))
        if (firstObservation) assertFalse(trace().contains("Observer service entry"))
        await("observer service stopped") {
            val report = call("diagnosticReport")["report"].toString()
            report.contains("standardInterruptionServiceRunning=false") &&
                report.lineSequence().any { it.startsWith("Separate Smart Resume observer ") &&
                    it.contains("foregroundAvailable=false") && it.contains("listenerRegistered=false") }
        }
    }

    @Test fun realContentChangeRearmsAndCanPauseWithoutOwningTheOffDeadline() {
        fixture("managedFixture")
        assertEquals(DetectionMode.STANDARD, SessionMonitor(context, prefs) {}.detectionMode())
        val end = requireNotNull(seed(ResumePolicy.TIMED).nextOff).toEpochMilli()
        val cutoff = window().getLong("cutoff")
        assertContentOnly(end)
        val first = requireNotNull(ticket())

        // Real settings writes. They deliberately fit within the platform batching delay.
        val roundTrip = SystemClock.elapsedRealtime()
        shell("cmd connectivity airplane-mode disable")
        assertEquals(0, androidSetting())
        shell("cmd connectivity airplane-mode enable")
        assertEquals(1, androidSetting())
        assertTrue("Round trip did not fit the batching delay", SystemClock.elapsedRealtime() - roundTrip < 1_000)
        await("rearmed after coalesced change") { ticket()?.generation?.let { it != first.generation } == true }
        assertEquals(0L, prefs.getLong("manualUntil", 0))
        assertTrue(trace().contains("Content observation result setting=true"))
        val current = requireNotNull(ticket())
        // Deliberately injected stale delivery. All state changes above and below
        // originate from actual ConnectivityService writes on this emulator.
        val stale = CompletableFuture<Unit>()
        runtime.contentChanged(ContentDelivery(first, context)) { stale.complete(Unit) }
        stale.get(10, TimeUnit.SECONDS)
        assertEquals(current, ticket())

        val beforeOff = SystemClock.elapsedRealtime()
        shell("cmd connectivity airplane-mode disable")
        await("managed interruption and pause token") { prefs.getLong("manualUntil", 0) == end && ticket() == null }
        val paused = call("diagnosticReport")["report"].toString()
        assertTrue(paused.contains("classification=ANDROID_OFF resumeCreated=true"))
        assertTrue(paused.contains("root switching jobs=0"))
        val pause = window().getString("pause")
        val request = window().getJSONObject("resumeRequest")
        assertTrue(request.getLong("detected") >= beforeOff)
        assertEquals(15 * RESUME_MINUTE, request.getLong("earliest") - request.getLong("detected"))
        assertEquals(end, alarms.nextAlarmClock.triggerTime)
        assertNull(prefs.getString("monitorAlarmId", null))
        val duplicate = CompletableFuture<Unit>()
        runtime.contentChanged(ContentDelivery(current, context)) { duplicate.complete(Unit) }
        duplicate.get(10, TimeUnit.SECONDS)
        assertEquals(pause, window().getString("pause"))

        choose(DetectionMode.STANDARD)
        choose(DetectionMode.ANDROID_MANAGED)
        assertEquals(cutoff, window().getLong("cutoff"))
        assertEquals(pause, window().getString("pause"))
        assertEquals(request.toString(), window().getJSONObject("resumeRequest").toString())
        assertNull(prefs.getString("monitorAlarmId", null))
        assertEquals(end, alarms.nextAlarmClock.triggerTime)
        val notice = context.getSystemService(NotificationManager::class.java)!!.activeNotifications
            .single { it.id == SessionMonitor.SESSION_NOTICE }.notification
        assertEquals("Resume now", notice.actions.first().title)
        call("stayPaused", mapOf("session" to "content-fixture", "pause" to pause))
        assertFalse(window().has("resumeRequest"))
        shell("cmd connectivity airplane-mode enable")
        notice.actions.first().actionIntent.send()
        await("notification Resume rearmed") { ticket() != null && !window().has("pause") }
        assertContentOnly(end)

        // A previously accepted registration disappearing is a concrete failure.
        jobs.cancel(SessionContentJob.ID)
        assertEquals(true, call("snapshot")["detectionFallback"])
        assertTrue(window().getString("contentFailure").contains("missing"))
        assertEquals(cutoff, window().getLong("cutoff"))
        assertEquals(end, alarms.nextAlarmClock.triggerTime)
        call("snapshot")
        assertNull(ticket())
        choose(DetectionMode.STANDARD)
        choose(DetectionMode.ANDROID_MANAGED)
        assertContentOnly(end, firstObservation = false)
    }

    @Test fun registrationAndRearmRejectionLatchStandardWithoutResettingItsBudget() {
        fixture("managedFixture")
        val scratch = context.getSharedPreferences("content-rejection-fixture", Context.MODE_PRIVATE)
        val now = Instant.now()
        val plan = SchedulePlan(setOf("fixture"), emptyList(), null, now.plusSeconds(600))
        var allow = false
        var attempts = 0
        val monitor = SessionMonitor(context, scratch, scheduleContent = {
            attempts++
            if (allow) jobs.schedule(it) else JobScheduler.RESULT_FAILURE
        }) {}
        monitor.confirmed("reject", plan, now)
        // Keep this fixture in the periodic phase so it never promotes a service.
        val metadata = JSONObject(scratch.getString("observationWindow", null)!!).put("periodic", true)
        scratch.edit().putString("observationWindow", metadata.toString()).apply()
        val testMonitor = SessionMonitor(context, scratch, scheduleContent = {
            attempts++
            if (allow) jobs.schedule(it) else JobScheduler.RESULT_FAILURE
        }) {}
        testMonitor.changePolicy(ResumePolicy.SMART, 15)
        testMonitor.changeDetectionMode(DetectionMode.ANDROID_MANAGED)
        val state = SessionState(owned = true, observed = true)
        try {
            testMonitor.update(state, plan, now, "fixture", true)
            assertEquals("registration failed (rejected)", testMonitor.window?.contentFailure)
            testMonitor.update(state, plan, now, "fixture", true)
            assertEquals(1, attempts)
            testMonitor.changeDetectionMode(DetectionMode.STANDARD)
            testMonitor.changeDetectionMode(DetectionMode.ANDROID_MANAGED)
            allow = true
            testMonitor.update(state, plan, now, "fixture", true)
            val delivery = ContentDelivery(requireNotNull(ticket()), context)
            assertTrue(testMonitor.acceptsContent(delivery, state, plan, now))
            allow = false
            testMonitor.update(state, plan, now, "fixture", true, delivery = delivery)
            assertEquals("rearm failed (rejected)", testMonitor.window?.contentFailure)
            assertFalse(delivery.replaced)
            // A real JobService finishes this generation after the fallback setup.
            jobs.cancel(SessionContentJob.ID)
            assertEquals(metadata.getLong("cutoff"), testMonitor.window?.cutoff)
            assertEquals(3, attempts)
        } finally {
            testMonitor.update(state, plan.copy(active = emptySet()), now, "fixture cleanup", true)
        }
    }

    @Test fun savedObserverUpgradeAndCapabilityLossKeepRestorationSeparate() {
        fixture("managedFixture")
        val end = requireNotNull(seed(ResumePolicy.SMART).nextOff).toEpochMilli()
        fun select(value: String) = call("smartResumeFollowUp", mapOf("mode" to value))
        choose(DetectionMode.STANDARD)
        assertEquals("standard", select("on_demand")["smartResumeFollowUp"])
        choose(DetectionMode.ANDROID_MANAGED)
        assertEquals("on_demand", select("on_demand")["smartResumeFollowUp"])
        assertEquals("on_demand", select("unknown")["smartResumeFollowUp"])
        val snapshot = choose(DetectionMode.STANDARD)
        assertEquals(false, snapshot["observerAvailable"])
        assertEquals("on_demand", snapshot["smartResumeFollowUp"])
        shell("cmd connectivity airplane-mode disable")
        await("OFF") { androidSetting() == 0 }
        call("snapshot")
        val first = SessionMonitor(context, prefs) {}.window!!.resumeRequest!!
        assertEquals(SmartFollowUp.ANDROID_MANAGED, first.followUp)
        assertNull(first.observerUntil)
        assertFalse(SmartResumeObserver.running(context))
        assertNotNull(prefs.getString("resumeAlarmToken", null))
        val compatible = choose(DetectionMode.ANDROID_MANAGED)
        assertEquals(true, compatible["observerAvailable"])
        assertEquals("on_demand", compatible["smartResumeFollowUp"])
        assertEquals("android_managed", compatible["smartResumeFollowUpEffective"])
        assertEquals(first, SessionMonitor(context, prefs) {}.window!!.resumeRequest)
        assertEquals(end, prefs.getLong("alarm.restore.at", 0))

        // Read an existing window twice including its legacy counter and suppression.
        // Use isolated preferences so we never mutate a live scheduler's cached state.
        val scratch = context.getSharedPreferences("upgrade-window", Context.MODE_PRIVATE)
        val persisted = window().put("automaticAttempts", 2).put("autoAttempted", true)
        check(scratch.edit().clear().putString("observationWindow", persisted.toString())
            .putString("interruptionDetection", "android_managed").putString("smartResumeFollowUp", "on_demand")
            .putString("interruptionPolicy", "smart").putInt("interruptionDelay", 15)
            .putBoolean("rootAllowed", false).commit())
        val imported = SessionMonitor(context, scratch) {}
        assertEquals(2, imported.window!!.automaticAttempts)
        assertEquals(first, imported.window!!.resumeRequest)
        val plan = SchedulePlan(imported.window!!.members, emptyList(), null, Instant.ofEpochMilli(end))
        val paused = SessionState(owned = true, observed = false, manualUntil = plan.nextOff,
            overrideReason = OverrideReason.ANDROID_OFF)
        imported.update(paused, plan, Instant.now(), "root access lost", false)
        assertNull(imported.window!!.resumeRequest)
        imported.suppress("Stay paused")
        repeat(2) {
            val reopened = SessionMonitor(context, scratch) {}
            assertEquals(SmartFollowUp.ON_DEMAND, reopened.followUp())
            assertEquals(2, reopened.window!!.automaticAttempts)
            assertTrue(reopened.window!!.stayPaused)
            assertNull(reopened.window!!.resumeRequest)
        }
        assertEquals(end, prefs.getLong("alarm.restore.at", 0))
        assertEquals(end, alarms.nextAlarmClock.triggerTime)
        assertEquals(first, SessionMonitor(context, prefs) {}.window!!.resumeRequest)
    }

    @Test fun seedOnDemandObserver() {
        fixture("onDemandFixture")
        val plan = seed(ResumePolicy.SMART)
        assertEquals("on_demand", call("smartResumeFollowUp", mapOf("mode" to "on_demand"))["smartResumeFollowUp"])
        val end = requireNotNull(plan.nextOff)
        assertContentOnly(end.toEpochMilli())
        assertFalse(SmartResumeObserver.running(context))
        assertNull(window().optJSONObject("resumeRequest"))
        if (InstrumentationRegistry.getArguments().getString("acceleratedObserver") != "true") return

        // Keep the actual observer, Android screen events, immutable handoff, scheduler
        // and restoration alarm. Give the existing minimum alarm a later delivery time.
        jobs.cancel(SessionContentJob.ID)
        shell("cmd connectivity airplane-mode disable")
        val elapsed = SystemClock.elapsedRealtime()
        val json = window()
        val expires = InstrumentationRegistry.getArguments().getString("observerExpiry") == "true"
        // Simulate a 1.13.5 upgrade after a successful first interruption. A new
        // process must retain one charge and still be able to use the next slot.
        if (!expires && InstrumentationRegistry.getArguments().getString("observerCancel") != "true") {
            json.remove("automaticAttempts")
            json.put("autoAttempted", true)
        }
        val request = ResumeRequest(ResumePolicy.SMART, "accelerated-observer-pause", json.getInt("boot"),
            elapsed, elapsed + if (expires) 2_000 else 28_000, elapsed + 100_000, followUp = SmartFollowUp.ON_DEMAND,
            observerUntil = elapsed + if (expires) 20_000 else 70_000)
        check(prefs.edit().putString("observationWindow", json.put("pause", request.pause)
            .put("resumeRequest", request.encode()).toString()).putBoolean("observed", false)
            .putLong("manualUntil", end.toEpochMilli()).putString("overrideReason", "ANDROID_OFF").commit())
        val isolated = SessionMonitor(context, prefs) { message ->
            android.util.Log.i("OnDemandFixture", message)
        }
        val paused = SessionState(owned = true, observed = false, manualUntil = end,
            overrideReason = OverrideReason.ANDROID_OFF)
        isolated.update(paused, plan, Instant.now(), "accelerated observer fixture", false)
        assertEquals("${request.pause}:${request.next}", prefs.getString("resumeAlarmToken", null))
        fun fixtureAlarm(action: String, delay: Long) {
            val intent = Intent(action).setClassName(context, "com.airplane.scheduler.OnDemandFixtureReceiver")
            val ticket = PendingIntent.getBroadcast(context, 0, intent,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT)
            alarms.setExact(AlarmManager.ELAPSED_REALTIME_WAKEUP, elapsed + delay, ticket)
        }
        // Ending instrumentation can stop the app's secondary components too.
        // Establish the observer from a private debug alarm after the runner exits.
        fixtureAlarm("fixture-start-observer", 7_000)
        if (InstrumentationRegistry.getArguments().getString("observerCancel") == "true") {
            fixtureAlarm("fixture-cancel-observer", 15_000)
        }
    }

    @Test fun seedForColdDeliveryOrReboot() {
        fixture("managedLifecycleFixture")
        val end = requireNotNull(seed(ResumePolicy.SMART).nextOff).toEpochMilli()
        assertContentOnly(end)
        if (InstrumentationRegistry.getArguments().getString("rebootFixture") == "true") {
            // Restore the real manifest receiver under its app UID before reboot.
            context.packageManager.setComponentEnabledSetting(
                ComponentName(context, BootReceiver::class.java),
                PackageManager.COMPONENT_ENABLED_STATE_DEFAULT,
                PackageManager.DONT_KILL_APP,
            )
        }
    }
}
