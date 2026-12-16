package com.airplane.scheduler

import android.app.AlarmManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import java.time.Instant
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

/** Accessed on the scheduler worker. */
internal class SessionMonitor(private val context: Context, private val prefs: SharedPreferences,
    private val scheduleContent: (JobInfo) -> Int = { context.getSystemService(JobScheduler::class.java)!!.schedule(it) },
    private val log: (String) -> Unit) {
    private val alarms = context.getSystemService(AlarmManager::class.java)!!
    private val notificationPreferences = NotificationPreferences(context, prefs)
    private val boot = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
    var window: ObservationWindow? = prefs.getString(KEY, null)?.let { raw ->
        runCatching { read(JSONObject(raw)) }.onFailure { log("Invalid optional observation metadata") }.getOrNull()
    }
        private set
    private val jobs by lazy { requireNotNull(context.getSystemService(JobScheduler::class.java)) }
    private var armed: Pair<String, Long>? = null
    private var serviceRequested = false
    private var samples = 0
    private var resumeAlarm: Triple<String, String, Long>? = null
    private var resumeAlarms = 0
    private var resumeEvaluations = 0
    private var liveEvaluations = 0
    private var settlingEvaluations = 0
    private var idleEvaluations = 0
    private var processAttempts = 0
    private var deferredRegistrations = 0
    private var hadDeferredJob = prefs.getBoolean("smartResumeHadJob", false)
    private var activeDeferred: DeferredResumeTicket? = null
    private val observerGrant by lazy { ObserverSignal(context, "grant") }
    private var observerStart: Long? = null
    private var observerOwned = prefs.getBoolean("resumeObserverRequested", false)

    fun controls() = notificationPreferences.selected(NoticeChannel.SESSION)
    fun allowed() = notificationPreferences.allowed(NoticeChannel.SESSION)
    fun enabled() = notificationPreferences.enabled(NoticeChannel.SESSION)
    fun policy() = ResumePolicy.read(prefs.getString("interruptionPolicy", null))
    fun delay() = prefs.getInt("interruptionDelay", 15).takeIf { it in ResumePolicy.delays } ?: 15
    fun followUp() = SmartFollowUp.read(prefs.getString("smartResumeFollowUp", null))
    fun monitoring() = enabled() || policy() != ResumePolicy.MANUAL
    fun detectionMode() = DetectionMode.read(prefs.getString("interruptionDetection", null))
    fun usesStandard() = detectionMode() == DetectionMode.STANDARD || window?.contentFailure != null

    fun changeDetectionMode(next: DetectionMode) {
        if (next == detectionMode()) return
        val updated = window?.let {
            if (next == DetectionMode.STANDARD) it.copy(resumeRequest = it.resumeRequest?.withoutObserver())
            else it.copy(contentFailure = null)
        }
        save(updated, prefs.edit().putString("interruptionDetection", next.wire))
        log("Detection mode selected=${next.wire} session=${window?.id}")
    }

    fun changePolicy(next: ResumePolicy, minutes: Int) {
        if (next == policy() && minutes == delay()) return
        val reason = if (next != policy()) "Resume policy changed" else "minimum Resume delay changed"
        val w = window
        val edit = prefs.edit().putString("interruptionPolicy", next.wire).putInt("interruptionDelay", minutes)
        if (w?.resumeRequest != null) log("Auto-resume cancelled reason=$reason session=${w.id}")
        save(w?.copy(resumeRequest = null), edit)
        scheduleResume()
    }

    fun canSelect(next: SmartFollowUp) =
        next != SmartFollowUp.ON_DEMAND || !usesStandard()

    fun changeFollowUp(next: SmartFollowUp) {
        if (next == followUp() || !canSelect(next)) return
        val w = window
        val request = w?.resumeRequest?.takeIf { it.policy == ResumePolicy.SMART }
        val updated = w?.let {
            val adjusted = when {
                request == null -> w.resumeRequest
                next == SmartFollowUp.STANDARD -> request.standard()
                request.followUp == SmartFollowUp.ON_DEMAND -> request.withoutObserver()
                next == SmartFollowUp.ON_DEMAND -> request
                request.evaluations == 0 -> request.copy(followUp = next)
                else -> request // Keep any Standard follow-up already underway.
            }
            w.copy(resumeRequest = adjusted)
        }
        // Store the preference and invalidate its old generation in one transaction.
        save(updated, prefs.edit().putString("smartResumeFollowUp", next.wire))
        log("Smart Resume follow-up selected=${next.wire} effective=${effectiveFollowUp()} session=${w?.id}")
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

    fun liveRequest(ticket: LiveResumeTicket? = null, separate: Boolean = false): ResumeRequest? {
        val w = window ?: return null
        val request = w.resumeRequest ?: return null
        val elapsed = SystemClock.elapsedRealtime()
        if (separate && (usesStandard() || request.observerState !in setOf("requested", "active"))) return null
        val available = if (ticket == null) request.canUseOpportunity(elapsed, separate)
            else request.liveTicket(w.id) == ticket && request.canCheckLive(elapsed, separate)
        return request.takeIf { available && request.boot == boot && request.pause == w.interruption &&
            request.policy == policy() && w.eligible && !w.stayPaused && w.attemptAvailable &&
            w.end - System.currentTimeMillis() >= MINIMUM_REMAINING }
    }

    private fun lease(w: ObservationWindow, request: ResumeRequest): ObserverLease? =
        request.observerUntil?.let { ObserverLease(request.liveTicket(w.id), request.earliest, it) }

    fun separateRequest(lease: ObserverLease, event: Long): ResumeRequest? {
        val window = window ?: return null
        val request = window.resumeRequest
        val now = SystemClock.elapsedRealtime()
        val rejection = when {
            request == null || this.lease(window, request) != lease -> "stale lease"
            usesStandard() || request.observerState !in setOf("requested", "active") -> "observer inactive"
            !observerGrant.matches(lease.ticket, lease.until) -> "grant revoked"
            !SmartResumeObserver.registered(context, lease.ticket) -> "foreground listener unavailable"
            event <= request.lastObserverEvent -> "duplicate or older ticket"
            !request.acceptsObserverEvent(event, now) -> "outside live window or budget"
            liveRequest(lease.ticket, separate = true) == null -> "request no longer eligible"
            else -> return request
        }
        log("Smart Resume observer ticket rejected pause=${lease.ticket.pause} ageMs=${now - event} reason=$rejection")
        return null
    }

    /** Runs after the scheduler has persisted the interruption and registered the original alarm. */
    fun configureOnDemand(startNew: Boolean, settling: Boolean, preserveCommandFence: Boolean): Boolean {
        if (preserveCommandFence) return true
        val w = window
        val request = w?.resumeRequest
        if (!observerOwned && request?.observerUntil == null) return false
        val lease = if (w != null && request != null) lease(w, request) else null
        val now = SystemClock.elapsedRealtime()
        val canObserve = w != null && lease != null && request != null && request.managed &&
            request.followUp == SmartFollowUp.ON_DEMAND && request.pause == w.interruption &&
            request.boot == boot && request.policy == policy() && followUp() == SmartFollowUp.ON_DEMAND &&
            w.eligible && !w.stayPaused && w.attemptAvailable && now < lease.until &&
            w.end - System.currentTimeMillis() >= MINIMUM_REMAINING && prefs.getBoolean("rootAllowed", false) &&
            (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) &&
            (request.liveOpportunities < MAX_LIVE_OPPORTUNITIES || settling) && !usesStandard()
        if (!canObserve) {
            val wasActive = request?.observerState in setOf("requested", "active")
            if (observerOwned || wasActive) stopOnDemand("request ended, changed, or no longer eligible")
            if (request != null && lease != null && request.observerState == null && startNew) {
                observerStatus(request, if (usesStandard()) "Standard detection is in use" else "request is ineligible")
            } else if (request != null && wasActive) {
                observerStatus(request, if (now >= (lease?.until ?: Long.MAX_VALUE)) "lease expired" else "request changed")
            }
            return false
        }
        if (request.observerState == null && startNew) {
            val batteryAccess = context.observerBatteryAccess
            log("Smart Resume observer start requested schedulerPid=${android.os.Process.myPid()} " +
                "batteryAccess=$batteryAccess untilElapsed=${lease.until}")
            observerStatus(request, "requested")
            try {
                rememberObserver(true)
                check(observerGrant.record(lease.ticket, lease.until))
                val intent = lease.intent(context).putExtra("batteryExempt", batteryAccess)
                checkNotNull(if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                    else context.startService(intent))
                observerStart = now
                log("Smart Resume observer start accepted by Android")
                return true
            } catch (failure: RuntimeException) {
                observerGrant.clear()
                rememberObserver(false)
                observerStatus(requireNotNull(window?.resumeRequest), "start denied (${failure.javaClass.simpleName})")
                return false
            }
        }
        if (request.observerState !in setOf("requested", "active")) return false
        val pid = SmartResumeObserver.foregroundPid(context)
        val reason = when {
            !observerGrant.matches(lease.ticket, lease.until) -> "grant unavailable"
            SmartResumeObserver.registered(context, lease.ticket, pid) -> {
                if (request.observerState == "requested") observerStatus(request, "active")
                return true
            }
            request.observerState == "requested" && observerStart?.let { now - it < 5_000 } == true -> return true
            pid == null -> "foreground service unavailable"
            else -> "listener registration missing"
        }
        stopOnDemand(reason)
        observerStatus(request, reason)
        return false
    }

    fun observerStatus(lease: ObserverLease, ready: Boolean, intent: Intent) {
        val w = window ?: return
        val request = w.resumeRequest ?: return
        if (lease(w, request) != lease || request.observerState !in setOf("requested", "active")) return
        val reason = intent.getStringExtra("reason") ?: "service stopped"
        log("Smart Resume observer pid=${intent.getIntExtra("pid", -1)} " +
            "startedElapsed=${intent.getLongExtra("started", -1)} untilElapsed=${lease.until} " +
            "lifetimeMs=${intent.getLongExtra("lifetime", -1)} $reason")
        observerStart = null
        if (ready) prefs.edit().putLong("resumeObserverEntered", intent.getLongExtra("started", -1)).apply()
        else stopOnDemand(reason)
        observerStatus(request, if (ready) "active" else reason)
    }

    private fun observerStatus(request: ResumeRequest, status: String) {
        if (status !in setOf("requested", "active")) log("Smart Resume observer fallback to Android-managed: $status")
        window?.takeIf { it.resumeRequest == request }?.let { save(it.copy(resumeRequest = request.copy(observerState = status))) }
    }

    private fun stopOnDemand(reason: String) {
        observerGrant.clear()
        runCatching { context.stopService(Intent(context, SmartResumeObserver::class.java)) }
            .onFailure { log("Smart Resume observer stop failed: ${it.javaClass.simpleName}") }
        val lifetime = prefs.getLong("resumeObserverEntered", -1).takeIf { it >= 0 }
            ?.let { SystemClock.elapsedRealtime() - it }
        log("Smart Resume observer listener removal requested: $reason lifetimeMs=$lifetime")
        rememberObserver(false)
        observerStart = null
    }

    private fun rememberObserver(value: Boolean) {
        observerOwned = value
        val changes = prefs.edit().putBoolean("resumeObserverRequested", value)
        if (!value) changes.remove("resumeObserverEntered")
        check(changes.commit())
    }

    fun finishLiveOpportunity(ticket: LiveResumeTicket? = null) {
        val w = window ?: return
        val request = w.resumeRequest ?: return
        if ((ticket == null || request.liveTicket(w.id) == ticket) && request.managed && request.deferredFinished &&
            request.liveOpportunities >= MAX_LIVE_OPPORTUNITIES) {
            save(w.copy(resumeRequest = null))
        }
    }

    fun evaluationBlock(request: ResumeRequest, state: SessionState, plan: SchedulePlan, now: Instant): String? {
        val w = window ?: return "stale request"
        return w.evaluationBlock(request, policy(), boot, state, plan, now)
    }

    fun beginDeferred(ticket: DeferredResumeTicket): ResumeRequest? {
        val w = window ?: return null
        val request = w.resumeRequest ?: return null
        if (deferredTicket(w, request) != ticket || !request.deferredRegistered ||
            SystemClock.elapsedRealtime() < request.earliest || activeDeferred != null) return null
        activeDeferred = ticket
        return request
    }

    fun endDeferred() { activeDeferred = null }

    private fun deferredTicket(w: ObservationWindow, request: ResumeRequest): DeferredResumeTicket? =
        request.deferredGeneration?.takeIf { request.managed && request.policy == ResumePolicy.SMART &&
            request.boot == boot && w.interruption == request.pause }?.let {
            DeferredResumeTicket(w.id, request.pause, it, boot)
        }

    private fun scheduleDeferred() {
        val w = window
        val request = w?.resumeRequest
        val desired = if (w != null && request != null) deferredTicket(w, request) else null
        if (desired == null && !hadDeferredJob) return
        val pending = runCatching { SmartResumeJob.ticket(jobs.getPendingJob(SmartResumeJob.ID)) }
        val existing = pending.getOrNull()
        if (desired == null || w == null || request == null) {
            if (existing != null && existing != activeDeferred) cancelDeferred("request changed or ended")
            else if (pending.isSuccess && existing == null) rememberDeferredJob(false)
            return
        }
        if (existing == desired) {
            rememberDeferredJob(true)
            if (!request.deferredRegistered) save(w.copy(resumeRequest = request.copy(deferredRegistered = true)))
            return
        }
        val failure = when {
            pending.isFailure -> "job lookup failed (${pending.exceptionOrNull()?.javaClass?.simpleName})"
            request.deferredRegistered -> "registered job missing"
            else -> {
                // Write first so a killed process can still clean up an obsolete registration.
                rememberDeferredJob(true)
                val result = runCatching { jobs.schedule(SmartResumeJob.registration(context, desired)) }
                if (result.getOrNull() == JobScheduler.RESULT_SUCCESS) {
                    deferredRegistrations++
                    save(w.copy(resumeRequest = request.copy(deferredRegistered = true)))
                    log("Smart Resume deferred job registered session=${desired.session} generation=${desired.generation} " +
                        "idle=true network=none persisted=false")
                    return
                }
                "job registration failed (${result.exceptionOrNull()?.javaClass?.simpleName ?: "rejected"})"
            }
        }
        if (existing != null && existing != activeDeferred) cancelDeferred(failure)
        else if (pending.isSuccess && existing == null) rememberDeferredJob(false)
        val remaining = w.end - System.currentTimeMillis() - MINIMUM_REMAINING
        val now = SystemClock.elapsedRealtime()
        val fallback = request.standard(failure).takeIf { it.alarmAt?.let { at -> at - now <= remaining } == true }
        save(w.copy(resumeRequest = fallback))
        log("Smart Resume deferred job fallback reason=$failure effective=${if (fallback != null) "standard" else "no eligible check"}")
    }

    private fun rememberDeferredJob(value: Boolean) {
        if (hadDeferredJob == value) return
        check(prefs.edit().putBoolean("smartResumeHadJob", value).commit())
        hadDeferredJob = value
    }

    private fun cancelDeferred(reason: String) {
        runCatching { jobs.cancel(SmartResumeJob.ID) }
            .onSuccess {
                rememberDeferredJob(false)
                log("Smart Resume deferred job cancelled reason=$reason")
            }
            .onFailure { log("Smart Resume deferred cancellation failed type=${it.javaClass.simpleName}") }
    }

    private fun pendingDeferredReason(): String? {
        if (Build.VERSION.SDK_INT < 34 || window?.resumeRequest?.deferredGeneration == null) return null
        return runCatching {
            when (val reason = jobs.getPendingJobReason(SmartResumeJob.ID)) {
                JobScheduler.PENDING_JOB_REASON_CONSTRAINT_DEVICE_IDLE -> "device idle constraint"
                JobScheduler.PENDING_JOB_REASON_DEVICE_STATE -> "device state"
                JobScheduler.PENDING_JOB_REASON_APP_STANDBY -> "app standby"
                JobScheduler.PENDING_JOB_REASON_BACKGROUND_RESTRICTION -> "background restriction"
                JobScheduler.PENDING_JOB_REASON_QUOTA -> "quota"
                JobScheduler.PENDING_JOB_REASON_EXECUTING -> "executing"
                JobScheduler.PENDING_JOB_REASON_INVALID_JOB_ID -> "missing"
                JobScheduler.PENDING_JOB_REASON_UNDEFINED -> "undefined"
                else -> "Android reason $reason"
            }
        }.getOrDefault("unavailable")
    }

    fun evaluated(request: ResumeRequest, launched: Boolean, reason: String, trigger: ResumeTrigger,
        finished: Boolean = false, settlingPending: Boolean = false, separateEvent: Long? = null) {
        val w = window?.takeIf { it.resumeRequest == request } ?: return
        resumeEvaluations++
        when (trigger) {
            ResumeTrigger.OPPORTUNITY -> liveEvaluations++
            ResumeTrigger.SETTLING -> settlingEvaluations++
            ResumeTrigger.IDLE_JOB -> idleEvaluations++
            else -> Unit
        }
        val elapsed = SystemClock.elapsedRealtime()
        val evaluated = request.evaluated(elapsed, trigger, separateEvent)
        val next = if (launched || finished || request.policy == ResumePolicy.TIMED) null else
            evaluated.takeIf {
                val at = if (it.managed) elapsed else it.next ?: if (usesStandard()) maxOf(w.nextCheck, elapsed) else elapsed
                (!it.managed || it.alarmAt != null || it.deferredGeneration != null ||
                    it.canUseOpportunity(elapsed, separate = separateEvent != null) || settlingPending) &&
                    w.end - System.currentTimeMillis() >= MINIMUM_REMAINING + (at - elapsed)
            }
        val live = if (request.managed) " live=${evaluated.liveOpportunities}/$MAX_LIVE_OPPORTUNITIES " +
            "settling=${evaluated.settlingChecks} idleEvaluated=${evaluated.deferredFinished} " +
            "idleJobRetained=${next?.deferredGeneration != null} " +
            "liveRemaining=${if (next == null) 0 else MAX_LIVE_OPPORTUNITIES - next.liveOpportunities}" else ""
        log("Auto-resume evaluated session=${w.id} policy=${request.policy.wire} count=${evaluated.evaluations} " +
            "source=${trigger.name.lowercase()} decision=$reason commandAuthorized=$launched next=${next?.alarmAt} off=${Instant.ofEpochMilli(w.end)}$live")
        save(w.copy(resumeRequest = next))
        scheduleResume()
    }

    fun reserveAutomatic(command: String) {
        val next = requireNotNull(window).reserveCommand(command)
        save(next)
        processAttempts++
        log("Automatic ON reserved command=$command pause=${next.interruption} attempts=${next.automaticAttempts}/$MAX_AUTOMATIC_ATTEMPTS")
    }

    fun releaseUnwritten(command: String) {
        val current = window ?: return
        val next = current.releaseUnwritten(command)
        if (next == current) return
        save(next)
        processAttempts--
        log("Automatic ON reservation released before dispatch command=$command remaining=${next.remainingAttempts}")
    }

    fun resumeSnapshot(): Map<String, Any?> = mapOf(
        "interruptionDetection" to detectionMode().wire,
        "detectionFallback" to (detectionMode() == DetectionMode.ANDROID_MANAGED && window?.contentFailure != null),
        "interruptionPolicy" to policy().wire, "interruptionDelay" to delay(),
        "smartResumeFollowUp" to followUp().wire,
        "smartResumeFollowUpEffective" to effectiveFollowUp(),
        "smartResumeFollowUpFallback" to (followUp() != SmartFollowUp.STANDARD && window?.resumeRequest?.fallback != null),
        "observerAvailable" to canSelect(SmartFollowUp.ON_DEMAND),
        "observerBatteryAccess" to (followUp() == SmartFollowUp.ON_DEMAND && context.observerBatteryAccess),
        "observerFallback" to window?.resumeRequest?.takeIf { it.followUp == SmartFollowUp.ON_DEMAND }
            ?.observerState?.let { it !in setOf("requested", "active") },
        "observerStarting" to (window?.resumeRequest?.let {
            it.followUp == SmartFollowUp.ON_DEMAND && it.observerState == "requested"
        } == true),
        "pauseSession" to window?.takeIf { it.interruption != null }?.id,
        "pauseToken" to window?.interruption,
        "autoResumeLimitReached" to (window?.let { it.remainingAttempts == 0 && !it.stayPaused &&
            it.interruption != null && policy() != ResumePolicy.MANUAL } == true),
        "autoResumePolicy" to window?.resumeRequest?.policy?.wire,
        "autoResumeWait" to resumeWait(),
        "autoResumeAt" to resumeTime(),
    )

    private fun effectiveFollowUp() = window?.resumeRequest?.takeIf { it.policy == ResumePolicy.SMART }?.let {
        when {
            !it.managed -> SmartFollowUp.STANDARD.wire
            it.followUp == SmartFollowUp.ON_DEMAND && it.observerState == "active" -> SmartFollowUp.ON_DEMAND.wire
            else -> SmartFollowUp.ANDROID_MANAGED.wire
        }
    }

    private fun resumeWait() = window?.resumeRequest?.let {
        when {
            it.deferredGeneration != null -> "android_opportunity"
            it.managed && it.deferredFinished || !usesStandard() && it.alarmAt == null -> "observation"
            else -> "background"
        }
    }

    private fun resumeTime(): Long? = window?.resumeRequest?.alarmAt?.let {
        System.currentTimeMillis() + (it - SystemClock.elapsedRealtime())
    }
    fun continuous() = usesStandard() && window?.let { !it.periodic && it.boot == boot && boot >= 0 &&
        SystemClock.elapsedRealtime() < it.cutoff && System.currentTimeMillis() < it.end &&
        it.interruption == null && it.eligible && monitoring() } == true

    private fun save(value: ObservationWindow?, edit: SharedPreferences.Editor? = null) {
        if (value == window) {
            if (edit != null) check(edit.commit())
            return
        }
        val json = value?.let { w -> JSONObject().put("id", w.id).put("at", w.confirmedAt)
            .put("boot", w.boot).put("cutoff", w.cutoff).put("periodic", w.periodic)
            .put("next", w.nextCheck).put("end", w.end).put("members", JSONArray(w.members.toList()))
            .put("pause", w.interruption).put("dismissed", w.dismissed).put("detected", w.detectedAt)
            .put("sampled", w.sampledPeriodically).put("resumed", w.resumed)
            .put("resumeRequest", w.resumeRequest?.encode()).put("autoAttempted", w.automaticAttempts > 0)
            .put("automaticAttempts", w.automaticAttempts).put("attemptedPause", w.attemptedPause)
            .put("automaticCommand", w.automaticCommand)
            .put("stayPaused", w.stayPaused).put("eligible", w.eligible)
            .put("contentArmed", w.contentArmed).put("contentFailure", w.contentFailure) }
        check((edit ?: prefs.edit()).putString(KEY, json?.toString()).commit())
        window = value
    }

    private fun read(j: JSONObject): ObservationWindow {
        val ids = j.getJSONArray("members")
        return ObservationWindow(j.getString("id"), j.getLong("at"), j.getInt("boot"), j.getLong("cutoff"),
            j.getBoolean("periodic"), j.getLong("next"), j.getLong("end"),
            (0 until ids.length()).map { ids.getString(it) }.toSet(), j.optString("pause").ifEmpty { null },
            j.optBoolean("dismissed"), j.optLong("detected"), j.optBoolean("sampled"), j.optBoolean("resumed"),
            j.optJSONObject("resumeRequest")?.let { runCatching { ResumeRequest.read(it) }.getOrNull() },
            migratedAttempts(if (j.has("automaticAttempts")) j.optInt("automaticAttempts", -1) else null,
                j.optBoolean("autoAttempted")), j.optBoolean("stayPaused"), j.optBoolean("eligible", true),
            j.optBoolean("contentArmed"), j.optString("contentFailure").ifEmpty { null },
            j.optString("attemptedPause").ifEmpty { null }, j.optString("automaticCommand").ifEmpty { null })
    }

    fun confirmed(id: String, plan: SchedulePlan, now: Instant) {
        if (plan.active.isEmpty() || plan.nextOff == null) return
        window?.takeIf { it.continues(plan, now) }?.let {
            // A confirmed ON closes the old pause even if OFF is observed again
            // as soon as the command settlement fence clears.
            save(it.copy(eligible = true, resumed = it.resumed || it.interruption != null))
            return
        }
        val w = ObservationWindow.start(id, now, SystemClock.elapsedRealtime(), boot, plan)
        save(w)
        log("Observation established session=$id confirmed=$now cutoffElapsed=${w.cutoff}")
    }

    fun continueAcrossQuickEnd(before: SchedulePlan, after: SchedulePlan, now: Instant) {
        val current = window ?: return
        // A surviving recurring member bridges the same effective session.
        if (current.continues(before, now) && before.active.any(after.active::contains)) {
            save(current.copy(members = current.members + after.active))
        }
    }

    fun projectQuickClock(id: String, shift: Long) {
        val current = window?.takeIf { id in it.members } ?: return
        save(current.copy(confirmedAt = current.confirmedAt + shift, end = current.end + shift))
    }

    fun advance(now: Instant): Boolean {
        val old = window ?: return false
        // The Standard anchor stays dormant while Android owns the subscription.
        // A boot change still invalidates elapsed-time Resume state.
        if (!usesStandard() && old.boot == boot) return false
        val next = old.advance(SystemClock.elapsedRealtime(), now.toEpochMilli(), boot)
        save(next)
        if (old.resumeRequest != null && next.resumeRequest == null) log("Auto-resume discarded after reboot or unknown boot count")
        if (usesStandard() && !old.periodic && next.periodic) log("Observation cutoff session=${old.id} elapsed=${SystemClock.elapsedRealtime()} firstPeriodic=${next.nextCheck}")
        return !old.periodic && next.periodic
    }

    fun due() = usesStandard() && window?.let { it.periodic && SystemClock.elapsedRealtime() >= it.nextCheck } == true
    fun sampled(now: Instant, value: Boolean?, source: String) {
        samples++
        prefs.edit().putLong("sessionReadAt", now.toEpochMilli()).putString("sessionReadValue", value.toString()).apply()
        log("Observation source=$source setting=$value at=$now elapsed=${SystemClock.elapsedRealtime()} next=${window?.nextCheck}")
        if (usesStandard()) window?.let { save(it.checked(SystemClock.elapsedRealtime())) }
    }

    fun update(state: SessionState, plan: SchedulePlan, now: Instant, source: String, setting: Boolean?,
        fresh: Boolean = true, delivery: ContentDelivery? = null) {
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
            if (next.eligible && fresh && state.interrupted() && (next.interruption == null || next.resumed) &&
                setting == false && state.retryCount == 0 &&
                state.command?.purpose != CommandPurpose.RESTORE &&
                !state.pendingOn && (state.command == null || state.command.phase == CommandPhase.SETTLING)) {
                val token = UUID.randomUUID().toString()
                val blocked = when {
                    next.stayPaused -> "Stay paused"
                    policy() == ResumePolicy.MANUAL -> "manual policy"
                    next.remainingAttempts <= 0 -> "session automatic attempt limit reached"
                    source == "interruption preferences" -> "preferences changed"
                    boot < 0 -> "unknown boot"
                    !hasResumeTime(plan.nextOff, now.plusSeconds(delay().toLong() * 60)) -> "insufficient time after wait"
                    else -> null
                }
                val request = if (blocked == null) {
                    val detected = SystemClock.elapsedRealtime()
                    val selected = followUp()
                    val method = if (canSelect(selected)) selected else SmartFollowUp.ANDROID_MANAGED
                    ResumeRequest.create(policy(), token, boot, detected, delay(), method)?.let {
                        if (it.followUp == SmartFollowUp.ON_DEMAND) it.copy(observerUntil = detected +
                            minOf(ON_DEMAND_OBSERVER_LIMIT, next.end - now.toEpochMilli() - MINIMUM_REMAINING))
                        else it
                    }
                } else null
                next = next.copy(interruption = token, detectedAt = now.toEpochMilli(),
                    sampledPeriodically = !usesStandard() || next.periodic, dismissed = false, resumed = false, resumeRequest = request)
                if (request != null) log("Auto-resume requested policy=${request.policy.wire} earliestElapsed=${request.earliest} off=${plan.nextOff} " +
                    "detectedElapsed=${request.detectedElapsed} detection=${detectionMode().wire} standardActive=${usesStandard()} " +
                    "selected=${followUp().wire} requested=${request.followUp.wire} remaining=${next.remainingAttempts}")
                else log("Auto-resume not created reason=$blocked pause=$token remaining=${next.remainingAttempts}")
                log("Interruption detected at=$now source=$source periodic=${next.periodic} pause=$token")
            } else if (!state.interrupted() && !state.pendingOn && state.command?.phase != CommandPhase.SETTLING &&
                state.overrideReason != OverrideReason.RECOVERY) {
                val resumed = next.resumed || next.interruption != null && setting == true
                next = next.copy(interruption = null, dismissed = false, resumed = resumed, resumeRequest = null)
            }
            // An optional alarm or job cannot repair revoked switching access.
            // Reconcile this even during the first wait, independently of RESTORE.
            if (next.resumeRequest != null && (setting == true && fresh ||
                    !prefs.getBoolean("rootAllowed", false) ||
                    Build.VERSION.SDK_INT >= 31 && !alarms.canScheduleExactAlarms())) {
                log("Auto-resume cancelled reason=${if (setting == true && fresh) "airplane mode already ON" else "missing switching or exact-alarm permission"} session=${next.id}")
                next = next.copy(resumeRequest = null)
            }
            save(next)
        }
        val repair = source == Intent.ACTION_BOOT_COMPLETED || source == Intent.ACTION_MY_PACKAGE_REPLACED ||
            old?.boot?.let { it != boot } == true
        val usedStandard = usesStandard()
        configureStandard(state)
        scheduleResume()
        if (delivery != null) {
            val request = window?.resumeRequest?.pause
            log("Content observation result setting=$setting classification=${state.overrideReason} " +
                "resumeCreated=${request != null && request != old?.resumeRequest?.pause}")
        }
        // A same-ID replacement releases the old job's execution lifetime. Commit
        // the classification and Resume alarm before handing the job back to Android.
        configureContent(state, old?.contentArmed == true, repair, delivery)
        if (!usedStandard && usesStandard()) {
            advance(now)
            configureStandard(state)
        }
    }

    private fun configureStandard(state: SessionState) {
        configureService(continuous() && !state.pendingOn && state.overrideReason != OverrideReason.RECOVERY && state.retryCount == 0)
        schedule()
    }

    private fun wantsContent(w: ObservationWindow, state: SessionState) =
        !usesStandard() && w.eligible && w.interruption == null &&
            state.owned && !state.interrupted() && !state.pendingOn &&
            state.overrideReason != OverrideReason.RECOVERY && state.retryCount == 0 &&
            state.command?.waiting != true

    fun acceptsContent(delivery: ContentDelivery, state: SessionState, plan: SchedulePlan, now: Instant): Boolean {
        val w = window ?: return false
        return !delivery.stopped && w.id == delivery.ticket.session && w.continues(plan, now) &&
            wantsContent(w, state) && currentContent() == delivery.ticket
    }

    fun discardContent(delivery: ContentDelivery) {
        if (!delivery.stopped && currentContent() == delivery.ticket) {
            window?.takeIf { it.id == delivery.ticket.session }?.let { save(it.copy(contentArmed = false)) }
            log("Content observation finished without rearm: no eligible session")
        }
    }

    private fun currentContent(): ContentTicket? =
        SessionContentJob.ticket(jobs.getPendingJob(SessionContentJob.ID))

    private fun cancelContent(reason: String) {
        runCatching { jobs.cancel(SessionContentJob.ID) }
            .onSuccess { log("Content observation cancelled reason=$reason") }
            .onFailure { log("Content observation cancellation failed type=${it.javaClass.simpleName}") }
    }

    private fun configureContent(state: SessionState, wasArmed: Boolean, repair: Boolean, delivery: ContentDelivery?) {
        val w = window
        if (usesStandard() && !wasArmed) return
        if (delivery?.stopped == true) return // Android owns retry of an interrupted delivery.
        val pending = runCatching { currentContent() }
        val ticket = pending.getOrNull()
        if (w == null || !wantsContent(w, state)) {
            if (delivery != null) log("Content observation finished without rearm: session no longer needs observation")
            else if (ticket != null || wasArmed) cancelContent("session no longer needs Android observation")
            if (w?.contentArmed == true) save(w.copy(contentArmed = false))
            return
        }

        if (ticket?.session == w.id && ticket != delivery?.ticket) {
            if (!w.contentArmed) save(w.copy(contentArmed = true))
            return
        }
        val rearming = delivery != null
        val failure = when {
            pending.isFailure -> "registration check failed (${pending.exceptionOrNull()?.javaClass?.simpleName})"
            w.contentArmed && !repair && !rearming -> "registered job was missing"
            else -> {
                val next = ContentTicket(w.id, UUID.randomUUID().toString())
                val result = runCatching { scheduleContent(SessionContentJob.registration(context, next)) }
                if (result.getOrNull() == JobScheduler.RESULT_SUCCESS) {
                    delivery?.replaced = true
                    save(w.copy(contentArmed = true))
                    log("Content observation ${if (rearming) "rearmed" else "registered"} session=${w.id} generation=${next.generation}")
                    return
                }
                "${if (rearming) "rearm" else "registration"} failed (${result.exceptionOrNull()?.javaClass?.simpleName ?: "rejected"})"
            }
        }
        // No retry loop and no concurrent observers. A queued content callback can
        // no longer qualify once this session has fallen back.
        save(w.copy(contentArmed = false, contentFailure = failure))
        if (!rearming) cancelContent(failure)
        log("Standard detection fallback session=${w.id} reason=$failure")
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

    fun report(serviceRunning: Boolean): String {
        val w = window
        val registration = if (detectionMode() == DetectionMode.STANDARD && w?.contentArmed != true) "none"
            else runCatching { currentContent()?.let { "${it.session}/${it.generation}" } ?: "none" }
                .getOrDefault("unavailable")
        val mechanism = when {
            w?.eligible != true -> "inactive"
            usesStandard() -> if (monitoring()) "standard" else "inactive"
            w.contentArmed && registration !in setOf("unavailable", "none") -> "android-managed"
            else -> "inactive"
        }
        val request = w?.resumeRequest
        val pid = SmartResumeObserver.foregroundPid(context)
        val ticket = request?.liveTicket(w.id)
        val registered = ticket != null && SmartResumeObserver.registered(context, ticket, pid)
        val grant = ticket != null && request.observerUntil?.let { observerGrant.matches(ticket, it) } == true
        val now = SystemClock.elapsedRealtime()
        val active = registered && grant && now < (request?.observerUntil ?: 0)
        val effective = if (!active && effectiveFollowUp() == SmartFollowUp.ON_DEMAND.wire)
            SmartFollowUp.ANDROID_MANAGED.wire else effectiveFollowUp()
        val lifetime = prefs.getLong("resumeObserverEntered", -1).takeIf { it in 0..now }?.let { now - it }
        return "Detection selected=${detectionMode().wire} effective=$mechanism contentRegistration=$registration " +
            "fallback=${w?.contentFailure} standardInterruptionServiceRunning=$serviceRunning\n" +
            "Separate Smart Resume observer saved=${request?.observerState} requested=$observerOwned " +
            "foregroundAvailable=${pid != null} pid=$pid listenerRegistered=$registered grant=$grant " +
            "batteryAccess=${context.observerBatteryAccess} lease=${ticket.takeIf { request?.observerUntil != null }} untilElapsed=${request?.observerUntil} " +
            "elapsed=$now lifetimeMs=$lifetime lastEvaluatedEvent=${request?.lastObserverEvent}\n" +
            "Observation session=${w?.id} confirmedWall=${w?.confirmedAt} cutoffElapsed=${w?.cutoff} " +
            "periodic=${w?.periodic} nextCheckElapsed=${w?.nextCheck} detectedWall=${w?.detectedAt} " +
            "processSamples=$samples\n" +
            "Auto-resume policy=${policy().wire} armed=$resumeAlarm attempts=${w?.automaticAttempts}/$MAX_AUTOMATIC_ATTEMPTS " +
            "remainingAttempts=${w?.remainingAttempts} interruption=${w?.interruption} " +
            "detectedElapsed=${request?.detectedElapsed} earliestElapsed=${request?.earliest} " +
            "suppressed=${w?.stayPaused} requestEvaluations=${w?.resumeRequest?.evaluations} " +
            "processEvaluations=$resumeEvaluations processWakeupRegistrations=$resumeAlarms " +
            "processLiveEvaluations=$liveEvaluations processSettlingChecks=$settlingEvaluations " +
            "processIdleEvaluations=$idleEvaluations processAutomaticAttempts=$processAttempts\n" +
            "Smart Resume follow-up selected=${followUp().wire} effective=$effective " +
            "observerCompatible=${canSelect(SmartFollowUp.ON_DEMAND)} observerStatus=${request?.observerState} " +
            "generation=${w?.resumeRequest?.deferredGeneration} pendingReason=${pendingDeferredReason()} " +
            "fallback=${w?.resumeRequest?.fallback} processDeferredRegistrations=$deferredRegistrations " +
            "liveOpportunities=${w?.resumeRequest?.liveOpportunities}/$MAX_LIVE_OPPORTUNITIES " +
            "settlingChecks=${w?.resumeRequest?.settlingChecks} idleEvaluated=${w?.resumeRequest?.deferredFinished}"
    }

    fun serviceDenied() {
        serviceRequested = false
        if (!usesStandard()) return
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
        val at = w?.takeIf { usesStandard() && it.eligible && monitoring() }?.let {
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
        scheduleDeferred()
        val w = window
        val request = w?.resumeRequest?.takeIf { it.boot == boot }
        val next = request?.alarmAt?.takeIf {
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
        w.id == id && r != null && r.boot == boot && r.alarmAt != null &&
            token == "${r.pause}:${r.alarmAt}" && token == prefs.getString("resumeAlarmToken", null) &&
            r.due(SystemClock.elapsedRealtime(), periodicObservation = false)
    } == true

    fun validDelivery(id: String?, token: String?) = usesStandard() && window?.id == id && id != null &&
        prefs.getString("monitorAlarmId", null) == id && prefs.getLong("monitorAlarmAt", 0).toString() == token

    fun dismiss(id: String, token: String): Boolean {
        val current = window?.takeIf { it.id == id && it.interruption == token } ?: return false
        save(current.copy(dismissed = true))
        log("Interruption notification dismissed")
        return true
    }

    companion object {
        const val CHECK = "com.airplane.scheduler.OBSERVE"
        const val RESUME = "com.airplane.scheduler.RESUME"
        const val AUTO_RESUME = "com.airplane.scheduler.AUTO_RESUME"
        const val STAY_PAUSED = "com.airplane.scheduler.STAY_PAUSED"
        const val DISMISS = "com.airplane.scheduler.DISMISS"
        const val SERVICE_NOTICE = 31
        const val SESSION_NOTICE = ScheduleNotifications.SESSION_ID
        private const val KEY = "observationWindow"
    }
}
