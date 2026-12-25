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
    private val window = ObservationWindow.start("effective", now, 4, plan)
        .copy(interruption = request.pause, resumeRequest = request)

    @Test fun immediateIsSmartOnlyAndUsesExistingFollowUpsWithoutAnInitialAlarm() {
        for (policy in listOf(ResumePolicy.TIMED, ResumePolicy.MANUAL)) {
            assertFalse(policy.accepts(0))
            assertNull(ResumeRequest.create(policy, "pause", 4, minute(20), 0))
        }
        for (follow in SmartFollowUp.entries) {
            val r = requireNotNull(ResumeRequest.create(ResumePolicy.SMART, "pause", 4, minute(20), 0, follow))
            assertNull(r.alarmAt)
            assertFalse(r.due(minute(20) - 1, false))
            assertTrue(r.due(minute(20), false))
            assertTrue(r.policy.permits(false, true))
            assertFalse(r.policy.permits(true, true))
            assertFalse(r.policy.permits(false, false))
            val checked = r.evaluated(minute(20), ResumeTrigger.OBSERVATION)
            assertFalse(checked.initialImmediate)
            assertFalse(checked.due(minute(20), false))
            assertEquals(0, checked.liveOpportunities)
            if (follow == SmartFollowUp.STANDARD) {
                assertEquals(minute(35), checked.alarmAt)
                assertEquals(minute(65), checked.evaluated(minute(35)).alarmAt)
            } else {
                assertNull(checked.alarmAt)
                assertNotNull(checked.deferredGeneration)
                assertTrue(checked.canUseOpportunity(minute(20)))
            }
        }
    }

    @Test fun immediateLockAtListenerRegistrationIsFencedAndNeverRenewsTheSession() {
        val elapsed = minute(20)
        val r = requireNotNull(ResumeRequest.create(ResumePolicy.SMART, "pause", 4, elapsed, 0,
            SmartFollowUp.ON_DEMAND)).withObservationWindow(window, now.toEpochMilli())
        val w = window.copy(resumeRequest = r)
        assertNull(w.evaluationBlock(r, r.policy, 4, paused, plan, now))
        assertNotNull(w.copy(stayPaused = true).evaluationBlock(r, r.policy, 4, paused, plan, now))
        assertNotNull(w.evaluationBlock(r, r.policy, 4, paused, plan, plan.nextOff!!.minusSeconds(299)))
        val edges = LockEdges()
        assertEquals(LockEdges.Decision.LOCK, edges.receive(true, false, elapsed, r.earliest))
        assertEquals(LockEdges.Decision.DUPLICATE, edges.receive(true, false, elapsed + 1, r.earliest))
        val waiting = r.evaluated(elapsed, ResumeTrigger.OBSERVATION)
        assertTrue(waiting.acceptsObserverEvent(elapsed, elapsed + 1))
        val checked = waiting.evaluated(elapsed + 1, ResumeTrigger.OPPORTUNITY, elapsed)
        assertFalse(checked.acceptsObserverEvent(elapsed, elapsed + 2))
        assertTrue(checked.withoutObserver().canUseOpportunity(elapsed + 2))
        assertEquals(minute(35), checked.standard("idle unavailable").alarmAt)
        assertFalse(checked.canUseOpportunity(requireNotNull(r.observerUntil), separate = true))
        val submitted = w.reserveCommand("on")
        assertFalse(submitted.attemptAvailable)
        assertEquals(2, submitted.remainingAttempts)
        assertEquals(w.end, submitted.end)
    }

    @Test fun unspecifiedPoliciesNeverGrantConsent() {
        assertEquals(ResumePolicy.MANUAL, ResumePolicy.read(null))
        assertEquals(ResumePolicy.MANUAL, ResumePolicy.read("unknown"))
        assertNull(ResumeRequest.create(ResumePolicy.MANUAL, "pause", 4, 123, 15))
        assertNull(ResumeRequest.create(ResumePolicy.SMART, "pause", -1, 123, 15))
        assertEquals(setOf(5, 10, 15, 30, 60), ResumePolicy.delays)
    }

    @Test fun minimumDelayIsMeasuredFromDetectionInElapsedTime() {
        assertEquals(minute(35), request.earliest)
        assertFalse(request.due(minute(35) - 1, opportunisticObservation = true))
        assertTrue(request.due(minute(35), opportunisticObservation = false))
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

    @Test fun delayedChecksDoNotCatchUpAndOpportunisticChecksDoNotResetBudget() {
        val second = request.evaluated(minute(45)).copy()
        assertEquals(minute(60), second.next)
        assertFalse(second.due(minute(45), opportunisticObservation = false))
        assertFalse(second.due(minute(59), opportunisticObservation = true))
        val third = second.evaluated(minute(75)).copy()
        assertEquals(minute(105), third.next)
        assertFalse(third.due(minute(104), opportunisticObservation = false))
        val exhausted = third.evaluated(minute(107)).copy()
        assertEquals(3, exhausted.evaluations)
        assertNull(exhausted.next)
        assertFalse(exhausted.due(minute(400), opportunisticObservation = false))
        assertTrue(exhausted.due(minute(400), opportunisticObservation = true))
        assertEquals(exhausted, exhausted.evaluated(minute(400)))
    }

    @Test fun threeLiveOpportunitiesLeaveTheIdleJobAndFirstAlarmBudgetsIndependent() {
        assertEquals(SmartFollowUp.STANDARD, SmartFollowUp.read(null))
        val hybrid = request.copy(followUp = SmartFollowUp.ANDROID_MANAGED)
        assertEquals(request.alarmAt, hybrid.alarmAt)
        assertFalse(hybrid.due(minute(34), opportunisticObservation = true))
        assertFalse(hybrid.canUseOpportunity(minute(35)))
        val deferred = hybrid.evaluated(minute(45))
        assertNotNull(deferred.deferredGeneration)
        assertNull(deferred.alarmAt)
        assertFalse(deferred.due(minute(70), opportunisticObservation = true))
        var live = deferred
        for (attempt in 1..MAX_LIVE_OPPORTUNITIES) {
            val elapsed = minute(46 + attempt)
            assertTrue(live.canUseOpportunity(elapsed))
            live = live.evaluated(elapsed, ResumeTrigger.OPPORTUNITY)
                .evaluated(elapsed + KEYGUARD_SETTLE_MS, ResumeTrigger.SETTLING)
            assertEquals(attempt, live.liveOpportunities)
            assertEquals(attempt, live.settlingChecks)
            assertEquals(deferred.deferredGeneration, live.deferredGeneration)
            assertEquals(deferred.next, live.next)
            assertEquals(1, live.evaluations)
            assertNull(live.alarmAt)
        }
        assertFalse(live.canUseOpportunity(minute(55)))
        assertEquals(live, live.evaluated(minute(55), ResumeTrigger.OPPORTUNITY))
        val done = live.evaluated(minute(80), ResumeTrigger.IDLE_JOB)
        assertTrue(done.deferredFinished)
        assertNull(done.deferredGeneration)
        assertNull(done.alarmAt)
        assertEquals(2, done.evaluations)
        assertEquals(done, done.evaluated(minute(120), ResumeTrigger.IDLE_JOB))
    }

    @Test fun separateObserverCanWinBeforeTheAlarmWithoutSpendingItsBudget() {
        val observer = request.copy(followUp = SmartFollowUp.ON_DEMAND, observerUntil = minute(90))
        val lock = observer.earliest + 500
        assertFalse(observer.acceptsObserverEvent(observer.earliest - 1, observer.earliest))
        assertFalse(observer.acceptsObserverEvent(lock, lock - 1))
        assertFalse(observer.acceptsObserverEvent(lock, lock + LIVE_CHECK_VALID_MS + 1))
        assertFalse(observer.canUseOpportunity(lock))
        assertTrue(observer.acceptsObserverEvent(lock, lock))
        val first = observer.evaluated(lock, ResumeTrigger.OPPORTUNITY, separateEvent = lock)
        assertEquals(observer.alarmAt, first.alarmAt)
        assertEquals(0, first.evaluations)
        assertEquals(1, first.liveOpportunities)
        assertFalse(first.acceptsObserverEvent(lock, lock + 1))
        assertFalse(first.acceptsObserverEvent(lock + 1, observer.observerUntil!!))
        val checking = first.evaluated(lock + KEYGUARD_SETTLE_MS, ResumeTrigger.SETTLING, separateEvent = lock)
        assertEquals(1, checking.settlingChecks)
        assertEquals(observer.alarmAt, checking.alarmAt)
        val alarm = checking.evaluated(lock + 2000)
        assertTrue(alarm.deferredGeneration != null)
        assertEquals(observer.observerUntil, alarm.observerUntil)
        assertEquals(1, alarm.liveOpportunities)
        assertFalse(alarm.standard().canUseOpportunity(lock + 2001, separate = true))
        val beforeBoot = window.copy(resumeRequest = alarm)
        val afterBoot = beforeBoot.onBoot(alarm.boot + 1)
        assertNull(afterBoot.resumeRequest)
    }

    @Test fun unsuitableIdleDeliveryFinishesItsGenerationAndPreservesRemainingLiveOpportunities() {
        val waiting = request.copy(followUp = SmartFollowUp.ANDROID_MANAGED).evaluated(minute(40))
        val finished = waiting.evaluated(minute(72), ResumeTrigger.IDLE_JOB)
        assertTrue(finished.canUseOpportunity(minute(73)))
        assertNull(finished.alarmAt)
        assertNull(finished.deferredGeneration)
        val standard = waiting.standard("registered job missing")
        assertEquals(minute(55), standard.alarmAt)
        assertEquals(request.earliest, standard.earliest)
        assertEquals(request.detectedElapsed, standard.detectedElapsed)
        assertEquals(1, standard.evaluations)
        assertFalse(standard.managed)
        val manualRevert = finished.standard()
        assertEquals(minute(102), manualRevert.alarmAt)
        assertEquals(2, manualRevert.evaluations)
        assertFalse(manualRevert.canUseOpportunity(minute(103)))
        val timed = ResumeRequest.create(ResumePolicy.TIMED, "timed", 4, minute(20), 15, waiting.followUp)
        assertEquals(SmartFollowUp.STANDARD, timed?.followUp)
    }

    @Test fun delayedSwipeKeyguardCanQualifyOnTheSameScreenCycleWithoutSpendingAnotherOpportunity() {
        val waiting = request.copy(followUp = SmartFollowUp.ANDROID_MANAGED).evaluated(minute(45))
        val delivered = minute(46)
        val off = ScreenOffOpportunity(waiting.liveTicket(window.id), cycle = 7, delivered = delivered)
        val first = PhoneRest(interactive = false, keyguard = false, doze = false)
        assertEquals("keyguard not engaged", first.rejection)
        assertTrue(first.keyguardMayBeSettling)
        val pending = waiting.evaluated(delivered, ResumeTrigger.OPPORTUNITY)
        assertEquals(off.ticket, pending.liveTicket(window.id))
        assertTrue(off.isCurrent(7, delivered + KEYGUARD_SETTLE_MS))
        val settled = pending.evaluated(delivered + KEYGUARD_SETTLE_MS, ResumeTrigger.SETTLING)
        assertNull(PhoneRest(interactive = false, keyguard = true, doze = false).rejection)
        assertFalse(PhoneRest(interactive = true, keyguard = false, doze = false).keyguardMayBeSettling)
        assertFalse(PhoneRest(interactive = false, keyguard = null, doze = false).keyguardMayBeSettling)
        assertEquals(1, settled.liveOpportunities)
        assertEquals(1, settled.settlingChecks)
        assertEquals(settled, settled.evaluated(delivered + 2_000, ResumeTrigger.SETTLING))
        assertEquals(waiting.earliest, settled.earliest)
        assertFalse(off.isCurrent(8, delivered + KEYGUARD_SETTLE_MS))
        assertFalse(off.isCurrent(7, delivered + LIVE_CHECK_VALID_MS + 1))
        assertNotEquals(off.ticket, waiting.copy(pause = "replacement").liveTicket(window.id))
        assertNotEquals(off.ticket, waiting.copy(boot = waiting.boot + 1).liveTicket(window.id))
        assertNotEquals(off.ticket, waiting.liveTicket("replacement schedule"))
    }

    @Test fun diagnosticsIdentifyMinimumRemainingTimeAndSessionExpiry() {
        val early = plan.nextOff!!.minusSeconds(299)
        assertEquals("insufficient remaining session time",
            window.evaluationBlock(request, ResumePolicy.SMART, 4, paused, plan, early))
        assertEquals("session expired", window.evaluationBlock(request, ResumePolicy.SMART, 4, paused, plan, plan.nextOff))
        assertEquals("stale request", window.evaluationBlock(request.copy(pause = "previous"), ResumePolicy.SMART, 4, paused, plan, now))
        assertEquals("user suppressed automatic resumption", window.copy(stayPaused = true)
            .evaluationBlock(request, ResumePolicy.SMART, 4, paused, plan, now))
        assertEquals("interruption already attempted", window.copy(automaticAttempts = 1, attemptedPause = "pause")
            .evaluationBlock(request, ResumePolicy.SMART, 4, paused, plan, now))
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
        val resumed = window.copy(interruption = null, resumeRequest = null, automaticAttempts = 1, attemptedPause = "pause")
        assertNull(resumed.onBoot(4).repair.due)
        val newerInterruption = resumed.copy(interruption = request.pause, resumeRequest = request)
        assertFalse(newerInterruption.canEvaluate(ResumePolicy.SMART, 4, paused, overlap, now))
    }

    @Test fun rebootDropsUncertainElapsedDeadlineAndKeepsAttemptAndSuppression() {
        val previous = window.copy(automaticAttempts = 1, attemptedPause = "pause", stayPaused = true)
        val booted = previous.onBoot(5)
        assertFalse(booted.contentArmed)
        assertNull(booted.resumeRequest)
        assertTrue(booted.automaticAttempts == 1)
        assertTrue(booted.stayPaused)
        assertEquals(previous.id, booted.id)
        assertFalse(window.canEvaluate(ResumePolicy.SMART, 5, paused, plan, now))
    }
}
