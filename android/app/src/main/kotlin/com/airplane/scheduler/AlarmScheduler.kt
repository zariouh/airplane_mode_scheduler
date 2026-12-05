package com.airplane.scheduler

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import java.time.Instant
import java.util.UUID

internal data class RecoveryOccurrence(val type: String, val id: String, val at: Instant)

internal object AlarmIdentity {
    // PendingIntent ignores extras. A replacement must not mutate the identity
    // or deadline of an occurrence already in the broadcast queue.
    fun schedule(context: Context, id: String, edge: Edge, generation: String? = null, at: Instant? = null): Uri {
        val builder = builder(context)
        AlarmKey(id, edge).segments.forEach(builder::appendPath)
        if (generation != null && at != null) builder.appendPath(generation).appendPath(at.toEpochMilli().toString())
        return builder.build()
    }

    fun recovery(context: Context, type: String, occurrence: RecoveryOccurrence? = null): Uri {
        val builder = builder(context).appendPath("recovery").appendPath(type)
        if (occurrence != null) builder.appendPath(occurrence.id).appendPath(occurrence.at.toEpochMilli().toString())
        return builder.build()
    }

    private fun builder(context: Context) = Uri.Builder().scheme("scheduler").authority(context.packageName)
}

internal class AlarmScheduler(private val context: Context) {
    private val manager = requireNotNull(context.getSystemService(AlarmManager::class.java))
    private val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
    private val verified = mutableSetOf<String>()

    fun hasExactAccess(): Boolean = Build.VERSION.SDK_INT < 31 || manager.canScheduleExactAlarms()

    fun register(transition: Transition, generation: String): Boolean {
        val rule = transition.rule
        val uri = AlarmIdentity.schedule(context, rule.id, transition.edge, generation, transition.at)
        if (transition.edge == Edge.OFF && rule.elapsedOff != null) return runCatching {
            if (!hasExactAccess()) return false
            manager.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, rule.elapsedOff,
                requireNotNull(pending(intent(uri), 0)))
        }.isSuccess
        return setExact(intent(uri), transition.at)
    }

    fun cancel(event: AlarmEvent): Boolean {
        val current = cancel(intent(AlarmIdentity.schedule(context, event.id, event.edge, event.generation, event.at)))
        val legacy = cancel(intent(AlarmIdentity.schedule(context, event.id, event.edge)))
        return current && legacy
    }

    fun setRecovery(type: String, at: Instant?, allowInexact: Boolean = false,
        writeTogether: ((android.content.SharedPreferences.Editor) -> Unit)? = null): Boolean {
        val old = expectedRecovery(type)
        if (at == null) {
            val cancelled = old == null || cancel(intent(AlarmIdentity.recovery(context, type, old)))
            val legacy = cancel(intent(AlarmIdentity.recovery(context, type)))
            if (cancelled) forget(type)
            return cancelled && legacy
        }
        val deadline = Instant.ofEpochMilli(at.toEpochMilli())
        if (deadline <= Instant.now()) return false
        if (old?.at == deadline && type in verified) {
            return writeTogether == null || prefs.edit().also(writeTogether).commit()
        }
        val occurrence = if (old?.at == deadline) old else RecoveryOccurrence(type, UUID.randomUUID().toString(), deadline)
        val intent = intent(AlarmIdentity.recovery(context, type, occurrence))
        val registered = if (type == RESTORE || type == RETRY) setAlarmClock(intent, deadline) else setExact(intent, deadline)
        val accepted = registered || allowInexact && runCatching {
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, deadline.toEpochMilli(), requireNotNull(pending(intent, 0)))
        }.isSuccess
        if (!accepted) return false
        val edit = prefs.edit().putString("alarm.$type.id", occurrence.id).putLong("alarm.$type.at", deadline.toEpochMilli())
        writeTogether?.invoke(edit)
        if (!edit.commit()) {
            if (occurrence != old) cancel(intent)
            return false
        }
        verified.add(type)
        if (old != null && old != occurrence) cancel(intent(AlarmIdentity.recovery(context, type, old)))
        cancel(intent(AlarmIdentity.recovery(context, type)))
        return true
    }

    fun expectedRecovery(type: String): RecoveryOccurrence? {
        val id = prefs.getString("alarm.$type.id", null) ?: return null
        return RecoveryOccurrence(type, id, Instant.ofEpochMilli(prefs.getLong("alarm.$type.at", 0)))
    }

    fun deliveredRecovery(occurrence: RecoveryOccurrence, deliveredAt: Instant): Boolean {
        if (expectedRecovery(occurrence.type) != occurrence || deliveredAt < occurrence.at) return false
        forget(occurrence.type)
        // This destroys only the delivered occurrence, never a replacement.
        cancel(intent(AlarmIdentity.recovery(context, occurrence.type, occurrence)))
        return true
    }

    private fun forget(type: String) {
        verified.remove(type)
        prefs.edit().remove("alarm.$type.id").remove("alarm.$type.at").commit()
    }

    fun invalidateRecovery() = verified.clear()

    // Alarm-clock alarms wake Android from idle. Allow-while-idle alarms
    // alone can be rate-limited even when a short scheduled window ends.
    private fun setAlarmClock(intent: Intent, at: Instant): Boolean = runCatching {
        if (!hasExactAccess()) return false
        val show = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE)
        manager.setAlarmClock(AlarmManager.AlarmClockInfo(at.toEpochMilli(), show), requireNotNull(pending(intent, 0)))
    }.isSuccess

    private fun setExact(intent: Intent, at: Instant): Boolean = runCatching {
        if (!hasExactAccess() || at <= Instant.now()) return false
        manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.toEpochMilli(), requireNotNull(pending(intent, 0)))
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
        const val GENERATION = "generation" // 1.2.0 intent compatibility
        const val RESTORE = "restore"
        const val RETRY = "retry"
        const val MUTATION = "mutation"
    }
}
