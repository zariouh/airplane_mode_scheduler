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

    @Test fun observationOnlyPausesConfirmedSchedulerOnAndKeepsRestoration() {
        val paused = owned.observeInterruption(false, plan, true)
        assertTrue(paused.owned)
        assertEquals(end, paused.manualUntil)
        assertEquals(OverrideReason.ANDROID_OFF, paused.overrideReason)
        assertSame(paused, paused.observeInterruption(false, plan, true))
        for (invalid in listOf(owned.copy(owned = false), owned.copy(retryCount = 1),
            owned.copy(pendingOn = true), owned.copy(command = ModeCommand("off", false, start)),
            owned.copy(command = ModeCommand("on", true, start, CommandPhase.UNCERTAIN)))) {
            assertSame(invalid, invalid.observeInterruption(false, plan, true))
        }
        assertSame(owned, owned.observeInterruption(false, plan, false))
        assertSame(owned, owned.observeInterruption(false, plan.copy(active = emptySet()), true))
    }

    @Test fun samplesAt20AndAfterCutoffHaveIdenticalNonWritingPolicy() {
        for (n in listOf(20, 90, 210)) {
            val monitor = windowAt(n)
            assertEquals(n >= 90, monitor.periodic)
            assertEquals(end, owned.observeInterruption(false, plan, monitor.continues(plan, at(n))).manualUntil)
        }
        // An intervening OFF then ON is indistinguishable from uninterrupted ON.
        assertSame(owned, owned.observeInterruption(true, plan, true))
        assertSame(owned, owned.observeInterruption(null, plan, true))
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
        val paused = owned.observeInterruption(false, plan, true)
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
