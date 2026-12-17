package com.airplane.scheduler

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.SystemClock
import android.provider.Settings
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.time.Clock
import java.time.ZonedDateTime
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Cold receiver entry on a fresh emulator, with persisted legacy work and an obsolete callback. */
@RunWith(AndroidJUnit4::class)
class PeriodicSessionIntegrationTest {
    @Test fun prepareDisposableFixtureProcess() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("prepareFixture") == "true")
        require(android.os.Build.HARDWARE in setOf("ranchu", "goldfish"))
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val reboot = InstrumentationRegistry.getArguments().getString("prepareReboot") == "true"
        // The reboot fixture must never persist a disabled receiver across a
        // hard reset. Keep normal startup isolation for all other fixtures.
        context.packageManager.setComponentEnabledSetting(
            android.content.ComponentName(context, BootReceiver::class.java),
            if (reboot) PackageManager.COMPONENT_ENABLED_STATE_DEFAULT else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP or if (reboot) PackageManager.SYNCHRONOUS else 0,
        )
    }

    @Test fun notificationDenialLeavesInAppPauseAvailable() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("deniedFixture") == "true")
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        require(android.os.Build.HARDWARE in setOf("ranchu", "goldfish"))
        val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
        assertFalse(manager.areNotificationsEnabled())
        val prefs = context.getSharedPreferences("denied-session-fixture", Context.MODE_PRIVATE)
        check(prefs.edit().putBoolean("sessionControls", true).commit())
        val monitor = SessionMonitor(context, prefs) {}
        val now = java.time.Instant.now()
        val end = now.plusSeconds(3600)
        val plan = SchedulePlan(setOf("night"), emptyList(), null, end)
        monitor.confirmed("denied", plan, now)
        val paused = SessionState(owned = true, observed = false, manualUntil = end,
            overrideReason = OverrideReason.ANDROID_OFF)
        monitor.update(paused, plan, now, "foreground", false)
        assertEquals(end, paused.manualUntil)
        assertTrue(paused.owned)
        assertFalse(monitor.enabled())
        assertFalse(monitor.window!!.contentArmed)
        assertFalse(prefs.contains("monitorAlarmId"))
        assertFalse(manager.activeNotifications.any { it.id == SessionMonitor.SESSION_NOTICE })
    }

    @Test fun delayedMaintenanceDismissalAndExpiredWork() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("periodicFixture") == "true")
        val instrument = InstrumentationRegistry.getInstrumentation()
        val context = instrument.targetContext
        require(android.os.Build.HARDWARE in setOf("ranchu", "goldfish"))
        fun shell(command: String) = android.os.ParcelFileDescriptor.AutoCloseInputStream(
            instrument.uiAutomation.executeShellCommand(command)).bufferedReader().use { it.readText() }
        requireFixturePermissions(context)
        val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
        val db = DatabaseHelper(context)
        require(db.schedules().isEmpty())
        require(Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON) == 0)
        val now = ZonedDateTime.now()
        fun time(t: ZonedDateTime) = """{"hour":${t.hour},"minute":${t.minute}}"""
        val id = db.save(SchedulePreset.WIND_DOWN.defaults() + mapOf("enableTime" to time(now.minusHours(5)),
            "disableTime" to time(now.plusHours(5))), now.toInstant())
        val plan = SchedulePlanner(Clock.systemDefaultZone()).plan(db.schedules().mapNotNull(DatabaseHelper::parseRule))
        val monitor = SessionMonitor(context, prefs) {}
        val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
        fun notice() = manager.activeNotifications.find { it.id == SessionMonitor.SESSION_NOTICE }?.notification
        fun trace() = prefs.getString("boundedDiagnosticTrace", "")!!
        fun until(check: () -> Boolean) {
            val deadline = SystemClock.elapsedRealtime() + 8000
            while (!check()) {
                check(SystemClock.elapsedRealtime() < deadline) { trace() }
                SystemClock.sleep(80)
            }
        }
        fun send(at: Long) {
            val uri = Uri.Builder().scheme("scheduler-session").authority(context.packageName)
                .appendPath("periodic-fixture").appendPath(at.toString()).build()
            PendingIntent.getBroadcast(context, 0, Intent(context, SessionActionReceiver::class.java)
                .setAction("com.airplane.scheduler.OBSERVE").setData(uri), PendingIntent.FLAG_IMMUTABLE).send()
        }
        try {
            monitor.confirmed("periodic-fixture", plan, now.toInstant())
            val at = SystemClock.elapsedRealtime() - 500
            val w = JSONObject(prefs.getString("observationWindow", null)!!).put("periodic", true)
                .put("cutoff", at - 7_200_000L).put("next", at)
            check(prefs.edit().remove("contentOnlyV1").putString("observationWindow", w.toString()).putBoolean("owned", true)
                .putBoolean("rootAllowed", true).putBoolean("observed", true).putBoolean("sessionControls", true)
                .putString("monitorAlarmId", "periodic-fixture").putLong("monitorAlarmAt", at).commit())
            // Delivery can be deferred. Check the policy on either side of actual forced idle.
            shell("dumpsys battery unplug")
            shell("input keyevent KEYCODE_SLEEP")
            shell("cmd deviceidle force-idle")
            assertEquals("IDLE", shell("cmd deviceidle get deep").trim())
            send(at)
            SystemClock.sleep(500)
            shell("cmd deviceidle unforce")
            shell("input keyevent KEYCODE_WAKEUP")
            shell("wm dismiss-keyguard")
            fun reconcile() {
                val ready = java.util.concurrent.CompletableFuture<Unit>()
                SchedulerRuntime.get(context).call("snapshot", emptyMap<String, Any>()) { ready.complete(Unit) }
                ready.get(10, java.util.concurrent.TimeUnit.SECONDS)
            }
            reconcile()
            until { notice()?.actions?.size == 1 }
            assertFalse(prefs.contains("monitorAlarmAt"))
            val atRead = prefs.getLong("sessionReadAt", 0)
            assertFalse(JSONObject(prefs.getString("observationWindow", null)!!).has("periodic"))
            assertTrue(prefs.getBoolean("owned", false))
            assertFalse(trace().contains("Observer registered=true"))
            assertFalse(trace().contains("Observer service entry"))
            val paused = requireNotNull(notice())
            paused.deleteIntent.send()
            until { JSONObject(prefs.getString("observationWindow", null)!!).optBoolean("dismissed") && notice() == null }
            send(at)
            assertEquals(requireNotNull(plan.nextOff).toEpochMilli(), prefs.getLong("manualUntil", 0))
            db.delete(id)
            send(at + 7_200_000L)
            reconcile()
            until { !prefs.contains("observationWindow") && !prefs.contains("monitorAlarmId") }
            assertEquals(atRead, prefs.getLong("sessionReadAt", 0))
            assertFalse(trace().contains("root completion"))
            assertNull(notice())
        } finally {
            shell("cmd deviceidle unforce")
            shell("dumpsys battery reset")
            db.delete(id)
            db.close()
        }
    }
}
