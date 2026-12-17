package com.airplane.scheduler

import android.app.KeyguardManager
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.PersistableBundle
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import java.time.Instant

internal data class ContentTicket(val session: String, val generation: String)

internal class ContentDelivery(val ticket: ContentTicket, context: Context) {
    val at: Instant = Instant.now()
    val elapsed = SystemClock.elapsedRealtime()
    private val power = context.getSystemService(PowerManager::class.java)
    val interactive = power?.isInteractive
    val doze = power?.isDeviceIdleMode
    val keyguard = context.getSystemService(KeyguardManager::class.java)?.isKeyguardLocked
    @Volatile var stopped = false
    @Volatile var replaced = false
}

/** Android owns the subscription. All observations and their decisions run on the native worker. */
class SessionContentJob : JobService() {
    private var active: ContentDelivery? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val ticket = params.extras.ticket() ?: return false
        if (params.jobId != ID) return false
        val delivery = ContentDelivery(ticket, this)
        active = delivery
        running = ticket
        SchedulerRuntime.get(this).contentChanged(delivery) {
            if (active === delivery) {
                active = null
                running = null
                // Replacing the currently running job under the same ID releases its
                // lifecycle and carries forward content changes received while processing.
                if (!delivery.replaced) jobFinished(params, false)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        val delivery = active?.takeIf { it.ticket == params.extras.ticket() } ?: return false
        running = null
        delivery.stopped = true
        active = null
        // Android may retry an interrupted callback. Explicit cancellation or replacement
        // removes the original registration, including on releases without a stop reason.
        return Build.VERSION.SDK_INT < 31 || params.stopReason != JobParameters.STOP_REASON_CANCELLED_BY_APP
    }

    internal companion object {
        @Volatile var running: ContentTicket? = null
            private set
        const val ID = 710

        fun ticket(job: JobInfo?): ContentTicket? = job?.extras?.ticket()

        fun registration(context: Context, ticket: ContentTicket): JobInfo =
            JobInfo.Builder(ID, ComponentName(context, SessionContentJob::class.java))
                .addTriggerContentUri(JobInfo.TriggerContentUri(
                    Settings.Global.getUriFor(Settings.Global.AIRPLANE_MODE_ON), 0,
                ))
                .setTriggerContentUpdateDelay(1_000)
                .setTriggerContentMaxDelay(5_000)
                .setExtras(PersistableBundle().apply {
                    putString("session", ticket.session)
                    putString("generation", ticket.generation)
                }).build()

        private fun PersistableBundle.ticket(): ContentTicket? {
            val session = getString("session") ?: return null
            val generation = getString("generation") ?: return null
            return ContentTicket(session, generation)
        }
    }
}
