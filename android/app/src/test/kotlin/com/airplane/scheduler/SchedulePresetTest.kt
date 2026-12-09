package com.airplane.scheduler

import java.time.Clock
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneOffset
import org.junit.Assert.*
import org.junit.Test

class SchedulePresetTest {
    @Test fun defaultsHaveStableIndependentIdsAndExpectedHours() {
        val sleep = SchedulePreset.QUICK_SLEEP
        val evening = SchedulePreset.WIND_DOWN
        assertEquals("quick-sleep", sleep.id)
        assertEquals(22 to 7, sleep.startHour to sleep.endHour)
        assertEquals("evening-wind-down", evening.id)
        assertEquals(19 to 21, evening.startHour to evening.endHour)
        for (preset in SchedulePreset.entries) {
            assertEquals("[true,true,true,true,true,true,true]", preset.defaults()["daysOfWeek"])
        }
        val instant = Instant.parse("2026-11-30T18:00:00Z")
        val plan = SchedulePlanner(Clock.fixed(instant, ZoneOffset.UTC)).plan(listOf(rule(evening)))
        assertEquals(Instant.parse("2026-11-30T19:00:00Z"), plan.nextOn)
        assertEquals(Instant.parse("2026-11-30T21:00:00Z"), plan.nextOff)
        assertThrows(IllegalArgumentException::class.java) { SchedulePreset.fromId("invalid") }
    }

    @Test fun retainsLegacyQuickSleepIdentityAndMatchesCanonicalSlotsById() {
        val sleep = SchedulePreset.QUICK_SLEEP
        val renamed = mapOf("id" to "42", "name" to "Sleep earlier", "isEnabled" to 0L)
        val legacy = sleep.defaults() + ("id" to "42")
        assertEquals(legacy, sleep.find(listOf(legacy), null))
        assertEquals(renamed, sleep.find(listOf(renamed), "42"))
        val canonical = renamed + ("id" to sleep.id)
        assertEquals(canonical, sleep.find(listOf(renamed, canonical), "42"))
        assertNull(SchedulePreset.WIND_DOWN.find(listOf(renamed, legacy), "42"))
    }

    @Test fun theOrdinaryScheduleBridgesEveningAndQuickSleepIntoOneWindow() {
        val evening = rule(SchedulePreset.WIND_DOWN)
        val sleep = rule(SchedulePreset.QUICK_SLEEP)
        val bridge = ScheduleRule("ordinary", "Later evening", LocalTime.of(20, 0),
            LocalTime.of(23, 0), DayOfWeek.entries.toSet(), "1")
        val instant = Instant.parse("2026-11-30T21:01:00Z")
        val plan = SchedulePlanner(Clock.fixed(instant, ZoneOffset.UTC)).plan(listOf(evening, sleep, bridge))
        assertEquals(setOf("ordinary"), plan.active)
        assertEquals(Instant.parse("2026-12-01T07:00:00Z"), plan.nextOff)
    }

    private fun rule(preset: SchedulePreset) = ScheduleRule(preset.id, preset.id,
        LocalTime.of(preset.startHour, 0), LocalTime.of(preset.endHour, 0),
        DayOfWeek.entries.toSet(), "1")
}
