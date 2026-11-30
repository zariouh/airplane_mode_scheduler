package com.airplane.scheduler

import android.app.AlarmManager
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.platform.app.InstrumentationRegistry

/** Provision the disposable AVD's real special access before simulating a confirmed session.
 * Some API 35 images reset an install-time package app-op when the app first starts. */
internal fun requireFixturePermissions(context: Context) {
    require(Build.HARDWARE in setOf("ranchu", "goldfish"))
    val ui = InstrumentationRegistry.getInstrumentation().uiAutomation
    fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(ui.executeShellCommand(command))
        .bufferedReader().use { it.readText().trim() }
    val pkg = context.packageName
    require(pkg == "com.airplane.scheduler")
    val alarms = requireNotNull(context.getSystemService(AlarmManager::class.java))
    fun exact() = Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()
    fun waitFor(check: () -> Boolean): Boolean {
        val until = SystemClock.elapsedRealtime() + 5000
        while (!check() && SystemClock.elapsedRealtime() < until) SystemClock.sleep(100)
        return check()
    }
    if (!exact()) {
        shell("cmd appops set --uid $pkg SCHEDULE_EXACT_ALARM allow")
        shell("cmd appops set $pkg SCHEDULE_EXACT_ALARM allow")
    }
    if (!waitFor(::exact)) {
        // Exercise the stock special-access screen on images that ignore the shell grant.
        shell("am start -W -a android.settings.REQUEST_SCHEDULE_EXACT_ALARM -d package:$pkg")
        fun permissionSwitch(node: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
            if (node == null) return null
            if (node.isCheckable && node.isEnabled) return node
            for (i in 0 until node.childCount) permissionSwitch(node.getChild(i))?.let { return it }
            return null
        }
        try {
            check(waitFor { permissionSwitch(ui.rootInActiveWindow) != null }) { "Android special-access switch unavailable" }
            val control = requireNotNull(permissionSwitch(ui.rootInActiveWindow))
            if (!control.isChecked) {
                var target: AccessibilityNodeInfo? = control
                while (target != null && !target.isClickable) target = target.parent
                check(target?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true)
            }
            check(waitFor(::exact)) { "Android did not grant exact alarms: ${shell("cmd appops get $pkg SCHEDULE_EXACT_ALARM")}" }
        } finally {
            shell("input keyevent KEYCODE_HOME")
        }
    }
    if (Build.VERSION.SDK_INT >= 33) shell("pm grant $pkg android.permission.POST_NOTIFICATIONS")
    check(requireNotNull(context.getSystemService(NotificationManager::class.java)).areNotificationsEnabled())
}
