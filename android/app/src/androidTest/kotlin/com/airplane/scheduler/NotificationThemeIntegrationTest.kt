package com.airplane.scheduler

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import androidx.datastore.preferences.core.edit
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.flutter.plugins.sharedpreferences.sharedPreferencesDataStore
import java.io.File
import java.time.Instant
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NotificationThemeIntegrationTest {
    @Test fun compareNativeShadeAndVerifyThemeChangesArePresentationOnly() {
        val instrument = InstrumentationRegistry.getInstrumentation()
        val arguments = InstrumentationRegistry.getArguments()
        assumeTrue(arguments.getString("notificationTheme") == "true")
        val comparisonOnly = arguments.getString("compareOnly") == "true"
        val context = instrument.targetContext
        require(Build.HARDWARE in setOf("ranchu", "goldfish"))
        requireFixturePermissions(context)
        val ui = instrument.uiAutomation
        fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(ui.executeShellCommand(command))
            .bufferedReader().use { it.readText().trim() }
        val oldFont = shell("settings get system font_scale")
        val oldNight = shell("cmd uimode night").substringAfterLast(' ').takeIf { it in setOf("yes", "no", "auto") } ?: "auto"
        val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
        val dir = requireNotNull(context.getExternalFilesDir(null))
        val now = Instant.now()
        val end = now.plusSeconds(3600)
        val plan = SchedulePlan(setOf("private-overnight"), emptyList(), null, end)
        val done = SchedulePlan(emptySet(), emptyList(), null, null)
        val pausedWindow = ObservationWindow.start("theme-fixture", now, SystemClock.elapsedRealtime(), 1, plan)
            .copy(interruption = "theme-pause", resumeRequest = ResumeRequest.create(ResumePolicy.SMART, "theme-pause", 1,
                SystemClock.elapsedRealtime() - 6 * RESUME_MINUTE, 5))
        val active = SessionState(owned = true, observed = true)
        val paused = active.copy(observed = false, overrideReason = OverrideReason.ANDROID_OFF, manualUntil = end)
        val reports = mutableListOf<String>()
        fun prefs(name: String) = context.getSharedPreferences(name, Context.MODE_PRIVATE)
        val delivery = prefs("themed-fixture")
        check(delivery.edit().putBoolean("sessionControls", true).putBoolean("problemNotifications", true).commit())
        fun publish(renderer: ScheduleNotifications, state: SessionState = paused, window: ObservationWindow? = pausedWindow,
            current: SchedulePlan = plan, at: Instant = now) =
            renderer.render(state, window, current, current.nextOff, at, true, true, ResumePolicy.SMART, fresh = true)
        fun configureAppearance(value: String) = runBlocking {
            context.sharedPreferencesDataStore.edit { it[NotificationAppearance.APPEARANCE] = value }
        }
        fun notice(id: Int = ScheduleNotifications.SESSION_ID) =
            manager.activeNotifications.singleOrNull { it.id == id }
        fun <T : Any> await(label: String, value: () -> T?): T {
            val until = SystemClock.elapsedRealtime() + 6_000
            do {
                value()?.let { return it }
                SystemClock.sleep(50)
            } while (SystemClock.elapsedRealtime() < until)
            error("Did not find $label")
        }
        fun card(title: String, id: Int = ScheduleNotifications.SESSION_ID) =
            await(title) { notice(id)?.takeIf { it.notification.extras.getCharSequence(Notification.EXTRA_TITLE) == title } }
        fun capture(name: String, title: String, action: String? = null, collapsed: Boolean = false) {
            captureNotificationShade(ui, File(dir, "notification-theme-$name.png"), title, action, collapsed)
            shell("cmd statusbar collapse")
        }
        fun system(dark: Boolean) {
            shell("cmd statusbar collapse")
            shell("cmd uimode night " + if (dark) "yes" else "no")
            await("system appearance $dark") {
                val current = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
                true.takeIf { current == if (dark) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO }
            }
        }
        fun assertPaused(n: Notification) {
            assertTrue(n.extras.getCharSequence(Notification.EXTRA_TEXT).toString().contains("Smart Resume is waiting"))
            assertEquals(listOf("Resume now", "Stay paused"), n.actions.map { it.title.toString() })
            assertTrue(n.actions.first().isAuthenticationRequired)
            assertTrue(n.actions.first().actionIntent.isImmutable)
            assertEquals(Notification.VISIBILITY_PRIVATE, n.visibility)
            assertEquals("Notification details are hidden.", n.publicVersion.extras.getCharSequence(Notification.EXTRA_TEXT))
            assertNull(n.publicVersion.actions)
            assertNull(n.publicVersion.bigContentView)
        }

        try {
            system(false)
            configureAppearance("violet/light")
            val layouts = if (comparisonOnly) NoticeLayout.entries else listOf(NoticeLayout.HYBRID)
            for (layout in layouts) {
                manager.cancelAll()
                val isolated = prefs("theme-compare-$layout")
                check(isolated.edit().putBoolean("sessionControls", true).commit())
                publish(ScheduleNotifications(context, isolated, layout, reports::add))
                val n = card("Session paused").notification
                assertPaused(n)
                val name = "compare-${layout.name.lowercase()}"
                if (layout != NoticeLayout.HYBRID || comparisonOnly) {
                    capture("$name-collapsed", "Session paused", collapsed = true)
                    capture("$name-expanded", "Session paused", "Stay paused")
                }
                reports += "API ${Build.VERSION.SDK_INT} prototype=$layout color=${n.color.toUInt().toString(16)} " +
                    "customExpanded=${n.bigContentView != null}"
            }

            if (!comparisonOnly) {
                // Explicit app appearance diverges from the surrounding system shade.
                for ((systemDark, appMode) in listOf(false to "dark", true to "light")) {
                    system(systemDark)
                    for (palette in listOf("violet", "blue", "mint")) {
                        configureAppearance("$palette/$appMode")
                        manager.cancelAll()
                        delivery.edit().remove("noticePresentation32").apply()
                        val renderer = ScheduleNotifications(context, delivery, log = reports::add)
                        publish(renderer)
                        assertPaused(card("Session paused").notification)
                        capture("$palette-$appMode", "Session paused", "Stay paused")
                    }
                }

                // Same persisted interruption and notification ID across a process-independent
                // renderer recreation and a preference change. No post or timeout reset.
                configureAppearance("violet/light")
                manager.cancelAll()
                delivery.edit().remove("noticePresentation32").apply()
                val renderer = ScheduleNotifications(context, delivery, log = reports::add)
                publish(renderer)
                val before = card("Session paused")
                captureNotificationShade(ui, File(dir, "notification-theme-live-before.png"), "Session paused", "Stay paused")
                for (preference in listOf("blue/light", "violet/dark", "mint/dark")) configureAppearance(preference)
                publish(ScheduleNotifications(context, delivery, log = reports::add))
                val retained = card("Session paused")
                assertEquals(before.postTime, retained.postTime)
                assertEquals(before.notification.timeoutAfter, retained.notification.timeoutAfter)
                assertEquals(before.notification.actions.first().actionIntent, retained.notification.actions.first().actionIntent)
                assertEquals(before.notification.color, retained.notification.color)
                capture("live-retained", "Session paused", "Stay paused")
                val settled = active.copy(command = ModeCommand(
                    "confirmed", true, now, CommandPhase.SETTLING, CommandPurpose.SCHEDULE_START,
                ))
                publish(renderer, settled)
                val confirmed = card("Airplane mode on")
                assertEquals(context.getColor(R.color.notice_mint_dark_accent), confirmed.notification.color)
                assertEquals(before.id, confirmed.id)
                capture("settled", "Airplane mode on", collapsed = true)

                // Recovery remains a separate OS notification. System mode uses Android's appearance.
                configureAppearance("blue/system")
                val failure = active.copy(retryCount = 1, command = ModeCommand(
                    "failed", false, end, CommandPhase.UNCERTAIN, CommandPurpose.RESTORE,
                ))
                publish(renderer, failure, null, done, end)
                val problem = card("Couldn’t turn airplane mode off", ScheduleNotifications.PROBLEM_ID)
                assertEquals(context.getColor(R.color.notice_dark_error), problem.notification.color)
                capture("problem", "Couldn’t turn airplane mode off", "Airplane mode settings")
                configureAppearance("blue/light")
                publish(renderer, failure, null, done, end)
                assertEquals(problem.postTime, card("Couldn’t turn airplane mode off", ScheduleNotifications.PROBLEM_ID).postTime)
                renderer.dismiss("problem", delivery.getString("noticeProblemToken", null)!!)
                publish(renderer, failure, null, done, end)
                assertNull(notice(ScheduleNotifications.PROBLEM_ID))

                delivery.edit().putBoolean("notifications", true).apply()
                publish(renderer, SessionState(observed = false), null, done, end.plusSeconds(1))
                val receipt = card("Airplane mode off", ScheduleNotifications.UPDATE_ID)
                assertEquals("Session finished.", receipt.notification.extras.getCharSequence(Notification.EXTRA_TEXT))
                capture("finished", "Airplane mode off", collapsed = true)
                configureAppearance("blue/dark")
                publish(renderer, SessionState(observed = false), null, done, end.plusSeconds(2))
                assertEquals(receipt.postTime, card("Airplane mode off", ScheduleNotifications.UPDATE_ID).postTime)
                manager.cancel(ScheduleNotifications.UPDATE_ID)
                configureAppearance("mint/light")
                publish(renderer, SessionState(observed = false), null, done, end.plusSeconds(3))
                assertNull(notice(ScheduleNotifications.UPDATE_ID))

                shell("wm size 720x1600")
                shell("wm density 360")
                shell("settings put system font_scale 1.65")
                await("320 dp and 165% text") {
                    val config = context.resources.configuration
                    true.takeIf { config.screenWidthDp <= 330 && config.fontScale >= 1.64f }
                }
                publish(renderer)
                val narrow = card("Session paused").notification
                assertPaused(narrow)
                assertEquals(Notification.BigTextStyle::class.java.name, narrow.extras.getString(Notification.EXTRA_TEMPLATE))
                capture("320dp-165", "Session paused", "Stay paused")
                reports += "Theme changes kept the original post, expiry and action. Confirmed ON used the new palette. " +
                    "Recovery dismissal and finished receipt were preserved. Native fallback used at 320dp and 165%."
            }
            File(dir, "notification-theme-report.txt").writeText(reports.joinToString("\n", postfix = "\n"))
        } finally {
            shell("cmd statusbar collapse")
            shell("wm size reset")
            shell("wm density reset")
            shell("cmd uimode night $oldNight")
            if (oldFont == "null") shell("settings delete system font_scale") else shell("settings put system font_scale $oldFont")
            manager.cancelAll()
        }
    }
}
