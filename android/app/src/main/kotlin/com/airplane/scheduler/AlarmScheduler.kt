package com.airplane.scheduler

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import java.time.Instant

internal object AlarmIdentity {
    // PendingIntent identity ignores extras. The path carries the full UUID and edge.
    fun schedule(context: Context, id: String, edge: Edge): Uri {
        val builder = Uri.Builder().scheme("scheduler").authority(context.packageName)
        AlarmKey(id, edge).segments.forEach(builder::appendPath)
        return builder.build()
    }

    fun recovery(context: Context, type: String): Uri =
        Uri.Builder().scheme("scheduler").authority(context.packageName)
            .appendPath("recovery").appendPath(type).build()
}

internal class AlarmScheduler(private val context: Context) {
    private val manager = requireNotNull(context.getSystemService(AlarmManager::class.java))

    fun hasExactAccess(): Boolean = Build.VERSION.SDK_INT < 31 || manager.canScheduleExactAlarms()

    fun register(transition: Transition, generation: String): Boolean {
        val rule = transition.rule
        val uri = AlarmIdentity.schedule(context, rule.id, transition.edge)
        val intent = intent(uri).apply { putExtra(GENERATION, generation) }
        return setExact(intent, transition.at)
    }

    fun cancel(id: String, edge: Edge) = cancel(intent(AlarmIdentity.schedule(context, id, edge)))

    fun setRecovery(type: String, at: Instant?, allowInexact: Boolean = false): Boolean {
        val intent = intent(AlarmIdentity.recovery(context, type))
        if (at == null) {
            cancel(intent)
            return true
        }
        if (setExact(intent, at)) return true
        if (!allowInexact) return false
        return runCatching {
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.toEpochMilli(), pending(intent, PendingIntent.FLAG_UPDATE_CURRENT)!!)
        }.isSuccess
    }

    private fun setExact(intent: Intent, at: Instant): Boolean = runCatching {
        if (!hasExactAccess() || at <= Instant.now()) return false
        manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.toEpochMilli(), pending(intent, PendingIntent.FLAG_UPDATE_CURRENT)!!)
    }.isSuccess

    private fun intent(uri: Uri) = Intent(context, AlarmReceiver::class.java).setAction(ACTION).setData(uri)

    private fun pending(intent: Intent, flags: Int) =
        PendingIntent.getBroadcast(context, 0, intent, flags or PendingIntent.FLAG_IMMUTABLE)

    private fun cancel(intent: Intent) {
        pending(intent, PendingIntent.FLAG_NO_CREATE)?.let {
            manager.cancel(it)
            it.cancel()
        }
    }

    companion object {
        const val ACTION = "com.airplane.scheduler.TRANSITION"
        const val GENERATION = "generation"
        const val RESTORE = "restore"
        const val RETRY = "retry"
        const val MUTATION = "mutation"
    }
}
