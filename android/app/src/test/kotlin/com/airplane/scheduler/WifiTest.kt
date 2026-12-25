package com.airplane.scheduler

import java.time.*
import org.junit.Assert.*
import org.junit.Test

class WifiTest {
    private val now = Instant.parse("2026-11-30T22:00:00Z")
    private val planner = SchedulePlanner(Clock.fixed(now, ZoneOffset.UTC))
    private fun rule(id: String, start: Int, end: Int) = ScheduleRule(id, id, LocalTime.of(start, 0),
        LocalTime.of(end, 0), DayOfWeek.entries.toSet(), "rev")
    private val rows = listOf(
        mapOf("id" to "a", "wifiStart" to "on", "wifiEnd" to "off"),
        mapOf("id" to "b", "wifiStart" to "off", "wifiEnd" to "off"))

    @Test fun allPairsRespectAndroidOutcomeAndLaterManualChanges() {
        val choices = listOf("on", "off", "system")
        for (start in choices) for (end in choices) for (initial in listOf(true,false))
            for (remembered in listOf(true,false)) {
                val pair = WifiPair(start, end)
                for ((ending, current) in listOf(false to (initial && remembered), false to !initial, true to initial)) {
                    val choice = if (ending) end else start
                    assertEquals(when {
                        choice == "system" || (choice == "on") == current -> null
                        else -> choice == "on"
                    }, pair.change(ending, current))
                }
            }
        assertThrows(IllegalArgumentException::class.java) { WifiPair.choice("other") }
    }

    @Test fun overlapTouchSkipDelayAndSimultaneousStarts() {
        val a = rule("a",22,6)
        for (hour in listOf(5,6)) {
            val combined = planner.plan(listOf(a,rule("b",hour,8)))
            assertEquals(now.plusSeconds(36000), combined.nextOff)
            assertEquals(WifiPair("on","off"), WifiPair.initiating(combined,rows))
        }
        val b = rule("b",22,7)
        val simultaneous = planner.plan(listOf(b,a))
        assertEquals(WifiPair("system","off"), WifiPair.initiating(simultaneous,rows.reversed()))
        for (delay in listOf(null,15)) {
            val change = OccurrenceException("a","rev", LocalDate.parse("2026-11-30"),delay)
            val actual = planner.plan(listOf(a,b), now, listOf(change))
            assertEquals(WifiPair("off","off"), WifiPair.initiating(actual,rows))
        }
        assertEquals(WifiPair(), WifiPair.initiating(planner.plan(listOf(rule("quick",22,7))),rows))
    }

    @Test fun pausedAndExtendedSessionsCannotFinishBeforeConfirmedRestoration() {
        val plan = planner.plan(listOf(rule("a",22,6)))
        val w = ObservationWindow.start("a",now,4,plan)
        val session = WifiSession("a",WifiPair("on","off"),w.end)
        val empty = SchedulePlan(emptySet(),emptyList(),null,null)
        val off = SessionState(observed=false)
        assertEquals(WifiSession.Result.KEEP,session.reconcile(w.copy(stayPaused=true),off,plan,w.end-1))
        assertEquals(WifiSession.Result.KEEP,session.reconcile(w.copy(end=w.end+60000),off,plan,w.end))
        assertEquals(WifiSession.Result.ABANDON,session.reconcile(w,off.copy(keepOn=true),plan,w.end))
        assertEquals(WifiSession.Result.ABANDON,session.reconcile(null,off,empty,w.end-1))
        assertEquals(WifiSession.Result.ABANDON,session.reconcile(null,off,empty,w.end+120001))
        for (pending in listOf(off.copy(owned=true),off.copy(observed=null),off.copy(observed=true),off.copy(retryCount=1))) {
            assertEquals(WifiSession.Result.KEEP,session.reconcile(null,pending,empty,w.end))
        }
        assertEquals(WifiSession.Result.FINISH,session.reconcile(null,off,empty,w.end))
        val next = planner.plan(listOf(rule("a",22,6)),Instant.ofEpochMilli(w.end))
        assertEquals(WifiSession.Result.KEEP, session.reconcile(null, off.copy(scheduledOffAt = plan.nextOff), next, w.end))
        assertNotNull(next.nextSessionEnd)
        assertEquals(WifiSession.Result.FINISH, session.reconcile(null, off.copy(scheduledOffAt = next.nextSessionEnd), next, w.end+3000))
    }
}
