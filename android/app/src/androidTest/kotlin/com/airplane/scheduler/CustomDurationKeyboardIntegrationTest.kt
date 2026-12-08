package com.airplane.scheduler

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.view.ViewTreeObserver
import android.view.WindowInsets
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.time.ZonedDateTime
import kotlin.math.abs
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CustomDurationKeyboardIntegrationTest {
    @Test fun presetAndCustomPanesStayCenteredAroundTheRealKeyboard() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("customKeyboardFixture") == "true")
        require(Build.HARDWARE in setOf("ranchu", "goldfish") && Build.VERSION.SDK_INT >= 30)
        val instrument = InstrumentationRegistry.getInstrumentation()
        val context = instrument.targetContext
        val ui = instrument.uiAutomation
        requireFixturePermissions(context)
        LaunchSetupStore(context).save(LaunchStage.COMPLETE)
        val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
        check(prefs.edit().putBoolean("rootAllowed", true).putString("switchingCapability", "supported").commit())
        val now = ZonedDateTime.now()
        val later = now.plusHours(8)
        val start = later.withHour(later.hour / 4 * 4).withMinute(0)
        fun time(at: ZonedDateTime) = """{"hour":${at.hour},"minute":${at.minute}}"""
        DatabaseHelper(context).use { db ->
            db.save(SchedulePreset.WIND_DOWN.defaults() + mapOf("name" to "Preview schedule",
                "enableTime" to time(start), "disableTime" to time(start.plusHours(3))), now.toInstant())
        }
        fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(ui.executeShellCommand(command))
            .bufferedReader().use { it.readText() }
        shell("cmd connectivity airplane-mode disable")
        ui.serviceInfo = ui.serviceInfo.apply {
            flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS or
                AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
        }
        val activity = instrument.startActivitySync(
            Intent(Intent.ACTION_MAIN).setClass(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        fun appNodes(): List<AccessibilityNodeInfo> {
            val root = ui.windows.mapNotNull { it.root }.firstOrNull { it.packageName == context.packageName }
                ?: ui.rootInActiveWindow?.takeIf { it.packageName == context.packageName }
            return buildList {
                fun visit(node: AccessibilityNodeInfo?) {
                    if (node == null) return
                    add(node)
                    for (index in 0 until node.childCount) visit(node.getChild(index))
                }
                visit(root)
            }
        }
        fun labelled(label: String) = appNodes().firstOrNull { node ->
            sequenceOf(node.text, node.contentDescription, node.tooltipText)
                .any { it?.toString()?.lines()?.contains(label) == true }
        }
        fun <T : Any> await(name: String, get: () -> T?): T {
            val deadline = SystemClock.uptimeMillis() + 12_000
            do {
                get()?.let { return it }
                SystemClock.sleep(100)
            } while (SystemClock.uptimeMillis() < deadline)
            error("Could not find $name")
        }
        fun bounds(node: AccessibilityNodeInfo) = Rect().also(node::getBoundsInScreen)
        fun tap(node: AccessibilityNodeInfo) {
            val rect = bounds(node)
            shell("input tap ${rect.centerX()} ${rect.centerY()}")
        }
        fun fields() = appNodes().filter { it.isEditable && it.isVisibleToUser }.sortedBy { bounds(it).left }
        fun dialogSurface() = appNodes().firstOrNull {
            it.viewIdResourceName?.substringAfterLast('/') == "temporary-schedule-dialog" && it.isVisibleToUser
        }
        fun dialogBounds() = bounds(await("temporary scheduling dialog surface", ::dialogSurface))
        fun dismissDialog() {
            assertNotNull(dialogSurface())
            shell("input keyevent KEYCODE_BACK")
            await("temporary scheduling dialog dismissed") { true.takeIf { dialogSurface() == null } }
        }
        val decor = activity.window.decorView
        fun visibleIme(): Boolean {
            var visible = false
            instrument.runOnMainSync { visible = decor.rootWindowInsets?.isVisible(WindowInsets.Type.ime()) == true }
            return visible
        }
        fun openIme(name: String) {
            // Accessibility nodes are snapshots. Resolve the field at tap time,
            // after the dialog or keyboard has finished moving its bounds.
            repeat(3) {
                val minutes = await("current Minutes field") { fields().getOrNull(1) }
                tap(minutes)
                val until = SystemClock.uptimeMillis() + 1_800
                while (SystemClock.uptimeMillis() < until) {
                    if (visibleIme()) return
                    SystemClock.sleep(100)
                }
            }
            await(name) { true.takeIf { visibleIme() } }
        }
        fun keyboardTop(): Int {
            var top = 0
            instrument.runOnMainSync {
                top = activity.windowManager.currentWindowMetrics.bounds.bottom -
                    (decor.rootWindowInsets?.getInsets(WindowInsets.Type.ime())?.bottom ?: 0)
            }
            return top
        }
        fun sameCenter(first: Rect, second: Rect) {
            assertEquals("Dialog width", first.width(), second.width())
            assertEquals("Dialog horizontal center", first.centerX(), second.centerX())
            assertTrue("Dialog centers differ: $first, $second", abs(first.centerY() - second.centerY()) <= 3)
        }
        fun exercisePreviews(confirm: String, delay: Boolean) {
            val before = dialogBounds()
            val sequence = listOf("15 minutes" to "15 min later", "1 hour" to "1 hr later",
                "30 minutes" to "30 min later", "2 hours" to "2 hr later", "30 minutes" to "30 min later")
            for ((choice, phrase) in sequence) {
                tap(await(choice) { labelled(choice) })
                await("validated $choice") {
                    labelled(confirm)?.takeIf { it.isEnabled && labelled(choice)?.isSelected == true &&
                        (!delay || labelled(phrase) != null) }
                }
                assertEquals(before, dialogBounds())
                assertNull(labelled("Updating preview…"))
            }
        }
        val samples = mutableListOf<Pair<Long, Int>>()
        val started = SystemClock.uptimeMillis()
        val listener = ViewTreeObserver.OnPreDrawListener {
            val bottom = decor.rootWindowInsets?.getInsets(WindowInsets.Type.ime())?.bottom ?: 0
            if (samples.lastOrNull()?.second != bottom) samples.add(SystemClock.uptimeMillis() - started to bottom)
            true
        }
        instrument.runOnMainSync { decor.viewTreeObserver.addOnPreDrawListener(listener) }
        try {
            tap(await("Quick session") { labelled("Quick session") })
            await("validated Quick session") { labelled("Start session")?.takeIf { it.isEnabled } }
            ui.waitForIdle(150, 4000)
            exercisePreviews("Start session", delay = false)
            val customChoice = await("Custom duration choice") { labelled("Custom duration") }
            val presets = dialogBounds()
            tap(customChoice)
            val initialFields = await("Hours and Minutes") { fields().takeIf { it.size == 2 } }
            ui.waitForIdle(150, 4000)
            val custom = dialogBounds()
            sameCenter(presets, custom)
            assertTrue("Custom pane should be shorter: $presets, $custom", custom.height() < presets.height())
            assertEquals(listOf("0", "30"), initialFields.map { it.text.toString() })
            openIme("visible Android IME")
            ui.waitForIdle(120, 4000)
            val focused = await("focused Minutes above the keyboard") {
                fields().firstOrNull { it.isFocused }
            }
            val open = bounds(focused)
            val keyboard = dialogBounds()
            assertTrue("Dialog should move into the available viewport: $custom, $keyboard", keyboard.centerY() < custom.centerY())
            assertEquals(custom.centerX(), keyboard.centerX())
            assertEquals(custom.width(), keyboard.width())
            assertTrue("Dialog and focused field must fit above the IME", keyboard.bottom <= keyboardTop() && keyboard.contains(open))
            assertTrue(keyboard.contains(bounds(await("visible Start session") { labelled("Start session") })))
            val image = checkNotNull(ui.takeScreenshot())
            File(context.getExternalFilesDir(null), "custom-duration-ime.png").outputStream().use {
                assertTrue(image.compress(Bitmap.CompressFormat.PNG, 100, it))
            }
            image.recycle()
            shell("input keyevent KEYCODE_BACK")
            await("hidden Android IME") { true.takeIf { !visibleIme() } }
            ui.waitForIdle(120, 4000)
            val closed = await("same custom duration after closing the keyboard") {
                fields().takeIf { it.size == 2 }
            }
            assertEquals(listOf("0", "30"), closed.map { it.text.toString() })
            val restored = dialogBounds()
            sameCenter(custom, restored)
            check(prefs.edit().putBoolean("sessionControls", true).commit())
            val sampleAt = now.toInstant()
            val end = sampleAt.plusSeconds(3600L)
            val sample = SchedulePlan(setOf("navigation-fixture"), emptyList(), null, end)
            ScheduleNotifications(context, prefs) {}.render(SessionState(owned = true, observed = true),
                ObservationWindow.start("navigation-fixture", sampleAt, SystemClock.elapsedRealtime(), 1, sample),
                sample, end, sampleAt, true, true, ResumePolicy.MANUAL, fresh = true)
            val manager = context.getSystemService(NotificationManager::class.java)!!
            await("notification body action") { manager.activeNotifications.firstOrNull {
                it.id == ScheduleNotifications.SESSION_ID
            }?.notification?.contentIntent }.send()
            ui.waitForIdle(150, 4000)
            assertFalse(activity.isFinishing || activity.isDestroyed)
            assertEquals(listOf("0", "30"), await("draft retained after notification tap") {
                fields().takeIf { it.size == 2 }
            }.map { it.text.toString() })
            manager.cancel(ScheduleNotifications.SESSION_ID)
            openIme("reopened Android IME")
            ui.waitForIdle(120, 4000)
            tap(await("Back to presets") { labelled("Back to presets") })
            await("IME closed by the dialog back arrow") { true.takeIf { !visibleIme() } }
            await("restored presets") { labelled("15 minutes") }
            ui.waitForIdle(150, 4000)
            sameCenter(presets, dialogBounds())
            assertTrue(fields().isEmpty())
            dismissDialog()
            assertNull(TemporarySchedules.read(prefs).quick)
            tap(await("schedule options") { labelled("Options for Preview schedule") })
            tap(await("delay menu item") { labelled("Delay next start") })
            await("validated Delay next start") { labelled("Delay start")?.takeIf { it.isEnabled } }
            ui.waitForIdle(150, 4000)
            exercisePreviews("Delay start", delay = true)
            dismissDialog()
            assertTrue(TemporarySchedules.read(prefs).exceptions.isEmpty())
            instrument.runOnMainSync { decor.viewTreeObserver.removeOnPreDrawListener(listener) }
            File(context.getExternalFilesDir(null), "custom-duration-ime.txt").writeText(
                "Real Android IME on API ${Build.VERSION.SDK_INT}\n" +
                    "Dialog bounds (pixels), presets/custom/IME/closed: $presets / $custom / $keyboard / $restored\n" +
                    "Focused Minutes bounds with IME: $open\n" +
                    samples.joinToString(prefix = "IME inset frames (uptime ms, px): ", separator = ", ") { "${it.first}:${it.second}" } +
                    "\nBack closed the IME and restored presets. Both duration sequences validated with stable bounds. " +
                    "A notification tap preserved the custom dialog and entered values. " +
                    "Dismissing created no Quick session or schedule exception.\n",
            )
        } finally {
            instrument.runOnMainSync {
                decor.viewTreeObserver.removeOnPreDrawListener(listener)
                activity.finish()
            }
        }
    }
}
