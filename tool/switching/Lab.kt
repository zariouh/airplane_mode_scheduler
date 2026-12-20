package com.airplane.scheduler

import android.app.Activity
import android.content.*
import android.os.*
import android.util.Log
import rikka.shizuku.Shizuku

// Injected into a disposable debug build only, on an isolated Google APIs emulator.
class Lab : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        require(Build.HARDWARE in setOf("goldfish", "ranchu"))
        val pending = goAsync()
        val runtime = SchedulerRuntime.get(c)
        fun result(map: Map<String,Any?>) {
            Log.i("GoLab", map.filterKeys { it in listOf("switchingMethod","switchingStatus","restorationOwned",
                "nextOff","observed","outcome","operation","error","manualUntil","retryCount","reason") }.toString())
            pending.finish()
        }
        when(val op = i.getStringExtra("op")) {
            "start" -> {
                val args = mapOf("action" to "start","minutes" to 1)
                runtime.call("temporaryPreview",args) { preview ->
                    runtime.call("temporaryApply",args + ("token" to preview["token"]),::result)
                }
            }
            "nightzuku","assistant","root" -> runtime.call("selectSwitching",mapOf("method" to op),::result)
            else -> runtime.call("snapshot",emptyMap<String,String>(),::result)
        }
    }
}
class LabConsent : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        require(Build.HARDWARE in setOf("goldfish", "ranchu"))
        Shizuku.addBinderReceivedListenerSticky {
            Log.i("GoLab", "serverUID="+Shizuku.getUid()+" status="+Night.status(this))
            if (Night.status(this)=="permission") Shizuku.requestPermission(42)
        }
    }
}
