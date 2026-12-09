package com.airplane.scheduler

import android.content.SharedPreferences
import android.content.Context
import android.os.Build
import java.time.Instant

/** Bounded, local engine trace. Do not add user content or raw shell output. */
internal class SchedulerDiagnostics(private val prefs: SharedPreferences, private val context: Context) {
    @Synchronized
    fun add(message: String) {
        val line = "${Instant.now()} ${message.replace('\n', ' ').take(480)}"
        val previous = prefs.getString(KEY, "").orEmpty()
        val report = (previous.lineSequence().filter(String::isNotBlank).toList() + line)
            .takeLast(160).joinToString("\n")
        prefs.edit().putString(KEY, report).apply()
    }

    fun report(state: SessionState, observed: Boolean?): String = buildString {
        @Suppress("DEPRECATION")
        val version = context.packageManager.getPackageInfo(context.packageName, 0)
        appendLine("Airplane Mode Scheduler diagnostic report (UTC)")
        @Suppress("DEPRECATION")
        val code = if (Build.VERSION.SDK_INT >= 28) version.longVersionCode else version.versionCode.toLong()
        appendLine("Android API ${Build.VERSION.SDK_INT}; version ${version.versionName}+$code")
        appendLine("Setting=$observed; radio or connectivity state=unverified")
        appendLine("Restoration owned=${state.owned}; retry=${state.retryCount} at ${state.retryAt}")
        appendLine("Pause=${state.overrideReason} until ${state.manualUntil}; command=${state.command}")
        appendLine("Broadcast state is an event hint. Android does not identify user intent here.")
        append(prefs.getString(KEY, "").orEmpty().ifBlank { "No trace entries yet." })
    }

    private companion object {
        const val KEY = "boundedDiagnosticTrace"
    }
}
