package com.airplane.scheduler

import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

class AutomaticResumeTest {
    private val now = Instant.parse("2026-11-30T22:00:00Z")
    private val plan = SchedulePlan(setOf("primary"), emptyList(), null, now.plusSeconds(8 * 3600))
    private val paused = SessionState(owned = true, observed = false, manualUntil = plan.nextOff,
        overrideReason = OverrideReason.ANDROID_OFF)
    private fun minute(value: Int) = value * RESUME_MINUTE
    private val request = requireNotNull(ResumeRequest.create(ResumePolicy.SMART, "pause", 4, minute(20), 15))
    private val window = ObservationWindow.start("effective", now, 0, 4, plan)
        .copy(interruption = request.pause, resumeRequest = request)

    @Test fun unspecifiedPoliciesNeverGrantConsent() {
        assertEquals(ResumePolicy.MANUAL, ResumePolicy.read(null))
        assertEquals(ResumePolicy.MANUAL, ResumePolicy.read("unknown"))
        assertNull(ResumeRequest.create(ResumePolicy.MANUAL, "pause", 4, 123, 15))
        assertNull(ResumeRequest.create(ResumePolicy.SMART, "pause", -1, 123, 15))
        assertEquals(setOf(5, 10, 15, 30, 60), ResumePolicy.delays)
    }

    @Test fun minimumDelayIsMeasuredFromDetectionInElapsedTime() {
        assertEquals(minute(35), request.earliest)
        assertFalse(request.due(minute(35) - 1, periodicObservation = true))
        assertTrue(request.due(minute(35), periodicObservation = false))
    }

    @Test fun smartUsesOnlyKeyguardAndInteractivityAndRejectsUnknowns() {
        for (interactive in listOf(null, true, false)) {
            for (keyguard in listOf(null, true, false)) {
                assertEquals(interactive == false && keyguard == true, ResumePolicy.SMART.permits(interactive, keyguard))
                assertTrue(ResumePolicy.TIMED.permits(interactive, keyguard))
                assertFalse(ResumePolicy.MANUAL.permits(interactive, keyguard))
            }
        }
    }

    @Test fun delayedChecksDoNotCatchUpAndPeriodicChecksDoNotResetBudget() {
        val second = request.evaluated(minute(45)).copy()
        assertEquals(minute(60), second.next)
        assertFalse(second.due(minute(45), periodicObservation = false))
        assertFalse(second.due(minute(59), periodicObservation = true))
        val third = second.evaluated(minute(75)).copy()
        assertEquals(minute(105), third.next)
        assertFalse(third.due(minute(104), periodicObservation = false))
        val exhausted = third.evaluated(minute(107)).copy()
        assertEquals(3, exhausted.evaluations)
        assertNull(exhausted.next)
        assertFalse(exhausted.due(minute(400), periodicObservation = false))
        assertTrue(exhausted.due(minute(400), periodicObservation = true))
        assertEquals(exhausted, exhausted.evaluated(minute(400)))
    }

    @Test fun rejectsStalePausesModesAndUnresolvedCommands() {
        assertTrue(window.canEvaluate(ResumePolicy.SMART, 4, paused, plan, now))
        assertTrue(window.copy(dismissed = true).canEvaluate(ResumePolicy.SMART, 4, paused, plan, now))
        assertTrue(window.canEvaluate(ResumePolicy.SMART, 4, paused.copy(owned = false,
            overrideReason = OverrideReason.MANUAL_OFF), plan, now))
        assertFalse(window.copy(interruption = "other").canEvaluate(ResumePolicy.SMART, 4, paused, plan, now))
        assertFalse(window.canEvaluate(ResumePolicy.TIMED, 4, paused, plan, now))
        for (state in listOf(paused.copy(pendingOn = true), paused.copy(retryCount = 1),
            paused.copy(overrideReason = OverrideReason.RECOVERY),
            paused.copy(overrideReason = OverrideReason.UNCONFIRMED_OFF), paused.copy(owned = false),
            paused.copy(command = ModeCommand("auto", true, now, CommandPhase.STALLED)))) {
            assertFalse(window.canEvaluate(ResumePolicy.SMART, 4, state, plan, now))
        }
        assertFalse(window.copy(eligible = false).canEvaluate(ResumePolicy.SMART, 4, paused, plan, now))
    }

    @Test fun onlyTheSameEffectiveSessionWithFiveMinutesRemainingCanResume() {
        assertTrue(window.canEvaluate(ResumePolicy.SMART, 4, paused, plan, plan.nextOff!!.minusSeconds(300)))
        assertFalse(window.canEvaluate(ResumePolicy.SMART, 4, paused, plan, plan.nextOff.minusSeconds(299)))
        assertFalse(window.canEvaluate(ResumePolicy.SMART, 4, paused, plan.copy(active = emptySet()), plan.nextOff))
        val overlap = plan.copy(active = setOf("primary", "second"))
        assertTrue(window.canEvaluate(ResumePolicy.SMART, 4, paused, overlap, now))
        val replaced = plan.copy(active = setOf("other"), nextOff = plan.nextOff.plusSeconds(900))
        assertFalse(window.canEvaluate(ResumePolicy.SMART, 4, paused, replaced, now))
        val resumed = window.copy(interruption = null, resumeRequest = null, autoAttempted = true)
        assertEquals(CONTINUOUS_MS, resumed.advance(minute(50), now.toEpochMilli(), 4).cutoff)
        val newerInterruption = resumed.copy(interruption = request.pause, resumeRequest = request)
        assertFalse(newerInterruption.canEvaluate(ResumePolicy.SMART, 4, paused, overlap, now))
    }

    @Test fun rebootDropsUncertainElapsedDeadlineAndKeepsAttemptAndSuppression() {
        val previous = window.copy(autoAttempted = true, stayPaused = true)
        val booted = previous.advance(1000, now.plusSeconds(1).toEpochMilli(), 5)
        assertTrue(booted.periodic)
        assertNull(booted.resumeRequest)
        assertTrue(booted.autoAttempted)
        assertTrue(booted.stayPaused)
        assertEquals(previous.id, booted.id)
        assertFalse(window.canEvaluate(ResumePolicy.SMART, 5, paused, plan, now))
    }
}
