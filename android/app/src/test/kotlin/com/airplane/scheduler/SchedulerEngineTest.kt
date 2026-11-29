package com.airplane.scheduler

import java.time.Instant
import java.time.Clock
import java.time.DayOfWeek
import java.time.LocalTime
import java.time.ZoneOffset
import org.junit.Assert.*
import org.junit.Test

class SchedulerEngineTest {
    private val now = time("2026-11-30T22:00:00Z")
    private val end = time("2026-12-01T07:00:00Z")
    private val active = SchedulePlan(setOf("sleep"), emptyList(), null, end)
    private val ended = SchedulePlan(emptySet(), emptyList(), null, null)

    @Test fun automaticOnRequiresWorkingRestorationBeforeCommand() {
        val port = FakePort()
        val state = SchedulerEngine(port).reconcile(SessionState(), active, now, true)
        assertEquals(listOf("restore", "toggle:true"), port.actions)
        assertTrue(state.owned)
        assertTrue(port.stateAtToggle!!.pendingOn)
    }

    @Test fun partialRegistrationAndWatchdogFailureBlockAutomaticOn() {
        val port = FakePort()
        SchedulerEngine(port).reconcile(SessionState(), active, now, false)
        assertFalse("toggle:true" in port.actions)
        port.restorationWorks = false
        SchedulerEngine(port).reconcile(SessionState(), active, now, true)
        assertFalse("toggle:true" in port.actions)
        assertEquals(Outcome.FAILED, port.recorded.last().outcome)
    }

    @Test fun infiniteActiveUnionNeverInitiatesAutomaticOn() {
        val port = FakePort()
        SchedulerEngine(port).reconcile(SessionState(), active.copy(nextOff = null), now, true)
        assertFalse("toggle:true" in port.actions)
    }

    @Test fun duplicateExecutionDoesNotToggleAgain() {
        val port = FakePort()
        val state = SchedulerEngine(port).reconcile(SessionState(), active, now, true)
        SchedulerEngine(port).reconcile(state, active, now, true)
        assertEquals(1, port.actions.count { it == "toggle:true" })
    }

    @Test fun rebootDuringWindowRetainsSchedulerOwnership() {
        val port = FakePort(actual = true)
        val state = SchedulerEngine(port).reconcile(SessionState(owned = true, observed = true), active, now, true)
        assertTrue(state.owned)
        assertEquals(listOf("restore"), port.actions)
    }

    @Test fun missedEndRestoresButNeverReplaysAnExpiredOn() {
        val port = FakePort(actual = true)
        val seenAt = end.plusSeconds(600)
        val engine = SchedulerEngine(port)
        val restoring = engine.reconcile(SessionState(owned = true, observed = true), ended, seenAt, true)
        val state = engine.reconcile(restoring, ended, seenAt.plusSeconds(3), true)
        assertFalse(state.owned)
        assertEquals(listOf("toggle:false"), port.actions)
    }

    @Test fun processKilledDuringOnHonorsDurablePendingOwnership() {
        val port = FakePort(actual = true)
        val saved = SessionState(owned = true, pendingOn = true, observed = false)
        val engine = SchedulerEngine(port)
        val restoring = engine.reconcile(saved, ended, end, true)
        val state = engine.reconcile(restoring, ended, end.plusSeconds(3), true)
        assertFalse(state.owned)
        assertEquals(false, port.actual)
    }

    @Test fun independentlyEnabledModeStaysUserOwned() {
        val port = FakePort(actual = true)
        val state = SchedulerEngine(port).reconcile(SessionState(), active, now, true)
        SchedulerEngine(port).reconcile(state, ended, end, true)
        assertFalse(state.owned)
        assertTrue(port.actions.isEmpty())
    }

    @Test fun manualOverrideBlocksAutomaticOnUntilBoundary() {
        val port = FakePort()
        val saved = SessionState(observed = false, manualUntil = now.plusSeconds(60))
        val state = SchedulerEngine(port).reconcile(saved, active, now, true)
        assertTrue(port.actions.isEmpty())
        SchedulerEngine(port).reconcile(state, active, now.plusSeconds(60), true)
        assertTrue("toggle:true" in port.actions)
    }

    @Test fun ambiguousAndroidOffPausesReenablingAndPreservesRestoration() {
        val port = FakePort(actual = false)
        val saved = SessionState(owned = true, observed = true)
        val state = SchedulerEngine(port).reconcile(saved, active, now, true)
        assertTrue(state.owned)
        assertEquals(end, state.manualUntil)
        assertEquals(OverrideReason.ANDROID_OFF, state.overrideReason)
        assertEquals(listOf("restore"), port.actions)
    }

    @Test fun exactAccessLostDuringOwnedWindowRestoresEarly() {
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        val restoring = engine.reconcile(SessionState(owned = true, observed = true), active, now, false)
        val state = engine.reconcile(restoring, active, now.plusSeconds(3), false)
        assertFalse(state.owned)
        assertEquals(listOf("toggle:false"), port.actions)
    }

    @Test fun failedOnWithChangedFlagImmediatelyAttemptsRestoration() {
        val port = FakePort()
        port.on = Operation(Outcome.PARTIAL, "broadcast failed", true)
        val engine = SchedulerEngine(port)
        val restoring = engine.reconcile(SessionState(), active, now, true)
        val state = engine.reconcile(restoring, active, now.plusSeconds(3), true)
        assertFalse(state.owned)
        assertEquals(listOf("restore", "toggle:true", "toggle:false"), port.actions)
        assertEquals(listOf(Outcome.PARTIAL, Outcome.SUCCESS), port.recorded.map { it.outcome })
    }

    @Test fun connectivityRetriesRemainBoundedAcrossRecreation() {
        val port = FakePort(actual = true)
        port.off = Operation(Outcome.UNSUPPORTED, "root revoked", true)
        var state = SchedulerEngine(port).reconcile(SessionState(owned = true, observed = true), ended, end, false)
        assertTrue(state.owned)
        assertEquals(end.plusSeconds(60), state.retryAt)
        SchedulerEngine(port).reconcile(state, ended, end.plusSeconds(5), false)
        assertEquals(1, port.actions.count { it == "toggle:false" })
        repeat(3) {
            state = SchedulerEngine(port).reconcile(state, ended, state.retryAt!!, false)
        }
        assertNull(state.retryAt)
        SchedulerEngine(port).reconcile(state, ended, end.plusSeconds(3600), false)
        assertEquals(4, port.actions.count { it == "toggle:false" })
    }

    @Test fun commandResultsRequireBothSuccessAndCorrectReadback() {
        assertEquals(Outcome.FAILED, verifyToggle(true, false, false, false).outcome)
        assertEquals(Outcome.PARTIAL, verifyToggle(true, true, true, false).outcome)
        assertEquals(Outcome.PARTIAL, verifyToggle(false, true, false, false).outcome)
        assertEquals(Outcome.SUCCESS, verifyToggle(true, true, true, true).outcome)
    }

    @Test fun twoMinuteWindowSurvivesRefreshStaleSignalsAndTemporaryOff() {
        val start = time("2026-11-30T07:45:00Z")
        val off = start.plusSeconds(120)
        val planner = SchedulePlanner(Clock.fixed(start, ZoneOffset.UTC))
        val rule = ScheduleRule("short", "Test", LocalTime.of(7, 45), LocalTime.of(7, 47),
            setOf(DayOfWeek.MONDAY), "1")
        val port = FakePort()
        val engine = SchedulerEngine(port)
        val on = engine.reconcile(SessionState(), planner.plan(listOf(rule), start), start, true)
        assertEquals(off, port.restorationAt)
        port.actual = false
        val transient = engine.reconcile(on, planner.plan(listOf(rule), start.plusSeconds(1)), start.plusSeconds(1), true)
        assertNull(transient.manualUntil)
        port.actual = true
        var state = transient
        listOf(2L, 4L, 15L, 90L, 119L).forEach { seconds ->
            val at = start.plusSeconds(seconds)
            state = engine.reconcile(state, planner.plan(listOf(rule), at), at, true)
            assertTrue(state.owned)
            assertNull(state.manualUntil)
            assertEquals(off, port.restorationAt)
        }
        state = engine.reconcile(state, planner.plan(listOf(rule), off), off, true)
        assertTrue(state.owned)
        val checked = off.plusSeconds(3)
        state = engine.reconcile(state, planner.plan(listOf(rule), checked), checked, true)
        assertFalse(state.owned)
        assertEquals(listOf("toggle:true", "toggle:false"), port.actions.filter { it.startsWith("toggle") })
    }

    @Test fun sameStateRequestOnlyHandsOffWithExplicitConfirmation() {
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        val owned = SessionState(owned = true, observed = true)
        assertTrue(engine.manual(owned, active, now, true).first.owned)
        assertTrue(port.actions.isEmpty())
        assertFalse(engine.manual(owned, active, now, true, takeOver = true).first.owned)
        assertTrue(port.actions.none { it.startsWith("toggle") })
    }

    @Test fun manualOffPausesUntilUnionBoundaryAndResumeReevaluates() {
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        var state = engine.manual(SessionState(owned = true, observed = true), active, now, false).first
        state = engine.reconcile(state, active, now.plusSeconds(3), true)
        assertFalse(state.owned)
        assertEquals(end, state.manualUntil)
        state = engine.reconcile(state, active, now.plusSeconds(4), true, resume = true)
        assertTrue(state.owned)
        assertNull(state.manualUntil)
        assertEquals(listOf("toggle:false", "toggle:true"), port.actions.filter { it.startsWith("toggle") })
    }

    @Test fun manualOnOutsideWindowDoesNotCreatePermanentPauseOrOwnership() {
        val port = FakePort()
        val engine = SchedulerEngine(port)
        val state = engine.manual(SessionState(), ended, now, true).first
        assertNull(state.manualUntil)
        assertFalse(state.owned)
        assertFalse(engine.reconcile(state, ended, end, true, resume = true).owned)
        assertFalse("toggle:false" in port.actions)
    }

    @Test fun editsMovePauseToEffectiveBoundaryAndDeletionClearsIt() {
        val port = FakePort()
        val engine = SchedulerEngine(port)
        val paused = SessionState(observed = false, manualUntil = end, overrideReason = OverrideReason.MANUAL_OFF)
        val replacement = end.minusSeconds(1800)
        val edited = engine.reconcile(paused, active.copy(nextOff = replacement), now, true, rebaseOverride = true)
        assertEquals(replacement, edited.manualUntil)
        assertEquals(replacement, engine.reconcile(edited, active, now.plusSeconds(2), true).manualUntil)
        assertNull(engine.reconcile(edited, ended, now.plusSeconds(5), true, rebaseOverride = true).manualUntil)
    }

    @Test fun resumeOutsideWindowClearsPauseWithoutTurningOnEarly() {
        val port = FakePort()
        val engine = SchedulerEngine(port)
        val beforeWindow = ended.copy(nextOn = end)
        val paused = SessionState(observed = false, manualUntil = end, overrideReason = OverrideReason.MANUAL_OFF)
        assertNull(engine.reconcile(paused, beforeWindow, now, true, resume = true).manualUntil)
        assertTrue(port.actions.isEmpty())
    }

    @Test fun offConfirmationDoesNotRepublishAnExpiredPause() {
        val port = FakePort(actual = false)
        val engine = SchedulerEngine(port)
        val paused = SessionState(
            owned = true, observed = false, manualUntil = end,
            overrideReason = OverrideReason.ANDROID_OFF,
            command = ModeCommand("off", false, end, CommandPhase.SETTLING),
        )
        val state = engine.reconcile(paused, ended.copy(nextOn = end.plusSeconds(86400)), end.plusSeconds(3), true)
        assertFalse(state.owned)
        assertNull(state.manualUntil)
        assertNull(state.overrideReason)
    }

    @Test fun unchangedOffKeepsItsAlarmTokenAcrossRefreshAndRejectsOldGenerationAfterAnEdit() {
        val rule = ScheduleRule("r", "Test", LocalTime.of(7, 45), LocalTime.of(7, 47),
            setOf(DayOfWeek.MONDAY), "original")
        val event = AlarmEvent(rule.id, rule.name, Edge.OFF, rule.revision, end, "before-edit")
        assertTrue(event.matches(Transition(rule, Edge.OFF, end)))
        assertFalse(event.matches(Transition(rule, Edge.OFF, end.plusSeconds(1))))
        val edited = rule.copy(revision = "new")
        assertFalse(event.matches(Transition(edited, Edge.OFF, end)))
        assertFalse(validDelivery("before-edit", "after-edit", event, edited, end))
    }

    @Test fun busyManualRequestNeverSupersedesTimedOutAutomaticOn() {
        val port = FakePort()
        port.on = Operation(Outcome.PARTIAL, "still running", false, pending = true)
        val engine = SchedulerEngine(port)
        val inFlight = engine.reconcile(SessionState(), active, now, true)
        assertTrue(inFlight.owned)
        assertEquals(CommandPhase.UNCERTAIN, inFlight.command?.phase)
        port.busy = true
        assertEquals(inFlight, engine.manual(inFlight, active, now.plusSeconds(1), false).first)
        port.busy = false
        port.actual = true
        val recovering = engine.reconcile(inFlight, active, now.plusSeconds(10), true)
        val recovered = engine.reconcile(recovering, active, now.plusSeconds(13), true)
        assertFalse(recovered.owned)
        assertEquals(OverrideReason.RECOVERY, recovered.overrideReason)
    }

    @Test fun settingOnlyOffAndReadbackBounceBothRetainOwnership() {
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        val saved = SessionState(owned = true, observed = true)
        port.off = Operation(Outcome.PARTIAL, "broadcast failed", false)
        val partial = engine.reconcile(saved, ended, end, true)
        assertTrue(partial.owned)
        assertNotNull(partial.retryAt)
        port.off = Operation(Outcome.SUCCESS, observed = false)
        val retry = partial.retryAt!!
        val settling = engine.reconcile(partial, ended, retry, true)
        port.actual = true
        val bounced = engine.reconcile(settling, ended, retry.plusSeconds(3), true)
        assertTrue(bounced.owned)
        assertEquals(3, port.actions.count { it == "toggle:false" })
    }

    @Test fun restorationReplacementFailureAttemptsOffBeforeDisarming() {
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        val state = engine.reconcile(SessionState(owned = true), active, now, true)
        port.restorationWorks = false
        port.off = Operation(Outcome.FAILED, observed = true)
        val recovering = engine.reconcile(state, active.copy(nextOff = end.plusSeconds(60)), now.plusSeconds(5), true)
        assertTrue(recovering.owned)
        assertEquals(end, port.restorationAt)
        assertTrue("toggle:false" in port.actions)
    }

    private class FakePort(var actual: Boolean? = false) : SchedulerPort {
        val actions = mutableListOf<String>()
        val recorded = mutableListOf<Operation>()
        var on = Operation(Outcome.SUCCESS, observed = true)
        var off = Operation(Outcome.SUCCESS, observed = false)
        var restorationWorks = true
        var restorationAt: Instant? = null
        var busy = false
        private var saved: SessionState? = null
        var stateAtToggle: SessionState? = null

        override fun save(state: SessionState) { saved = state }
        override fun observe() = actual
        override fun toggle(enable: Boolean): Operation {
            stateAtToggle = saved
            actions.add("toggle:$enable")
            return (if (enable) on else off).also { actual = it.observed }
        }
        override fun armRestoration(at: Instant?): Boolean {
            if (at != null) actions.add("restore")
            if (restorationWorks) restorationAt = at
            return restorationWorks
        }
        override fun busy() = busy
        override fun armRetry(at: Instant?) = true
        override fun record(enable: Boolean, result: Operation) { recorded.add(result) }
    }
}
