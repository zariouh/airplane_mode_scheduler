package com.airplane.scheduler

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
import androidx.core.app.NotificationCompat
import java.time.Instant
import java.time.ZoneId
import java.util.Date
import java.util.UUID

internal enum class NoticeChannel(val id: String, val label: String, val importance: Int) {
    SESSION("session_controls", "Session controls", NotificationManager.IMPORTANCE_LOW),
    UPDATES("airplane_execution", "Start and end updates", NotificationManager.IMPORTANCE_LOW),
    PROBLEMS("schedule_problems", "Problems needing attention", NotificationManager.IMPORTANCE_DEFAULT),
    SERVICE("session_observer", "Smart Resume", NotificationManager.IMPORTANCE_LOW);
}

internal class NotificationPreferences(context: Context, private val prefs: SharedPreferences) {
    internal val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
    fun appAllowed() = runCatching { manager.areNotificationsEnabled() }.getOrDefault(false)
    fun channelAllowed(channel: NoticeChannel) = runCatching {
        if (Build.VERSION.SDK_INT < 26) true else {
            val config = manager.getNotificationChannel(channel.id)
            config?.importance != NotificationManager.IMPORTANCE_NONE && (Build.VERSION.SDK_INT < 28 ||
                config?.group?.let { manager.getNotificationChannelGroup(it)?.isBlocked != true } != false)
        }
    }.getOrDefault(false)

    fun selected(channel: NoticeChannel): Boolean = when (channel) {
        NoticeChannel.SESSION -> prefs.getBoolean("sessionControls", prefs.getBoolean("notifications", false) && channelAllowed(NoticeChannel.UPDATES))
        NoticeChannel.UPDATES -> prefs.getBoolean("notifications", false)
        NoticeChannel.PROBLEMS -> problemNotificationsEnabled(if (prefs.contains("problemNotifications"))
            prefs.getBoolean("problemNotifications", false) else null)
        NoticeChannel.SERVICE -> true
    }

    fun allowed(channel: NoticeChannel) = appAllowed() && channelAllowed(channel)
    fun enabled(channel: NoticeChannel) = selected(channel) && allowed(channel)
}

/** Projection and delivery only. No alarms, root calls, or scheduler state mutations. */
internal class ScheduleNotifications(private val context: Context, private val prefs: SharedPreferences,
    private val log: (String) -> Unit) {
    val preferences = NotificationPreferences(context, prefs)
    private val manager get() = preferences.manager
    private val appearance = NotificationAppearance(context, log)
    private data class Message(val title: String, val body: NoticeText, val expanded: NoticeText = body) {
        constructor(title: String, body: String, expanded: String = body) :
            this(title, NoticeText(body), NoticeText(expanded))
    }
    private val published = mutableMapOf<Int, String>()
    private val lastAvailability = mutableMapOf<NoticeChannel, String>()
    private var startFailed = false
    private var reconciled = false

    private var foreground = false

    // These three IDs are also used for controls and persistent problems.
    // Only remove presentations whose outcome is visible in the app.
    fun visible(value: Boolean) = safely("visibility") {
        foreground = value
        if (value) {
            cancel(UPDATE_ID)
            if (presentation(SESSION_ID)?.startsWith("ACTIVE/") == true) cancel(SESSION_ID)
            if (prefs.getString("noticeProblemFamily", null) == NotificationProblem.START_FAILED.name) cancel(PROBLEM_ID)
        }
    }

    private fun presentation(id: Int) = prefs.getString("noticePresentation$id", null)

    // A single bounded record per notification slot. Removing a presentation
    // leaves its event consumed, including across process recreation.
    private fun information(id: Int, event: String, now: Instant, end: Instant? = null): Long {
        val elapsed = SystemClock.elapsedRealtime()
        val until = minOf(now.toEpochMilli() + INFORMATION_MS, end?.toEpochMilli() ?: Long.MAX_VALUE)
        if (prefs.getString("infoEvent$id", null) != event) {
            prefs.edit().putString("infoEvent$id", event).putLong("infoUntil$id", until)
                .putLong("infoElapsed$id", elapsed + INFORMATION_MS).apply()
        } else if (presentation(id) == null) return 0
        if (foreground) return 0
        return informationRemaining(minOf(until, prefs.getLong("infoUntil$id", 0)),
            prefs.getLong("infoElapsed$id", 0), now, elapsed)
    }

    fun failedStart() { startFailed = true }

    fun render(state: SessionState, window: ObservationWindow?, plan: SchedulePlan, protectedOff: Instant?,
        now: Instant, root: Boolean, exact: Boolean, policy: ResumePolicy, fresh: Boolean,
        actionsAllowed: Boolean = true) = safely("reconcile") {
        if (!reconciled) {
            if (!prefs.getBoolean("noticesV2", false)) {
                listOf(UPDATE_ID, 2, SESSION_ID).forEach(manager::cancel)
                prefs.edit().putBoolean("noticesV2", true).remove("sessionNotice").apply()
            }
            // Pre-1.17 notices have no five-minute deadline. Retire old
            // receipts rather than granting an existing session a new timer.
            if (!prefs.contains("infoEvent$UPDATE_ID")) cancel(UPDATE_ID)
            if (!prefs.contains("infoEvent$PROBLEM_ID") &&
                prefs.getString("noticeProblemFamily", null) == NotificationProblem.START_FAILED.name) cancel(PROBLEM_ID)
            if (window != null && !prefs.contains("infoEvent$SESSION_ID") &&
                prefs.getString("noticeStartedSession", null) == window.id && window.interruption == null &&
                (presentation(SESSION_ID) ?: "ACTIVE/").startsWith("ACTIVE/")) {
                cancel(SESSION_ID)
                prefs.edit().putString("infoEvent$SESSION_ID", "${window.id}/active:${window.detectedAt}")
                    .remove("dismissedActiveNotice").apply()
            }
            reconciled = true
        }
        val model = sessionNotice(state, window, plan.nextOff, protectedOff, now,
            SystemClock.elapsedRealtime(), root && exact, policy, actionsAllowed)
        val canShowSession = available(NoticeChannel.SESSION)
        safely("session") {
            val active = model?.kind == SessionNoticeKind.ACTIVE
            val token = "active:${window?.detectedAt}"
            val timeout = when {
                model == null -> 0L
                active -> information(SESSION_ID, "${model.session}/$token", now, model.end)
                else -> model.end.toEpochMilli() - now.toEpochMilli()
            }
            if (model != null && canShowSession && timeout > 0) {
                showSession(model, now, model.pause ?: token, timeout)
            } else cancel(SESSION_ID)
        }

        val previousStartFailure = prefs.getLong("noticeStartFailureEnd", 0L)
        val end = plan.nextOff?.toEpochMilli()
        val failed = model == null && end != null && (startFailed ||
            previousStartFailure == end && presentation(PROBLEM_ID) != null &&
                prefs.getString("noticeProblemFamily", null) == NotificationProblem.START_FAILED.name)
        startFailed = false
        val failureEnd = if (failed) requireNotNull(end) else 0L
        if (failureEnd != previousStartFailure) prefs.edit().putLong("noticeStartFailureEnd", failureEnd).apply()
        val episode = window?.detectionProblem(policy)?.takeIf { state.owned && !state.interrupted() && !state.pendingOn }
        val problem = notificationProblem(state, plan.active.isNotEmpty() || plan.nextOn != null || state.owned,
            root, exact, failed && episode == null, fresh, prefs.getString("noticeProblemFamily", null) == "restoration")
        safely("problem") { showProblem(problem ?: episode?.let { NotificationProblem.DETECTION }, state, episode, now, plan.nextOff) }
        safely("receipt") { updateReceipts(state, window, model, now, plan, fresh, canShowSession) }
    }

    private fun showSession(model: SessionNotice, now: Instant, token: String, timeout: Long) {
        val end = time(model.end, now)
        val earliest = model.earliest?.let { time(it, now) }
        val manual = if (model.resume) " Resume now turns airplane mode back on." else " Open Go Airplane to review the session."
        val smart = "Airplane mode can resume while your phone is locked and the screen is off. Android may delay the check."
        val ending = end.inSentence("Session ends at ", ".$manual")
        val smartExpanded = end.inSentence("$smart Session ends at ")
        val message = when (model.kind) {
            SessionNoticeKind.ACTIVE -> Message("Airplane mode on", end.inSentence("Scheduled off at "))
            SessionNoticeKind.RESUMING -> Message("Resuming…", "Turning airplane mode on.")
            SessionNoticeKind.PAUSED -> Message("Session paused", end.inSentence("Ends at "),
                end.inSentence((if (model.offConfirmed) "Airplane mode was off at the last check. " else "") +
                    "Session ends at ", ".$manual"))
            SessionNoticeKind.TIMED_EARLY -> Message("Session paused", requireNotNull(earliest).inSentence("Automatic resume no earlier than "), ending)
            SessionNoticeKind.TIMED_WAITING -> Message("Session paused", end.inSentence("Waiting to resume · Ends at "),
                end.inSentence("Session ends at ", ". Android may delay the check.$manual"))
            SessionNoticeKind.SMART_EARLY -> Message("Session paused", requireNotNull(earliest).inSentence("Automatic resume possible after "), smartExpanded)
            SessionNoticeKind.SMART_WAITING -> Message("Session paused", end.inSentence("Waiting for lock · Ends at "), smartExpanded)
            SessionNoticeKind.STAY_PAUSED -> Message("Session paused", NoticeText("Automatic resume is off for this session."), ending)
            SessionNoticeKind.LIMIT_REACHED -> Message("Session paused",
                NoticeText("Automatic resume limit reached."), end.inSentence("Automatic resume limit reached. Session ends at ", ".$manual"))
            SessionNoticeKind.MANUAL_RESUME -> Message("Session paused",
                end.inSentence(if (model.resume) "Resume manually · Ends at " else "Ends at "), ending)
        }
        val newInterruption = model.pause != null && model.kind != SessionNoticeKind.RESUMING &&
            prefs.getString("lastNoticeInterruption", null) != model.pause
        val key = "${model.kind}/${model.session}/$token/${model.resume}/${model.stayPaused}/${model.end}/$message"
        publish(SESSION_ID, NoticeChannel.SESSION, key, model.kind.name, if (model.kind == SessionNoticeKind.ACTIVE) timeout else null) {
            val b = builder(NoticeChannel.SESSION, message)
                .setDeleteIntent(action(SessionMonitor.DISMISS, model.session, token))
                .setTimeoutAfter(timeout)
                .setSilent(!newInterruption).setOnlyAlertOnce(!newInterruption)
            if (model.resume) b.addAction(NotificationCompat.Action.Builder(0, "Resume now",
                action(SessionMonitor.RESUME, model.session, token, model.end)).setAuthenticationRequired(true).build())
            if (model.stayPaused) b.addAction(NotificationCompat.Action.Builder(0, "Stay paused",
                action(SessionMonitor.STAY_PAUSED, model.session, token, model.end)).build())
            b.build()
        }
        if (newInterruption) prefs.edit().putString("lastNoticeInterruption", model.pause).apply()
    }

    fun wifiResult(target: Boolean, success: Boolean) = safely("Wi-Fi") {
        if (success || !preferences.enabled(NoticeChannel.PROBLEMS)) {
            cancel(WIFI_ID)
            return@safely
        }
        val message = Message("Check Wi-Fi", "Couldn’t confirm Wi-Fi turned ${if (target) "on" else "off"}.")
        val settings = settingsIntent(WIFI_ID, Intent(Settings.ACTION_WIFI_SETTINGS))
        val timeout = 300_000L
        publish(WIFI_ID, NoticeChannel.PROBLEMS, "wifi/${android.os.SystemClock.elapsedRealtime()}", "wifi", timeout) {
            builder(NoticeChannel.PROBLEMS, message).setContentIntent(settings)
                .addAction(0, "Open Wi-Fi settings", settings).setAutoCancel(true).setTimeoutAfter(timeout).build()
        }
    }

    private fun showProblem(problem: NotificationProblem?, state: SessionState, episode: String?,
        now: Instant, end: Instant?) {
        val previous = prefs.getString("noticeProblemFamily", null)
        if (problem == null) {
            cancel(PROBLEM_ID)
            if (previous != null) {
                prefs.edit().remove("noticeProblemFamily").remove("noticeProblemToken").apply()
                log("Notification problem resolved")
            }
            return
        }
        val restoration = problem in setOf(NotificationProblem.RESTORE_ON, NotificationProblem.RESTORE_UNKNOWN,
            NotificationProblem.RESTORE_CHECKING)
        val family = when {
            restoration -> "restoration"
            problem == NotificationProblem.DETECTION -> "detection/$episode"
            else -> problem.name
        }
        val token = prefs.getString("noticeProblemToken", null).takeIf { previous == family }
            ?: UUID.randomUUID().toString().also {
                prefs.edit().putString("noticeProblemFamily", family).putString("noticeProblemToken", it).apply()
            }
        val timeout = if (problem == NotificationProblem.START_FAILED)
            information(PROBLEM_ID, "failed/$end", now, end) else null
        if (timeout == 0L || !available(NoticeChannel.PROBLEMS) || prefs.getString("dismissedProblemNotice", null) == token) {
            cancel(PROBLEM_ID)
            return
        }
        val exhausted = restoration && state.retryCount > SchedulerEngine.RETRY_DELAYS.size &&
            state.command?.phase != CommandPhase.RUNNING
        val message = when (problem) {
            NotificationProblem.RESTORE_ON -> Message("Couldn’t turn airplane mode off", "Airplane mode is still on.",
                if (exhausted) "Airplane mode is still on. Turn it off in Android settings." else
                    "Airplane mode is still on. Go Airplane may retry, or you can turn it off in Android settings.")
            NotificationProblem.RESTORE_UNKNOWN -> Message("Check airplane mode", "Couldn’t confirm airplane mode is off.",
                if (exhausted) "Check airplane mode in Android settings." else
                    "Go Airplane may retry. You can check airplane mode in Android settings.")
            NotificationProblem.RESTORE_CHECKING -> Message("Checking airplane mode", "Airplane mode was off at the last check.")
            NotificationProblem.START_FAILED -> Message("Couldn’t turn airplane mode on", "The session could not start.")
            NotificationProblem.DETECTION -> Message("Automatic resume unavailable",
                "Go Airplane couldn’t detect changes in the background. Open the app to check your session.")
            NotificationProblem.ROOT -> if (Switching.selected(prefs) == Switching.ROOT)
                Message("Root access needed", "Automatic switching is unavailable.")
            else Message("${Switching.selected(prefs).label} unavailable", "Check Permissions in Go Airplane.")
            NotificationProblem.ALARMS -> Message("Alarm access needed", "Allow Alarms & reminders for scheduling.")
        }
        val newProblem = if (problem == NotificationProblem.DETECTION)
            prefs.getString("lastDetectionAlert", null) != episode
        else prefs.getString("lastAlertedProblemNotice", null) != token
        publish(PROBLEM_ID, NoticeChannel.PROBLEMS, "$token/$problem/$message", problem.name, timeout) {
            val b = builder(NoticeChannel.PROBLEMS, message).setSilent(!newProblem).setOnlyAlertOnce(!newProblem)
                .setDeleteIntent(action(SessionMonitor.DISMISS, "problem", token))
            if (timeout != null) b.setTimeoutAfter(timeout)
            if (restoration) b.addAction(0, "Airplane mode settings", settingsIntent(41,
                Intent(Settings.ACTION_AIRPLANE_MODE_SETTINGS), Intent(Settings.ACTION_WIRELESS_SETTINGS)))
            if (problem == NotificationProblem.ALARMS && Build.VERSION.SDK_INT >= 31) {
                b.addAction(0, "Alarm settings", settingsIntent(42, Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                    Uri.parse("package:${context.packageName}")), Intent(Settings.ACTION_SETTINGS)))
            }
            b.build()
        }
        if (newProblem) {
            if (problem == NotificationProblem.DETECTION) prefs.edit().putString("lastDetectionAlert", episode).apply()
            else prefs.edit().putString("lastAlertedProblemNotice", token).apply()
        }
    }

    private fun updateReceipts(state: SessionState, window: ObservationWindow?, model: SessionNotice?, now: Instant,
        plan: SchedulePlan, fresh: Boolean, canShowSession: Boolean) {
        val end = prefs.getLong("noticeSessionEnd", 0L)
        val session = prefs.getString("noticeSessionId", null)
        val update = prefs.edit()
        if (!state.keepOn && window?.eligible == true && plan.nextOff != null) {
            if (session != window.id || end != window.end) update.putString("noticeSessionId", window.id)
                .putLong("noticeSessionEnd", window.end).apply()
        } else if (session != null && (state.keepOn || plan.active.isNotEmpty() || end > now.toEpochMilli())) {
            update.remove("noticeSessionId").remove("noticeSessionEnd").apply()
        }
        val receipt = prefs.getString("noticeReceiptKind", null)
        if (foreground || !available(NoticeChannel.UPDATES) || receipt == "start" && (model?.kind != SessionNoticeKind.ACTIVE || canShowSession) ||
            receipt == "end" && plan.active.isNotEmpty() || prefs.getLong("noticeReceiptUntil", 0L) <= now.toEpochMilli()) {
            cancel(UPDATE_ID)
        }
        if (session != null && end > 0L && end <= now.toEpochMilli() && plan.active.isEmpty() && !state.keepOn &&
            fresh && state.observed == false && !state.owned && state.command?.waiting != true) {
            prefs.edit().remove("noticeSessionId").remove("noticeSessionEnd").apply()
            if (available(NoticeChannel.UPDATES)) receipt("end", session, Message("Airplane mode off", "Session finished."), now)
        } else if (model?.kind == SessionNoticeKind.ACTIVE && prefs.getString("noticeStartedSession", null) != model.session) {
            prefs.edit().putString("noticeStartedSession", model.session).apply()
            if (available(NoticeChannel.UPDATES) && !canShowSession) receipt("start", model.session,
                Message("Airplane mode on", "Session started."), now, model.end)
        }
    }

    private fun receipt(kind: String, session: String, message: Message, now: Instant, end: Instant? = null) {
        val timeout = information(UPDATE_ID, "$kind/$session", now, end)
        if (timeout == 0L) return
        publish(UPDATE_ID, NoticeChannel.UPDATES, "$kind/$session", kind, timeout) {
            val chosenSound = Build.VERSION.SDK_INT >= 30 &&
                manager.getNotificationChannel(NoticeChannel.UPDATES.id)?.hasUserSetSound() == true
            builder(NoticeChannel.UPDATES, message).setSilent(!chosenSound).setAutoCancel(true)
                .setTimeoutAfter(timeout).build()
        }
        prefs.edit().putString("noticeReceiptKind", kind).putLong("noticeReceiptUntil", now.toEpochMilli() + timeout).apply()
    }

    fun dismiss(id: String, token: String) = safely("dismiss") {
        when {
            id == "problem" && prefs.getString("noticeProblemToken", null) == token -> {
                prefs.edit().putString("dismissedProblemNotice", token).apply()
                cancel(PROBLEM_ID)
                log("Notification problem dismissed")
            }
            token.startsWith("active:") -> {
                if (presentation(SESSION_ID)?.startsWith("ACTIVE/$id/$token/") == true) cancel(SESSION_ID)
                log("Notification active session dismissed")
            }
            else -> if (prefs.getString("noticePresentation$SESSION_ID", null)?.contains("/$id/$token/") == true) cancel(SESSION_ID)
        }
    }

    private fun available(channel: NoticeChannel): Boolean {
        val status = when {
            !preferences.selected(channel) -> "app preference off"
            !preferences.appAllowed() -> "Android notifications off"
            !preferences.channelAllowed(channel) -> "channel blocked"
            else -> "available"
        }
        if (lastAvailability.put(channel, status) != status && status != "available") {
            log("Notification suppressed channel=${channel.id} reason=$status")
        }
        return status == "available"
    }

    @Synchronized
    private fun publish(id: Int, channel: NoticeChannel, key: String, state: String,
        informationTimeout: Long? = null, build: () -> Notification) {
        val saved = "noticePresentation$id"
        if (published[id] == key) return
        if (presentation(id) == key && (informationTimeout != null || manager.activeNotifications.any { it.id == id })) return
        manager.notify(id, build())
        published[id] = key
        prefs.edit().putString(saved, key).apply()
        // API 24–25 ignore setTimeoutAfter. A best-effort callback while the
        // process lives costs no wakeup and cannot cancel a replacement.
        if (informationTimeout != null && Build.VERSION.SDK_INT < 26) {
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                synchronized(this) {
                    if (presentation(id) == key) safely("timeout") { cancel(id) }
                }
            }, informationTimeout)
        }
        log("Notification posted state=$state channel=${channel.id} id=$id")
    }

    @Synchronized
    private fun cancel(id: Int) {
        val saved = "noticePresentation$id"
        if (published[id] == null && !prefs.contains(saved)) return
        manager.cancel(id)
        published.remove(id)
        prefs.edit().remove(saved).apply()
        log("Notification removed id=$id")
    }

    private fun builder(channel: NoticeChannel, message: Message): NotificationCompat.Builder {
        ensureChannel(context, channel)
        val public = NotificationCompat.Builder(context, channel.id).setSmallIcon(R.drawable.ic_stat_airplane)
            .setContentTitle("Go Airplane").setContentText("Notification details are hidden.")
            .setShowWhen(false).setVisibility(NotificationCompat.VISIBILITY_PUBLIC).build()
        val open = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val builder = NotificationCompat.Builder(context, channel.id).setSmallIcon(R.drawable.ic_stat_airplane)
            .setContentTitle(message.title).setContentText(message.body.value)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(public).setShowWhen(false)
            .setOnlyAlertOnce(true).setCategory(if (channel == NoticeChannel.PROBLEMS) NotificationCompat.CATEGORY_ERROR
                else NotificationCompat.CATEGORY_STATUS)
            .setContentIntent(PendingIntent.getActivity(context, 32, open, PendingIntent.FLAG_IMMUTABLE))
        if (channel == NoticeChannel.SERVICE) builder.setStyle(NotificationCompat.BigTextStyle().bigText(message.expanded.value))
        else appearance.apply(builder, message.title, message.body, message.expanded, channel == NoticeChannel.PROBLEMS)
        return builder
    }

    private fun action(operation: String, session: String, token: String, deadline: Instant? = null): PendingIntent =
        PendingIntent.getBroadcast(context, 0, Intent(context, SessionActionReceiver::class.java).setAction(operation)
            .setData(Uri.Builder().scheme("scheduler-session").authority(context.packageName)
                .appendPath(session).appendPath(token).apply { deadline?.let { appendPath(it.toEpochMilli().toString()) } }
                .build()), PendingIntent.FLAG_IMMUTABLE)

    private fun settingsIntent(id: Int, vararg candidates: Intent): PendingIntent {
        val intent = candidates.firstOrNull { it.resolveActivity(context.packageManager) != null }
            ?: Intent(Settings.ACTION_SETTINGS)
        return PendingIntent.getActivity(context, id, intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE)
    }

    private fun time(at: Instant, now: Instant): NoticeTime {
        val zone = ZoneId.systemDefault()
        val clock = DateFormat.getTimeFormat(context).format(Date.from(at))
        return if (at.atZone(zone).toLocalDate() == now.atZone(zone).toLocalDate()) NoticeTime(clock)
            else NoticeTime(clock, ", ${DateFormat.getMediumDateFormat(context).format(Date.from(at))}")
    }

    private inline fun safely(operation: String, action: () -> Unit) {
        runCatching(action).onFailure { log("Notification delivery failed operation=$operation type=${it.javaClass.simpleName}") }
    }

    companion object {
        private const val WIFI_ID = 35
        const val SESSION_ID = 32
        const val UPDATE_ID = 1
        const val PROBLEM_ID = 33

        fun renameObserverChannel(context: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            val channel = manager.getNotificationChannel(NoticeChannel.SERVICE.id) ?: return
            if (channel.name != NoticeChannel.SERVICE.label) {
                channel.name = NoticeChannel.SERVICE.label
                manager.createNotificationChannel(channel)
            }
        }

        fun ensureChannel(context: Context, channel: NoticeChannel) {
            if (Build.VERSION.SDK_INT < 26) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (manager.getNotificationChannel(channel.id) != null) return
            manager.createNotificationChannel(NotificationChannel(channel.id, channel.label, channel.importance).apply {
                if (channel != NoticeChannel.PROBLEMS) {
                    setSound(null, null)
                    enableVibration(false)
                }
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            })
        }
    }
}
