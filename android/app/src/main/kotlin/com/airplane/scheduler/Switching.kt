package com.airplane.scheduler

import android.content.ComponentName
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.SystemClock

internal enum class Switching(val wire: String, val label: String) {
    ROOT("root", "Root access"), NIGHT("nightzuku", "Nightzuku"), ASSISTANT("assistant", "Digital assistant");

    companion object {
        fun selected(prefs: SharedPreferences) = entries.single { it.wire == prefs.getString("switchingMethod", "root") }
    }

    // Durable access is distinct from a live connection during a cold alarm delivery.
    fun authorized(c: Context, prefs: SharedPreferences) = when (this) {
        ROOT -> prefs.getBoolean("rootAllowed", false)
        NIGHT -> Night.access(c)
        ASSISTANT -> AirAssistant.selected(c)
    }

    fun status(c: Context) = when (this) {
        ROOT -> "root"
        NIGHT -> Night.status(c)
        ASSISTANT -> when {
            !AirAssistant.supported(c) -> "unsupported"
            !AirAssistant.selected(c) -> "permission"
            AirAssistant.active == null -> "offline"
            else -> "ready"
        }
    }

    fun select(c: Context, prefs: SharedPreferences) {
        val assistant = ComponentName(c, AirAssistant::class.java)
        val pm = c.packageManager
        if (this == ASSISTANT) {
            pm.setComponentEnabledSetting(assistant, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
        }
        check(prefs.edit().putString("switchingMethod", wire).commit())
        if (this != ASSISTANT && pm.getComponentEnabledSetting(assistant) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
            pm.setComponentEnabledSetting(assistant, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
        }
    }
}

/** A single non-root command. The scheduler's last-moment checks run at actual dispatch. */
internal class SwitchRequest(
    val target: Boolean,
    val authorize: () -> Operation?,
    val dispatched: () -> Unit,
) {
    val until = SystemClock.elapsedRealtime() + 10_000
    fun expired() = SystemClock.elapsedRealtime() >= until
}
