package com.airplane.scheduler

import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

class ResumeAlarmBoundaryTest {
    private val start = Instant.parse("2026-01-01T07:50:00Z")
    private val minimum = start.plusSeconds(300)

    @Test fun remainingTimeIsMeasuredAtDecisionEvenForAnExactAlarm() {
        for (policy in listOf(ResumePolicy.TIMED, ResumePolicy.SMART)) {
            val request = requireNotNull(ResumeRequest.create(policy, "pause", 2, 1000, 5))
            for (minutes in listOf(4L, 5L, 6L, 9L, 10L, 15L, 30L)) {
                val end = minimum.plusSeconds(minutes * 60)
                val plan = SchedulePlan(setOf("a"), emptyList(), null, end)
                val state = SessionState(owned = true, observed = false, manualUntil = end,
                    overrideReason = OverrideReason.ANDROID_OFF)
                val window = ObservationWindow.start("session", start, 2, plan)
                    .copy(interruption = request.pause, resumeRequest = request)
                for (late in listOf(-1L, 0L, 1L, 90L, 72000L, 225000L, 457487L)) {
                    val evaluate = request.due(301000L + late, false) &&
                        window.canEvaluate(policy, 2, state, plan, minimum.plusMillis(late))
                    assertEquals(late >= 0 && minutes * 60000L - late >= 300000L, evaluate)
                }
                assertFalse(window.copy(stayPaused = true).canEvaluate(policy, 2, state, plan, minimum))
                assertFalse(window.canEvaluate(policy, 3, state, plan, minimum))
                assertFalse(window.canEvaluate(policy, 2, state, plan.copy(active = emptySet()), minimum))
                assertNotNull(window.evaluationBlock(request.copy(earliest = 601000), policy, 2, state, plan, minimum))
                assertEquals(0, window.automaticAttempts)
            }
        }
    }

    @Test fun lockAndMinimumInEitherOrderCannotSpendTwoAttemptsForOnePause() {
        val plan = SchedulePlan(setOf("a"), emptyList(), null, minimum.plusSeconds(1800))
        val state = SessionState(owned = true, observed = false, manualUntil = plan.nextOff,
            overrideReason = OverrideReason.ANDROID_OFF)
        val r = requireNotNull(ResumeRequest.create(ResumePolicy.SMART, "pause", 2, 0, 5,
            SmartFollowUp.ON_DEMAND)).copy(observerUntil = 900000L)
        for (delta in listOf(-1L, 0L, 1L)) {
            val event = r.earliest + delta
            assertEquals(delta >= 0, r.acceptsObserverEvent(event, event))
            val first = if (delta < 0) r.evaluated(r.earliest)
                else r.evaluated(event, ResumeTrigger.OPPORTUNITY, event)
            val window = ObservationWindow.start("session", start, 2, plan)
                .copy(interruption = first.pause, resumeRequest = first)
            assertTrue(window.canEvaluate(r.policy, 2, state, plan, minimum))
            assertFalse(window.reserveCommand("one").canEvaluate(r.policy, 2, state, plan, minimum))
            assertNotNull(PhoneRest(true, true, false).rejection)
            assertNotNull(PhoneRest(false, false, false).rejection)
            assertNull(PhoneRest(false, true, false).rejection)
        }
    }
}
