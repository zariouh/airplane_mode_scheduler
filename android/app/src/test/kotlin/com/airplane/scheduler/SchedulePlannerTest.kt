package com.airplane.scheduler

import java.time.Clock
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset
import org.junit.Assert.*
import org.junit.Test

class SchedulePlannerTest {
    @Test fun presentationKeepsTheNextSessionEndSeparateFromAnActiveSession() {
        val now = Instant.parse("2026-11-30T19:00:00Z")
        val planner = SchedulePlanner(Clock.fixed(now, ZoneOffset.UTC))
        val monday = setOf(DayOfWeek.MONDAY)
        val rules = listOf(
            ScheduleRule("active", "Active", LocalTime.of(18, 0), LocalTime.of(19, 30), monday, "1"),
            ScheduleRule("next", "Next", LocalTime.of(21, 0), LocalTime.of(23, 0), monday, "1"),
            ScheduleRule("overlap", "Overlap", LocalTime.of(22, 30), LocalTime.of(1, 0), monday, "1"),
        )
        val plan = planner.plan(rules)
        assertEquals(Instant.parse("2026-11-30T19:30:00Z"), plan.nextOff)
        assertEquals(Instant.parse("2026-11-30T21:00:00Z"), plan.nextOn)
        assertEquals(Instant.parse("2026-12-01T01:00:00Z"), plan.nextSessionEnd)
    }
    @Test fun sameDayUsesSelectedStartDay() {
        val plan = plan("2026-11-30T12:00:00Z", rule("day", "13:00", "17:00", DayOfWeek.MONDAY))
        assertEquals(time("2026-11-30T13:00:00Z"), plan.nextOn)
        assertEquals(time("2026-11-30T17:00:00Z"), plan.nextOff)
    }

    @Test fun mondayOvernightRestoresTuesday() {
        val plan = plan("2026-11-30T22:01:00Z", rule("sleep", "22:00", "07:00", DayOfWeek.MONDAY))
        assertEquals(setOf("sleep"), plan.active)
        assertEquals(time("2026-12-01T07:00:00Z"), plan.nextOff)
    }

    @Test fun sundayOvernightContinuesOnMonday() {
        val plan = plan("2026-11-30T00:00:00Z", rule("sleep", "23:59", "00:01", DayOfWeek.SUNDAY))
        assertEquals(setOf("sleep"), plan.active)
        assertEquals(time("2026-11-30T00:01:00Z"), plan.nextOff)
    }

    @Test fun overnightSpansNewYear() {
        val plan = plan("2026-12-31T23:00:00Z", rule("sleep", "22:00", "07:00", DayOfWeek.THURSDAY))
        assertEquals(time("2027-01-01T07:00:00Z"), plan.nextOff)
    }

    @Test fun multipleDaysPickClosestFutureStart() {
        val plan = plan("2026-12-01T12:00:00Z", rule("sleep", "22:00", "07:00", DayOfWeek.MONDAY, DayOfWeek.TUESDAY))
        assertEquals(time("2026-12-01T22:00:00Z"), plan.nextOn)
        assertEquals(time("2026-12-02T07:00:00Z"), plan.nextOff)
    }

    @Test fun unionCoversOverlapAndAdjacentIntervals() {
        val rules = arrayOf(
            rule("first", "22:00", "07:00", DayOfWeek.MONDAY),
            rule("second", "06:00", "09:00", DayOfWeek.TUESDAY),
            rule("third", "09:00", "10:00", DayOfWeek.TUESDAY),
        )
        val plan = plan("2026-12-01T06:00:00Z", *rules)
        assertEquals(setOf("first", "second"), plan.active)
        assertEquals(time("2026-12-01T10:00:00Z"), plan.nextOff)
        assertEquals(time("2026-12-01T07:00:00Z"), plan.nextBoundary)
    }

    @Test fun alwaysActiveUnionHasNoRestorableEnd() {
        val dates = DayOfWeek.values()
        val plan = plan(
            "2026-12-01T12:00:00Z",
            rule("daytime", "07:00", "22:00", *dates),
            rule("night", "22:00", "07:00", *dates),
        )
        assertNull(plan.nextOff)
        assertNull(plan.nextOn)
    }

    @Test fun springGapMovesByGapDuration() {
        val sunday = rule("spring", "02:30", "04:00", DayOfWeek.SUNDAY)
        val plan = planner("2026-03-08T06:00:00Z", "America/New_York").plan(listOf(sunday))
        assertEquals(time("2026-03-08T07:30:00Z"), plan.nextOn)
        assertEquals(time("2026-03-08T08:00:00Z"), plan.nextOff)
    }

    @Test fun fallOverlapUsesEarlierStartAndLaterEnd() {
        val sunday = rule("fall", "01:15", "01:45", DayOfWeek.SUNDAY)
        val plan = planner("2026-11-01T06:00:00Z", "America/New_York").plan(listOf(sunday))
        assertEquals(setOf("fall"), plan.active)
        assertEquals(time("2026-11-01T06:45:00Z"), plan.nextOff)
    }

    @Test fun timezoneChangeReinterpretsTheSameWallClockRule() {
        val monday = rule("shift", "22:00", "07:00", DayOfWeek.MONDAY)
        val now = "2026-11-30T22:01:00Z"
        assertEquals(setOf("shift"), planner(now, "UTC").plan(listOf(monday)).active)
        assertEquals(emptySet<String>(), planner(now, "America/New_York").plan(listOf(monday)).active)
    }

    @Test fun invalidTimesAndDaysAreRejected() {
        assertThrows(IllegalArgumentException::class.java) { rule("equal", "08:00", "08:00", DayOfWeek.MONDAY) }
        assertThrows(IllegalArgumentException::class.java) { rule("empty", "08:00", "09:00") }
    }

    @Test fun deliveryRejectsLegacyStaleEditedMissingAndEarlyEvents() {
        val now = time("2026-12-01T07:00:00Z")
        val rule = rule("sleep", "22:00", "07:00", DayOfWeek.MONDAY)
        val event = AlarmEvent(rule.id, rule.name, Edge.OFF, rule.revision, now)
        assertTrue(validDelivery("g", "g", event, rule, now))
        assertFalse(validDelivery(null, "g", event, rule, now))
        assertFalse(validDelivery("g", "next", event, rule, now))
        assertFalse(validDelivery("g", "g", event, rule.copy(revision = "changed"), now))
        assertFalse(validDelivery("g", "g", event, null, now))
        assertFalse(validDelivery("g", "g", event, rule, now.minusMillis(1)))
    }

    @Test fun alarmKeysUseWholeIdentifierAndSeparateEndpoints() {
        val key = AlarmKey("abc/ON", Edge.OFF)
        assertEquals(listOf("schedule", "abc/ON", "OFF"), key.segments)
        assertEquals(key, AlarmKey("abc/ON", Edge.OFF))
        assertNotEquals(key.segments, AlarmKey("abc", Edge.ON).segments)
        assertNotEquals(key, key.copy(edge = Edge.ON))
    }

    private fun plan(at: String, vararg rules: ScheduleRule) = planner(at, "UTC").plan(rules.toList())
    private fun planner(at: String, zone: String) = SchedulePlanner(Clock.fixed(time(at), ZoneId.of(zone)))
}

internal fun time(value: String): Instant = Instant.parse(value)
internal fun rule(id: String, start: String, end: String, vararg days: DayOfWeek) =
    ScheduleRule(id, id, LocalTime.parse(start), LocalTime.parse(end), days.toSet(), "revision")
