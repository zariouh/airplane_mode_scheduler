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
    private val w = ObservationWindow.start("confirmed", start, 1000, boot, plan)
    private val owned = SessionState(owned = true, observed = true)
    private fun windowAt(n: Int) = w.advance(1000 + minute(n), at(n).toEpochMilli(), boot)

    @Test fun samplesAt20AndAfterCutoffHaveIdenticalNonWritingPolicy() {
        for (n in listOf(20, 90, 210)) {
            val monitor = windowAt(n)
            val port = SchedulerEngineTest.FakePort()
            assertEquals(n >= 90, monitor.periodic)
            val pause = SchedulerEngine(port).reconcile(owned, plan, at(n), true,
                confirmedWindow = monitor.continues(plan, at(n)), observationOnly = true)
            assertEquals(end, pause.manualUntil)
            assertTrue(pause.interrupted())
            assertTrue(port.actions.isEmpty())
        }
    }

    @Test fun cutoffAndDelayedMaintenanceAreAnchoredToFirstConfirmationAcrossClockChanges() {
        assertFalse(windowAt(89).periodic)
        assertTrue(windowAt(90).periodic)
        assertEquals(1000 + minute(210), windowAt(90).nextCheck)
        assertEquals(windowAt(90), w.advance(1000 + minute(90), at(-150).toEpochMilli(), boot))
        val delayed = windowAt(455).checked(1000 + minute(455))
        assertEquals(1000 + minute(570), delayed.nextCheck)
        assertSame(delayed, delayed.checked(1000 + minute(456)))
        val recreated = w.copy()
        assertEquals(windowAt(50), recreated.advance(1000 + minute(50), at(50).toEpochMilli(), boot))
        val rebooted = recreated.advance(18, at(155).toEpochMilli(), boot + 1)
        assertTrue(rebooted.periodic)
        assertEquals(18 + minute(55), rebooted.nextCheck)
        assertTrue(w.advance(0, start.toEpochMilli(), -1).periodic)
    }

    @Test fun resumeGuardsSessionPauseExpiryAndCommandsRegardlessOfOwnership() {
        val paused = owned.copy(observed = false, manualUntil = end, overrideReason = OverrideReason.ANDROID_OFF)
        for (n in listOf(50, 150)) {
            val monitor = windowAt(n).copy(interruption = "off")
            assertTrue(monitor.accepts(w.id, "off", paused, plan, at(n)))
            assertTrue(monitor.accepts(w.id, "off", paused.copy(owned = false,
                overrideReason = OverrideReason.MANUAL_OFF), plan, at(n)))
            assertFalse(monitor.accepts(w.id, "old", paused, plan, at(n)))
            assertFalse(monitor.accepts("old", "off", paused, plan, at(n)))
            assertFalse(monitor.copy(dismissed = true).accepts(w.id, "off", paused, plan, at(n)))
            assertFalse(monitor.accepts(w.id, "off", paused.copy(command = ModeCommand("busy", true, at(n))), plan, at(n)))
            assertFalse(monitor.accepts(w.id, "off", paused, plan, end))
            assertFalse(monitor.accepts(w.id, "off", owned, plan, at(n)))
            assertEquals(w.cutoff, monitor.cutoff)
        }
    }

    @Test fun detectionDefaultsToStandardAndBootDropsOnlyTheOldRegistration() {
        assertEquals(DetectionMode.STANDARD, DetectionMode.read(null))
        assertEquals(DetectionMode.STANDARD, DetectionMode.read("invalid"))
        assertEquals(DetectionMode.ANDROID_MANAGED, DetectionMode.read("android_managed"))
        val armed = w.copy(contentArmed = true, automaticAttempts = 1, attemptedPause = "pause", stayPaused = true, interruption = "pause")
        val repaired = armed.advance(3_000, at(110).toEpochMilli(), boot + 1)
        assertFalse(repaired.contentArmed)
        assertTrue(repaired.periodic)
        assertTrue(repaired.automaticAttempts == 1)
        assertTrue(repaired.stayPaused)
        assertEquals(armed.interruption, repaired.interruption)
        assertEquals(armed.id, repaired.id)
        assertEquals(armed.end, repaired.end)
        assertEquals("rearm rejected", armed.copy(contentFailure = "rearm rejected")
            .advance(3_000, at(110).toEpochMilli(), boot + 1).contentFailure)
    }

    @Test fun overlappingWindowsAndEditsPreserveBudgetAndDeletionsExpireIt() {
        val extended = plan.copy(active = setOf("sleep", "overlap"), nextOff = end.plusSeconds(600))
        assertTrue(w.continues(extended, at(45), edit = true))
        val joined = w.copy(members = extended.active, end = extended.nextOff!!.toEpochMilli())
        assertTrue(joined.continues(extended.copy(active = setOf("overlap")), at(180)))
        assertEquals(w.cutoff, joined.cutoff)
        assertFalse(joined.continues(plan.copy(active = emptySet()), at(180)))
        assertFalse(w.continues(plan.copy(active = setOf("replacement")), at(30), edit = true))
        assertFalse(w.continues(plan, end))
    }
}
