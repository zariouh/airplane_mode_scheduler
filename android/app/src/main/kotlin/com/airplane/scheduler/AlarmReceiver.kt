package com.airplane.scheduler

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class AlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // Older builds stored only extras. Those alarms have no trusted schedule identity.
        if (intent.action != AlarmScheduler.ACTION || intent.data == null) return
        SchedulerRuntime.get(context).onBroadcast(intent, goAsync())
    }
}
