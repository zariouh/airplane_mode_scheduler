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

    private val paused = owned.copy(manualUntil = end, overrideReason = OverrideReason.ANDROID_OFF)
    private val interrupted = w.copy(interruption = "pause")

    @Test fun onlyEstablishedPausesWithMatchingProtectionCanResumeExternally() {
        fun valid(state: SessionState = paused, window: ObservationWindow = interrupted) =
            window.canResumePause(state, plan, at(10), boot, end)
        assertTrue(valid())
        assertTrue(valid(paused.copy(owned = false, overrideReason = OverrideReason.MANUAL_OFF, scheduledOffAt = end)))
        assertFalse(valid(paused.copy(owned = false)))
        assertFalse(valid(paused.copy(owned = false, overrideReason = OverrideReason.MANUAL_OFF)))
        for (s in listOf(owned, paused.copy(keepOn = true), paused.copy(manualUntil = at(30)),
            paused.copy(overrideReason = OverrideReason.RECOVERY), paused.copy(pendingOn = true),
            paused.copy(retryAt = at(15)), paused.copy(retryCount = 1))) assertFalse(valid(s))
        for (phase in CommandPhase.values()) {
            assertFalse(valid(paused.copy(command = ModeCommand("pending", true, start, phase))))
        }
        for (window in listOf(w, interrupted.copy(eligible = false), interrupted.copy(resumed = true),
            interrupted.copy(boot = boot - 1), interrupted.copy(end = at(12).toEpochMilli()))) {
            assertFalse(valid(window = window))
        }
        for (deadline in listOf(null, at(30))) {
            assertFalse(interrupted.canResumePause(paused, plan, at(10), boot, deadline))
        }
        assertFalse(interrupted.canResumePause(paused, plan, end, boot, end))
        assertTrue(interrupted.canResumePause(paused, plan, end.minusMillis(1), boot, end))
    }

    @Test fun confirmedSettingNeedsNoWriteAndLeavesOffAndAttemptsIntact() {
        val port = SchedulerEngineTest.FakePort(true)
        val engine = SchedulerEngine(port)
        assertNull(paused.copy(observed = false).resumeConfirmedOn())
        assertNull(paused.copy(observed = null).resumeConfirmedOn())
        for (minute in listOf(1, 5, 6, 480, 539)) {
            val window = interrupted.copy(stayPaused = true, automaticAttempts = 3, dismissed = true)
            val reading = engine.reconcile(paused, plan, at(minute), false, observationOnly = true)
            assertTrue(window.canResumePause(reading, plan, at(minute), boot, end))
            val resumed = requireNotNull(reading.resumeConfirmedOn())
            assertEquals(owned, resumed)
            assertNull(resumed.resumeConfirmedOn())
            assertFalse(window.watchesForResume(resumed))
            assertEquals(0, window.remainingAttempts)
        }
        assertTrue(port.actions.isEmpty())
        engine.reconcile(owned, SchedulePlan(emptySet(), emptyList(), null, null), end, true)
        assertEquals(listOf("toggle:false"), port.actions)
    }

    @Test fun externalOnDuringManualOffSettlementWaitsForCommandFence() {
        val port = SchedulerEngineTest.FakePort(true)
        val engine = SchedulerEngine(port)
        val during = engine.manual(owned, plan, start, false).first
        port.actual = true
        assertFalse(interrupted.watchesForResume(during))
        val settled = engine.reconcile(during, plan, at(1), true, confirmedWindow = true)
        assertTrue(interrupted.canResumePause(settled, plan, at(1), boot, end))
        assertEquals(owned, settled.resumeConfirmedOn())
        assertEquals(listOf("toggle:false"), port.actions)
    }
}
