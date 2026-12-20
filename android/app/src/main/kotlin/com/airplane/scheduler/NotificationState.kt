package com.airplane.scheduler

import java.time.Instant

internal enum class SessionNoticeKind {
    ACTIVE, RESUMING, PAUSED, TIMED_EARLY, TIMED_WAITING, SMART_EARLY, SMART_WAITING, STAY_PAUSED, LIMIT_REACHED, MANUAL_RESUME,
}

internal data class SessionNotice(
    val kind: SessionNoticeKind,
    val session: String,
    val end: Instant,
    val pause: String? = null,
    val earliest: Instant? = null,
    val resume: Boolean = false,
    val stayPaused: Boolean = false,
    val offConfirmed: Boolean = false,
)

internal fun sessionNotice(
    state: SessionState, window: ObservationWindow?, end: Instant?, protectedOff: Instant?,
    now: Instant, elapsed: Long, access: Boolean, policy: ResumePolicy, actionsAllowed: Boolean = true,
): SessionNotice? {
    val w = window ?: return null
    if (end == null || end <= now || !w.eligible || state.keepOn) return null
    val command = state.command
    val confirmedOn = command?.purpose == CommandPurpose.SCHEDULE_START && command.target &&
        command.phase == CommandPhase.SETTLING
    // Success has already been committed by the engine. The old interruption token
    // can legitimately remain present throughout the three-second settlement fence.
    if (state.owned && access && protectedOff == end && state.retryCount == 0 &&
        state.overrideReason != OverrideReason.RECOVERY && (confirmedOn ||
            state.observed == true && !state.interrupted() && !state.pendingOn && command == null)) {
        return SessionNotice(SessionNoticeKind.ACTIVE, w.id, end)
    }
    val pause = w.interruption ?: return null
    if (w.dismissed || state.retryCount > 0 || state.overrideReason == OverrideReason.RECOVERY) return null
    if (state.pendingOn && command?.phase == CommandPhase.RUNNING) {
        return SessionNotice(SessionNoticeKind.RESUMING, w.id, end, pause)
    }
    if (!state.interrupted() || command != null) return null
    val request = w.resumeRequest?.takeIf {
        it.policy == policy && it.pause == pause && it.boot == w.boot && !w.stayPaused &&
            w.attemptAvailable && access && hasResumeTime(end, now)
    }
    val earliest = request?.earliest?.takeIf { it > elapsed }?.let { now.plusMillis(it - elapsed) }
    val kind = when {
        w.stayPaused -> SessionNoticeKind.STAY_PAUSED
        request?.policy == ResumePolicy.SMART -> if (earliest != null) SessionNoticeKind.SMART_EARLY else SessionNoticeKind.SMART_WAITING
        request?.policy == ResumePolicy.TIMED -> if (earliest != null) SessionNoticeKind.TIMED_EARLY else SessionNoticeKind.TIMED_WAITING
        policy != ResumePolicy.MANUAL && w.remainingAttempts == 0 -> SessionNoticeKind.LIMIT_REACHED
        policy != ResumePolicy.MANUAL || !access -> SessionNoticeKind.MANUAL_RESUME
        else -> SessionNoticeKind.PAUSED
    }
    return SessionNotice(kind, w.id, end, pause, earliest,
        // A settings-only update may reuse the last reading. Resume independently
        // checks the current setting and protected deadline before executing.
        resume = actionsAllowed && access && state.observed != null && state.manualUntil == end,
        stayPaused = actionsAllowed && request != null, offConfirmed = state.observed == false)
}

internal enum class NotificationProblem { RESTORE_ON, RESTORE_UNKNOWN, RESTORE_CHECKING, START_FAILED, ROOT, ALARMS, DETECTION }

internal fun notificationProblem(
    state: SessionState, relevant: Boolean, root: Boolean, exact: Boolean,
    startFailed: Boolean, fresh: Boolean, hadRestorationProblem: Boolean,
): NotificationProblem? {
    val command = state.command
    if (state.owned && !state.keepOn && (command?.purpose == CommandPurpose.RESTORE &&
            command.phase in setOf(CommandPhase.UNCERTAIN, CommandPhase.STALLED) || state.retryCount > 1 ||
            hadRestorationProblem && state.retryCount > 0)) {
        return when {
            command?.phase == CommandPhase.SETTLING && !command.target && state.observed == false -> NotificationProblem.RESTORE_CHECKING
            fresh && state.observed == true && command?.waiting != true -> NotificationProblem.RESTORE_ON
            else -> NotificationProblem.RESTORE_UNKNOWN
        }
    }
    if (!relevant || command?.phase == CommandPhase.RUNNING) return null
    return when {
        !root -> NotificationProblem.ROOT
        !exact -> NotificationProblem.ALARMS
        startFailed -> NotificationProblem.START_FAILED
        else -> null
    }
}

internal fun problemNotificationsEnabled(explicit: Boolean?): Boolean = explicit == true

internal fun ObservationWindow.detectionProblem(policy: ResumePolicy): String? =
    repair.episode?.takeIf { repair.due == null && !contentArmed && eligible && interruption == null &&
        resumeRequest == null && policy != ResumePolicy.MANUAL && !stayPaused && remainingAttempts > 0 }

internal const val INFORMATION_MS = 5 * 60_000L

// Both bounds can shorten an informational notice. Neither a clock rollback
// nor changing the scheduled end can renew the original five minutes.
internal fun informationRemaining(until: Long, elapsedUntil: Long, now: Instant, elapsed: Long): Long =
    minOf(until - now.toEpochMilli(), elapsedUntil - elapsed).takeIf { it in 1..INFORMATION_MS } ?: 0L
