package com.airplane.scheduler

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.text.format.DateFormat
import androidx.datastore.preferences.core.edit
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.flutter.plugins.sharedpreferences.sharedPreferencesDataStore
import java.io.File
import java.time.Instant
import java.time.ZoneId
import java.util.Date
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NotificationThemeIntegrationTest {
    @Test fun savedAppearanceStylesTheFirstColdNativeNotification() {
        val instrument = InstrumentationRegistry.getInstrumentation()
        assumeTrue(InstrumentationRegistry.getArguments().getString("coldNoticeAppearance") == "true")
        val context = instrument.targetContext
        val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
        val saved = context.getSharedPreferences("cold-theme-fixture", Context.MODE_PRIVATE)
        check(saved.edit().putBoolean("sessionControls", true).commit())
        val now = Instant.now()
        val end = now.plusSeconds(600)
        val plan = SchedulePlan(setOf("cold-theme"), emptyList(), null, end)
        val window = ObservationWindow.start("cold-theme", now, SystemClock.elapsedRealtime(), 1, plan)
        try {
            ScheduleNotifications(context, saved) {}.render(SessionState(owned = true, observed = true), window,
                plan, end, now, true, true, ResumePolicy.MANUAL, fresh = true)
            val until = SystemClock.elapsedRealtime() + 5_000
            do {
                val notification = manager.activeNotifications.singleOrNull { it.id == ScheduleNotifications.SESSION_ID }?.notification
                if (notification != null) {
                    assertEquals("Airplane mode on", notification.extras.getCharSequence(Notification.EXTRA_TITLE))
                    assertEquals(context.getColor(R.color.notice_mint_light_accent), notification.color)
                    return
                }
                SystemClock.sleep(50)
            } while (SystemClock.elapsedRealtime() < until)
            error("The first cold native notification did not appear")
        } finally {
            manager.cancelAll()
        }
    }

    @Test fun compareNativeShadeAndVerifyThemeChangesArePresentationOnly() {
        val instrument = InstrumentationRegistry.getInstrumentation()
        val arguments = InstrumentationRegistry.getArguments()
        assumeTrue(arguments.getString("notificationTheme") == "true")
        val comparisonOnly = arguments.getString("compareOnly") == "true"
        val probe = arguments.getString("accentProbe") == "true"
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
        val now = Instant.now().atZone(ZoneId.systemDefault()).withHour(9).withMinute(0).withSecond(0).toInstant()
        val end = now.plusSeconds(600)
        val clock = DateFormat.getTimeFormat(context).format(Date.from(end))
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
        fun removed(id: Int) = await("Android cancellation for $id") { true.takeIf { notice(id) == null } }
        fun capture(name: String, title: String, action: String? = null, collapsed: Boolean = false,
            keepOpen: Boolean = false, expanded: Boolean = false) {
            try {
                captureNotificationShade(ui, File(dir, "notification-theme-$name.png"), title, action, collapsed, requireExpanded = expanded)
            } catch (error: IllegalStateException) {
                if (Build.VERSION.SDK_INT == 35 && !expanded) throw error
                // Android 16 may switch to full Quick Settings during the automation gesture.
                // Assertions on posted native content and actions remain mandatory.
                reports += "SystemUI capture unavailable for $name: ${error.message}"
            } finally {
                if (!keepOpen) shell("cmd statusbar collapse")
            }
        }
        fun expectStyle(title: String, color: Int, template: Class<out Notification.Style>): Notification {
            return try {
                await("$title style ${template.simpleName} color=${color.toUInt().toString(16)}") {
                    notice()?.notification?.takeIf {
                        it.extras.getCharSequence(Notification.EXTRA_TITLE) == title && it.color == color &&
                            it.extras.getString(Notification.EXTRA_TEMPLATE) == template.name
                    }
                }
            } catch (error: IllegalStateException) {
                val actual = notice()?.notification
                error("${error.message}; actual=${actual?.extras?.getCharSequence(Notification.EXTRA_TITLE)} " +
                    "style=${actual?.extras?.getString(Notification.EXTRA_TEMPLATE)} " +
                    "color=${actual?.color?.toUInt()?.toString(16)}; recent=${reports.takeLast(5)}")
            }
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
            assertTrue(n.extras.getCharSequence(Notification.EXTRA_TEXT).toString().contains("Smart Resume waiting"))
            assertEquals(listOf("Resume now", "Stay paused"), n.actions.map { it.title.toString() })
            assertTrue(n.actions.first().isAuthenticationRequired)
            assertTrue(n.actions.first().actionIntent.isImmutable)
            assertEquals(Notification.VISIBILITY_PRIVATE, n.visibility)
            assertEquals("Notification details are hidden.", n.publicVersion.extras.getCharSequence(Notification.EXTRA_TEXT))
            assertNull(n.publicVersion.actions)
            assertNull(n.publicVersion.bigContentView)
        }

        fun assertClockText(n: Notification, key: String, expected: String) {
            assertTrue(n.extras.getCharSequence(key).toString().contains(expected))
        }

        try {
            system(false)
            configureAppearance("violet/light")
            val paletteRenderer = ScheduleNotifications(context, delivery, log = reports::add)
            for ((systemDark, appMode) in listOf(false to "dark", true to "light")) {
                system(systemDark)
                for (palette in listOf("violet", "blue", "mint")) {
                    configureAppearance("$palette/$appMode")
                    val variant = "$palette-$appMode"
                    publish(paletteRenderer, state = active, window = pausedWindow.copy(id = "palette-$variant"))
                    val lightColor = when (palette) {
                        "blue" -> R.color.notice_blue_light_accent
                        "mint" -> R.color.notice_mint_light_accent
                        else -> R.color.notice_violet_light_accent
                    }
                    val darkColor = when (palette) {
                        "blue" -> R.color.notice_blue_dark_accent
                        "mint" -> R.color.notice_mint_dark_accent
                        else -> R.color.notice_violet_dark_accent
                    }
                    val iconColor = context.getColor(if (appMode == "dark") darkColor else lightColor)
                    val n = expectStyle("Airplane mode on", iconColor, Notification.DecoratedCustomViewStyle::class.java)
                    assertClockText(n, Notification.EXTRA_TEXT, clock)
                    assertClockText(n, Notification.EXTRA_BIG_TEXT, clock)
                    assertEquals("Scheduled off at $clock.", n.extras.getCharSequence(Notification.EXTRA_TEXT).toString())
                    assertEquals(R.layout.notice_clock_compact, n.contentView.layoutId)
                    assertEquals(R.layout.notice_clock_expanded, n.bigContentView.layoutId)
                    capture("$variant-collapsed", "Airplane mode on", collapsed = true)
                    if (variant == "violet-dark" || !probe) capture("$variant-expanded", "Airplane mode on", expanded = true)
                    reports += "API ${Build.VERSION.SDK_INT} $variant systemDark=$systemDark clock=$clock"
                    if (probe) break
                }
                if (!probe) {
                    configureAppearance("blue/system")
                    val mode = if (systemDark) "dark" else "light"
                    publish(paletteRenderer, state = active, window = pausedWindow.copy(id = "system-$mode"))
                    val color = context.getColor(if (systemDark) R.color.notice_blue_dark_accent else R.color.notice_blue_light_accent)
                    expectStyle("Airplane mode on", color, Notification.DecoratedCustomViewStyle::class.java)
                    capture("system-$mode-collapsed", "Airplane mode on", collapsed = true)
                    capture("system-$mode-expanded", "Airplane mode on", expanded = true)
                }
            }

            if (!probe) {
                // Match the app and system appearance in the 1.13.1 comparison capture.
                system(false)
                configureAppearance("violet/dark")
            }
            publish(paletteRenderer)
            val pausedNotice = card("Session paused").notification
            assertPaused(pausedNotice)
            assertClockText(pausedNotice, Notification.EXTRA_TEXT, clock)
            assertClockText(pausedNotice, Notification.EXTRA_BIG_TEXT, clock)
            capture("paused-collapsed", "Session paused", collapsed = true)
            capture("paused-expanded", "Session paused", "Stay paused")


            if (!comparisonOnly && !probe) {
                system(true)
                val earlyElapsed = SystemClock.elapsedRealtime() + 2 * RESUME_MINUTE
                val early = pausedWindow.copy(id = "early", resumeRequest = ResumeRequest.create(
                    ResumePolicy.SMART, "theme-pause", 1, earlyElapsed - 5 * RESUME_MINUTE, 5))
                publish(paletteRenderer, window = early)
                val earliest = await("automatic-resume timing") {
                    notice()?.notification?.takeIf { it.extras.getCharSequence(Notification.EXTRA_TEXT)
                        .toString().startsWith("Smart Resume after ") }
                }
                val earlyText = earliest.extras.getCharSequence(Notification.EXTRA_TEXT).toString()
                assertClockText(earliest, Notification.EXTRA_TEXT, earlyText.removePrefix("Smart Resume after ").removeSuffix("."))
                assertClockText(earliest, Notification.EXTRA_BIG_TEXT, clock)
                // Same persisted interruption and notification ID across a process-independent
                // renderer recreation and a preference change. No post or timeout reset.
                configureAppearance("violet/light")
                val renderer = ScheduleNotifications(context, delivery, log = reports::add)
                publish(renderer)
                expectStyle("Session paused", context.getColor(R.color.notice_violet_light_accent),
                    Notification.DecoratedCustomViewStyle::class.java)
                val before = card("Session paused")
                val initialPosts = reports.count { it.startsWith("Notification posted") }
                capture("live-before", "Session paused", "Stay paused", keepOpen = true)
                for (preference in listOf("blue/light", "violet/dark", "mint/dark")) configureAppearance(preference)
                publish(ScheduleNotifications(context, delivery, log = reports::add))
                val retained = card("Session paused")
                assertEquals(initialPosts, reports.count { it.startsWith("Notification posted") })
                assertEquals(before.postTime, retained.postTime)
                assertEquals(before.notification.timeoutAfter, retained.notification.timeoutAfter)
                assertEquals(before.notification.actions.first().actionIntent, retained.notification.actions.first().actionIntent)
                assertEquals(before.notification.color, retained.notification.color)
                capture("live-retained", "Session paused", "Stay paused")
                // Leave the existing notification posted while Android changes its own shade theme.
                system(false)
                capture("live-system-change", "Session paused", "Stay paused")
                assertEquals(initialPosts, reports.count { it.startsWith("Notification posted") })
                assertEquals(before.notification.timeoutAfter, card("Session paused").notification.timeoutAfter)
                val settlingFrame = active.copy(pendingOn = true, command = ModeCommand(
                    "starting", true, now, CommandPhase.RUNNING, CommandPurpose.SCHEDULE_START,
                ))
                publish(renderer, settlingFrame)
                assertNull(card("Resuming…").notification.actions)
                val settled = active.copy(command = ModeCommand(
                    "confirmed", true, now, CommandPhase.SETTLING, CommandPurpose.SCHEDULE_START,
                ))
                publish(renderer, settled)
                val confirmed = card("Airplane mode on")
                assertEquals(context.getColor(R.color.notice_mint_dark_accent), confirmed.notification.color)
                assertEquals(before.id, confirmed.id)
                capture("settled", "Airplane mode on", collapsed = true)

                publish(renderer, window = pausedWindow.copy(stayPaused = true, resumeRequest = null))
                val stayed = card("Session paused").notification
                assertEquals("Auto-resume is off for this session.", stayed.extras.getCharSequence(Notification.EXTRA_TEXT).toString())
                assertEquals(listOf("Resume now"), stayed.actions.map { it.title.toString() })
                capture("stay-paused", "Session paused", "Resume now")

                // Recovery remains a separate OS notification. System mode uses Android's appearance.
                system(true)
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
                removed(ScheduleNotifications.PROBLEM_ID)
                val afterProblemDismissed = reports.count { it.startsWith("Notification posted") }
                configureAppearance("mint/dark")
                publish(renderer, failure, null, done, end)
                assertEquals(afterProblemDismissed, reports.count { it.startsWith("Notification posted") })
                assertNull(notice(ScheduleNotifications.PROBLEM_ID))

                delivery.edit().putBoolean("notifications", true).apply()
                publish(renderer, SessionState(observed = false), null, done, end.plusSeconds(1))
                val receipt = card("Airplane mode off", ScheduleNotifications.UPDATE_ID)
                assertEquals("Session finished.", receipt.notification.extras.getCharSequence(Notification.EXTRA_TEXT).toString())
                capture("finished", "Airplane mode off", collapsed = true)
                configureAppearance("blue/dark")
                publish(renderer, SessionState(observed = false), null, done, end.plusSeconds(2))
                assertEquals(receipt.postTime, card("Airplane mode off", ScheduleNotifications.UPDATE_ID).postTime)
                manager.cancel(ScheduleNotifications.UPDATE_ID)
                removed(ScheduleNotifications.UPDATE_ID)
                val afterReceiptDismissed = reports.count { it.startsWith("Notification posted") }
                configureAppearance("mint/light")
                publish(renderer, SessionState(observed = false), null, done, end.plusSeconds(3))
                assertEquals(afterReceiptDismissed, reports.count { it.startsWith("Notification posted") })
                assertNull(notice(ScheduleNotifications.UPDATE_ID))

                val rendererAppearance = NotificationAppearance(context, reports::add)
                val landscape = Configuration(context.resources.configuration).apply {
                    orientation = Configuration.ORIENTATION_LANDSCAPE
                }
                assertFalse(rendererAppearance.supportsClockContent(landscape))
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
                    "Recovery dismissal and finished receipt were preserved. Native template used at 320dp and 165%."
                // The next instrumentation process starts cold with this preset saved.
                configureAppearance("mint/light")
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
