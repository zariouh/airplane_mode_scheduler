package com.airplane.scheduler

import java.time.Instant

internal const val CONTINUOUS_MS = 90 * 60_000L
internal const val PERIOD_MS = 2 * 60 * 60_000L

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
    val autoAttempted: Boolean = false,
    val stayPaused: Boolean = false,
    val eligible: Boolean = true,
) {
    fun advance(elapsed: Long, wall: Long, currentBoot: Int): ObservationWindow {
        if (boot != currentBoot || currentBoot < 0 && !periodic) {
            // Wall time can change across reboot. Never mint another continuous budget.
            val wallAnchor = confirmedAt + CONTINUOUS_MS
            val delay = if (wall < wallAnchor) PERIOD_MS + (wallAnchor - wall).coerceAtMost(CONTINUOUS_MS)
                else PERIOD_MS - (wall - wallAnchor) % PERIOD_MS
            return copy(boot = currentBoot, cutoff = elapsed, periodic = true, nextCheck = elapsed + delay,
                resumeRequest = null)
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
    overrideReason in setOf(OverrideReason.ANDROID_OFF, OverrideReason.MANUAL_OFF)

/** Read-only observation may pause an established ON. It never grants permission to write ON. */
internal fun SessionState.observeInterruption(value: Boolean?, plan: SchedulePlan, established: Boolean): SessionState {
    if (!established || !owned || value != false || pendingOn || retryCount != 0 ||
        manualUntil != null || plan.active.isEmpty() || plan.nextOff == null) return this
    // Command settlement owns its short confirmation interval. Its existing completion
    // callback immediately reconciles any OFF that is still present when the fence ends.
    if (command != null) return this
    return copy(observed = false, manualUntil = plan.nextOff, overrideReason = OverrideReason.ANDROID_OFF)
}

internal fun ObservationWindow.accepts(session: String?, token: String?, state: SessionState,
    plan: SchedulePlan, now: Instant, fromNotice: Boolean = true): Boolean =
    session == id && token != null && token == interruption && (!fromNotice || !dismissed) && continues(plan, now) &&
        state.interrupted() && state.manualUntil == plan.nextOff && !state.pendingOn && state.retryCount == 0 &&
        state.command == null


internal fun ObservationWindow.canEvaluate(policy: ResumePolicy, bootCount: Int, state: SessionState,
    plan: SchedulePlan, now: Instant): Boolean {
    val request = resumeRequest ?: return false
    return policy == request.policy && bootCount >= 0 && request.boot == bootCount &&
        eligible && !autoAttempted && !stayPaused && hasResumeTime(plan.nextOff, now) &&
        accepts(id, request.pause, state, plan, now, fromNotice = false)
}
