package com.airplane.scheduler

import java.time.Clock
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

internal data class ScheduleRule(
    val id: String,
    val name: String,
    val start: LocalTime,
    val end: LocalTime,
    val days: Set<DayOfWeek>,
    val revision: String,
) {
    init {
        require(id.isNotBlank() && name.isNotBlank() && days.isNotEmpty() && start != end)
    }
}

internal enum class Edge { ON, OFF }

internal data class AlarmKey(val scheduleId: String, val edge: Edge) {
    val segments get() = listOf("schedule", scheduleId, edge.name)
}

internal data class Transition(
    val rule: ScheduleRule,
    val edge: Edge,
    val at: Instant,
)

internal data class SchedulePlan(
    val active: Set<String>,
    val nextEdges: List<Transition>,
    val nextOn: Instant?,
    val nextOff: Instant?,
    val nextSessionEnd: Instant? = null,
) {
    val nextBoundary: Instant? get() = nextEdges.minOfOrNull { it.at }
}

internal class SchedulePlanner(private val clock: Clock) {
    fun plan(rules: List<ScheduleRule>, now: Instant = clock.instant()): SchedulePlan {
        val today = now.atZone(clock.zone).toLocalDate()
        // A previous-day window can still be active. Two weeks include a full
        // weekly cycle beyond the next start, even across a DST transition.
        val windows = rules.flatMap { rule ->
            (-1L..15L).mapNotNull { offset ->
                val date = today.plusDays(offset)
                if (date.dayOfWeek in rule.days) window(rule, date) else null
            }
        }
        val transitions = windows.flatMap { listOf(it.first, it.second) }
            .filter { it.at > now }
            .sortedWith(compareBy({ it.at }, { it.rule.id }, { it.edge }))
        val active = windows.filter { (start, end) -> start.at <= now && now < end.at }
            .mapTo(mutableSetOf()) { it.first.rule.id }
        var activeCount = windows.count { (start, end) -> start.at <= now && now < end.at }
        var nextOn: Instant? = null
        var nextOff: Instant? = null
        var nextSessionEnd: Instant? = null
        for ((instant, edges) in transitions.groupBy { it.at }) {
            // Every weekly rule needs a full date on either side of the final
            // inspected boundary. Beyond that, the generated horizon truncates the union.
            if (instant.atZone(clock.zone).toLocalDate() > today.plusDays(13)) break
            val before = activeCount
            activeCount += edges.count { it.edge == Edge.ON } - edges.count { it.edge == Edge.OFF }
            if (before == 0 && activeCount > 0 && nextOn == null) nextOn = instant
            if (before > 0 && activeCount == 0) {
                if (nextOff == null) nextOff = instant
                if (nextOn != null && nextSessionEnd == null) nextSessionEnd = instant
            }
        }
        return SchedulePlan(active, transitions.distinctBy { it.rule.id to it.edge }, nextOn, nextOff, nextSessionEnd)
    }

    private fun window(rule: ScheduleRule, date: LocalDate): Pair<Transition, Transition>? {
        val endDate = if (rule.end < rule.start) date.plusDays(1) else date
        val start = resolve(date, rule.start, clock.zone, Edge.ON)
        val end = resolve(endDate, rule.end, clock.zone, Edge.OFF)
        if (end <= start) return null
        return Transition(rule, Edge.ON, start) to Transition(rule, Edge.OFF, end)
    }

    private fun resolve(date: LocalDate, time: LocalTime, zone: ZoneId, edge: Edge): Instant {
        val wallTime = date.atTime(time).atZone(zone)
        return if (edge == Edge.OFF) wallTime.withLaterOffsetAtOverlap().toInstant() else wallTime.toInstant()
    }
}

internal data class AlarmEvent(
    val id: String,
    val name: String?,
    val edge: Edge,
    val revision: String,
    val at: Instant,
    val generation: String? = null,
) {
    fun matches(transition: Transition): Boolean = id == transition.rule.id && edge == transition.edge &&
        revision == transition.rule.revision && at == transition.at && generation != null
}

internal fun validDelivery(received: String?, expected: String?, event: AlarmEvent, rule: ScheduleRule?, now: Instant): Boolean =
    received != null && received == expected && rule?.id == event.id && rule.revision == event.revision && event.at <= now
