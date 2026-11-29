package com.airplane.scheduler

import java.time.Instant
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
        val state = SchedulerEngine(port).reconcile(SessionState(owned = true, observed = true), ended, end.plusSeconds(600), true)
        assertFalse(state.owned)
        assertEquals(listOf("toggle:false"), port.actions)
    }

    @Test fun processKilledDuringOnHonorsDurablePendingOwnership() {
        val port = FakePort(actual = true)
        val saved = SessionState(owned = true, pendingOn = true, observed = false)
        val state = SchedulerEngine(port).reconcile(saved, ended, end, true)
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

    @Test fun externalTurnOffReleasesOwnershipAndDoesNotFightTheUser() {
        val port = FakePort(actual = false)
        val saved = SessionState(owned = true, observed = true)
        val until = now.plusSeconds(60)
        val state = SchedulerEngine(port).reconcile(saved, active, now, true, until)
        assertFalse(state.owned)
        assertEquals(until, state.manualUntil)
        assertTrue(port.actions.isEmpty())
    }

    @Test fun exactAccessLostDuringOwnedWindowRestoresEarly() {
        val port = FakePort(actual = true)
        val state = SchedulerEngine(port).reconcile(SessionState(owned = true, observed = true), active, now, false)
        assertFalse(state.owned)
        assertEquals(listOf("toggle:false"), port.actions)
    }

    @Test fun failedOnWithChangedFlagImmediatelyAttemptsRestoration() {
        val port = FakePort()
        port.on = Operation(Outcome.PARTIAL, "broadcast failed", true)
        val state = SchedulerEngine(port).reconcile(SessionState(), active, now, true)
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

    private class FakePort(var actual: Boolean? = false) : SchedulerPort {
        val actions = mutableListOf<String>()
        val recorded = mutableListOf<Operation>()
        var on = Operation(Outcome.SUCCESS, observed = true)
        var off = Operation(Outcome.SUCCESS, observed = false)
        var restorationWorks = true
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
            return restorationWorks
        }
        override fun armRetry(at: Instant?) = true
        override fun record(enable: Boolean, result: Operation) { recorded.add(result) }
    }
}
