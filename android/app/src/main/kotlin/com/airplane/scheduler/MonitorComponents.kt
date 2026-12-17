package com.airplane.scheduler

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class SessionActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        SchedulerRuntime.get(context).onBroadcast(intent, goAsync())
    }
}
