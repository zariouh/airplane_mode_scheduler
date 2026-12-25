package com.airplane.scheduler

import android.app.ActivityManager
import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import java.io.File

internal val Context.observerBatteryAccess: Boolean
    get() = getSystemService(PowerManager::class.java)?.isIgnoringBatteryOptimizations(packageName) == true

/** Only the scheduler issues this lease. The service has no scheduler, preference store, or switching port. */
internal data class ObserverLease(val ticket: LiveResumeTicket, val earliest: Long, val until: Long) {
    val immediate get() = earliest == ticket.generation

    fun intent(context: Context, action: String? = null, event: Long = -1): Intent {
        val component = if (action == null) SmartResumeObserver::class.java else SessionActionReceiver::class.java
        return Intent(context, component).setAction(action).setData(Uri.Builder().scheme("resume-observer")
            .authority(context.packageName).appendPath(ticket.session).appendPath(ticket.pause)
            .appendPath(ticket.boot.toString()).appendPath(ticket.generation.toString())
            .appendPath(earliest.toString()).appendPath(until.toString()).appendPath(event.toString()).build())
    }

    companion object {
        fun handoff(context: Context, lease: ObserverLease) {
            val signal = lease.intent(context, SmartResumeObserver.HANDOFF)
                .setComponent(null).setPackage(context.packageName).addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
            context.sendBroadcast(signal)
        }

        fun read(context: Context, intent: Intent?): ObserverLease? {
            val uri = intent?.data ?: return null
            val parts = uri.pathSegments
            if (uri.scheme != "resume-observer" || uri.authority != context.packageName || parts.size != 7) return null
            return ObserverLease(LiveResumeTicket(parts[0], parts[1], parts[2].toIntOrNull() ?: return null,
                parts[3].toLongOrNull() ?: return null), parts[4].toLongOrNull() ?: return null,
                parts[5].toLongOrNull() ?: return null)
        }
    }
}

/** Separate files have one writer each. Readers either see a whole record or reject the signal. */
internal class ObserverSignal(context: Context, name: String) {
    private val file = File(context.noBackupFilesDir, "smart-resume-$name")
    private val temporary = File(file.parentFile, "${file.name}.new")
    private fun value(lease: LiveResumeTicket, elapsed: Long) =
        "${lease.pause}:${lease.generation}:$elapsed"

    fun record(ticket: LiveResumeTicket, elapsed: Long): Boolean = runCatching {
        temporary.writeText(value(ticket, elapsed))
        check(temporary.renameTo(file))
    }.onFailure { clear() }.isSuccess

    fun matches(ticket: LiveResumeTicket, elapsed: Long) = runCatching {
        file.readText() == value(ticket, elapsed)
    }.getOrDefault(false)

    fun clear() {
        file.delete()
        temporary.delete()
    }
}

class SmartResumeObserver : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val edge by lazy { ObserverSignal(this, "edge") }
    private val grant by lazy { ObserverSignal(this, "grant") }
    private var lease: ObserverLease? = null
    private var registered = false
    private var started = 0L
    private val listener by lazy { ObserverSignal(this, "listener") }
    private val history by lazy { ObserverEvents(this) }
    private val power by lazy { requireNotNull(getSystemService(PowerManager::class.java)) }
    private var edges = LockEdges()
    private var needsExemption = false
    private var cleanupAt = Long.MAX_VALUE
    private val expiry = Runnable { finishLease("lease expired") }
    private val screens = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = checkScreen(context, intent)

        fun checkScreen(context: Context, intent: Intent?) {
            val current = lease ?: return
            val now = SystemClock.elapsedRealtime()
            val action = intent?.action?.substringAfterLast('.') ?: "registration"
            when {
                now >= cleanupAt -> finishLease("$action: lease or handoff expired")
                !grant.matches(current.ticket, current.until) -> finishLease("$action: lease revoked")
                needsExemption && !observerBatteryAccess -> finishLease("$action: battery access changed")
                intent?.action == HANDOFF -> {
                    if (ObserverLease.read(context, intent) == current) {
                        // Keep the screen fence alive briefly while the serialized native
                        // command reaches its final suitability check. Never renew a lease.
                        shortenLease(now + SchedulerEngine.COMMAND_LIMIT_SECONDS * 1000)
                    }
                }
                else -> {
                    val interactive = power.isInteractive
                    val previous = edges.event
                    val decision = edges.receive(intent == null || intent.action == Intent.ACTION_SCREEN_OFF, interactive, now, current.earliest)
                    val detail = "$action received=$now interactive=$interactive edge=$previous->${edges.event} $decision"
                    if (previous != edges.event && !edge.record(current.ticket, edges.event)) {
                        finishLease("$detail screen fence unavailable")
                        return
                    }
                    if (decision != LockEdges.Decision.LOCK) {
                        history.record(detail)
                        return
                    }
                    var stage = "creation"
                    try {
                        val signal = current.intent(context, LOCK, now).addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
                        val delivery = PendingIntent.getBroadcast(context, 0, signal,
                            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT)
                        stage = "handoff"
                        history.record("$detail ticket created, sending")
                        delivery.send()
                        history.record("Ticket sent event=$now (delivery unconfirmed)")
                    } catch (failure: Exception) {
                        finishLease("$detail ticket $stage failed (${failure.javaClass.simpleName})")
                    }
                }
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val requested = ObserverLease.read(this, intent)
        if (registered && requested != null && requested == lease) return START_NOT_STICKY
        unregister()
        lease = requested
        started = SystemClock.elapsedRealtime()
        edges = LockEdges()
        history.begin(requested, started, power.isInteractive)
        needsExemption = intent?.getBooleanExtra("batteryExempt", false) == true
        cleanupAt = Long.MAX_VALUE
        try {
            startForeground(NOTICE, notification(requested?.immediate == true))
            history.record("Foreground promotion successful")
            val boot = Settings.Global.getInt(contentResolver, Settings.Global.BOOT_COUNT, -1)
            if (requested == null || started >= requested.until || requested.ticket.boot != boot ||
                !grant.matches(requested.ticket, requested.until)) {
                finishLease("lease unavailable")
                return START_NOT_STICKY
            }
            if (!edge.record(requested.ticket, -1)) {
                finishLease("screen fence unavailable")
                return START_NOT_STICKY
            }
            val filter = IntentFilter(Intent.ACTION_SCREEN_OFF).apply {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            ContextCompat.registerReceiver(this, screens, filter,
                ContextCompat.RECEIVER_NOT_EXPORTED)
            registered = true
            val handoff = IntentFilter(HANDOFF).apply { addDataScheme("resume-observer") }
            ContextCompat.registerReceiver(this, screens, handoff,
                ContextCompat.RECEIVER_NOT_EXPORTED)
            check(listener.record(requested.ticket, Process.myPid().toLong()))
            history.record("Listener registered")
            shortenLease(requested.until)
            report(READY, "listener registered")
            // A lock during process startup may predate receiver registration.
            // Feed the current state through the same duplicate and handoff fences.
            if (requested.immediate && !power.isInteractive) screens.checkScreen(this, null)
        } catch (failure: RuntimeException) {
            finishLease("observer startup failed (${failure.javaClass.simpleName})")
        }
        return START_NOT_STICKY
    }

    private fun notification(immediate: Boolean): Notification {
        val channel = NoticeChannel.SERVICE
        ScheduleNotifications.ensureChannel(this, channel)
        val public = NotificationCompat.Builder(this, channel.id).setSmallIcon(R.drawable.ic_stat_airplane)
            .setContentTitle("Go Airplane").setShowWhen(false).build()
        return NotificationCompat.Builder(this, channel.id).setSmallIcon(R.drawable.ic_stat_airplane)
            .setContentTitle("Waiting to resume")
            .setContentText(if (immediate) "Waiting for your phone to lock with the screen off."
                else "After the wait, airplane mode can resume when your phone is locked.")
            .setStyle(NotificationCompat.BigTextStyle()
                .bigText(if (immediate) "Airplane mode can resume when your phone is locked and the screen is off."
                    else "After the minimum wait, airplane mode can resume while your phone is locked and the screen is off."))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(public)
            .setShowWhen(false).setOnlyAlertOnce(true).setSilent(true).setOngoing(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE).build()
    }

    private fun report(action: String, reason: String) {
        val current = lease ?: return
        runCatching {
            sendBroadcast(current.intent(this, action).putExtra("reason", reason)
                .putExtra("pid", Process.myPid()).putExtra("started", started)
                .putExtra("lifetime", SystemClock.elapsedRealtime() - started))
        }.onFailure { Log.w("SmartResumeObserver", "Observer status delivery failed", it) }
    }

    private fun shortenLease(deadline: Long) {
        if (cleanupAt <= deadline) return
        cleanupAt = deadline
        handler.removeCallbacks(expiry)
        handler.postDelayed(expiry, (deadline - SystemClock.elapsedRealtime()).coerceAtLeast(0))
    }

    private fun unregister() {
        handler.removeCallbacks(expiry)
        if (registered) {
            listener.clear()
            unregisterReceiver(screens)
            history.record("Listener removed lifetimeMs=${SystemClock.elapsedRealtime() - started}")
            registered = false
        }
        lease?.let { edge.record(it.ticket, -1) }
    }

    private fun finishLease(reason: String) {
        history.record("Stopping reason=$reason")
        unregister()
        report(STOPPED, reason)
        stopSelf()
    }

    override fun onDestroy() {
        unregister()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    internal companion object {
        const val READY = "com.airplane.scheduler.observer.READY"
        const val STOPPED = "com.airplane.scheduler.observer.STOPPED"
        const val LOCK = "com.airplane.scheduler.observer.LOCK"
        const val HANDOFF = "com.airplane.scheduler.observer.HANDOFF"
        private const val NOTICE = 34

        @Suppress("DEPRECATION")
        fun foregroundPid(context: Context): Int? = runCatching {
            context.getSystemService(ActivityManager::class.java)?.getRunningServices(Int.MAX_VALUE)
                ?.firstOrNull { it.service.className == SmartResumeObserver::class.java.name && it.foreground && it.pid > 0 }?.pid
        }.getOrNull()

        fun running(context: Context) = foregroundPid(context) != null

        fun registered(context: Context, ticket: LiveResumeTicket, pid: Int? = foregroundPid(context)) =
            pid != null && ObserverSignal(context, "listener").matches(ticket, pid.toLong())
    }
}
