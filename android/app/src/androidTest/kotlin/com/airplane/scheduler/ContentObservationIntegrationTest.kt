package com.airplane.scheduler

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.AlarmManager
import android.graphics.Rect
import android.view.accessibility.AccessibilityNodeInfo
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
        call("snapshot")
        return plan
    }

    private fun assertContentOnly(end: Long, firstObservation: Boolean = true) {
        val pending = requireNotNull(job())
        assertEquals(listOf(JobInfo.TriggerContentUri(
            Settings.Global.getUriFor(Settings.Global.AIRPLANE_MODE_ON), 0)),
            pending.triggerContentUris!!.toList())
        assertFalse(pending.isPersisted)
        assertEquals(0, window().getInt("repairUsed"))
        assertFalse(window().has("repairDue"))
        assertFalse(prefs.contains("monitorAlarmAt"))
        assertEquals(JobInfo.NETWORK_TYPE_NONE, pending.networkType)
        assertEquals(end, alarms.nextAlarmClock.triggerTime)
        assertNull(prefs.getString("monitorAlarmId", null))
        if (firstObservation) assertFalse(trace().contains("Observer service entry"))
        await("observer service stopped") {
            val report = call("diagnosticReport")["report"].toString()
            report.lineSequence().any { it.startsWith("Separate Smart Resume observer ") &&
                    it.contains("foregroundAvailable=false") && it.contains("listenerRegistered=false") }
        }
    }

    @Test fun realContentChangeRearmsAndCanPauseWithoutOwningTheOffDeadline() {
        fixture("managedFixture")
        val end = requireNotNull(seed(ResumePolicy.TIMED).nextOff).toEpochMilli()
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
        await("managed interruption and pause token") { prefs.getLong("manualUntil", 0) == end && ticket()?.let { it != current } == true }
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
        await("external ON after Stay paused") {
            ticket() != null && !window().has("pause") && prefs.getLong("manualUntil", 0) == 0L
        }
        assertTrue(window().getBoolean("stayPaused"))
        assertTrue(trace().contains("External resume confirmed"))
        assertContentOnly(end)
        shell("cmd connectivity airplane-mode disable")
        await("new suppressed interruption") { window().has("pause") }
        val next = window().getString("pause")
        assertNotEquals(pause, next)
        notice.actions.first().actionIntent.send()
        val report = call("diagnosticReport")["report"].toString()
        assertEquals(next, window().getString("pause"))
        assertFalse(window().has("resumeRequest"))
        assertTrue(report.contains("root switching jobs=0"))
        shell("cmd connectivity airplane-mode enable")
        await("second external resume") { ticket() != null && !window().has("pause") }
        call("interruptionPreferences", mapOf("policy" to ResumePolicy.MANUAL.wire))
        shell("cmd connectivity airplane-mode disable")
        await("manual mode interruption") { window().has("pause") }
        assertFalse(window().has("resumeRequest"))
        shell("cmd connectivity airplane-mode enable")
        await("manual mode external resume") { ticket() != null && !window().has("pause") }
        assertTrue(prefs.getBoolean("owned", false))
        assertEquals(0L, prefs.getLong("manualUntil", 0))
        assertEquals(0, window().getInt("automaticAttempts"))
        assertContentOnly(end)

    }

    @Test fun resumePreferencesRoundTrip() {
        fixture("preferenceFixture")
        fun verify(result: Map<String, Any?>, policy: String, minutes: Int) {
            assertEquals(policy, result["interruptionPolicy"])
            assertEquals(minutes, result["interruptionDelay"])
            assertEquals(policy, prefs.getString("interruptionPolicy", null))
            if (minutes == 0) assertTrue(prefs.getBoolean("smartImmediate", false))
            assertEquals(if (minutes == 0) 5 else minutes, prefs.getInt("interruptionDelay", -1))
        }
        // Second instrumentation invocation starts a new application process.
        if (InstrumentationRegistry.getArguments().getString("reopen") == "true") {
            verify(call("snapshot"), "smart", 0)
            verify(call("interruptionPreferences", mapOf("policy" to "smart", "minutes" to 5)), "smart", 5)
            DatabaseHelper(context).use { db ->
                val saved = db.schedules().single()
                assertEquals("upgrade-schedule", saved["id"])
                assertEquals(0L, saved["isEnabled"])
                assertEquals("Evening", saved["name"])
                assertEquals("system", saved["wifiStart"])
                assertEquals("system", saved["wifiEnd"])
                for (start in listOf("system", "on", "off")) for (end in listOf("system", "on", "off")) {
                    db.save(saved + mapOf("editing" to true, "wifiStart" to start, "wifiEnd" to end), java.time.Instant.now())
                    val row = db.schedules().single()
                    assertEquals(start, row["wifiStart"])
                    assertEquals(end, row["wifiEnd"])
                    assertEquals(saved["revision"], row["revision"])
                }
                val result = (call("snapshot")["schedules"] as List<*>).single() as Map<*, *>
                assertEquals("off", result["wifiStart"])
                assertEquals("off", result["wifiEnd"])
            }
            verifyFlutterSummary()
            verify(call("interruptionPreferences", mapOf("policy" to "smart", "minutes" to 0)), "smart", 0)
            verify(call("snapshot"), "smart", 0)
            verify(call("interruptionPreferences", mapOf("policy" to "timed")), "timed", 5)
            verify(call("interruptionPreferences", mapOf("policy" to "smart")), "smart", 0)
            return
        }
        DatabaseHelper(context).use { db ->
            val id = db.save(SchedulePreset.WIND_DOWN.defaults() +
                mapOf("name" to "Evening", "id" to "upgrade-schedule"), java.time.Instant.now())
            db.setEnabled(id, false)
        }
        // Existing 1.16.1 storage, before any preferences are changed.
        check(prefs.edit().putString("interruptionPolicy", "smart").putInt("interruptionDelay", 5).commit())
        verify(call("snapshot"), "smart", 5)
        for (minutes in listOf(60, 30, 15, 10, 5)) {
            verify(call("interruptionPreferences", mapOf("policy" to "smart", "minutes" to minutes)), "smart", minutes)
            for (mode in listOf("timed", "manual", "smart")) {
                verify(call("interruptionPreferences", mapOf("policy" to mode)), mode, minutes)
                verify(call("snapshot"), mode, minutes)
            }
        }
        verify(call("interruptionPreferences", mapOf("policy" to "smart", "minutes" to 0)), "smart", 0)
        assertTrue(call("diagnosticReport")["report"].toString().contains("root switching jobs=0"))
    }

    // Exercise the actual app and channel, not just a Kotlin map or a mock messenger.
    private fun verifyFlutterSummary() {
        LaunchSetupStore(context).save(LaunchStage.COMPLETE)
        val ui = instrumentation.uiAutomation
        ui.serviceInfo = ui.serviceInfo.apply {
            flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
        }
        val activity = instrumentation.startActivitySync(
            Intent(Intent.ACTION_MAIN).setClass(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        fun find(label: String): AccessibilityNodeInfo? {
            fun visit(node: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
                if (node == null) return null
                if (listOf(node.text, node.contentDescription).any { it?.contains(label) == true }) return node
                for (i in 0 until node.childCount) visit(node.getChild(i))?.let { return it }
                return null
            }
            return visit(ui.windows.mapNotNull { it.root }.firstOrNull { it.packageName == context.packageName })
        }
        try {
            await("Flutter navigation") { find("Add schedule") != null && find("Settings") != null }
            val bounds = Rect()
            requireNotNull(find("Settings")).getBoundsInScreen(bounds)
            shell("input tap ${bounds.centerX()} ${bounds.centerY()}")
            // The same instrumentation drives the 1.18.0 baseline and the upgraded APK.
            // Assert the actual collapsed summary for each installation.
            val version = context.packageManager.getPackageInfo(context.packageName, 0).versionName
            val summary = if (version == "1.18.0") "When locked · Wait at least 5 minutes"
                else "When locked · 5 minutes"
            await("Saved mode and delay in Flutter Settings ($version)") { find(summary) != null }
        } finally {
            instrumentation.runOnMainSync { activity.finish() }
        }
    }

    @Test fun seedConfirmedLossForColdRepair() {
        fixture("managedFixture")
        val end = requireNotNull(seed(ResumePolicy.TIMED).nextOff).toEpochMilli()
        assertContentOnly(end)
        // A previously accepted registration disappearing is a concrete failure.
        jobs.cancel(SessionContentJob.ID)
        call("snapshot")
        assertEquals(1, window().getInt("repairUsed"))
        assertTrue(window().has("repairDue"))
        assertTrue(window().getString("repairReason").contains("missing"))
        assertEquals(end, alarms.nextAlarmClock.triggerTime)
        call("snapshot")
        assertNull(ticket())
        assertEquals(1, window().getInt("repairUsed"))
        // The host now changes the setting after this process exits. Leave the
        // real ELAPSED_REALTIME_WAKEUP registration in place.
    }

    @Test fun registrationAndRearmRejectionAreBounded() {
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
        // Migrate an old observation record without losing its session.
        val metadata = JSONObject(scratch.getString("observationWindow", null)!!).put("periodic", true).put("next", 44).put("sampled", true)
            .put("cutoff", 12).put("contentFailure", "old")
        scratch.edit().clear().putString("interruptionDetection", "standard").putString("observationWindow", metadata.toString()).commit()
        val testMonitor = SessionMonitor(context, scratch, scheduleContent = {
            attempts++
            if (allow) jobs.schedule(it) else JobScheduler.RESULT_FAILURE
        }) {}
        testMonitor.changePolicy(ResumePolicy.SMART, 15)
        val state = SessionState(owned = true, observed = true)
        try {
            testMonitor.update(state, plan, now, "fixture", true)
            assertEquals("registration failed (rejected)", testMonitor.window?.repair?.reason)
            testMonitor.update(state, plan, now, "fixture", true)
            assertEquals(1, attempts)
            assertTrue(scratch.getBoolean("detectionChangeNotice", false))
            assertFalse(JSONObject(scratch.getString("observationWindow", null)!!).has("cutoff"))
            assertNotNull(testMonitor.window!!.repair.due)
            allow = true
            testMonitor.update(state, plan, now, SessionMonitor.OPEN_SOURCE, true)
            assertNull(testMonitor.window!!.repair.episode)
            val delivery = ContentDelivery(requireNotNull(ticket()), context)
            assertTrue(testMonitor.acceptsContent(delivery, state, plan, now))
            allow = false
            testMonitor.update(state, plan, now, "fixture", true, delivery = delivery)
            assertEquals("rearm failed (rejected)", testMonitor.window?.repair?.reason)
            assertFalse(delivery.replaced)
            // A real JobService finishes this generation after the fallback setup.
            jobs.cancel(SessionContentJob.ID)
            assertEquals(2, testMonitor.window!!.repair.used)
            assertEquals(3, attempts)

            // Accelerate only this fixture's persisted not-before, and load a
            // fresh monitor. A failed repair must never schedule its successor.
            val pending = testMonitor.window!!.repair
            val json = JSONObject(scratch.getString("observationWindow", null)!!).put("repairDue", 1)
            scratch.edit().putString("observationWindow", json.toString()).commit()
            var alarmsRequested = 0
            val restarted = SessionMonitor(context, scratch, scheduleContent = { JobScheduler.RESULT_FAILURE },
                scheduleRepair = { _, _ -> alarmsRequested++ }) {}
            val token = requireNotNull(pending.episode)
            assertFalse(restarted.claimRecovery("wrong", token, state, plan, now))
            assertFalse(restarted.claimRecovery("reject", token, state, plan, plan.nextOff!!))
            assertTrue(restarted.claimRecovery("reject", token, state, plan, now))
            assertFalse(restarted.claimRecovery("reject", token, state, plan, now))
            restarted.update(state, plan, now, SessionMonitor.RECOVERY_SOURCE, true)
            repeat(5) { restarted.update(state, plan, now, "foreground", true) }
            assertEquals(0, alarmsRequested)
            assertEquals(2, restarted.window!!.repair.used)
            assertNull(restarted.window!!.repair.due)
            assertEquals(0, restarted.window!!.automaticAttempts)

            val refused = SessionMonitor(context, scratch, scheduleContent = { JobScheduler.RESULT_SUCCESS },
                scheduleRepair = { _, _ -> alarmsRequested++; error("injected rejection") }) {}
            refused.confirmed("next", plan.copy(active = setOf("other"), nextOff = now.plusSeconds(800)), now)
            val next = plan.copy(active = setOf("other"), nextOff = now.plusSeconds(800))
            repeat(4) { refused.update(state, next, now, "foreground", true) }
            assertEquals(1, alarmsRequested)
            assertEquals("registration failed (verification)", refused.window!!.repair.reason)
            assertNull(refused.window!!.repair.due)
        } finally {
            testMonitor.update(state, plan.copy(active = emptySet()), now, "fixture cleanup", true)
        }
    }

    @Test fun savedObserverUpgradeAndCapabilityLossKeepRestorationSeparate() {
        fixture("managedFixture")
        val end = requireNotNull(seed(ResumePolicy.SMART).nextOff).toEpochMilli()
        fun select(value: String) = call("smartResumeFollowUp", mapOf("mode" to value))
        assertEquals("android_managed", select("android_managed")["smartResumeFollowUp"])
        assertEquals("on_demand", select("on_demand")["smartResumeFollowUp"])
        assertEquals("on_demand", select("unknown")["smartResumeFollowUp"])
        select("android_managed")
        shell("cmd connectivity airplane-mode disable")
        await("OFF") { androidSetting() == 0 }
        call("snapshot")
        val first = SessionMonitor(context, prefs) {}.window!!.resumeRequest!!
        assertEquals(SmartFollowUp.ANDROID_MANAGED, first.followUp)
        assertNull(first.observerUntil)
        assertFalse(SmartResumeObserver.running(context))
        assertNotNull(prefs.getString("resumeAlarmToken", null))
        val compatible = select("on_demand")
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
        val json = window().put("contentArmed", false) // Fixture deliberately cancelled it above.
        json.remove("sessionStart") // 1.15.0 stored the confirmation and original grant only.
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
        // Register the job alongside startup in the debug receiver. Otherwise
        // a queued setting event can create a scheduler with pre-start state
        // before this fixture's private receiver writes its grant.
        fun fixtureAlarm(action: String, delay: Long) {
            val intent = Intent(action).setClassName(context, "com.airplane.scheduler.OnDemandFixtureReceiver")
                .putExtra("start", requireNotNull(plan.activeSince).toEpochMilli())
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
