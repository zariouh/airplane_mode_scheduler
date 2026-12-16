package com.airplane.scheduler

import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

class ObserverReliabilityTest {
    private val now = Instant.parse("2026-12-13T23:00:00Z")
    private val end = now.plusSeconds(9 * 3600)
    private val plan = SchedulePlan(setOf("sleep"), emptyList(), null, end)
    private val session = ObservationWindow.start("session", now, 0, 4, plan)
    private val paused = SessionState(owned = true, observed = false, manualUntil = end,
        overrideReason = OverrideReason.ANDROID_OFF)

    @Test fun earlyOffAndMissingWakeUsedToSwallowNextEligibleLock() {
        // Reproduce 1.13.5's latch with the same ordered input, without assuming
        // that the handset actually delivered these broadcasts.
        val earliest = 300_000L
        for (initiallyOff in listOf(true, false)) {
            var legacyOff = initiallyOff
            var legacyTickets = 0
            val edges = LockEdges()
            val decisions = listOf(100L, 301_000L).map { now ->
                if (!legacyOff) {
                    legacyOff = true
                    if (now >= earliest) legacyTickets++
                }
                edges.receive(true, false, now, earliest)
            }
            assertEquals(0, legacyTickets)
            assertEquals(listOf(LockEdges.Decision.EARLY, LockEdges.Decision.LOCK), decisions)
            assertEquals(301_000L, edges.event)
        }
    }

    @Test fun wakeInvalidatesSettlingButReorderedWakeCannotEraseANewerRealLock() {
        val edges = LockEdges()
        fun edge(time: Long, off: Boolean = true, interactive: Boolean = false) =
            edges.receive(off, interactive, time, 10)
        assertEquals(LockEdges.Decision.LOCK, edge(10))
        assertEquals(LockEdges.Decision.DUPLICATE, edge(11))
        assertEquals(LockEdges.Decision.WAKE, edge(12, false, true))
        assertEquals(-1L, edges.event)
        assertEquals(LockEdges.Decision.LOCK, edge(13))
        assertEquals(LockEdges.Decision.OUT_OF_ORDER, edge(14, false))
        assertEquals(13L, edges.event)
        assertEquals(LockEdges.Decision.DUPLICATE, edge(13 + LIVE_CHECK_VALID_MS))
        assertEquals(LockEdges.Decision.LOCK, edge(14 + LIVE_CHECK_VALID_MS))
        assertEquals(LockEdges.Decision.WAKE, edge(15 + LIVE_CHECK_VALID_MS, interactive = true))
        assertEquals(-1L, edges.event)
    }

    @Test fun firstAlarmStillCoversLockBeforeMinimumAndLaterLockAfterInteractiveCheck() {
        val initial = ResumeRequest.create(ResumePolicy.SMART, "a", 4, 0, 5, SmartFollowUp.ON_DEMAND)!!
            .copy(observerUntil = ON_DEMAND_OBSERVER_LIMIT)
        val edges = LockEdges()
        for (time in 1L..9L) {
            assertEquals(LockEdges.Decision.EARLY, edges.receive(true, false, time, initial.earliest))
            edges.receive(false, true, time, initial.earliest)
        }
        assertTrue(initial.due(initial.earliest, false))
        val waiting = initial.evaluated(initial.earliest)
        assertNotNull(waiting.deferredGeneration)
        val lock = initial.earliest + 100
        assertTrue(waiting.acceptsObserverEvent(lock, lock))
        val accepted = waiting.evaluated(lock, ResumeTrigger.OPPORTUNITY, lock)
        assertFalse(accepted.acceptsObserverEvent(lock, lock))
        assertEquals(1, accepted.liveOpportunities)
        assertEquals(3, session.copy(resumeRequest = accepted).remainingAttempts)
        assertEquals(initial.observerUntil, accepted.observerUntil)
    }

    @Test fun threeDistinctInterruptionsThenOnlyManualResumeForEitherPolicy() {
        for (policy in listOf(ResumePolicy.TIMED, ResumePolicy.SMART)) {
            var w = session
            for (index in 1..4) {
                val detected = index * 600_000L
                val pause = "pause-$index"
                val request = ResumeRequest.create(policy, pause, 4, detected, 5)!!
                assertFalse(request.due(detected + 299_999, false))
                assertTrue(request.due(detected + 300_000, false))
                w = w.copy(interruption = pause, resumeRequest = request, dismissed = false)
                val at = now.plusMillis(request.earliest)
                assertEquals(index <= 3, w.canEvaluate(policy, 4, paused, plan, at))
                if (index == 4) {
                    assertTrue(w.accepts(w.id, pause, paused, plan, at))
                    assertTrue(runCatching { w.reserveCommand("fourth") }.isFailure)
                    break
                }
                w = w.reserveCommand("cmd-$index")
                assertNull(w.resumeRequest)
                assertTrue(runCatching { w.reserveCommand("competing") }.isFailure)
                assertEquals(index, w.automaticAttempts)
                w = w.copy(interruption = null, dismissed = true, members = setOf("sleep", "overlap"))
                assertTrue(w.continues(plan, at))
                assertEquals(index, w.advance(1, at.toEpochMilli(), 5).automaticAttempts)
                assertEquals(end.toEpochMilli(), w.end)
            }
            assertEquals(0, w.remainingAttempts)
            assertEquals(3, ObservationWindow.start("next", now, 0, 4, plan).remainingAttempts)
        }
    }

    @Test fun legacyMigrationAndOnlyMatchingUnwrittenReservationCanReleaseASlot() {
        assertEquals(0, migratedAttempts(null, false))
        assertEquals(1, migratedAttempts(null, true))
        assertEquals(2, migratedAttempts(2, true))
        assertEquals(3, migratedAttempts(-1, false))
        val first = session.copy(interruption = "one").reserveCommand("A")
        val second = first.copy(interruption = "two").reserveCommand("B")
        assertSame(second, second.releaseUnwritten("A"))
        val released = second.releaseUnwritten("B")
        assertEquals(1, released.automaticAttempts)
        assertNull(released.resumeRequest)
        assertSame(released, released.releaseUnwritten("B"))
        assertTrue(runCatching { released.copy(stayPaused = true).reserveCommand("C") }.isFailure)
    }

    @Test fun limitDoesNotImplyUserSuppressionOrRemoveManualAction() {
        val exhausted = session.copy(interruption = "fourth", automaticAttempts = 3)
        fun notice(w: ObservationWindow) =
            sessionNotice(paused, w, end, end, now, 1, true, ResumePolicy.SMART)!!
        assertEquals(SessionNoticeKind.LIMIT_REACHED, notice(exhausted).kind)
        assertTrue(notice(exhausted).resume)
        assertFalse(notice(exhausted).stayPaused)
        assertEquals(SessionNoticeKind.STAY_PAUSED, notice(exhausted.copy(stayPaused = true)).kind)
    }

    @Test fun retiringObserverDropsItsGrantWithoutRenewingOrCancellingThePause() {
        val before = ResumeRequest.create(ResumePolicy.SMART, "pause", 4, 0, 5, SmartFollowUp.ON_DEMAND)!!
            .copy(observerUntil = ON_DEMAND_OBSERVER_LIMIT, observerState = "active")
        for (active in listOf(before, before.evaluated(before.earliest).copy(deferredRegistered = true))) {
            val managed = active.withoutObserver()
            assertEquals(managed, managed.withoutObserver())
            assertEquals(active.pause, managed.pause)
            assertEquals(active.earliest, managed.earliest)
            assertEquals(active.alarmAt, managed.alarmAt)
            assertEquals(active.deferredGeneration, managed.deferredGeneration)
            assertEquals(active.deferredRegistered, managed.deferredRegistered)
            for (next in listOf(managed, active.standard(), active.standard("job missing"))) {
                assertNull(next.observerUntil)
                assertNull(next.observerState)
                assertFalse(next.acceptsObserverEvent(before.earliest, before.earliest))
            }
        }
    }

    @Test fun leaseBoundaryDoesNotChangeAlarmsIdleCoverageOrTheDetectionAnchor() {
        val detected = 30 * RESUME_MINUTE
        for (minutes in ResumePolicy.delays) {
            val req = ResumeRequest.create(ResumePolicy.SMART, "pause", 4, detected, minutes, SmartFollowUp.ON_DEMAND)!!
                .copy(observerUntil = detected + ON_DEMAND_OBSERVER_LIMIT)
            val waiting = req.evaluated(req.earliest)
            for (delta in listOf(5, 15, 30, 60, 90, 120).map { it * RESUME_MINUTE } +
                listOf(ON_DEMAND_OBSERVER_LIMIT - 1, ON_DEMAND_OBSERVER_LIMIT + 1)) {
                val at = detected + delta
                val due = at >= req.earliest
                assertEquals(due, req.due(at, false))
                assertEquals(due && delta < ON_DEMAND_OBSERVER_LIMIT, req.acceptsObserverEvent(at, at))
                assertEquals(due, waiting.canUseOpportunity(at))
                assertNotNull(waiting.deferredGeneration)
                assertEquals(req.earliest, req.alarmAt)
                assertEquals(CONTINUOUS_MS, session.advance(at, now.plusMillis(at).toEpochMilli(), 4).cutoff)
            }
            assertFalse(req.acceptsObserverEvent(req.earliest, req.earliest + LIVE_CHECK_VALID_MS + 1))
        }
    }
}
