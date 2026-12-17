package com.airplane.scheduler

import android.app.ActivityManager
import android.content.SharedPreferences
import android.content.Context
import android.os.Build
import android.os.Process
import java.time.Instant

/** Bounded, local engine trace. Do not add user content or raw shell output. */
internal class SchedulerDiagnostics(private val prefs: SharedPreferences, private val context: Context) {
    @Synchronized
    fun add(message: String) {
        val line = "${Instant.now()} ${message.replace('\n', ' ').take(480)}"
        val previous = prefs.getString(KEY, "").orEmpty()
        val report = (previous.lineSequence().filter(String::isNotBlank).toList() + line)
            .takeLast(160).joinToString("\n")
        val edit = prefs.edit().putString(KEY, report)
        // Keep decisions and outcomes independent of verbose transport sampling.
        if (LIFECYCLE_EVENTS.any(message::startsWith)) {
            val history = prefs.getString(LIFECYCLE, "").orEmpty().lineSequence().filter(String::isNotBlank)
            edit.putString(LIFECYCLE, (history.toList() + line).takeLast(64).joinToString("\n"))
        }
        edit.apply()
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

    fun processHistory(): String = buildString {
        appendLine()
        appendLine("Resume lifecycle (UTC)")
        appendLine(prefs.getString(LIFECYCLE, "").orEmpty())
        append(ObserverEvents(context).report())
        appendLine("Scheduler pid=${Process.myPid()} startedElapsed=${Process.getStartElapsedRealtime()}")
        if (Build.VERSION.SDK_INT >= 30) {
            val manager = context.getSystemService(ActivityManager::class.java)
            runCatching { manager?.getHistoricalProcessExitReasons(context.packageName, 0, 6) }
                .getOrNull().orEmpty().forEach {
                    appendLine("Process exit pid=${it.pid} process=${it.processName} " +
                        "at=${Instant.ofEpochMilli(it.timestamp)} reason=${it.reason} status=${it.status}")
                }
        }
    }

    private companion object {
        val LIFECYCLE_EVENTS = listOf(
            "Smart Resume observer", "Smart Resume deferred job fallback", "Smart Resume settling",
            "Detection ", "Content job delivered", "Content observation", "Auto-resume requested", "Auto-resume evaluated",
            "Auto-resume not created", "Auto-resume command", "Auto-resume decision",
            "Automatic ON ", "Consumed completion", "Ownership released", "Interruption detected",
            "Auto-resume cancelled", "Auto-resume suppressed",
        )
        const val LIFECYCLE = "boundedResumeLifecycle"
        const val KEY = "boundedDiagnosticTrace"
    }
}
