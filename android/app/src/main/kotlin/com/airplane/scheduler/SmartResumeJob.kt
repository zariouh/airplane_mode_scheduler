package com.airplane.scheduler

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.PersistableBundle
import android.os.SystemClock
import java.time.Instant

internal data class DeferredResumeTicket(val session: String, val pause: String, val generation: String, val boot: Int)

internal class DeferredResumeDelivery(val ticket: DeferredResumeTicket) {
    val elapsed = SystemClock.elapsedRealtime()
    val at = Instant.now()
    @Volatile var stopped = false
}

/** One OS-managed opportunity. The serialized scheduler still makes every Resume decision. */
class SmartResumeJob : JobService() {
    private var active: DeferredResumeDelivery? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (params.jobId != ID) return false
        val delivery = DeferredResumeDelivery(params.extras.ticket() ?: return false)
        active = delivery
        SchedulerRuntime.get(this).deferredResume(delivery) {
            if (active === delivery) {
                active = null
                jobFinished(params, false)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        val delivery = active?.takeIf { it.ticket == params.extras.ticket() } ?: return false
        delivery.stopped = true
        active = null
        val reason = if (Build.VERSION.SDK_INT >= 31) params.stopReason else null
        val retry = reason != JobParameters.STOP_REASON_CANCELLED_BY_APP
        SchedulerRuntime.get(this).deferredStopped(delivery.ticket, reason, retry)
        // Android may retry interrupted work. Once consumed, its ticket is stale.
        return retry
    }

    internal companion object {
        const val ID = 711

        fun ticket(job: JobInfo?): DeferredResumeTicket? = job?.extras?.ticket()

        fun registration(context: Context, ticket: DeferredResumeTicket): JobInfo =
            JobInfo.Builder(ID, ComponentName(context, SmartResumeJob::class.java))
                .setRequiresDeviceIdle(true)
                .setExtras(PersistableBundle().apply {
                    putString("session", ticket.session)
                    putString("pause", ticket.pause)
                    putString("generation", ticket.generation)
                    putInt("boot", ticket.boot)
                    putString("policy", ResumePolicy.SMART.wire)
                }).build()

        private fun PersistableBundle.ticket(): DeferredResumeTicket? {
            if (getString("policy") != ResumePolicy.SMART.wire) return null
            return DeferredResumeTicket(getString("session") ?: return null, getString("pause") ?: return null,
                getString("generation") ?: return null, getInt("boot", -1).takeIf { it >= 0 } ?: return null)
        }
    }
}
