package com.airplane.scheduler

import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.IBinder
import android.os.SystemClock

class SessionActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        SchedulerRuntime.get(context).onBroadcast(intent, goAsync())
    }
}

/** Visible only while listening in the bounded first phase. Never executes a root command. */
class SessionObservationService : Service() {
    private var entered = 0L
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (entered == 0L) entered = SystemClock.elapsedRealtime()
        val runtime = SchedulerRuntime.get(this)
        try {
            startForeground(SessionMonitor.SERVICE_NOTICE, runtime.observerNotice())
        } catch (denied: RuntimeException) {
            runtime.serviceDenied()
            stopSelf(startId)
            return START_NOT_STICKY
        }
        runtime.serviceChanged(this, true, entered)
        return START_STICKY
    }
    override fun onDestroy() {
        SchedulerRuntime.get(this).serviceChanged(this, false, entered)
        super.onDestroy()
    }
    override fun onBind(intent: Intent?): IBinder? = null
}
