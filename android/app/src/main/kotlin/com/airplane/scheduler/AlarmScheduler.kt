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
    private val recovery = mutableMapOf<String, Instant>()

    fun hasExactAccess(): Boolean = Build.VERSION.SDK_INT < 31 || manager.canScheduleExactAlarms()

    fun register(transition: Transition, generation: String): Boolean {
        val rule = transition.rule
        val uri = AlarmIdentity.schedule(context, rule.id, transition.edge)
        val intent = intent(uri).apply { putExtra(GENERATION, generation) }
        return setExact(intent, transition.at)
    }

    fun cancel(id: String, edge: Edge): Boolean = cancel(intent(AlarmIdentity.schedule(context, id, edge)))

    fun setRecovery(type: String, at: Instant?, allowInexact: Boolean = false): Boolean {
        if (at != null && at <= Instant.now()) return false
        if (at != null && recovery[type] == at) return true
        val intent = intent(AlarmIdentity.recovery(context, type))
        if (at == null) {
            return cancel(intent).also { if (it) recovery.remove(type) }
        }
        val registered = if (type == RESTORE || type == RETRY) setAlarmClock(intent, at) else setExact(intent, at)
        val accepted = registered || allowInexact && runCatching {
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.toEpochMilli(), requireNotNull(pending(intent, 0)))
        }.isSuccess
        if (accepted) recovery[type] = at
        return accepted
    }

    fun expectedRecovery(type: String): Instant? = recovery[type]

    fun deliveredRecovery(type: String, at: Instant) {
        if (recovery[type]?.let { it <= at } == true) recovery.remove(type)
    }

    fun invalidateRecovery() = recovery.clear()

    // Alarm-clock alarms wake Android from idle. Allow-while-idle alarms alone
    // are rate-limited, so a two-minute window can otherwise keep radios off.
    private fun setAlarmClock(intent: Intent, at: Instant): Boolean = runCatching {
        if (!hasExactAccess()) return false
        val show = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE)
        manager.setAlarmClock(AlarmManager.AlarmClockInfo(at.toEpochMilli(), show), requireNotNull(pending(intent, 0)))
    }.isSuccess

    private fun setExact(intent: Intent, at: Instant): Boolean = runCatching {
        if (!hasExactAccess() || at <= Instant.now()) return false
        manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.toEpochMilli(), pending(intent, PendingIntent.FLAG_UPDATE_CURRENT)!!)
    }.isSuccess

    private fun intent(uri: Uri) = Intent(context, AlarmReceiver::class.java).setAction(ACTION).setData(uri)

    private fun pending(intent: Intent, flags: Int) =
        PendingIntent.getBroadcast(context, 0, intent, flags or PendingIntent.FLAG_IMMUTABLE)

    private fun cancel(intent: Intent): Boolean = runCatching {
        pending(intent, PendingIntent.FLAG_NO_CREATE)?.let {
            manager.cancel(it)
            it.cancel()
        }
    }.isSuccess

    companion object {
        const val ACTION = "com.airplane.scheduler.TRANSITION"
        const val GENERATION = "generation"
        const val RESTORE = "restore"
        const val RETRY = "retry"
        const val MUTATION = "mutation"
    }
}
