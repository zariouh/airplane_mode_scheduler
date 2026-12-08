package com.airplane.scheduler

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.Settings
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.time.Clock
import java.time.ZonedDateTime
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Explicitly opt in on a fresh emulator. Seed a confirmed session near cutoff, then use
 * real Android broadcasts, service, alarms, notification manager and immutable action. */
@RunWith(AndroidJUnit4::class)
class SessionNotificationIntegrationTest {
    @Test fun backgroundInterruptionCutoffAndGuardedAction() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("sessionFixture") == "true")
        val instrument = InstrumentationRegistry.getInstrumentation()
        val context = instrument.targetContext
        requireFixturePermissions(context)
        val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
        val db = DatabaseHelper(context)
        require(db.schedules().isEmpty()) { "Session fixture requires a fresh emulator" }
        val ui = instrument.uiAutomation
        fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(ui.executeShellCommand(command)).bufferedReader().use { it.readText() }
        require(Build.HARDWARE in setOf("ranchu", "goldfish")) { "Disposable emulator required" }
        val lock = requireNotNull(context.getSystemService(android.app.KeyguardManager::class.java))
        require(!lock.isDeviceSecure) { "Requires an emulator without an existing credential" }
        val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
        fun notice(id: Int) = manager.activeNotifications.firstOrNull { it.id == id }?.notification
        fun waitFor(label: String, check: () -> Boolean) {
            val until = SystemClock.elapsedRealtime() + 55_000
            while (!check()) {
                if (SystemClock.elapsedRealtime() >= until) error("Timed out: $label; ${prefs.getString("boundedDiagnosticTrace", "")}")
                SystemClock.sleep(150)
            }
        }
        val now = ZonedDateTime.now()
        fun time(t: ZonedDateTime) = """{"hour":${t.hour},"minute":${t.minute}}"""
        val id = db.save(SchedulePreset.WIND_DOWN.defaults() + mapOf("enableTime" to time(now.minusHours(2)),
            "disableTime" to time(now.plusHours(5))), now.toInstant())
        val plan = SchedulePlanner(Clock.systemDefaultZone()).plan(db.schedules().mapNotNull(DatabaseHelper::parseRule))
        val until = requireNotNull(plan.nextOff).toEpochMilli()
        val monitor = SessionMonitor(context, prefs) {}
        val settingBefore = Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON, 0)
        try {
            shell("cmd connectivity airplane-mode enable")
            waitFor("Android ON") { Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON) == 1 }
            monitor.confirmed("fixture", plan, now.toInstant())
            val cutoff = SystemClock.elapsedRealtime() + 40_000L
            val window = JSONObject(prefs.getString("observationWindow", null)!!).put("cutoff", cutoff)
                .put("at", System.currentTimeMillis() - CONTINUOUS_MS + 40_000L).put("next", cutoff + PERIOD_MS)
            check(prefs.edit().putString("observationWindow", window.toString()).putBoolean("owned", true)
                .putBoolean("observed", true).putBoolean("rootAllowed", true).putBoolean("sessionControls", true)
                .putString("interruptionPolicy", "smart").commit())
            // Foreground launch supplies a supported service-start opportunity. Return
            // to the launcher before the external OFF, then use only native actions.
            shell("am start -W -n com.airplane.scheduler/.MainActivity")
            val runtime = SchedulerRuntime.get(context)
            fun call(method: String): Map<String, Any?> {
                val future = CompletableFuture<Map<String, Any?>>()
                runtime.call(method, emptyMap<String, Any>()) { future.complete(it) }
                return future.get(8, TimeUnit.SECONDS)
            }
            call("snapshot")
            val am = requireNotNull(context.getSystemService(android.app.ActivityManager::class.java))
            @Suppress("DEPRECATION")
            fun monitoringService() = am.getRunningServices(64).any {
                it.service.className == SessionObservationService::class.java.name && it.foreground
            }
            waitFor("promoted service and native receiver") { monitoringService() &&
                prefs.getString("boundedDiagnosticTrace", "")!!.contains("Observer registered=true") }
            shell("input keyevent KEYCODE_HOME")
            instrument.waitForIdleSync()
            assertTrue(monitoringService())
            shell("cmd connectivity airplane-mode disable")
            waitFor("native Resume and Stay paused actions") { notice(SessionMonitor.SESSION_NOTICE)?.actions?.size == 2 }
            val paused = requireNotNull(notice(SessionMonitor.SESSION_NOTICE))
            assertEquals("Session paused", paused.extras.getCharSequence(Notification.EXTRA_TITLE))
            val action = paused.actions.first()
            assertEquals("Resume now", action.title)
            if (Build.VERSION.SDK_INT >= 31) {
                assertTrue(action.isAuthenticationRequired)
                assertTrue(action.actionIntent.isImmutable)
            }
            assertEquals(until, prefs.getLong("manualUntil", 0))
            val alarms = requireNotNull(context.getSystemService(AlarmManager::class.java))
            assertEquals(until, alarms.nextAlarmClock.triggerTime)
            val dir = requireNotNull(context.getExternalFilesDir(null))
            captureNotificationShade(ui, File(dir, "native-session.png"), "Session paused", "Resume now")
            shell("cmd statusbar collapse")
            paused.actions.last().actionIntent.send()
            waitFor("Stay paused acknowledged") {
                val notice = notice(SessionMonitor.SESSION_NOTICE)
                notice?.actions?.size == 1 && notice.extras.getCharSequence(Notification.EXTRA_TEXT) ==
                    "Auto-resume is off for this session."
            }
            waitFor("cutoff and service cleanup") {
                JSONObject(prefs.getString("observationWindow", null)!!).getBoolean("periodic") &&
                    notice(SessionMonitor.SERVICE_NOTICE) == null && !monitoringService()
            }
            // The phase is committed before the final sample and AlarmManager handoff.
            // Queue behind the receiver on the real worker, then inspect the finished handoff.
            val handoff = call("diagnosticReport")["report"] as String
            assertEquals(handoff, cutoff + PERIOD_MS, prefs.getLong("monitorAlarmAt", 0))
            assertNotNull(notice(SessionMonitor.SESSION_NOTICE))
            // Exercise the receiver-side lock guard independently of SystemUI's action flag.
            val pin = (100000 + java.security.SecureRandom().nextInt(900000)).toString()
            try {
                shell("locksettings set-pin $pin")
                shell("settings put secure lock_screen_lock_after_timeout 0")
                shell("input keyevent KEYCODE_SLEEP")
                waitFor("secure lock") { lock.isDeviceLocked }
                action.actionIntent.send()
                waitFor("locked action rejected") { prefs.getString("boundedDiagnosticTrace", "")!!.contains("Resume rejected") }
                assertEquals(until, prefs.getLong("manualUntil", 0))
            } finally {
                shell("input keyevent KEYCODE_WAKEUP")
                if (lock.isDeviceLocked && lock.isDeviceSecure) {
                    shell("wm dismiss-keyguard")
                    shell("input keyevent 82")
                    SystemClock.sleep(400)
                    shell("input text $pin")
                    shell("input keyevent KEYCODE_ENTER")
                }
                shell("locksettings clear --old $pin")
                shell("input keyevent KEYCODE_WAKEUP")
                shell("wm dismiss-keyguard")
            }
            waitFor("unlocked test device") { !lock.isDeviceLocked }
            // Already ON at action execution. Resume re-evaluates without another root write.
            shell("cmd connectivity airplane-mode enable")
            waitFor("already-ON action precondition") {
                Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON) == 1
            }
            action.actionIntent.send()
            waitFor("native resume") { prefs.getLong("manualUntil", 0) == 0L &&
                notice(SessionMonitor.SESSION_NOTICE)?.extras?.getCharSequence(Notification.EXTRA_TITLE) == "Airplane mode on" }
            val beforeRepeat = prefs.getString("boundedDiagnosticTrace", "")!!.lines().count { "Resume rejected" in it }
            action.actionIntent.send()
            waitFor("stale repeat rejected") {
                prefs.getString("boundedDiagnosticTrace", "")!!.lines().count { "Resume rejected" in it } > beforeRepeat
            }
            assertEquals(until, alarms.nextAlarmClock.triggerTime)
            assertNull(notice(SessionMonitor.SERVICE_NOTICE))
            val report = call("diagnosticReport")["report"] as String
            assertTrue(report.contains("root switching jobs=0"))
            File(dir, "session-evidence.txt").writeText("API ${Build.VERSION.SDK_INT} disposable emulator, seeded confirmed session.\n$report\n")
        } finally {
            shell("cmd statusbar collapse")
            shell("cmd connectivity airplane-mode " + if (settingBefore == 1) "enable" else "disable")
            db.delete(id)
            db.close()
        }
    }
}
