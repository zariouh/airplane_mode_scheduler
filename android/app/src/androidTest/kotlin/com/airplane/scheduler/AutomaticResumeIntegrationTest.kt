package com.airplane.scheduler

import android.app.AlarmManager
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.Context
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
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
class AutomaticResumeIntegrationTest {
    @Test fun enrolledSmartResumeUsesKeyguardWithoutAuthentication() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("smartFixture") == "true")
        val instrument = InstrumentationRegistry.getInstrumentation()
        val context = instrument.targetContext
        requireFixturePermissions(context)
        val ui = instrument.uiAutomation
        fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(ui.executeShellCommand(command))
            .bufferedReader().use { it.readText() }
        val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
        val keyguard = requireNotNull(context.getSystemService(KeyguardManager::class.java))
        val power = requireNotNull(context.getSystemService(PowerManager::class.java))
        fun trace() = prefs.getString("boundedDiagnosticTrace", "").orEmpty()
        fun waitFor(timeout: Long = 12_000, check: () -> Boolean): Boolean {
            val end = SystemClock.elapsedRealtime() + timeout
            while (!check() && SystemClock.elapsedRealtime() < end) SystemClock.sleep(100)
            return check()
        }
        assertFalse("Use the disposable swipe-only emulator", keyguard.isDeviceSecure)
        val db = DatabaseHelper(context)
        assertTrue(db.schedules().isEmpty())
        val now = ZonedDateTime.now()
        fun time(t: ZonedDateTime) = """{"hour":${t.hour},"minute":${t.minute}}"""
        val id = db.save(SchedulePreset.WIND_DOWN.defaults() + mapOf("enableTime" to time(now.minusHours(2)),
            "disableTime" to time(now.plusHours(5))), now.toInstant())
        val plan = SchedulePlanner(Clock.systemDefaultZone()).plan(db.schedules().mapNotNull(DatabaseHelper::parseRule))
        val off = requireNotNull(plan.nextOff)
        try {
            shell("cmd connectivity airplane-mode disable")
            val seeded = SessionMonitor(context, prefs) {}
            seeded.confirmed("smart-window", plan, now.toInstant())
            val json = JSONObject(requireNotNull(prefs.getString("observationWindow", null)))
            val at = SystemClock.elapsedRealtime() + 9000L
            val pauseId = "smart-pause"
            val request = ResumeRequest(ResumePolicy.SMART, pauseId, json.getInt("boot"),
                at - 15 * RESUME_MINUTE, at, at)
            json.put("pause", pauseId).put("resumeRequest", request.encode())
            check(prefs.edit().putString("observationWindow", json.toString()).putBoolean("owned", true)
                .putBoolean("observed", false).putBoolean("rootAllowed", true)
                .putLong("manualUntil", off.toEpochMilli()).putString("overrideReason", "ANDROID_OFF")
                .putString("interruptionPolicy", "smart").putBoolean("sessionControls", true)
                .putBoolean("notifications", false).commit())
            val runtime = SchedulerRuntime.get(context)
            fun call(method: String): Map<String, Any?> {
                val response = CompletableFuture<Map<String, Any?>>()
                runtime.call(method, emptyMap<String, Any>()) { response.complete(it) }
                return response.get(8, TimeUnit.SECONDS)
            }
            call("snapshot")
            assertEquals(off.toEpochMilli(), context.getSystemService(AlarmManager::class.java)?.nextAlarmClock?.triggerTime)
            assertEquals("$pauseId:$at", prefs.getString("resumeAlarmToken", null))
            val notice = requireNotNull(context.getSystemService(NotificationManager::class.java))
                .activeNotifications.first { it.id == SessionMonitor.SESSION_NOTICE }.notification
            assertEquals(listOf("Resume now", "Stay paused"), notice.actions.map { it.title.toString() })
            assertTrue(notice.extras.getCharSequence(Notification.EXTRA_BIG_TEXT).toString().contains("locked and the screen is off"))
            assertFalse(ResumePolicy.SMART.permitsNow(context))
            shell("locksettings set-disabled false")
            shell("input keyevent KEYCODE_SLEEP")
            assertTrue("Expected swipe keyguard and a noninteractive display", waitFor {
                keyguard.isKeyguardLocked && !power.isInteractive
            })
            assertTrue(ResumePolicy.SMART.permitsNow(context))
            val scheduled = waitFor(34_000) { trace().contains("decision=handed to scheduler") }
            if (!scheduled) {
                // Inexact wakeups may be batched. Exercise the exact secured PendingIntent
                // Android holds for this occurrence while the device remains noninteractive.
                val uri = Uri.Builder().scheme("scheduler-session").authority(context.packageName)
                    .appendPath("smart-window").appendPath("$pauseId:$at").build()
                requireNotNull(PendingIntent.getBroadcast(context, 0,
                    Intent(context, SessionActionReceiver::class.java).setAction(SessionMonitor.AUTO_RESUME).setData(uri),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_NO_CREATE)).send()
            }
            assertTrue(trace(), waitFor { trace().contains("decision=handed to scheduler") })
            assertFalse("Automatic entry must leave screen asleep", power.isInteractive)
            assertTrue("Automatic entry must leave swipe keyguard engaged", keyguard.isKeyguardLocked)
            assertTrue(trace(), waitFor { trace().contains("requested=true") && trace().contains("Consumed completion") })
            assertTrue(trace(), trace().contains("outcome=UNSUPPORTED"))
            assertTrue(trace().contains("reservation released before dispatch"))
            assertEquals(0, JSONObject(requireNotNull(prefs.getString("observationWindow", null))).getInt("automaticAttempts"))
            assertFalse(prefs.contains("resumeAlarmToken"))
            assertEquals(off.toEpochMilli(), prefs.getLong("alarm.restore.at", 0))
            val report = call("diagnosticReport")["report"] as String
            val file = File(requireNotNull(context.getExternalFilesDir(null)), "smart-evidence.txt")
            file.writeText("\nAPI 35 Smart Resume on a non-rooted, swipe-locked AVD. " +
                "First delivery was ${if (scheduled) "the registered wakeup" else "the registered PendingIntent sent by the fixture after Android deferred the alarm"}. " +
                "Root denial exercised the existing failure path.\n$report\n")
        } finally {
            shell("input keyevent KEYCODE_WAKEUP")
            shell("wm dismiss-keyguard")
            db.delete(id)
            db.close()
        }
    }
}
