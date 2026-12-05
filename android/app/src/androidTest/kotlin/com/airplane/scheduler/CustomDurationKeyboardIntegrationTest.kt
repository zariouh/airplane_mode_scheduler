package com.airplane.scheduler

import android.accessibilityservice.AccessibilityServiceInfo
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
import kotlin.math.abs
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CustomDurationKeyboardIntegrationTest {
    @Test fun realKeyboardOpensClosesAndLeavesTheDraftInTheSameDialog() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("customKeyboardFixture") == "true")
        require(Build.HARDWARE in setOf("ranchu", "goldfish") && Build.VERSION.SDK_INT >= 30)
        val instrument = InstrumentationRegistry.getInstrumentation()
        val context = instrument.targetContext
        val ui = instrument.uiAutomation
        requireFixturePermissions(context)
        LaunchSetupStore(context).save(LaunchStage.COMPLETE)
        val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
        check(prefs.edit().putBoolean("rootAllowed", true).putString("switchingCapability", "supported").commit())
        fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(ui.executeShellCommand(command))
            .bufferedReader().use { it.readText() }
        shell("cmd connectivity airplane-mode disable")
        ui.serviceInfo = ui.serviceInfo.apply {
            flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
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
        val decor = activity.window.decorView
        fun visibleIme(): Boolean {
            var visible = false
            instrument.runOnMainSync { visible = decor.rootWindowInsets?.isVisible(WindowInsets.Type.ime()) == true }
            return visible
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
            tap(await("Custom duration choice") { labelled("Custom duration") })
            val initialFields = await("Hours and Minutes") { fields().takeIf { it.size == 2 } }
            assertEquals(listOf("0", "30"), initialFields.map { it.text.toString() })
            val before = bounds(initialFields.last())
            tap(initialFields.last())
            await("visible Android IME") { true.takeIf { visibleIme() } }
            ui.waitForIdle(120, 4000)
            val focused = await("focused Minutes above the keyboard") {
                fields().firstOrNull { it.isFocused }
            }
            val open = bounds(focused)
            assertTrue("Minutes moved from $before to $open", abs(before.top - open.top) <= 3)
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
            assertTrue(abs(before.top - bounds(closed.last()).top) <= 3)
            tap(await("Back to presets") { labelled("Back to presets") })
            await("restored presets") { labelled("15 minutes") }
            assertTrue(fields().isEmpty())
            tap(await("Cancel") { labelled("Cancel") })
            await("Schedules") { labelled("Schedules") }
            assertNull(TemporarySchedules.read(prefs).quick)
            instrument.runOnMainSync { decor.viewTreeObserver.removeOnPreDrawListener(listener) }
            File(context.getExternalFilesDir(null), "custom-duration-ime.txt").writeText(
                "Real Android IME on API ${Build.VERSION.SDK_INT}\n" +
                    "Minutes field top (pixels) before/open/closed: ${before.top}/${open.top}/${bounds(closed.last()).top}\n" +
                    samples.joinToString(prefix = "IME inset frames (uptime ms, px): ", separator = ", ") { "${it.first}:${it.second}" } +
                    "\nBack restored presets. Cancel created no Quick session.\n",
            )
        } finally {
            instrument.runOnMainSync {
                decor.viewTreeObserver.removeOnPreDrawListener(listener)
                activity.finish()
            }
        }
    }
}
