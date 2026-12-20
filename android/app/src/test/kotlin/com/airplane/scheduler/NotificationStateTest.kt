package com.airplane.scheduler

import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class NotificationStateTest {
    private val now = Instant.parse("2026-12-08T23:00:00Z")
    private val end = now.plusSeconds(8 * 3600)
    private val plan = SchedulePlan(setOf("sleep"), emptyList(), null, end)
    private val active = SessionState(owned = true, observed = true)
    private val paused = active.copy(observed = false, manualUntil = end, overrideReason = OverrideReason.ANDROID_OFF)
    private val window = ObservationWindow.start("sleep", now, 1, plan)
        .copy(interruption = "pause")
    private fun project(state: SessionState, metadata: ObservationWindow = window, at: Instant = now,
        elapsed: Long = 200L, access: Boolean = true, policy: ResumePolicy = ResumePolicy.SMART,
        protectedOff: Instant? = end) = sessionNotice(state, metadata, end, protectedOff, at, elapsed, access, policy)

    @Test fun detectionAlertsOnlyAfterFailureAndOnlyWhenRelevant() {
        val pending = window.copy(interruption = null,
            repair = DetectionRepair().failed("one", "registration rejected", 1000L, true))
        assertNull(pending.detectionProblem(ResumePolicy.SMART))
        val failed = pending.copy(repair = pending.repair.invalidate())
        assertEquals("one", failed.detectionProblem(ResumePolicy.SMART))
        assertEquals("one", failed.detectionProblem(ResumePolicy.TIMED))
        assertNull(failed.detectionProblem(ResumePolicy.MANUAL))
        assertNull(failed.copy(stayPaused = true).detectionProblem(ResumePolicy.SMART))
        assertNull(failed.copy(automaticAttempts = 3).detectionProblem(ResumePolicy.SMART))
        assertNull(failed.copy(interruption = "pause").detectionProblem(ResumePolicy.SMART))
        assertNull(failed.copy(repair = failed.repair.restored()).detectionProblem(ResumePolicy.SMART))
    }

    @Test fun successOutranksAnObsoletePauseThroughoutTheSettlementFence() {
        val request = requireNotNull(ResumeRequest.create(ResumePolicy.SMART, "pause", 1, 100, 5))
        val old = window.copy(resumeRequest = request, automaticAttempts = 1, attemptedPause = "pause")
        val command = ModeCommand("resume", true, now,
            CommandPhase.RUNNING, CommandPurpose.SCHEDULE_START)
        val running = active.copy(observed = false, pendingOn = true, command = command)
        val pending = project(running, old)!!
        assertEquals(SessionNoticeKind.RESUMING, pending.kind)
        assertFalse(pending.resume)
        assertFalse(pending.stayPaused)
        val confirmed = active.copy(command = command.copy(phase = CommandPhase.SETTLING))
        val projected = project(confirmed, old)
        for (elapsed in listOf(0L, 50L, 1_000L, 2_999L)) {
            assertEquals(SessionNoticeKind.ACTIVE, project(confirmed, old, now.plusMillis(elapsed))?.kind)
            assertEquals(projected, project(confirmed.copy(observed = null), old, now.plusMillis(elapsed)))
            assertEquals(projected, project(confirmed.copy(observed = false), old, now.plusMillis(elapsed)))
        }
        assertEquals(projected, project(active, old.copy(interruption = null, resumeRequest = null), now.plusSeconds(3)))
    }

    @Test fun neverPromisesOffForManualHandoverOrUnprotectedOwnership() {
        assertNull(project(active, protectedOff = null))
        assertNull(project(active, access = false))
        assertNull(project(active.copy(keepOn = true, owned = false)))
        assertNull(project(active, at = end))
        assertEquals(SessionNoticeKind.ACTIVE, project(active)?.kind)
    }

    @Test fun distinguishesWaitingSuppressedAndExhaustedRequests() {
        val smart = requireNotNull(ResumeRequest.create(ResumePolicy.SMART, "pause", 1, 100, 5, SmartFollowUp.ANDROID_MANAGED))
        val timed = requireNotNull(ResumeRequest.create(ResumePolicy.TIMED, "pause", 1, 100, 5))
        val early = project(paused, window.copy(resumeRequest = smart))!!
        assertEquals(SessionNoticeKind.SMART_EARLY, early.kind)
        assertEquals(now.plusMillis(smart.earliest - 200), early.earliest)
        val waiting = smart.evaluated(smart.earliest).copy(liveOpportunities = 3)
        assertEquals(SessionNoticeKind.SMART_WAITING, project(paused, window.copy(resumeRequest = waiting), elapsed = smart.earliest)?.kind)
        assertEquals(SessionNoticeKind.TIMED_EARLY, project(paused, window.copy(resumeRequest = timed), policy = ResumePolicy.TIMED)?.kind)
        assertEquals(SessionNoticeKind.TIMED_WAITING, project(paused, window.copy(resumeRequest = timed), elapsed = timed.earliest, policy = ResumePolicy.TIMED)?.kind)
        assertEquals(SessionNoticeKind.PAUSED, project(paused, policy = ResumePolicy.MANUAL)?.kind)
        val stayed = project(paused, window.copy(stayPaused = true))!!
        assertEquals(SessionNoticeKind.STAY_PAUSED, stayed.kind)
        assertTrue(stayed.resume)
        assertFalse(stayed.stayPaused)
        assertEquals(SessionNoticeKind.MANUAL_RESUME, project(paused)?.kind)
        assertFalse(project(paused, access = false)!!.resume)
        assertNull(project(paused, window.copy(dismissed = true)))
        assertEquals(SessionNoticeKind.MANUAL_RESUME, project(paused, window.copy(resumeRequest = smart), at = end.minusSeconds(299))?.kind)
    }

    @Test fun restorationProblemOutlivesTheSessionAndQualifiesUncertainReads() {
        val off = ModeCommand("off", false, end, CommandPhase.UNCERTAIN, CommandPurpose.RESTORE)
        fun problem(state: SessionState, fresh: Boolean = true, previouslyFailed: Boolean = true) =
            notificationProblem(state, false, true, true, false, fresh, previouslyFailed)
        val failed = active.copy(command = off, retryCount = 1)
        assertEquals(NotificationProblem.RESTORE_ON, problem(failed))
        assertEquals(NotificationProblem.RESTORE_UNKNOWN, problem(failed, fresh = false))
        assertEquals(NotificationProblem.RESTORE_UNKNOWN, problem(failed.copy(observed = null)))
        assertNull(problem(failed.copy(command = off.copy(phase = CommandPhase.RUNNING)), previouslyFailed = false))
        assertEquals(NotificationProblem.RESTORE_UNKNOWN, problem(failed.copy(command = off.copy(phase = CommandPhase.RUNNING))))
        assertEquals(NotificationProblem.RESTORE_CHECKING, problem(failed.copy(command = off.copy(phase = CommandPhase.SETTLING), observed = false)))
        assertNull(problem(SessionState(observed = false)))
    }

    @Test fun capabilityWarningsNeedRelevantWorkAndNewCategoryRequiresExplicitOptIn() {
        assertNull(notificationProblem(SessionState(), false, false, false, false, false, false))
        assertEquals(NotificationProblem.ROOT, notificationProblem(SessionState(), true, false, true, false, true, false))
        assertEquals(NotificationProblem.ALARMS, notificationProblem(SessionState(), true, true, false, false, true, false))
        assertEquals(NotificationProblem.START_FAILED, notificationProblem(SessionState(), true, true, true, true, true, false))
        assertFalse(problemNotificationsEnabled(null))
        assertFalse(problemNotificationsEnabled(false))
        assertTrue(problemNotificationsEnabled(true))
    }

    @Test fun informationalTimeoutNeverRenewsAcrossRefreshRollbackOrReboot() {
        val wall = now.plusSeconds(300).toEpochMilli()
        val elapsed = 400_000L
        fun left(seconds: Long, uptime: Long) = informationRemaining(wall, elapsed, now.plusSeconds(seconds), uptime)
        assertEquals(300_000L, left(0, 100_000))
        assertEquals(1L, left(299, 399_999))
        assertEquals(0L, left(300, 399_999))
        assertEquals(0L, left(-30, 400_000))
        assertEquals(10_000L, left(-60, 390_000))
        assertEquals(3_000L, left(297, 500))
        assertEquals(0L, left(-1, 500))
    }
}
