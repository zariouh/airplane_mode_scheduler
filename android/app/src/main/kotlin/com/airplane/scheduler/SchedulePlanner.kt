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
    val fixed: ScheduleOccurrence? = null,
    val elapsedOff: Long? = null,
) {
    init {
        require(id.isNotBlank() && name.isNotBlank() && (fixed != null || days.isNotEmpty() && start != end))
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
    val activeSince: Instant? = null,
    val initiators: Set<String> = emptySet(),
) {
    val nextBoundary: Instant? get() = nextEdges.minOfOrNull { it.at }
}

internal data class ScheduleOccurrence(val date: LocalDate, val start: Instant, val end: Instant) {
    val maxDelayMinutes get() = java.time.Duration.between(start, end).minusNanos(1).toMinutes().toInt()

    fun wire() = mapOf("date" to date.toString(), "start" to start.toEpochMilli(), "end" to end.toEpochMilli(),
        "maxDelay" to maxDelayMinutes)
}

internal class SchedulePlanner(private val clock: Clock) {
    fun plan(rules: List<ScheduleRule>, now: Instant = clock.instant(),
        exceptions: List<OccurrenceException> = emptyList()): SchedulePlan {
        val byOccurrence = exceptions.associateBy { it.schedule to it.date }
        val windows = rules.flatMap { rule ->
            occurrences(rule, now).mapNotNull { occurrence ->
                val exception = byOccurrence[rule.id to occurrence.date]?.takeIf { it.revision == rule.revision }
                val start = if (exception == null) occurrence.start else exception.adjust(occurrence) ?: return@mapNotNull null
                Transition(rule, Edge.ON, start) to Transition(rule, Edge.OFF, occurrence.end)
            }
        }
        val today = now.atZone(clock.zone).toLocalDate()
        val transitions = windows.flatMap { listOf(it.first, it.second) }
            .filter { it.at > now }
            .sortedWith(compareBy({ it.at }, { it.rule.id }, { it.edge }))
        val current = windows.filter { (start, end) -> start.at <= now && now < end.at }
        val active = current.mapTo(mutableSetOf()) { it.first.rule.id }
        var activeCount = current.size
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
        val first = current.minOfOrNull { it.first.at }
        return SchedulePlan(active, transitions.distinctBy { it.rule.id to it.edge }, nextOn, nextOff, nextSessionEnd,
            first, current.filter { it.first.at == first }.mapTo(mutableSetOf()) { it.first.rule.id })
    }

    fun nextOccurrence(rule: ScheduleRule, now: Instant): ScheduleOccurrence? =
        occurrences(rule, now).firstOrNull { it.start > now }

    fun overlaps(rules: List<ScheduleRule>, except: String, start: Instant, end: Instant,
        exceptions: List<OccurrenceException>): Boolean = rules.any { rule ->
        rule.id != except && occurrences(rule, start).any { window ->
            val exception = exceptions.firstOrNull { it.schedule == rule.id && it.date == window.date && it.revision == rule.revision }
            val effective = if (exception == null) window.start else exception.adjust(window)
            effective != null && effective < end && window.end > start
        }
    }

    private fun occurrences(rule: ScheduleRule, now: Instant): List<ScheduleOccurrence> {
        rule.fixed?.let { return listOf(it) }
        val today = now.atZone(clock.zone).toLocalDate()
        return (-1L..15L).mapNotNull { offset -> occurrence(rule, today.plusDays(offset)) }
    }

    fun occurrence(rule: ScheduleRule, date: LocalDate): ScheduleOccurrence? {
        if (date.dayOfWeek !in rule.days) return null
        val endDate = if (rule.end < rule.start) date.plusDays(1) else date
        val start = resolve(date, rule.start, clock.zone, Edge.ON)
        val end = resolve(endDate, rule.end, clock.zone, Edge.OFF)
        if (end <= start) return null
        return ScheduleOccurrence(date, start, end)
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
