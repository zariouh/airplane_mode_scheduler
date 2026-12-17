package com.airplane.scheduler

import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

class SessionObservationTest {
    private val start = Instant.parse("2026-11-20T22:00:00Z")
    private val end = start.plusSeconds(9 * 3600L)
    private val plan = SchedulePlan(setOf("sleep"), emptyList(), null, end)
    private val boot = 11
    private fun minute(n: Int) = n * 60_000L
    private fun at(n: Int) = start.plusMillis(minute(n))
    private val w = ObservationWindow.start("confirmed", start, boot, plan)
    private val owned = SessionState(owned = true, observed = true)
    @Test fun earlyAndLateSamplesHaveIdenticalNonWritingPolicy() {
        for (n in listOf(20, 90, 210)) {
            val monitor = w
            val port = SchedulerEngineTest.FakePort()
            val pause = SchedulerEngine(port).reconcile(owned, plan, at(n), true,
                confirmedWindow = monitor.continues(plan, at(n)), observationOnly = true)
            assertEquals(end, pause.manualUntil)
            assertTrue(pause.interrupted())
            assertTrue(port.actions.isEmpty())
        }
    }

    @Test fun registrationBudgetSurvivesRecreationAndCannotRecurse() {
        var current = w.copy(automaticAttempts = 2)
        repeat(4) { i ->
            val token = "episode-$i"
            val r = current.repair.failed(token, "missing", 500, true)
            assertEquals(minOf(i + 1, 3), r.used)
            assertFalse(r.accepts("old", 60_500))
            assertFalse(r.accepts(token, 60_499))
            assertEquals(i < 3, r.accepts(token, 60_500))
            assertEquals(r.due, r.failed("duplicate", "lost", 700, true).due)
            val claimed = r.copy(due = null)
            val unresolved = claimed.failed("another", "rejected", 90_000, true)
            assertFalse(unresolved.accepts(token, Long.MAX_VALUE))
            assertNull(unresolved.due)
            assertEquals(token, unresolved.episode)
            assertEquals(r.used, unresolved.used)
            assertNull(r.invalidate().due)
            assertFalse(r.restored().accepts(token, 100_000))
            current = current.copy(repair = unresolved.restored()).onBoot(boot + i)
            assertEquals(2, current.automaticAttempts)
            assertEquals(end.toEpochMilli(), current.end)
        }
        assertNull(DetectionRepair().failed("late", "failure", 0, false).due)
    }

    @Test fun resumeGuardsSessionPauseExpiryAndCommandsRegardlessOfOwnership() {
        val paused = owned.copy(observed = false, manualUntil = end, overrideReason = OverrideReason.ANDROID_OFF)
        for (n in listOf(50, 150)) {
            val monitor = w.copy(interruption = "off")
            assertTrue(monitor.accepts(w.id, "off", paused, plan, at(n)))
            assertTrue(monitor.accepts(w.id, "off", paused.copy(owned = false,
                overrideReason = OverrideReason.MANUAL_OFF), plan, at(n)))
            assertFalse(monitor.accepts(w.id, "old", paused, plan, at(n)))
            assertFalse(monitor.accepts("old", "off", paused, plan, at(n)))
            assertFalse(monitor.copy(dismissed = true).accepts(w.id, "off", paused, plan, at(n)))
            assertFalse(monitor.accepts(w.id, "off", paused.copy(command = ModeCommand("busy", true, at(n))), plan, at(n)))
            assertFalse(monitor.accepts(w.id, "off", paused, plan, end))
            assertFalse(monitor.accepts(w.id, "off", owned, plan, at(n)))
            assertEquals(w.end, monitor.end)
        }
    }

    @Test fun bootDropsRegistrationAndInvalidatesElapsedDeadline() {
        val armed = w.copy(contentArmed = true, automaticAttempts = 1, attemptedPause = "pause", stayPaused = true, interruption = "pause")
        val repaired = armed.copy(repair = DetectionRepair().failed("old", "lost", 0, true)).onBoot(boot + 1)
        assertFalse(repaired.contentArmed)
        assertNull(repaired.repair.due)
        assertEquals(1, repaired.repair.used)
        assertTrue(repaired.automaticAttempts == 1)
        assertTrue(repaired.stayPaused)
        assertEquals(armed.interruption, repaired.interruption)
        assertEquals(armed.id, repaired.id)
        assertEquals(armed.end, repaired.end)
    }

    @Test fun overlappingWindowsAndEditsPreserveBudgetAndDeletionsExpireIt() {
        val extended = plan.copy(active = setOf("sleep", "overlap"), nextOff = end.plusSeconds(600))
        assertTrue(w.continues(extended, at(45), edit = true))
        val joined = w.copy(members = extended.active, end = extended.nextOff!!.toEpochMilli())
        assertTrue(joined.continues(extended.copy(active = setOf("overlap")), at(180)))
        assertEquals(w.repair, joined.repair)
        assertFalse(joined.continues(plan.copy(active = emptySet()), at(180)))
        assertFalse(w.continues(plan.copy(active = setOf("replacement")), at(30), edit = true))
        assertFalse(w.continues(plan, end))
    }
}
