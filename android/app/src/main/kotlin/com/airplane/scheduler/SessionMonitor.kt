package com.airplane.scheduler

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.text.format.DateFormat
import java.time.Instant
import java.util.Date
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

/** Accessed on the scheduler worker, except construction of the service's immutable notification. */
internal class SessionMonitor(private val context: Context, private val prefs: SharedPreferences,
    private val log: (String) -> Unit) {
    private val alarms = context.getSystemService(AlarmManager::class.java)!!
    private val notifications = context.getSystemService(NotificationManager::class.java)!!
    private val boot = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
    var window: ObservationWindow? = prefs.getString(KEY, null)?.let { raw ->
        runCatching { read(JSONObject(raw)) }.onFailure { log("Invalid optional observation metadata") }.getOrNull()
    }
        private set
    private var armed: Pair<String, Long>? = null
    private var serviceRequested = false
    private var posts = 0
    private var samples = 0
    private var resumeAlarm: Triple<String, String, Long>? = null
    private var resumeAlarms = 0
    private var resumeEvaluations = 0
    private var displayed = prefs.getString("sessionNotice", null)

    fun controls() = prefs.getBoolean("sessionControls", prefs.getBoolean("notifications", false) &&
        (Build.VERSION.SDK_INT < 26 || notifications.getNotificationChannel("airplane_execution")?.importance !=
            NotificationManager.IMPORTANCE_NONE))
    fun allowed() = notifications.areNotificationsEnabled() && (Build.VERSION.SDK_INT < 26 ||
        notifications.getNotificationChannel(PAUSE_CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE)
    fun enabled() = controls() && allowed()
    fun policy() = ResumePolicy.read(prefs.getString("interruptionPolicy", null))
    fun delay() = prefs.getInt("interruptionDelay", 15).takeIf { it in ResumePolicy.delays } ?: 15
    fun monitoring() = enabled() || policy() != ResumePolicy.MANUAL
    fun changePolicy(next: ResumePolicy, minutes: Int) {
        if (next == policy() && minutes == delay()) return
        check(prefs.edit().putString("interruptionPolicy", next.wire).putInt("interruptionDelay", minutes).commit())
        cancelResume("settings changed")
    }

    fun cancelResume(reason: String) {
        val w = window ?: return
        if (w.resumeRequest != null) {
            log("Auto-resume cancelled reason=$reason session=${w.id}")
            save(w.copy(resumeRequest = null))
        }
        scheduleResume()
    }

    fun suppress(reason: String, handover: Boolean = false) {
        val w = window ?: return
        log("Auto-resume suppressed for session=${w.id} reason=$reason")
        save(w.copy(stayPaused = true, resumeRequest = null,
            interruption = w.interruption.takeUnless { handover }, eligible = w.eligible && !handover))
        scheduleResume()
    }

    fun evaluation(periodic: Boolean): ResumeRequest? = window?.resumeRequest?.takeIf {
        it.boot == boot && it.due(SystemClock.elapsedRealtime(), periodic)
    }

    fun canEvaluate(state: SessionState, plan: SchedulePlan, now: Instant): Boolean =
        window?.canEvaluate(policy(), boot, state, plan, now) == true

    fun evaluated(request: ResumeRequest, launched: Boolean, reason: String, finished: Boolean = false) {
        val w = window?.takeIf { it.resumeRequest == request } ?: return
        resumeEvaluations++
        val elapsed = SystemClock.elapsedRealtime()
        val next = if (launched || finished || request.policy == ResumePolicy.TIMED) null else
            request.evaluated(elapsed).takeIf {
                val at = it.next ?: maxOf(w.nextCheck, elapsed)
                w.end - System.currentTimeMillis() >= MINIMUM_REMAINING + (at - elapsed)
            }
        log("Auto-resume evaluated session=${w.id} policy=${request.policy.wire} count=${minOf(3, request.evaluations + 1)} " +
            "decision=$reason next=${next?.next} off=${Instant.ofEpochMilli(w.end)}")
        save(w.copy(resumeRequest = next, autoAttempted = w.autoAttempted || launched))
        scheduleResume()
    }

    fun resumeSnapshot(): Map<String, Any?> = mapOf(
        "interruptionPolicy" to policy().wire, "interruptionDelay" to delay(),
        "pauseSession" to window?.takeIf { it.interruption != null }?.id,
        "pauseToken" to window?.interruption,
        "autoResumePolicy" to window?.resumeRequest?.policy?.wire,
        "autoResumeAt" to resumeTime(),
    )

    private fun resumeTime(): Long? = window?.resumeRequest?.next?.let {
        System.currentTimeMillis() + (it - SystemClock.elapsedRealtime())
    }
    fun continuous() = window?.let { !it.periodic && it.boot == boot && boot >= 0 &&
        SystemClock.elapsedRealtime() < it.cutoff && System.currentTimeMillis() < it.end &&
        it.interruption == null && it.eligible && monitoring() } == true

    private fun save(value: ObservationWindow?) {
        if (value == window) return
        val json = value?.let { w -> JSONObject().put("id", w.id).put("at", w.confirmedAt)
            .put("boot", w.boot).put("cutoff", w.cutoff).put("periodic", w.periodic)
            .put("next", w.nextCheck).put("end", w.end).put("members", JSONArray(w.members.toList()))
            .put("pause", w.interruption).put("dismissed", w.dismissed).put("detected", w.detectedAt)
            .put("sampled", w.sampledPeriodically).put("resumed", w.resumed)
            .put("resumeRequest", w.resumeRequest?.encode()).put("autoAttempted", w.autoAttempted)
            .put("stayPaused", w.stayPaused).put("eligible", w.eligible) }
        check(prefs.edit().putString(KEY, json?.toString()).commit())
        window = value
    }

    private fun read(j: JSONObject): ObservationWindow {
        val ids = j.getJSONArray("members")
        return ObservationWindow(j.getString("id"), j.getLong("at"), j.getInt("boot"), j.getLong("cutoff"),
            j.getBoolean("periodic"), j.getLong("next"), j.getLong("end"),
            (0 until ids.length()).map { ids.getString(it) }.toSet(), j.optString("pause").ifEmpty { null },
            j.optBoolean("dismissed"), j.optLong("detected"), j.optBoolean("sampled"), j.optBoolean("resumed"),
            j.optJSONObject("resumeRequest")?.let { runCatching { ResumeRequest.read(it) }.getOrNull() },
            j.optBoolean("autoAttempted"), j.optBoolean("stayPaused"), j.optBoolean("eligible", true))
    }

    fun confirmed(id: String, plan: SchedulePlan, now: Instant) {
        if (plan.active.isEmpty() || plan.nextOff == null) return
        window?.takeIf { it.continues(plan, now) }?.let {
            save(it.copy(eligible = true))
            return
        }
        val w = ObservationWindow.start(id, now, SystemClock.elapsedRealtime(), boot, plan)
        save(w)
        if (enabled()) {
            notifications.cancel(1)
            notifications.cancel(2)
        }
        log("Observation established session=$id confirmed=$now cutoffElapsed=${w.cutoff}")
    }

    fun advance(now: Instant): Boolean {
        val old = window ?: return false
        val next = old.advance(SystemClock.elapsedRealtime(), now.toEpochMilli(), boot)
        save(next)
        if (old.resumeRequest != null && next.resumeRequest == null) log("Auto-resume discarded after reboot or unknown boot count")
        if (!old.periodic && next.periodic) log("Observation cutoff session=${old.id} elapsed=${SystemClock.elapsedRealtime()} firstPeriodic=${next.nextCheck}")
        return !old.periodic && next.periodic
    }

    fun due() = window?.let { it.periodic && SystemClock.elapsedRealtime() >= it.nextCheck } == true
    fun sampled(now: Instant, value: Boolean?, source: String) {
        samples++
        prefs.edit().putLong("sessionReadAt", now.toEpochMilli()).putString("sessionReadValue", value.toString()).apply()
        log("Observation source=$source setting=$value at=$now elapsed=${SystemClock.elapsedRealtime()} next=${window?.nextCheck}")
        window?.let { save(it.checked(SystemClock.elapsedRealtime())) }
    }

    fun update(state: SessionState, plan: SchedulePlan, now: Instant, source: String, setting: Boolean?, fresh: Boolean = true) {
        if (source == Intent.ACTION_BOOT_COMPLETED) {
            // Android cleared posted notifications on boot. The durable dismissal is authoritative.
            displayed = null
            prefs.edit().remove("sessionNotice").apply()
        }
        val old = window
        if (old != null && !old.continues(plan, now, source == "schedule edit")) {
            log("Observation session ended id=${old.id} source=$source")
            save(null)
        }
        if (advance(now) && monitoring() && fresh) {
            // A normal scheduler entry can reach the cutoff before the cleanup alarm.
            // Its reconciled setting is already a fresh local read.
            sampled(now, setting, "cutoff during $source")
        }
        window?.let { current ->
            var next = current.copy(end = requireNotNull(plan.nextOff).toEpochMilli(), members = plan.active)
            if (!state.owned && !state.interrupted() && !state.pendingOn) next = next.copy(eligible = false)
            if (next.resumeRequest != null && (!next.eligible || next.end != current.end ||
                    state.overrideReason == OverrideReason.RECOVERY || state.retryCount != 0 ||
                    state.command?.phase in setOf(CommandPhase.STALLED, CommandPhase.UNCERTAIN) ||
                    !hasResumeTime(plan.nextOff, now) || next.resumeRequest!!.policy != policy() || source in setOf(Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED))) {
                log("Auto-resume cancelled after session change or recovery source=$source")
                next = next.copy(resumeRequest = null)
            }
            if (next.eligible && fresh && state.interrupted() && next.interruption == null && setting == false && state.retryCount == 0 &&
                state.command?.purpose != CommandPurpose.RESTORE &&
                !state.pendingOn && (state.command == null || state.command.phase == CommandPhase.SETTLING)) {
                val token = UUID.randomUUID().toString()
                val request = if (source != "interruption preferences" && !next.stayPaused && !next.autoAttempted && hasResumeTime(plan.nextOff,
                        now.plusSeconds(delay().toLong() * 60))) {
                    ResumeRequest.create(policy(), token, boot, SystemClock.elapsedRealtime(), delay())
                } else null
                next = next.copy(interruption = token, detectedAt = now.toEpochMilli(),
                    sampledPeriodically = next.periodic, dismissed = false, resumed = false, resumeRequest = request)
                if (request != null) log("Auto-resume requested policy=${request.policy.wire} earliestElapsed=${request.earliest} off=${plan.nextOff}")
                log("Interruption detected at=$now source=$source periodic=${next.periodic}")
            } else if (!state.interrupted() && !state.pendingOn && state.command?.phase != CommandPhase.SETTLING &&
                state.overrideReason != OverrideReason.RECOVERY) {
                val resumed = next.resumed || next.interruption != null && setting == true
                next = next.copy(interruption = null, dismissed = false, resumed = resumed, resumeRequest = null)
            }
            save(next)
        }
        configureService(continuous() && !state.pendingOn && state.overrideReason != OverrideReason.RECOVERY && state.retryCount == 0)
        schedule()
        scheduleResume()
        render(state, setting)
    }

    private fun configureService(wanted: Boolean) {
        if (serviceRequested == wanted) return
        serviceRequested = wanted
        val intent = Intent(context, SessionObservationService::class.java)
        if (!wanted) {
            context.stopService(intent)
            return
        }
        try {
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
        } catch (e: RuntimeException) {
            serviceRequested = false
            window?.let { save(it.copy(periodic = true)) }
            log("Observer service unavailable type=${e.javaClass.simpleName}; periodic checks only")
        }
    }

    fun report(): String {
        val w = window
        return "Observation session=${w?.id} confirmedWall=${w?.confirmedAt} cutoffElapsed=${w?.cutoff} " +
            "periodic=${w?.periodic} nextCheckElapsed=${w?.nextCheck} detectedWall=${w?.detectedAt} " +
            "processSamples=$samples processSessionPosts=$posts\n" +
            "Auto-resume policy=${policy().wire} armed=$resumeAlarm attempted=${w?.autoAttempted} " +
            "suppressed=${w?.stayPaused} requestEvaluations=${w?.resumeRequest?.evaluations} " +
            "processEvaluations=$resumeEvaluations processWakeupRegistrations=$resumeAlarms"
    }

    fun serviceDenied() {
        serviceRequested = false
        window?.let { save(it.copy(periodic = true)) }
        schedule()
        log("Observer promotion unavailable; periodic checks only")
    }

    fun serviceExited() {
        // A system-initiated stop can leave the process alive. Never count a lost
        // listener as continuous coverage or keep trying to restart it in a loop.
        if (serviceRequested && continuous()) serviceDenied()
        serviceRequested = false
    }

    fun serviceEntered(): Boolean {
        val wanted = continuous()
        serviceRequested = wanted
        return wanted
    }

    private fun pending(action: String, id: String, token: String): PendingIntent {
        val data = Uri.Builder().scheme("scheduler-session").authority(context.packageName)
            .appendPath(id).appendPath(token).build()
        val intent = Intent(context, SessionActionReceiver::class.java).setAction(action).setData(data)
        return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
    }

    // One anchored, inexact, non-wakeup observation at a time. Only the 90-minute service
    // cleanup gets a one-shot wakeup. Scheduling/restoration have separate PendingIntents.
    private fun schedule() {
        val w = window
        val elapsed = SystemClock.elapsedRealtime()
        val at = w?.takeIf { it.eligible && monitoring() }?.let {
            val remaining = it.end - System.currentTimeMillis()
            when {
                !it.periodic -> it.cutoff
                it.nextCheck < elapsed + remaining -> it.nextCheck
                else -> null
            }
        }
        val next = if (w != null && at != null) w.id to at else null
        if (next == armed && (next != null || !prefs.contains("monitorAlarmId"))) return
        prefs.getString("monitorAlarmId", null)?.let { id ->
            alarms.cancel(pending(CHECK, id, prefs.getLong("monitorAlarmAt", 0).toString()))
        }
        if (next != null && w != null) {
            val pi = pending(CHECK, next.first, next.second.toString())
            if (w.periodic) alarms.set(AlarmManager.ELAPSED_REALTIME, next.second, pi)
            else if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
                alarms.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, next.second, pi)
            } else alarms.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, next.second, pi)
        }
        armed = next
        prefs.edit().putString("monitorAlarmId", next?.first).putLong("monitorAlarmAt", at ?: 0).apply()
        log("Observation alarm session=${next?.first} elapsed=$at periodic=${w?.periodic}; wakeup=${next != null && w?.periodic == false}")
    }

    private fun scheduleResume() {
        val w = window
        val request = w?.resumeRequest?.takeIf { it.boot == boot }
        val next = request?.next?.takeIf {
            w.end - System.currentTimeMillis() >= MINIMUM_REMAINING +
                (it - SystemClock.elapsedRealtime()).coerceAtLeast(0)
        }?.let { Triple(w.id, "${request.pause}:$it", it) }
        val oldId = prefs.getString("resumeAlarmId", null)
        val oldToken = prefs.getString("resumeAlarmToken", null)
        if (next == resumeAlarm && (next != null || oldId == null)) return
        if (oldId != null && oldToken != null) alarms.cancel(pending(AUTO_RESUME, oldId, oldToken))
        if (next != null) {
            alarms.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, next.third,
                pending(AUTO_RESUME, next.first, next.second))
            resumeAlarms++
            log("Auto-resume wakeup registered elapsed=${next.third} session=${next.first}")
        }
        resumeAlarm = next
        prefs.edit().putString("resumeAlarmId", next?.first).putString("resumeAlarmToken", next?.second).apply()
    }

    fun validResumeAlarm(id: String, token: String) = window?.let { w ->
        val r = w.resumeRequest
        w.id == id && r != null && r.boot == boot && r.next != null &&
            token == "${r.pause}:${r.next}" && token == prefs.getString("resumeAlarmToken", null) &&
            r.due(SystemClock.elapsedRealtime(), periodicObservation = false)
    } == true

    fun validDelivery(id: String?, token: String?) = window?.id == id && id != null &&
        prefs.getString("monitorAlarmId", null) == id && prefs.getLong("monitorAlarmAt", 0).toString() == token

    fun dismiss(id: String?, token: String?) {
        window?.takeIf { it.id == id && token != null && it.interruption == token }?.let {
            save(it.copy(dismissed = true))
            clearNotice()
            log("Interruption dismissed session=$id")
        }
    }

    fun clearNotice() {
        if (displayed == null) return
        notifications.cancel(SESSION_NOTICE)
        displayed = null
        prefs.edit().remove("sessionNotice").apply()
    }

    @Suppress("DEPRECATION")
    private fun builder(channel: String, name: String, importance: Int): Notification.Builder {
        val b = if (Build.VERSION.SDK_INT >= 26) {
            val config = NotificationChannel(channel, name, importance).apply {
                setSound(null, null)
                enableVibration(false)
            }
            notifications.createNotificationChannel(config)
            Notification.Builder(context, channel)
        } else Notification.Builder(context)
        return b.setSmallIcon(R.drawable.ic_stat_airplane).setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(PendingIntent.getActivity(context, 32, Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK), PendingIntent.FLAG_IMMUTABLE))
    }

    fun serviceNotice(): Notification = builder("session_observer", "Active session monitoring", NotificationManager.IMPORTANCE_LOW)
        .setContentTitle("Scheduled session in progress").setContentText("Watching for airplane-mode interruptions.")
        .setOngoing(true).build()

    fun actionUnavailable(state: SessionState, setting: Boolean?) = render(state, setting, unavailable = true)

    private fun render(state: SessionState, setting: Boolean?, unavailable: Boolean = false) {
        val w = window
        if (w == null || !enabled() || w.dismissed || w.interruption == null && !(w.resumed && (w.periodic || w.autoAttempted))) {
            clearNotice()
            return
        }
        val time = DateFormat.getTimeFormat(context).format(Date(w.end))
        val access = prefs.getBoolean("rootAllowed", false) && (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms())
        val ready = !unavailable && access && setting != null && state.interrupted() &&
            state.command == null && state.retryCount == 0 && w.interruption != null
        val title = when {
            state.command?.phase in setOf(CommandPhase.UNCERTAIN, CommandPhase.STALLED) -> "Airplane mode needs attention"
            state.pendingOn -> "Resuming automation"
            w.resumed && w.interruption == null -> "Scheduling resumed"
            state.overrideReason == OverrideReason.RECOVERY || state.retryCount > 0 -> "Airplane mode needs attention"
            else -> "Scheduling paused"
        }
        val message = when {
            title.endsWith("attention") -> "Open the app to review recovery."
            state.pendingOn -> "Turning airplane mode on."
            w.resumed && w.interruption == null -> "The scheduled session ends at $time."
            unavailable || !access || setting == null -> "Open the app to check scheduling and resume."
            !ready -> "Checking airplane mode."
            w.resumeRequest != null -> {
                val at = resumeTime()
                val timing = if (at != null && at > System.currentTimeMillis())
                    "Auto-resume after ${DateFormat.getTimeFormat(context).format(Date(at))}"
                    else "Waiting for a background check"
                val condition = if (w.resumeRequest.policy == ResumePolicy.SMART) " when your phone is locked and resting" else ""
                "$timing$condition."
            }
            setting == false && !w.periodic && !w.sampledPeriodically -> "Airplane mode was switched off. Resume turns it on until $time."
            setting == false -> "Airplane mode was off at the last check. Resume the session until $time."
            else -> "Resume the scheduled session until $time."
        }
        val key = "${w.id}/${w.interruption}/$ready/$title/$message/${w.end}"
        if (key == displayed) return
        val newInterruption = w.interruption != null && prefs.getString("lastNoticeInterruption", null) != w.interruption
        val b = builder(PAUSE_CHANNEL, "Session controls", NotificationManager.IMPORTANCE_HIGH)
            .setContentTitle(title).setContentText(message).setStyle(Notification.BigTextStyle().bigText(message))
            .setShowWhen(false).setOnlyAlertOnce(!newInterruption)
        w.interruption?.let { b.setDeleteIntent(pending(DISMISS, w.id, it)) }
        if (Build.VERSION.SDK_INT >= 26) b.setTimeoutAfter((w.end - System.currentTimeMillis()).coerceAtLeast(1))
        if (ready) {
            val action = Notification.Action.Builder(null, "Resume now", pending(RESUME, w.id, requireNotNull(w.interruption)))
            if (Build.VERSION.SDK_INT >= 31) action.setAuthenticationRequired(true)
            b.addAction(action.build())
        }
        if (w.resumeRequest != null && w.interruption != null) {
            b.addAction(Notification.Action.Builder(null, "Stay paused", pending(STAY_PAUSED, w.id, w.interruption)).build())
        }
        notifications.cancel(1)
        notifications.cancel(2)
        // Updates to the same shade entry use setOnlyAlertOnce. Its channel defaults
        // to no sound and no vibration, including for the initial acknowledgement.
        notifications.notify(SESSION_NOTICE, b.build())
        posts++
        displayed = key
        prefs.edit().putString("sessionNotice", key).putString("lastNoticeInterruption", w.interruption).apply()
        log("Session notification posted title=$title action=$ready")
    }

    companion object {
        const val CHECK = "com.airplane.scheduler.OBSERVE"
        const val RESUME = "com.airplane.scheduler.RESUME"
        const val AUTO_RESUME = "com.airplane.scheduler.AUTO_RESUME"
        const val STAY_PAUSED = "com.airplane.scheduler.STAY_PAUSED"
        const val DISMISS = "com.airplane.scheduler.DISMISS"
        const val SERVICE_NOTICE = 31
        const val SESSION_NOTICE = 32
        const val PAUSE_CHANNEL = "session_controls"
        private const val KEY = "observationWindow"
    }
}
