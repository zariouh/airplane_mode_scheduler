package com.airplane.scheduler

import android.content.Context
import android.content.SharedPreferences
import android.net.wifi.WifiManager
import android.os.SystemClock
import com.topjohnwu.superuser.Shell
import java.time.Instant
import org.json.JSONObject

/**
 * Called on the scheduler worker only for confirmed transitions and reconciliation.
 * Only the frozen choices survive process loss. Never replay a pending radio write.
 */
internal class SessionWifi(
    private val context: Context,
    private val prefs: SharedPreferences,
    private val mode: AirplaneModeManager,
    private val alarms: AlarmScheduler,
    private val notices: ScheduleNotifications,
    private val log: (String) -> Unit,
) {
    private val key = "scheduledWifi"
    private var session = prefs.getString(key, null)?.let {
        runCatching {
            val json = JSONObject(it)
            WifiSession(json.getString("id"), WifiPair(WifiPair.choice(json.get("start")),
                WifiPair.choice(json.get("end"))), json.getLong("endAt"))
        }.getOrNull()
    }
    @Volatile private var event: Any? = null

    private fun save(next: WifiSession?) {
        if (session == next) return
        session = next
        prefs.edit().putString(key, next?.let {
            JSONObject().put("id", it.id).put("start", it.pair.start).put("end", it.pair.end)
                .put("endAt", it.deadline).toString()
        }).apply()
    }

    fun abandon() {
        event = null
        save(null)
    }

    fun confirmed(window: ObservationWindow?, command: String, plan: SchedulePlan, rows: List<Map<String, Any?>>) {
        if (window == null) return
        if (window.id == command) {
            abandon()
            val pair = WifiPair.initiating(plan, rows)
            if (pair == WifiPair()) return
            save(WifiSession(window.id, pair, window.end))
        }
        resumed(window)
    }

    fun resumed(window: ObservationWindow?) {
        val current = session ?: return
        if (current.id == window?.id && window.eligible) dispatch(current, ending = false)
    }

    fun reconcile(window: ObservationWindow?, state: SessionState, plan: SchedulePlan, now: Instant) {
        if (state.keepOn || state.retryCount != 0 || state.interrupted() || state.observed != (session != null) ||
            session == null && (plan.active.isNotEmpty() || state.owned || state.pendingOn)) event = null
        val current = session ?: return
        when (current.reconcile(window, state, plan, now.toEpochMilli())) {
            WifiSession.Result.ABANDON -> abandon()
            WifiSession.Result.KEEP -> if (window != null && current.deadline != window.end) {
                event = null
                save(current.copy(deadline = window.end))
            }
            WifiSession.Result.FINISH -> {
                abandon()
                dispatch(current, ending = true)
            }
        }
    }

    private fun dispatch(current: WifiSession, ending: Boolean) {
        val target = current.pair.target(ending) ?: return
        val provider = mode.method
        if (provider == Switching.ASSISTANT || android.os.Build.VERSION.SDK_INT < 35) return
        val token = Any()
        event = token
        val started = SystemClock.elapsedRealtime()
        // No shared executor, shell, command slot, retry counter or restoration lock.
        Thread({
            val wifi = runCatching { context.getSystemService(WifiManager::class.java) }.getOrNull()
            fun valid(): Boolean {
                if (token !== event || mode.method != provider || SystemClock.elapsedRealtime() - started >= 12_000 ||
                    mode.observe() != !ending) return false
                return ending || (alarms.expectedRecovery(AlarmScheduler.RESTORE)?.at?.toEpochMilli() == current.deadline &&
                    current.deadline - System.currentTimeMillis() > 5_000)
            }
            fun read() = when (wifi?.wifiState) {
                WifiManager.WIFI_STATE_ENABLED -> true
                WifiManager.WIFI_STATE_DISABLED -> false
                else -> null
            }
            fun stable(): Boolean? {
                val first = read()
                Thread.sleep(350)
                return first?.takeIf { read() == it }
            }
            var observed: Boolean? = null
            var sent = false
            val result = runCatching {
                Thread.sleep(1200)
                if (!valid()) return@runCatching "superseded"
                observed = stable()
                if (observed == null) {
                    Thread.sleep(900)
                    observed = stable()
                }
                val before = observed ?: return@runCatching "unstable"
                if (current.pair.change(ending, before) == null) return@runCatching "already matched"
                fun ready() = valid() && mode.available() && read() == before && token === event
                if (!ready()) return@runCatching "unavailable or changed"
                when (provider) {
                    Switching.ROOT -> Shell.Builder.create().setTimeout(3).build().use { shell ->
                        check(shell.isRoot && ready())
                        val value = if (target) "enabled" else "disabled"
                        sent = true
                        shell.newJob().add("/system/bin/timeout -k 1 3 /system/bin/cmd wifi set-wifi-enabled $value").exec()
                    }
                    Switching.NIGHT -> Night.switch(context, SwitchRequest(target,
                        { check(ready()); null }, { sent = true }), wifi = true)
                    Switching.ASSISTANT -> error("Unsupported")
                }
                Thread.sleep(1500)
                observed = stable()
                if (observed == target) "confirmed" else "unconfirmed"
            }.getOrElse { "unavailable" }
            runCatching {
                log("Wi-Fi phase=${if (ending) "end" else "start/resume"} target=$target observed=$observed " +
                    "method=${provider.wire} sent=$sent elapsedMs=${SystemClock.elapsedRealtime() - started} result=$result")
                if (valid() && result != "superseded") notices.wifiResult(target, observed == target)
            }
        }, "schedule-wifi").start()
    }
}
