package com.airplane.scheduler

import java.time.Instant

internal const val MAX_AUTOMATIC_ATTEMPTS = 3

internal fun migratedAttempts(count: Int?, legacy: Boolean): Int =
    (count ?: if (legacy) 1 else 0).takeIf { it in 0..MAX_AUTOMATIC_ATTEMPTS } ?: MAX_AUTOMATIC_ATTEMPTS

internal const val CONTINUOUS_MS = 90 * 60_000L
internal const val PERIOD_MS = 2 * 60 * 60_000L

internal enum class DetectionMode(val wire: String) {
    STANDARD("standard"),
    ANDROID_MANAGED("android_managed");

    companion object {
        fun read(value: String?) = entries.firstOrNull { it.wire == value } ?: STANDARD
    }
}

/** Both deadlines use elapsedRealtime (including sleep) within the recorded boot. */
internal data class ObservationWindow(
    val id: String,
    val confirmedAt: Long,
    val boot: Int,
    val cutoff: Long,
    val periodic: Boolean,
    val nextCheck: Long,
    val end: Long,
    val members: Set<String>,
    val interruption: String? = null,
    val dismissed: Boolean = false,
    val detectedAt: Long = 0,
    val sampledPeriodically: Boolean = false,
    val resumed: Boolean = false,
    val resumeRequest: ResumeRequest? = null,
    val automaticAttempts: Int = 0,
    val stayPaused: Boolean = false,
    val eligible: Boolean = true,
    val contentArmed: Boolean = false,
    val contentFailure: String? = null,
    val attemptedPause: String? = null,
    val automaticCommand: String? = null,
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

    fun advance(elapsed: Long, wall: Long, currentBoot: Int): ObservationWindow {
        if (boot != currentBoot || currentBoot < 0 && !periodic) {
            // Wall time can change across reboot. Never mint another continuous budget.
            val wallAnchor = confirmedAt + CONTINUOUS_MS
            val delay = if (wall < wallAnchor) PERIOD_MS + (wallAnchor - wall).coerceAtMost(CONTINUOUS_MS)
                else PERIOD_MS - (wall - wallAnchor) % PERIOD_MS
            return copy(boot = currentBoot, cutoff = elapsed, periodic = true, nextCheck = elapsed + delay,
                resumeRequest = null, contentArmed = false)
        }
        if (!periodic && elapsed >= cutoff) return copy(periodic = true)
        return this
    }

    fun checked(elapsed: Long): ObservationWindow {
        if (!periodic || elapsed < nextCheck) return this
        return copy(nextCheck = nextCheck + ((elapsed - nextCheck) / PERIOD_MS + 1) * PERIOD_MS)
    }

    fun continues(plan: SchedulePlan, now: Instant, edit: Boolean = false): Boolean {
        if (now.toEpochMilli() >= end || plan.nextOff == null || plan.active.isEmpty()) return false
        return members.any(plan.active::contains) || !edit && plan.nextOff.toEpochMilli() == end
    }

    companion object {
        fun start(id: String, now: Instant, elapsed: Long, boot: Int, plan: SchedulePlan) =
            ObservationWindow(id, now.toEpochMilli(), boot, elapsed + CONTINUOUS_MS, false,
                elapsed + CONTINUOUS_MS + PERIOD_MS, requireNotNull(plan.nextOff).toEpochMilli(), plan.active)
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
