package com.airplane.scheduler

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import java.time.Instant

/** Instrumentation can end before this private debug-only alarm starts the real service. */
class OnDemandFixtureReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (Build.HARDWARE !in setOf("ranchu", "goldfish")) return
        val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
        val monitor = SessionMonitor(context, prefs) { Log.i("OnDemandFixture", it) }
        val window = monitor.window ?: return
        val request = window.resumeRequest ?: return
        if (request.pause != "accelerated-observer-pause") return
        if (intent.action == "fixture-start-observer") {
            // Start after instrumentation exits. Keep registration and the
            // request in this single main-thread turn before READY is received.
            val end = Instant.ofEpochMilli(window.end)
            val start = Instant.ofEpochMilli(intent.getLongExtra("start", -1))
            val plan = SchedulePlan(window.members, emptyList(), null, end, activeSince = start)
            val paused = SessionState(owned = true, observed = false, manualUntil = end,
                overrideReason = OverrideReason.ANDROID_OFF)
            monitor.update(paused, plan, Instant.now(), "accelerated observer fixture", false)
            check(request.observerUntil == monitor.window?.resumeRequest?.observerUntil)
            check(start.toEpochMilli() == monitor.window?.sessionStart)
            check("${request.pause}:${request.next}" == prefs.getString("resumeAlarmToken", null))
            check(monitor.configureOnDemand(startNew = true, settling = false, preserveCommandFence = false))
        } else if (intent.action == "fixture-cancel-observer") {
            check(SmartResumeObserver.running(context))
            val lease = ObserverLease(request.liveTicket(window.id), request.earliest, requireNotNull(request.observerUntil))
            val result = goAsync()
            SchedulerRuntime.get(context).call("stayPaused", mapOf("session" to window.id, "pause" to request.pause)) {
                try {
                    check(it["error"] == null)
                    val stale = lease.intent(context, SmartResumeObserver.LOCK, request.earliest)
                    context.sendBroadcast(stale)
                    context.sendBroadcast(stale)
                } finally {
                    result.finish()
                }
            }
        }
    }
}
