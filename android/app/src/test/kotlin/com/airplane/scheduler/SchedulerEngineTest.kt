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

    @Test fun explicitQuickAdoptionTakesOwnershipOnlyWithProtectedOff() {
        val prior = SessionState(observed = true, keepOn = true)
        val port = FakePort(actual = true)
        port.restorationWorks = false
        assertEquals(prior, SchedulerEngine(port).reconcile(prior, active, now, true, adoptObservedOn = true))
        port.restorationWorks = true
        val adopted = SchedulerEngine(port).reconcile(prior, active, now, true, adoptObservedOn = true)
        assertTrue(adopted.owned)
        assertFalse(adopted.keepOn)
        assertEquals(end, adopted.scheduledOffAt)
        assertFalse(port.actions.any { it.startsWith("toggle") })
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

    @Test fun manualOnBeforeMidnightKeepsTheScheduledMorningOff() {
        val rule = ScheduleRule("sleep", "Sleep", LocalTime.of(0, 10), LocalTime.of(9, 10),
            DayOfWeek.entries.toSet(), "revision")
        val planner = SchedulePlanner(Clock.fixed(now, ZoneOffset.UTC))
        val before = time("2026-11-30T23:51:00Z")
        val start = time("2026-12-01T00:10:00Z")
        val finish = time("2026-12-01T09:10:00Z")
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        val state = engine.reconcile(SessionState(), planner.plan(listOf(rule), before), before, true)
        assertFalse(state.owned)
        assertEquals(finish, state.scheduledOffAt)
        assertEquals(finish, port.restorationAt)
        assertEquals(listOf("restore"), port.actions)
        // The independently armed deadline is sufficient even if the start was missed.
        val recovery = SchedulerEngine(port).reconcile(port.saved!!, planner.plan(listOf(rule), finish), finish, true)
        assertEquals(listOf("restore", "toggle:false"), port.actions)
        assertTrue(recovery.owned)
        assertNull(recovery.scheduledOffAt)
        assertEquals(false, port.actual)

        val startedPort = FakePort(actual = true)
        val started = SchedulerEngine(startedPort).reconcile(state, planner.plan(listOf(rule), start), start, true)
        assertEquals(finish, started.scheduledOffAt)
        assertEquals(listOf("restore"), startedPort.actions)

        val alreadyOff = FakePort(actual = false)
        val next = SchedulerEngine(alreadyOff).reconcile(state, planner.plan(listOf(rule), finish), finish, true)
        assertEquals(time("2026-12-02T09:10:00Z"), next.scheduledOffAt)
        assertEquals(listOf("restore"), alreadyOff.actions)
    }

    @Test fun manualOffPausesOnAndSatisfiesTheScheduledOff() {
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        val protected = engine.reconcile(SessionState(), active, now, true)
        val off = engine.manual(protected, active, now.plusSeconds(1), false).first
        val beforeEnd = engine.reconcile(off, active, now.plusSeconds(6), true)
        assertEquals(end, beforeEnd.scheduledOffAt)
        assertEquals(end, beforeEnd.manualUntil)
        val finished = engine.reconcile(beforeEnd, ended, end, true)
        assertNull(finished.scheduledOffAt)
        assertEquals(listOf("toggle:false"), port.actions.filter { it.startsWith("toggle") })
    }

    @Test fun pausedTurnOnStillHasAnOffDeadlineWhenTheUserSwitchesOnInTheBackground() {
        val port = FakePort(actual = false)
        val engine = SchedulerEngine(port)
        val paused = SessionState(manualUntil = end, overrideReason = OverrideReason.MANUAL_OFF)
        val protected = engine.reconcile(paused, active, now, true)
        assertEquals(end, protected.scheduledOffAt)
        port.actual = true
        engine.reconcile(protected, ended, end, true)
        assertEquals(listOf("toggle:false"), port.actions.filter { it.startsWith("toggle") })
    }

    @Test fun manualOnDuringAPauseProtectsTheCombinedOffWithoutIssuingOnAgain() {
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        val combinedEnd = end.plusSeconds(3600)
        val combined = active.copy(active = setOf("sleep", "morning"), nextOff = combinedEnd)
        val state = engine.reconcile(SessionState(manualUntil = combinedEnd), combined, now, true)
        assertEquals(combinedEnd, state.scheduledOffAt)
        val overlapping = combined.copy(active = setOf("morning"))
        val afterFirstEnd = engine.reconcile(state, overlapping, end, true)
        assertTrue(port.actions.none { it.startsWith("toggle") })
        engine.reconcile(afterFirstEnd, ended, combinedEnd, true)
        assertEquals(listOf("toggle:false"), port.actions.filter { it.startsWith("toggle") })
    }

    @Test fun explicitKeepOnOptsOutUntilAirplaneModeIsOff() {
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        val protected = engine.reconcile(SessionState(), active, now, true)
        val held = engine.manual(protected, active, now, true, takeOver = true).first
        assertTrue(held.keepOn)
        assertNull(held.scheduledOffAt)
        assertEquals(held, engine.reconcile(held, active, now.plusSeconds(60), true))
        assertTrue(engine.reconcile(held, ended, end, true).keepOn)
        assertTrue(port.actions.none { it.startsWith("toggle") })
        port.actual = false
        assertFalse(engine.reconcile(held, ended, end.plusSeconds(60), true).keepOn)
    }

    @Test fun removingScheduleCancelsManualDeadlineAndPermissionLossDoesNotSwitchEarly() {
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        val protected = engine.reconcile(SessionState(), active, now, true)
        val unavailable = engine.reconcile(protected, active, now.plusSeconds(1), false)
        assertEquals(end, unavailable.scheduledOffAt)
        val removed = engine.reconcile(unavailable, ended, now.plusSeconds(2), true, scheduleEdited = true)
        assertNull(removed.scheduledOffAt)
        assertNull(port.restorationAt)
        engine.reconcile(removed, ended, end, true)
        assertTrue(port.actions.none { it.startsWith("toggle") })
    }

    @Test fun manualOverrideBlocksAutomaticOnUntilBoundary() {
        val port = FakePort()
        val saved = SessionState(observed = false, manualUntil = now.plusSeconds(60))
        val state = SchedulerEngine(port).reconcile(saved, active, now, true)
        assertFalse("toggle:true" in port.actions)
        assertEquals(end, state.scheduledOffAt)
        SchedulerEngine(port).reconcile(state, active, now.plusSeconds(60), true)
        assertTrue("toggle:true" in port.actions)
    }

    @Test fun ambiguousAndroidOffPausesReenablingAndPreservesRestoration() {
        val port = FakePort(actual = false)
        val saved = SessionState(owned = true, observed = true)
        val state = SchedulerEngine(port).reconcile(saved, active, now, true)
        assertTrue(state.owned)
        assertEquals(end, state.manualUntil)
        assertEquals(OverrideReason.UNCONFIRMED_OFF, state.overrideReason)
        assertFalse(state.interrupted())
        assertEquals(listOf("restore"), port.actions)
    }

    @Test fun confirmedUnexpectedOffUsesTheSameDecisionForObservationsAndReconciliation() {
        val saved = SessionState(owned = true, observed = true)
        for (observationOnly in listOf(true, false)) {
            val port = FakePort()
            val engine = SchedulerEngine(port)
            val paused = engine.reconcile(saved, active, now, true,
                confirmedWindow = true, observationOnly = observationOnly)
            assertEquals(1, port.reads)
            assertEquals(OverrideReason.ANDROID_OFF, paused.overrideReason)
            assertTrue(paused.interrupted())
            assertTrue(paused.owned)
            assertEquals(end, paused.manualUntil)
            val writes = port.saves
            val duplicate = engine.reconcile(paused, active, now, true,
                confirmedWindow = true, observationOnly = observationOnly)
            assertEquals(paused, duplicate)
            assertEquals(2, port.reads)
            assertEquals(writes, port.saves)
            assertTrue(port.actions.none { it.startsWith("toggle:") })
            if (observationOnly) assertTrue(port.actions.isEmpty())
            else assertEquals(end, port.restorationAt)
        }
    }

    @Test fun offWithoutOwnershipCannotCreateASchedulerInterruption() {
        val port = FakePort()
        val engine = SchedulerEngine(port)
        val saved = SessionState(observed = true, scheduledOffAt = end)
        val held = engine.reconcile(saved, active, now, true, confirmedWindow = true, observationOnly = true)
        assertEquals(OverrideReason.UNCONFIRMED_OFF, held.overrideReason)
        assertFalse(held.interrupted())
        assertFalse(held.copy(overrideReason = OverrideReason.ANDROID_OFF).interrupted())
        assertEquals(end, held.scheduledOffAt)
        assertTrue(port.actions.isEmpty())
    }

    @Test fun observationFencesDoNotEraseOwnershipOrTreatAnUnknownSampleAsAnInterruption() {
        val saved = SessionState(owned = true, observed = true)
        val port = FakePort(actual = null)
        val engine = SchedulerEngine(port)
        assertNull(engine.reconcile(saved, active, now, true, confirmedWindow = true,
            observationOnly = true).observed)
        assertEquals(0, port.saves)
        port.actual = false
        for (state in listOf(saved.copy(command = ModeCommand("on", true, now)),
            saved.copy(command = ModeCommand("settling", true, now, CommandPhase.SETTLING)),
            saved.copy(command = ModeCommand("uncertain", false, now, CommandPhase.UNCERTAIN)),
            saved.copy(pendingOn = true), saved.copy(retryAt = now.plusSeconds(2)),
            saved.copy(retryCount = 1))) {
            val sampled = engine.reconcile(state, active, now, true,
                confirmedWindow = true, observationOnly = true)
            assertTrue(sampled.owned)
            assertNull(sampled.manualUntil)
            assertEquals(state.command, sampled.command)
        }
        val stale = engine.reconcile(saved, active, end, true, confirmedWindow = true, observationOnly = true)
        assertNull(stale.manualUntil)
        val completed = engine.reconcile(stale, ended, end, true, confirmedWindow = false)
        assertFalse(completed.interrupted())
        assertTrue(port.actions.none { it == "toggle:true" })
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
        assertEquals(end, state.scheduledOffAt)
        assertEquals(listOf("restore", "toggle:true", "toggle:false", "restore"), port.actions)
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

    @Test fun api35ReportSequenceConsumesLateOnAndOffWithoutEarlyRecovery() {
        val port = FakePort()
        val start = time("2026-11-30T19:32:00Z")
        val off = start.plusSeconds(240)
        val planner = SchedulePlanner(Clock.fixed(start, ZoneOffset.UTC))
        val rule = ScheduleRule("short", "Test", LocalTime.of(19, 32), LocalTime.of(19, 36),
            setOf(DayOfWeek.MONDAY), "1")
        fun plan(at: Instant) = planner.plan(listOf(rule), at)
        val engine = SchedulerEngine(port)
        port.delayCommands = true
        var state = engine.reconcile(SessionState(), plan(start), start, true)
        val onId = state.command!!.id
        assertEquals(CommandPhase.RUNNING, state.command?.phase)
        port.actual = true
        // As in the report: broadcast/readback occurs before the shell returns,
        // the former four-second timeout passes, then the old retry deadline passes.
        for (seconds in listOf(1L, 4L, 14L)) {
            val at = start.plusSeconds(seconds)
            state = engine.reconcile(state, plan(at), at, true)
            assertEquals(onId, state.command?.id)
            assertNull(state.retryAt)
            assertNull(state.overrideReason)
            assertEquals(off, port.restorationAt)
        }
        assertEquals(state, engine.manual(state, plan(start), start.plusSeconds(15), false).first)
        port.finishPending()
        val completedOnAt = start.plusSeconds(16)
        state = engine.complete(state, onId, Operation(Outcome.SUCCESS, observed = true), plan(completedOnAt), completedOnAt)
        state = engine.reconcile(state, plan(completedOnAt), completedOnAt, true)
        assertTrue(state.owned)
        assertFalse(state.pendingOn)
        assertEquals(off, port.restorationAt)
        assertEquals(listOf("toggle:true"), port.actions.filter { it.startsWith("toggle") })

        state = engine.reconcile(state, plan(off), off, true) // in-process deadline
        val offId = state.command!!.id
        port.actual = false
        state = engine.reconcile(state, plan(off), off.plusMillis(9), true) // watchdog
        state = engine.reconcile(state, plan(off), off.plusMillis(19), true) // ordinary OFF
        state = engine.reconcile(state, plan(off), off.plusSeconds(4), true)
        assertTrue(state.owned)
        assertEquals(offId, state.command?.id)
        assertEquals(state, engine.complete(state, onId, Operation(Outcome.SUCCESS, observed = true), plan(off), off))
        port.finishPending()
        val completedOffAt = off.plusSeconds(12)
        state = engine.complete(state, offId, Operation(Outcome.SUCCESS, observed = false), plan(off), completedOffAt)
        state = engine.reconcile(state, plan(off), completedOffAt.plusSeconds(3), true)
        assertFalse(state.owned)
        assertNull(state.retryAt)
        assertEquals(listOf("toggle:true", "toggle:false"), port.actions.filter { it.startsWith("toggle") })
    }

    @Test fun stalledCommandFencesAllWritesUntilCompletionOrProcessRecovery() {
        val port = FakePort()
        val engine = SchedulerEngine(port)
        port.delayCommands = true
        val running = engine.reconcile(SessionState(), active, now, true)
        val stalled = running.copy(command = running.command!!.copy(phase = CommandPhase.STALLED))
        val later = engine.reconcile(stalled, ended, end, true)
        assertTrue(later.owned)
        assertEquals(CommandPhase.STALLED, later.command?.phase)
        assertEquals(listOf("toggle:true"), port.actions.filter { it.startsWith("toggle") })

        val afterDeath = FakePort(actual = true)
        val restarted = SchedulerEngine(afterDeath)
        val waiting = restarted.reconcile(running, active, now.plusSeconds(2), true)
        assertTrue(waiting.owned)
        assertTrue(afterDeath.actions.isEmpty())
        restarted.reconcile(waiting, ended, now.plusSeconds(SchedulerEngine.COMMAND_LIMIT_SECONDS), true)
        assertEquals(listOf("toggle:false"), afterDeath.actions.filter { it.startsWith("toggle") })
    }

    @Test fun onThatOutlivesItsWindowRestoresOnCompletionRatherThanWaitingForTheRecoveryWakeup() {
        val port = FakePort().apply { delayCommands = true }
        val engine = SchedulerEngine(port)
        val deadline = now.plusSeconds(9)
        val on = engine.reconcile(SessionState(), active.copy(nextOff = deadline), now, true)
        val waiting = engine.reconcile(on, ended, deadline, true)
        assertNotNull(waiting.retryAt)
        assertEquals(listOf("toggle:true"), port.actions.filter { it.startsWith("toggle") })
        port.actual = true
        port.finishPending()
        val done = deadline.plusSeconds(9)
        val consumed = engine.complete(waiting, on.command!!.id, Operation(Outcome.SUCCESS, observed = true), ended, done)
        engine.reconcile(consumed, ended, done, true)
        assertEquals(listOf("toggle:true", "toggle:false"), port.actions.filter { it.startsWith("toggle") })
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

    @Test fun notificationResumesAt50Or150MinutesAndRestoresAtOriginalIndependentEnd() {
        for (minutes in listOf(50L, 150L)) {
            val endAt = now.plusSeconds(9 * 3600L)
            val plan = active.copy(nextOff = endAt)
            val resumeAt = now.plusSeconds(minutes * 60)
            val watch = ObservationWindow.start("session", now, 3, plan)
                .onBoot(3).copy(interruption = "pause")
            val paused = SessionState(owned = true, observed = false, manualUntil = endAt, overrideReason = OverrideReason.ANDROID_OFF)
            assertTrue(watch.accepts("session", "pause", paused, plan, resumeAt))
            val port = FakePort().apply { delayCommands = true }
            val engine = SchedulerEngine(port)
            val running = engine.reconcile(paused, plan, resumeAt, true, resume = true)
            assertEquals(endAt, port.restorationAt)
            assertFalse(watch.accepts("session", "pause", running, plan, resumeAt))
            port.actual = true
            port.finishPending()
            val confirmed = engine.complete(running, running.command!!.id,
                Operation(Outcome.SUCCESS, observed = true), plan, resumeAt.plusSeconds(5))
            engine.reconcile(confirmed, ended, endAt, true)
            assertEquals(listOf("toggle:true", "toggle:false"), port.actions.filter { it.startsWith("toggle:") })
            assertNull(watch.repair.due)
            assertEquals(0, watch.repair.used)
        }
    }

    @Test fun authorityReturnAfterExhaustionIsBoundedAndRequiresOwnership() {
        val port = FakePort(actual = true)
        port.off = Operation(Outcome.UNSUPPORTED, observed = true)
        val engine = SchedulerEngine(port)
        val exhausted = SessionState(owned = true, observed = true, retryCount = SchedulerEngine.RETRY_DELAYS.size + 1)
        engine.reconcile(exhausted, ended, end, true)
        engine.reconcile(exhausted.copy(owned = false), ended, end, true, accessRestored = true)
        engine.reconcile(exhausted, active, now, true, accessRestored = true)
        assertTrue(port.actions.isEmpty())
        val result = engine.reconcile(exhausted, ended, end, true, accessRestored = true)
        assertEquals(exhausted.retryCount + 1, port.stateAtToggle!!.retryCount)
        assertNull(result.retryAt)
        assertTrue(result.owned)
        SchedulerEngine(port).reconcile(result, ended, end.plusSeconds(65), true, accessRestored = true)
        assertEquals(listOf("toggle:false"), port.actions)
    }

    @Test fun manualOffAfterRevocationStillNeedsTwoSamples() {
        val port = FakePort(actual = false)
        val engine = SchedulerEngine(port)
        val prior = SessionState(owned = true, observed = true, retryCount = 4,
            command = ModeCommand("off", false, now, CommandPhase.UNCERTAIN))
        val settling = engine.reconcile(prior, ended, end, false, delegated = true)
        assertTrue(settling.owned)
        assertEquals(CommandPhase.SETTLING, settling.command?.phase)
        assertFalse(engine.reconcile(settling, ended, end.plusSeconds(4), false, delegated = true).owned)
        assertTrue(port.actions.isEmpty())
    }

    @Test fun reconnectCanRestoreOverdueOffDuringBackoff() {
        val port = FakePort(actual = true)
        val engine = SchedulerEngine(port)
        val prior = SessionState(owned = true, observed = true, retryCount = 1, retryAt = end.plusSeconds(60))
        engine.reconcile(prior, ended, end, false, delegated = true)
        assertTrue(port.actions.isEmpty())
        val settling = engine.reconcile(prior, ended, end.plusSeconds(5), true, accessRestored = true, delegated = true)
        assertTrue(settling.owned)
        assertFalse(engine.reconcile(settling, ended, end.plusSeconds(9), true, delegated = true).owned)
        assertEquals(listOf("toggle:false"), port.actions)
    }

    internal class FakePort(var actual: Boolean? = false) : SchedulerPort {
        val actions = mutableListOf<String>()
        val recorded = mutableListOf<Operation>()
        var on = Operation(Outcome.SUCCESS, observed = true)
        var off = Operation(Outcome.SUCCESS, observed = false)
        var restorationWorks = true
        var restorationAt: Instant? = null
        var delayCommands = false
        private var pending: ModeCommand? = null
        var saved: SessionState? = null
            private set
        var stateAtToggle: SessionState? = null

        var reads = 0
            private set
        var saves = 0
            private set

        override fun save(state: SessionState) {
            saves++
            saved = state
        }
        override fun observe(): Boolean? {
            reads++
            return actual
        }
        override fun execute(command: ModeCommand): Operation {
            val enable = command.target
            stateAtToggle = saved
            actions.add("toggle:$enable")
            if (delayCommands) {
                check(pending == null)
                pending = command
                return Operation(Outcome.PARTIAL, pending = true)
            }
            return (if (enable) on else off).also { actual = it.observed }
        }
        override fun armRestoration(at: Instant?): Boolean {
            if (at != null) actions.add("restore")
            if (restorationWorks) restorationAt = at
            return restorationWorks
        }
        override fun busy() = pending != null
        override fun awaiting(command: ModeCommand) = pending?.id == command.id
        fun finishPending() { pending = null }
        override fun armRetry(at: Instant?) = true
        override fun record(enable: Boolean, result: Operation) { recorded.add(result) }
    }
}
