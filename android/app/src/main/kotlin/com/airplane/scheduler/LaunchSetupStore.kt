package com.airplane.scheduler

import android.content.Context
import java.io.File

/** Application presentation state. It is never used as permission to switch. */
internal class LaunchSetupStore(private val context: Context) {
    private val prefs = context.getSharedPreferences("launch_setup", Context.MODE_PRIVATE)

    fun stage(): LaunchStage = synchronized(lock) {
        val prior = prefs.getString("stage", null)
        if (prior != null) return@synchronized LaunchStage.entries.firstOrNull { it.wire == prior } ?: LaunchStage.COMPLETE
        val info = runCatching {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, 0)
        }.getOrNull()
        val savedData = context.getDatabasePath(DatabaseHelper.NAME).exists() ||
            File(context.filesDir, "datastore/FlutterSharedPreferences.preferences_pb").length() > 0 ||
            context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .contains("flutter.appearance.v1")
        val stage = firstStage(info?.firstInstallTime, info?.lastUpdateTime, savedData)
        save(stage)
        stage
    }

    fun save(stage: LaunchStage) = synchronized(lock) {
        check(prefs.edit().putString("stage", stage.wire).commit()) { "Could not save setup progress" }
    }

    /** A cancelled or denied onboarding prompt leads to the Android settings link. */
    fun claimNotificationPrompt(): Boolean = synchronized(lock) {
        if (prefs.getBoolean("notificationPrompted", false)) return@synchronized false
        prefs.edit().putBoolean("notificationPrompted", true).commit()
    }

    companion object {
        private val lock = Any()
    }
}

internal enum class LaunchStage {
    WELCOME, ROOT, ALARMS, NOTIFICATIONS, REVIEW, SKIPPED, COMPLETE;
    val wire get() = name.lowercase()
}

internal fun firstStage(installed: Long?, updated: Long?, savedData: Boolean): LaunchStage =
    if (installed != null && installed > 0 && installed == updated && !savedData) LaunchStage.WELCOME else LaunchStage.COMPLETE
