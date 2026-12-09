package com.airplane.scheduler

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.UiAutomation
import android.graphics.Rect
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.view.accessibility.AccessibilityNodeInfo
import java.io.File

/** Capture Android's compositor only after SystemUI exposes both visible notification labels. */
internal fun captureNotificationShade(ui: UiAutomation, output: File, expectedTitle: String,
    expectedAction: String? = null, collapsed: Boolean = false, tapAction: Boolean = false, requireExpanded: Boolean = false) {
    require(!tapAction || expectedAction != null)
    fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(ui.executeShellCommand(command))
        .bufferedReader().use { it.readText() }
    ui.serviceInfo = ui.serviceInfo.apply {
        flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS or AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
    }
    fun nodes(root: AccessibilityNodeInfo?): Sequence<AccessibilityNodeInfo> = sequence {
        if (root != null) {
            yield(root)
            for (i in 0 until root.childCount) yieldAll(nodes(root.getChild(i)))
        }
    }
    fun systemNodes() = ui.windows.asSequence().mapNotNull { it.root }
        .filter { it.packageName == "com.android.systemui" }.flatMap(::nodes).filter { it.isVisibleToUser }
    fun matches(node: AccessibilityNodeInfo, text: String) =
        node.text?.toString()?.equals(text, true) == true || node.contentDescription?.toString()?.equals(text, true) == true
    val size = Regex("""(\d+)x(\d+)""").findAll(shell("wm size")).last().destructured
    val x = size.component1().toInt() / 3
    val h = size.component2().toInt()
    shell("cmd statusbar expand-notifications")
    val until = SystemClock.elapsedRealtime() + 25_000
    var lastGesture = 0L
    while (SystemClock.elapsedRealtime() < until) {
        val visible = systemNodes().toList()
        val title = visible.firstOrNull { matches(it, expectedTitle) }
        val action = expectedAction?.let { text -> visible.firstOrNull { matches(it, text) } }
        val expandedBody = visible.any { it.viewIdResourceName?.substringAfterLast('/') in setOf("big_text", "notice_clock_expanded_title") }
        if (title != null && (expectedAction == null || action != null) && (!requireExpanded || expandedBody)) {
            val collapse = if (collapsed) visible.firstOrNull {
                it.isClickable && it.contentDescription?.startsWith("Collapse", true) == true &&
                    it.viewIdResourceName?.endsWith("/expand_button") == true
            } else null
            if (collapse?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true) {
                SystemClock.sleep(300)
                continue
            }
            SystemClock.sleep(400)
            ParcelFileDescriptor.AutoCloseInputStream(ui.executeShellCommand("screencap -p")).use { input ->
                output.outputStream().use { input.copyTo(it) }
            }
            if (tapAction && action != null) {
                val bounds = Rect().also(action::getBoundsInScreen)
                shell("input tap ${bounds.centerX()} ${bounds.centerY()}")
            }
            return
        }
        if (SystemClock.elapsedRealtime() - lastGesture > 1800) {
            lastGesture = SystemClock.elapsedRealtime()
            if (visible.any { matches(it, "Display brightness") }) {
                shell("cmd statusbar collapse")
                SystemClock.sleep(250)
                shell("cmd statusbar expand-notifications")
            } else if (title == null) {
                shell("cmd statusbar expand-notifications")
                if (visible.none { it.viewIdResourceName?.contains("notification_stack") == true }) {
                    shell("input swipe $x 1 $x ${h * 3 / 4} 450")
                }
            } else {
                var row: AccessibilityNodeInfo? = title.parent
                var expand: AccessibilityNodeInfo? = null
                while (row != null && expand == null) {
                    expand = nodes(row).firstOrNull { it.isClickable &&
                        it.contentDescription?.startsWith("Expand", true) == true }
                    row = row.parent
                }
                if (expand?.performAction(AccessibilityNodeInfo.ACTION_CLICK) != true) {
                    val bounds = Rect().also(title::getBoundsInScreen)
                    // A visible expanded title can still have actions below the viewport.
                    val lower = (bounds.bottom + h / 5).coerceAtMost(h * 9 / 10)
                    shell("input swipe ${bounds.centerX()} $lower ${bounds.centerX()} ${bounds.top} 400")
                }
            }
        }
        SystemClock.sleep(250)
    }
    error("SystemUI did not expose $expectedTitle and $expectedAction: " +
        systemNodes().mapNotNull { it.text?.toString() }.take(35).joinToString())
}
