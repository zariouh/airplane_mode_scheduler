package com.airplane.scheduler

import java.time.Instant

internal const val MAX_AUTOMATIC_ATTEMPTS = 3

internal fun migratedAttempts(count: Int?, legacy: Boolean): Int =
    (count ?: if (legacy) 1 else 0).takeIf { it in 0..MAX_AUTOMATIC_ATTEMPTS } ?: MAX_AUTOMATIC_ATTEMPTS

internal const val MAX_REPAIRS = 3
internal const val REPAIR_DELAY = 60_000L

/** Reservations are spent before calling AlarmManager, even if admission fails. */
internal data class DetectionRepair(
    val used: Int = 0,
    val episode: String? = null,
    val reason: String? = null,
    val due: Long? = null,
    val retryAfter: Long = 0,
) {
    fun failed(id: String, why: String, elapsed: Long, canSchedule: Boolean): DetectionRepair {
        val reserve = episode == null && used < MAX_REPAIRS && canSchedule
        return copy(used = if (reserve) used + 1 else used, episode = episode ?: id, reason = why,
            due = if (reserve) elapsed + REPAIR_DELAY else due, retryAfter = elapsed + REPAIR_DELAY)
    }

    fun accepts(token: String, elapsed: Long) = episode == token && due != null && elapsed >= due
    fun restored() = DetectionRepair(used)
    fun invalidate() = copy(due = null, retryAfter = 0)
}

internal data class ObservationWindow(
    val id: String,
    val confirmedAt: Long,
    val boot: Int,
    val end: Long,
    val members: Set<String>,
    val interruption: String? = null,
    val dismissed: Boolean = false,
    val detectedAt: Long = 0,
    val resumed: Boolean = false,
    val resumeRequest: ResumeRequest? = null,
    val automaticAttempts: Int = 0,
    val stayPaused: Boolean = false,
    val eligible: Boolean = true,
    val contentArmed: Boolean = false,
    val repair: DetectionRepair = DetectionRepair(),
    val attemptedPause: String? = null,
    val automaticCommand: String? = null,
    // Retain the beginning even after the first member of an overlap ends.
    val sessionStart: Long = confirmedAt,
) {
    val remainingAttempts get() = MAX_AUTOMATIC_ATTEMPTS - automaticAttempts
    val attemptAvailable get() = remainingAttempts > 0 && (interruption == null || attemptedPause != interruption)

    // Persist before handing off to the executor. Loss of the process or an
    // unconfirmed result must conservatively leave this slot spent.
    fun reserveCommand(id: String): ObservationWindow {
        check(interruption != null && attemptAvailable && !stayPaused && eligible)
        return copy(automaticAttempts = automaticAttempts + 1, attemptedPause = interruption,
            automaticCommand = id, resumeRequest = null)
    }

    fun releaseUnwritten(id: String): ObservationWindow =
        if (automaticCommand != id || automaticAttempts <= 0) this else
            copy(automaticAttempts = automaticAttempts - 1, automaticCommand = null, attemptedPause = null)

    fun onBoot(currentBoot: Int) = if (boot == currentBoot && currentBoot >= 0) this else
        copy(boot = currentBoot, resumeRequest = null, contentArmed = false, repair = repair.invalidate())

    fun continues(plan: SchedulePlan, now: Instant, edit: Boolean = false): Boolean {
        if (now.toEpochMilli() >= end || plan.nextOff == null || plan.active.isEmpty()) return false
        return members.any(plan.active::contains) || !edit && plan.nextOff.toEpochMilli() == end
    }

    companion object {
        fun start(id: String, now: Instant, boot: Int, plan: SchedulePlan) =
            ObservationWindow(id, now.toEpochMilli(), boot, requireNotNull(plan.nextOff).toEpochMilli(), plan.active,
                sessionStart = plan.activeSince?.toEpochMilli() ?: now.toEpochMilli())
    }
}

internal fun SessionState.interrupted() = manualUntil != null &&
    (overrideReason == OverrideReason.MANUAL_OFF || owned && overrideReason == OverrideReason.ANDROID_OFF)

internal fun ObservationWindow.accepts(session: String?, token: String?, state: SessionState,
    plan: SchedulePlan, now: Instant, fromNotice: Boolean = true): Boolean =
    session == id && token != null && token == interruption && (!fromNotice || !dismissed) && continues(plan, now) &&
        state.interrupted() && state.manualUntil == plan.nextOff && !state.pendingOn && state.retryCount == 0 &&
        state.command == null


internal fun ObservationWindow.canEvaluate(policy: ResumePolicy, bootCount: Int, state: SessionState,
    plan: SchedulePlan, now: Instant): Boolean = evaluationBlock(resumeRequest, policy, bootCount, state, plan, now) == null

internal fun ObservationWindow.evaluationBlock(request: ResumeRequest?, policy: ResumePolicy, bootCount: Int,
    state: SessionState, plan: SchedulePlan, now: Instant): String? = when {
    request == null || request != resumeRequest || request.pause != interruption ||
        bootCount < 0 || request.boot != bootCount -> "stale request"
    request.policy != policy -> "Resume policy changed"
    stayPaused -> "user suppressed automatic resumption"
    remainingAttempts == 0 -> "session automatic attempt limit reached"
    !attemptAvailable -> "interruption already attempted"
    now.toEpochMilli() >= end || plan.nextOff?.isAfter(now) != true || plan.active.isEmpty() -> "session expired"
    !hasResumeTime(plan.nextOff, now) -> "insufficient remaining session time"
    !eligible || !continues(plan, now) || !state.interrupted() || state.manualUntil != plan.nextOff -> "session or pause changed"
    state.pendingOn || state.command != null || state.retryCount != 0 -> "command or recovery already pending"
    else -> null
}

// A confirmed scheduler window is essential. A scheduled OFF alone can also
// exist for independently enabled airplane mode. Manual OFF releases ownership
// after settlement but keeps that same window and its protected deadline.
internal fun ObservationWindow.watchesForResume(state: SessionState) =
    eligible && interruption != null && !resumed && state.interrupted() &&
        state.manualUntil?.toEpochMilli() == end && !state.keepOn && !state.pendingOn &&
        state.command == null && state.retryCount == 0 && state.retryAt == null &&
        (state.owned || state.overrideReason == OverrideReason.MANUAL_OFF &&
            state.scheduledOffAt?.toEpochMilli() == end)

internal fun ObservationWindow.canResumePause(state: SessionState, plan: SchedulePlan, now: Instant,
    currentBoot: Int, protectedEnd: Instant?): Boolean =
    watchesForResume(state) && currentBoot >= 0 && currentBoot == boot && continues(plan, now) &&
        state.manualUntil == plan.nextOff && protectedEnd != null && protectedEnd == plan.nextOff && now < protectedEnd

internal fun SessionState.resumeConfirmedOn(): SessionState? =
    if (observed == true && interrupted()) copy(owned = true, manualUntil = null, overrideReason = null) else null
