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
            "wifiOn", "wifiOff" -> Thread {
                runCatching {
                    val target = op == "wifiOn"
                    val wifi = c.getSystemService(android.net.wifi.WifiManager::class.java)!!
                    if (AirAssistant.selected(c)) {
                        @Suppress("DEPRECATION")
                        Log.i("GoLab", "assistant setWifiEnabled=" + wifi.setWifiEnabled(target))
                    } else {
                        Night.switch(c, SwitchRequest(target, { null }, {}), wifi = true)
                        Log.i("GoLab", "Nightzuku Wi-Fi shell success")
                    }
                    Thread.sleep(2200)
                    Log.i("GoLab", "target=$target wifiState=" + wifi.wifiState)
                }.onFailure { Log.e("GoLab", "wifi failure", it) }
                pending.finish()
            }.start()
            "immediate" -> runtime.call("interruptionPreferences", mapOf("policy" to "smart", "minutes" to 0), ::result)
            "start", "extended", "end" -> {
                val args = when (op) {
                    "end" -> mapOf("action" to "end")
                    "extended" -> mapOf("action" to "start", "minutes" to 10)
                    else -> mapOf("action" to "start", "minutes" to 1)
                }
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
