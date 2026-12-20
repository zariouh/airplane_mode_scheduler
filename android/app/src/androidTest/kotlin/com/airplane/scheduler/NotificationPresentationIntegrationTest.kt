package com.airplane.scheduler

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.time.Instant
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Exercises the production notification projection, channel settings and SystemUI with bounded fixtures. */
@RunWith(AndroidJUnit4::class)
class NotificationPresentationIntegrationTest {
    @Test fun notificationLifetimesSurviveRefreshDismissalAndRecreation() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("lifecycleFixture") == "true")
        require(Build.HARDWARE in setOf("ranchu", "goldfish"))
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        requireFixturePermissions(context)
        val prefs = context.getSharedPreferences("notice-fixture", Context.MODE_PRIVATE)
        check(prefs.edit().clear().putBoolean("sessionControls", true).putBoolean("notifications", true)
            .putBoolean("problemNotifications", true).commit())
        val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
        val session = ScheduleNotifications.SESSION_ID
        val problem = ScheduleNotifications.PROBLEM_ID
        val update = ScheduleNotifications.UPDATE_ID
        fun renderer() = ScheduleNotifications(context, prefs) { android.util.Log.i("NoticeTest", it) }
        var notices = renderer()
        val now = Instant.now()
        val end = now.plusSeconds(3600)
        val plan = SchedulePlan(setOf("sleep"), emptyList(), null, end)
        val window = ObservationWindow.start("sleep", now, 1, plan)
        val active = SessionState(owned = true, observed = true)
        fun render(at: Long, state: SessionState = active, w: ObservationWindow? = window, root: Boolean = true) =
            notices.render(state, w, plan, end, now.plusSeconds(at), root, true, ResumePolicy.SMART, fresh = true)
        fun await(id: Int, title: String? = null): Notification? {
            val until = SystemClock.elapsedRealtime() + 5000
            do {
                val n = manager.activeNotifications.singleOrNull { it.id == id }?.notification
                if (n?.extras?.getCharSequence(Notification.EXTRA_TITLE) == title) return n
                SystemClock.sleep(50)
            } while (SystemClock.elapsedRealtime() < until)
            error("Expected notification $id title=$title, got ${manager.activeNotifications.map { it.id to it.notification.extras }}")
        }
        try {
            render(0)
            val first = requireNotNull(await(session, "Airplane mode on"))
            assertTrue(first.timeoutAfter in 1..INFORMATION_MS)
            notices = renderer()
            render(210)
            assertEquals(first.`when`, await(session, "Airplane mode on")!!.`when`)
            render(300)
            await(session)
            notices = renderer()
            render(305)
            await(session)

            val paused = active.copy(observed = false, overrideReason = OverrideReason.ANDROID_OFF, manualUntil = end)
            val interrupted = window.copy(interruption = "pause", detectedAt = now.plusSeconds(310).toEpochMilli())
            render(310, paused, interrupted)
            notices.visible(true)
            val controls = requireNotNull(await(session, "Session paused"))
            assertTrue(controls.timeoutAfter > INFORMATION_MS)
            assertEquals("Resume now", controls.actions.first().title)
            notices.visible(false)
            val resumed = interrupted.copy(interruption = null)
            render(650, active, resumed)
            assertTrue(await(session, "Airplane mode on")!!.timeoutAfter in 1..INFORMATION_MS)
            notices.dismiss(window.id, "active:${resumed.detectedAt}")
            await(session)
            notices = renderer()
            render(651, active, resumed)
            await(session)

            val again = resumed.copy(detectedAt = now.plusSeconds(670).toEpochMilli())
            render(700, active, again)
            await(session, "Airplane mode on")
            notices.visible(true)
            await(session)
            notices.visible(false)
            render(705, active, again)
            await(session)
            notices.render(SessionState(observed = false), null, SchedulePlan(emptySet(), emptyList(), null, null),
                null, end, true, true, ResumePolicy.SMART, fresh = true)
            assertTrue(await(update, "Airplane mode off")!!.timeoutAfter in 1..INFORMATION_MS)
            notices.visible(true)
            await(update)
            notices.visible(false)
            val stopped = SessionState(observed = false)
            notices.failedStart()
            render(0, stopped, null)
            assertTrue(await(problem, "Couldn’t turn airplane mode on")!!.timeoutAfter in 1..INFORMATION_MS)
            render(301, stopped, null)
            await(problem)
            render(302, stopped, null, root = false)
            notices.visible(true)
            val missing = requireNotNull(await(problem, "Root access needed"))
            assertTrue(missing.timeoutAfter == 0L || missing.timeoutAfter > INFORMATION_MS)
            render(303, stopped, null)
            await(problem)
        } finally {
            manager.cancelAll()
        }
    }

    @Test fun recoverySurvivesTheSessionAndRoutineUpdatePreference() {
        val instrument = InstrumentationRegistry.getInstrumentation()
        assumeTrue(InstrumentationRegistry.getArguments().getString("notificationPresentation") == "true")
        val context = instrument.targetContext
        require(Build.HARDWARE in setOf("ranchu", "goldfish"))
        requireFixturePermissions(context)
        val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
        val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
        val ui = instrument.uiAutomation
        fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(ui.executeShellCommand(command))
            .bufferedReader().use { it.readText().trim() }
        val font = shell("settings get system font_scale")
        val originalNight = shell("cmd uimode night").substringAfterLast(' ').takeIf { it in setOf("yes", "no", "auto") } ?: "auto"
        fun notice(id: Int) = manager.activeNotifications.firstOrNull { it.id == id }?.notification
        fun awaitNotice(id: Int, title: String, actions: Int? = null): Notification {
            val until = SystemClock.elapsedRealtime() + 5000
            do {
                notice(id)?.takeIf { it.extras.getCharSequence(Notification.EXTRA_TITLE) == title &&
                    (actions == null || it.actions?.size == actions) }?.let { return it }
                SystemClock.sleep(50)
            } while (SystemClock.elapsedRealtime() < until)
            error("No $title notification for $id, found ${notice(id)?.extras}")
        }
        val now = Instant.now()
        val end = now.plusSeconds(3600)
        val plan = SchedulePlan(setOf("private-name"), emptyList(), null, end)
        val done = SchedulePlan(emptySet(), emptyList(), null, null)
        val pausedWindow = ObservationWindow.start("evidence-session", now, 1, plan)
            .copy(interruption = "interruption", detectedAt = now.toEpochMilli())
        val reports = mutableListOf<String>()
        fun renderer() = ScheduleNotifications(context, prefs, log = reports::add)
        var notices = renderer()
        val active = SessionState(owned = true, observed = true)
        fun render(state: SessionState, window: ObservationWindow? = pausedWindow, currentPlan: SchedulePlan = plan,
            at: Instant = now, protected: Instant? = end) =
            notices.render(state, window, currentPlan, protected, at, true, true, ResumePolicy.SMART, fresh = true)
        val dir = requireNotNull(context.getExternalFilesDir(null))
        try {
            assertFalse(notices.preferences.selected(NoticeChannel.PROBLEMS))
            check(prefs.edit().putBoolean("notifications", true).commit())
            assertTrue(notices.preferences.selected(NoticeChannel.SESSION))
            assertFalse(notices.preferences.selected(NoticeChannel.PROBLEMS))
            // Existing user channel configuration is respected when the new presenter runs.
            val legacy = android.app.NotificationChannel(NoticeChannel.UPDATES.id, "Older setting", NotificationManager.IMPORTANCE_HIGH)
            manager.createNotificationChannel(legacy)
            ScheduleNotifications.ensureChannel(context, NoticeChannel.UPDATES)
            assertEquals(NotificationManager.IMPORTANCE_HIGH, manager.getNotificationChannel(legacy.id).importance)
            check(prefs.edit().putBoolean("notifications", false).putBoolean("sessionControls", true)
                .putBoolean("problemNotifications", true).commit())
            shell("cmd uimode night no")
            render(active, pausedWindow.copy(interruption = null, detectedAt = 0))
            assertNull(notice(ScheduleNotifications.UPDATE_ID))
            val first = awaitNotice(ScheduleNotifications.SESSION_ID, "Airplane mode on")
            assertEquals(Notification.VISIBILITY_PRIVATE, first.visibility)
            assertNull(first.publicVersion.actions)
            assertFalse(first.publicVersion.extras.getCharSequence(Notification.EXTRA_TEXT).toString().contains("private-name"))
            captureNotificationShade(ui, File(dir, "notification-active.png"), "Airplane mode on", collapsed = true)
            shell("cmd statusbar collapse")
            val paused = active.copy(observed = false, overrideReason = OverrideReason.ANDROID_OFF, manualUntil = end)
            val smart = requireNotNull(ResumeRequest.create(ResumePolicy.SMART, "interruption", 1,
                SystemClock.elapsedRealtime() - 6 * RESUME_MINUTE, 5))
            render(paused, pausedWindow.copy(resumeRequest = smart))
            val waiting = awaitNotice(ScheduleNotifications.SESSION_ID, "Session paused")
            assertEquals(listOf("Resume now", "Stay paused"), waiting.actions.map { it.title.toString() })
            assertTrue(waiting.extras.getCharSequence(Notification.EXTRA_TEXT).toString().contains("Smart Resume waiting"))
            assertTrue(waiting.actions.first().isAuthenticationRequired)
            captureNotificationShade(ui, File(dir, "notification-smart.png"), "Session paused", "Stay paused")
            shell("cmd statusbar collapse")
            render(paused, pausedWindow.copy(stayPaused = true))
            assertEquals(listOf("Resume now"), awaitNotice(ScheduleNotifications.SESSION_ID, "Session paused", actions = 1).actions.map { it.title.toString() })
            val settling = ModeCommand("confirmed", true, now, CommandPhase.SETTLING, CommandPurpose.SCHEDULE_START)
            for (elapsed in listOf(10L, 1_000L, 2_999L)) {
                render(active.copy(command = settling), pausedWindow, at = now.plusMillis(elapsed))
                assertEquals("Airplane mode on", awaitNotice(ScheduleNotifications.SESSION_ID, "Airplane mode on")
                    .extras.getCharSequence(Notification.EXTRA_TITLE))
            }
            val failure = active.copy(retryCount = 1, command = ModeCommand("off", false, end, CommandPhase.UNCERTAIN, CommandPurpose.RESTORE))
            render(failure, null, done, end, null)
            val problem = awaitNotice(ScheduleNotifications.PROBLEM_ID, "Couldn’t turn airplane mode off")
            assertNull(notice(ScheduleNotifications.UPDATE_ID))
            assertNull(notice(ScheduleNotifications.SESSION_ID))
            assertTrue("Android 16 may supply its own three-day timeout: ${problem.timeoutAfter}",
                problem.timeoutAfter == 0L || Build.VERSION.SDK_INT >= 36 &&
                    problem.timeoutAfter == TimeUnit.DAYS.toMillis(3))
            reports += "Problem shade timeoutMs=${problem.timeoutAfter} (Android-provided when present)"
            assertEquals("Airplane mode settings", problem.actions.single().title)
            assertTrue(problem.actions.single().actionIntent.isActivity)
            shell("cmd uimode night yes")
            shell("settings put system font_scale 1.25")
            captureNotificationShade(ui, File(dir, "notification-recovery.png"),
                "Couldn’t turn airplane mode off", "Airplane mode settings", tapAction = true)
            val settingsDeadline = SystemClock.elapsedRealtime() + 8_000
            while (ui.rootInActiveWindow?.packageName != "com.android.settings" && SystemClock.elapsedRealtime() < settingsDeadline) {
                SystemClock.sleep(100)
            }
            assertEquals("com.android.settings", ui.rootInActiveWindow?.packageName?.toString())
            shell("input keyevent KEYCODE_BACK")
            // Delivery and dismissal survive projection recreation, independent of the observation window.
            problem.deleteIntent.send()
            val deadline = SystemClock.elapsedRealtime() + 8_000
            while (notice(ScheduleNotifications.PROBLEM_ID) != null && SystemClock.elapsedRealtime() < deadline) SystemClock.sleep(50)
            assertNull(notice(ScheduleNotifications.PROBLEM_ID))
            notices = renderer()
            render(failure.copy(observed = null), null, done, end.plusSeconds(10), null)
            assertNull(notice(ScheduleNotifications.PROBLEM_ID))
            check(prefs.edit().putBoolean("notifications", true).commit())
            render(SessionState(observed = false), null, done, end.plusSeconds(15), null)
            assertNull(notice(ScheduleNotifications.PROBLEM_ID))
            val finished = awaitNotice(ScheduleNotifications.UPDATE_ID, "Airplane mode off")
            assertEquals("Session finished.", finished.extras.getCharSequence(Notification.EXTRA_TEXT))
            assertTrue(finished.timeoutAfter in 1..INFORMATION_MS)
            captureNotificationShade(ui, File(dir, "notification-finished.png"), "Airplane mode off", collapsed = true)
            File(dir, "notification-presentation.txt").writeText("API ${Build.VERSION.SDK_INT}, controlled notification projection.\n" + reports.joinToString("\n") + "\n")
        } finally {
            shell("cmd statusbar collapse")
            shell("cmd uimode night $originalNight")
            if (font == "null") shell("settings delete system font_scale") else shell("settings put system font_scale $font")
            manager.cancelAll()
        }
    }
}
