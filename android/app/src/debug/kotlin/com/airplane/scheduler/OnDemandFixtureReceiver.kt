package com.airplane.scheduler

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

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
