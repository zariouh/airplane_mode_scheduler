package com.airplane.scheduler

import java.time.Clock
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneOffset
import org.junit.Assert.*
import org.junit.Test

class AdaptiveObserverTest {
    private val start = Instant.parse("2026-12-18T00:10:00Z")
    private val wall = start.toEpochMilli()
    private val minute = RESUME_MINUTE
    private fun window(minutes: Int) = ObservationWindow("session", wall, 4,
        wall + minutes * minute, setOf("sleep"))
    private fun pause(w: ObservationWindow, at: Long = 0, delay: Int = 5) =
        ResumeRequest.create(ResumePolicy.SMART, "pause-$at", 4, at, delay, SmartFollowUp.ON_DEMAND)!!
            .withObservationWindow(w, wall + at)

    @Test fun fullSessionNotRemainingTimeDeterminesCutoff() {
        for ((duration, reserve) in listOf(15 to 5, 25 to 5, 30 to 6, 60 to 12,
                120 to 24, 180 to 36, 240 to 48, 300 to 60, 480 to 60, 540 to 60)) {
            val w = window(duration)
            val cutoff = (duration - reserve) * minute
            for (at in listOf(0L, cutoff - 5 * minute - 1)) {
                val r = pause(w, at)
                assertEquals(cutoff, r.observerUntil)
                assertTrue(r.acceptsObserverEvent(cutoff - 1, cutoff - 1))
                assertFalse(r.acceptsObserverEvent(cutoff, cutoff))
                assertFalse(r.acceptsObserverEvent(cutoff - 1, cutoff))
                assertEquals(r.earliest, r.alarmAt)
            }
            for (at in listOf(cutoff - 5 * minute, cutoff - 1, cutoff, cutoff + 1)) {
                val r = pause(w, at)
                assertNull(r.observerUntil)
                assertEquals(r.earliest, r.alarmAt)
                assertTrue(r.managed)
                assertNotNull(r.evaluated(r.earliest).deferredGeneration)
            }
        }
    }

    @Test fun shortWaitAndRoundingBoundaries() {
        for (duration in listOf(-1,0,4,5,9,10)) assertNull(pause(window(duration)).observerUntil)
        assertNull(pause(window(60), delay = 60).observerUntil)
        assertEquals(20 * minute, pause(window(25).copy(end = wall + 25 * minute + 1)).observerUntil)
        assertEquals(240 * minute + 1, pause(window(300).copy(end = wall + 300 * minute + 1)).observerUntil)
        assertNull(pause(window(30).copy(sessionStart = wall + 1)).observerUntil)
    }

    @Test fun extendedOvernightUseDoesNotRefreshOrDisableOtherOpportunities() {
        val w = window(540)
        for (m in listOf(0,120,180,400)) {
            val r = pause(w, m * minute)
            assertEquals(480 * minute, r.observerUntil)
            assertTrue(r.canCheckLive(479 * minute, separate = true))
            assertFalse(r.canCheckLive(480 * minute, separate = true))
            assertTrue(r.evaluated(r.earliest).canCheckLive(481 * minute))
            assertEquals(r, r.withObservationWindow(window(600), wall + 480 * minute))
            assertNull(w.copy(resumeRequest = r).onBoot(5).resumeRequest)
        }
        val old = pause(w).copy(observerUntil = 90 * minute)
        assertEquals(old, old.withObservationWindow(w, wall + 120 * minute))
        assertEquals(wall + 540 * minute, w.end)
    }

    @Test fun mergedScheduleUsesOriginalStartEvenWhenConfirmedLate() {
        val clock = Clock.fixed(start.plusSeconds(600), ZoneOffset.UTC)
        val planner = SchedulePlanner(clock)
        fun rule(id: String, from: Long, to: Long) = ScheduleRule(id, id, LocalTime.MIN, LocalTime.NOON,
            emptySet(), "1", ScheduleOccurrence(start.atZone(clock.zone).toLocalDate(),
                start.plusSeconds(from * 60), start.plusSeconds(to * 60)))
        val first = rule("a", 0, 60)
        val second = rule("b", 45, 120)
        val combined = planner.plan(listOf(first, second))
        val w = ObservationWindow.start("s", clock.instant(), 4, combined)
        assertEquals(wall, w.sessionStart)
        assertEquals(96 * minute, pause(w, 70 * minute).observerUntil)
        assertEquals(48 * minute, pause(w.copy(end = planner.plan(listOf(first)).nextOff!!.toEpochMilli()),
            15 * minute).observerUntil)
        assertEquals(144 * minute, pause(w.copy(end = wall + 180 * minute), 61 * minute).observerUntil)
    }
}
