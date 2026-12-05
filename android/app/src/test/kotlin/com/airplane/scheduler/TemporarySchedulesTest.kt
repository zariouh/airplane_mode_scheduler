package com.airplane.scheduler

import java.time.Clock
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset
import org.junit.Assert.*
import org.junit.Test

class TemporarySchedulesTest {
    private val now = Instant.parse("2026-12-05T21:30:00Z")
    private val zone = ZoneOffset.UTC
    private val planner = SchedulePlanner(Clock.fixed(now, zone))
    private val end = Instant.parse("2026-12-06T07:00:00Z")
    private val night = ScheduleRule("night", "Night", LocalTime.of(22, 0), LocalTime.of(7, 0),
        setOf(DayOfWeek.SATURDAY), "r1")
    private val startDay = LocalDate.parse("2026-12-05")
    private val elapsed = 100_000L

    private fun timing(at: Instant = now, data: TemporarySchedules = TemporarySchedules(),
        rules: List<ScheduleRule> = listOf(night)) = TemporaryPlan(rules, data, planner, zone, at, elapsed, 3)

    private fun args(action: String, minutes: Int = 30) = mapOf(
        "action" to action, "minutes" to minutes, "id" to night.id, "date" to startDay.toString(),
    )

    @Test fun quickAndAdjacentRecurringSessionShareTheOriginalEnding() {
        val quick = timing().change(args("start"), SessionState(), false, ready = true, busy = false)
        assertEquals(now.plusSeconds(1800), quick.data.quick?.end)
        assertEquals(end, quick.plan.nextOff)
        assertEquals(1, quick.plan.active.size)
        assertTrue(quick.protect)
        assertNull(quick.data.quick?.let { q -> quick.plan.nextEdges.find { it.rule.id == q.id && it.edge == Edge.ON } })
        assertEquals(end.toEpochMilli(), quick.preview["effectiveEnd"])
    }

    @Test fun extensionUsesPreviousElapsedEndWithoutResumingAndEndLeavesOtherSchedules() {
        val start = timing().change(args("start"), SessionState(), false, true, false)
        val paused = SessionState(owned = true, manualUntil = end, overrideReason = OverrideReason.MANUAL_OFF)
        val extended = timing(data = start.data).change(args("extend"), paused, false, true, false)
        assertEquals(start.data.quick!!.end.plusSeconds(1800), extended.data.quick?.end)
        assertEquals(start.data.quick.id, extended.data.quick?.id)
        assertFalse(extended.resume)
        val ended = timing(now.plusSeconds(2400), extended.data).change(args("end"), paused, true, true, false)
        assertNull(ended.data.quick)
        assertEquals(setOf(night.id), ended.plan.active)
        assertEquals(end, ended.plan.nextOff)
    }

    @Test fun quickStartRequiresExplicitManualOwnershipOrPausePreview() {
        val manual = timing().change(args("start"), SessionState(keepOn = true), true, true, false)
        assertTrue(manual.adopt)
        val paused = timing().change(args("start"), SessionState(manualUntil = end), false, true, false)
        assertTrue(paused.resume)
        assertNotEquals(manual.preview["token"], paused.preview["token"])
        for (minutes in listOf(0, -1, MAX_QUICK_MINUTES + 1)) {
            assertThrows(IllegalArgumentException::class.java) {
                timing().change(args("start", minutes), SessionState(), false, true, false)
            }
        }
        assertThrows(IllegalArgumentException::class.java) {
            timing().change(args("start"), SessionState(), false, false, false)
        }
        assertThrows(IllegalArgumentException::class.java) {
            timing().change(args("start"), SessionState(), false, true, true)
        }
    }

    @Test fun sameBootClockShiftsUseRemainingDurationAndRebootExpiresQuickSession() {
        val first = timing().change(args("start", 60), SessionState(), false, true, false).data
        val movedWall = now.minusSeconds(8 * 3600)
        val moved = first.valid(emptyList(), planner, movedWall, 3, elapsed + 600_000)
        assertEquals(movedWall.plusSeconds(3000), moved.quick?.end)
        assertEquals(first.quick?.endElapsed, moved.quick?.endElapsed)
        assertNull(first.valid(emptyList(), planner, now, 4, 1).quick)
        assertNull(first.valid(emptyList(), planner, now, 3, elapsed + 3_600_000).quick)
        val differentZone = ZoneId.of("Asia/Tokyo")
        assertEquals(moved.quick?.end, moved.quick?.rule(differentZone)?.fixed?.end)
    }

    @Test fun skipRemovesOnlyTheSelectedOvernightOccurrence() {
        val other = night.copy(id = "other", start = LocalTime.of(23, 0), end = LocalTime.of(8, 0))
        val skip = timing(rules = listOf(night, other)).change(args("skip"), SessionState(), false, true, false)
        assertTrue(skip.preview["other"] == true)
        assertEquals(now.plusSeconds(5400), skip.plan.nextOn)
        assertEquals(Instant.parse("2026-12-06T08:00:00Z"), skip.plan.nextSessionEnd)
        assertEquals(Instant.parse("2026-12-12T22:00:00Z"),
            planner.plan(listOf(night), now, skip.data.exceptions).nextOn)
        assertEquals(now.plusSeconds(1800), planner.plan(listOf(night.copy(revision = "edited")), now,
            skip.data.exceptions).nextOn)
        assertTrue(skip.data.valid(emptyList(), planner, now, 4, 1).exceptions.isEmpty())
        assertTrue(skip.data.valid(listOf(night), planner, end, 4, 1).exceptions.isEmpty())
        assertEquals(skip.data.exceptions, skip.data.valid(listOf(night), planner, now, 4, 1).exceptions)
    }

    @Test fun delayReplacesTheSameExceptionAndUndoRestoresOnlyAValidWindow() {
        val first = timing().change(args("delay", 30), SessionState(), false, true, false)
        val changed = timing(data = first.data).change(args("delay", 60), SessionState(), false, true, false)
        assertEquals(1, changed.data.exceptions.size)
        assertEquals(Instant.parse("2026-12-05T23:00:00Z"), changed.plan.nextOn)
        assertEquals(end, changed.plan.nextSessionEnd)
        val early = timing(data = changed.data).change(args("undo"), SessionState(), false, true, false)
        assertFalse(early.protect)
        assertEquals(now.plusSeconds(1800), early.plan.nextOn)
        val active = timing(now.plusSeconds(2400), changed.data).change(args("undo"), SessionState(), false, true, false)
        assertTrue(active.protect)
        assertEquals(true, active.preview["startsNow"])
        assertEquals(end, active.plan.nextOff)
        assertThrows(IllegalArgumentException::class.java) {
            timing(end, changed.data).change(args("undo"), SessionState(), false, true, false)
        }
        assertThrows(IllegalArgumentException::class.java) {
            timing(rules = listOf(night.copy(end = LocalTime.of(22, 15))))
                .change(args("delay", 15), SessionState(), false, true, false)
        }
    }

    @Test fun shortOccurrenceAcceptsAnyPositiveWholeMinuteDelayThatLeavesTime() {
        val short = timing(rules = listOf(night.copy(end = LocalTime.of(22, 30))))
        for (minutes in listOf(5, 15, 29)) {
            val change = short.change(args("delay", minutes), SessionState(), false, true, false)
            assertEquals(29, change.preview["durationLimit"])
            assertEquals(now.plusSeconds((30 + minutes) * 60L), change.plan.nextOn)
            assertEquals(now.plusSeconds(3600), change.plan.nextSessionEnd)
        }
        for (minutes in listOf(-5, 0, 30, 60, 120)) {
            val failure = assertThrows(TemporaryDurationUnavailable::class.java) {
                short.change(args("delay", minutes), SessionState(), false, true, false)
            }
            assertEquals(29, failure.preview["durationLimit"])
            assertNull(failure.preview["token"])
        }
    }

    @Test fun delayLimitUsesRealInstantsAcrossDstAndChangesWithTheScheduleRevision() {
        val date = LocalDate.parse("2026-03-29")
        val at = Instant.parse("2026-03-28T23:00:00Z")
        val berlin = ZoneId.of("Europe/Berlin")
        val spring = night.copy(start = LocalTime.of(1, 45), end = LocalTime.of(3, 15),
            days = setOf(DayOfWeek.SUNDAY))
        val berlinPlanner = SchedulePlanner(Clock.fixed(at, berlin))
        val input = args("delay", 29) + ("date" to date.toString())
        val schedule = TemporaryPlan(listOf(spring), TemporarySchedules(), berlinPlanner, berlin, at, elapsed, 3)
        val change = schedule.change(input, SessionState(), false, true, false)
        assertEquals(29, change.preview["durationLimit"])
        assertEquals(Instant.parse("2026-03-29T01:14:00Z"), change.plan.nextOn)
        assertEquals(Instant.parse("2026-03-29T01:15:00Z"), change.plan.nextSessionEnd)
        val changed = schedule.copy(recurring = listOf(spring.copy(revision = "edited")))
            .change(input, SessionState(), false, true, false)
        assertNotEquals(change.preview["token"], changed.preview["token"])
        val utcPlanner = SchedulePlanner(Clock.fixed(at, zone))
        val utc = schedule.copy(planner = utcPlanner, zone = zone)
            .change(input, SessionState(), false, true, false)
        assertEquals(89, utc.preview["durationLimit"])
        assertNotEquals(change.preview["token"], utc.preview["token"])
    }

    @Test fun extensionLimitComesFromTheOriginalQuickStart() {
        val almostFull = timing(rules = emptyList()).change(args("start", MAX_QUICK_MINUTES - 5),
            SessionState(), false, true, false).data
        val extension = timing(data = almostFull, rules = emptyList())
        val failure = assertThrows(TemporaryDurationUnavailable::class.java) {
            extension.change(args("extend", 15), SessionState(), true, true, false)
        }
        assertEquals(5, failure.preview["durationLimit"])
        assertNull(failure.preview["token"])
        val valid = extension.change(args("extend", 5), SessionState(), true, true, false)
        assertEquals(now.plusSeconds(24 * 3600), valid.plan.nextOff)
        assertEquals(almostFull.quick?.id, valid.data.quick?.id)
        assertTrue(valid.protect)
    }
}
