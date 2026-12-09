package com.airplane.scheduler

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

internal data class TemporaryPlan(
    val recurring: List<ScheduleRule>,
    val temporary: TemporarySchedules,
    val planner: SchedulePlanner,
    val zone: ZoneId,
    val now: Instant,
    val elapsed: Long,
    val boot: Int,
    val quickClockShift: Long = 0,
    val quickExpired: Boolean = false,
) {
    val rules get() = recurring + listOfNotNull(temporary.quick?.rule(zone))
    fun plan(using: TemporarySchedules = temporary, at: Instant = now) = using.plan(planner, recurring, at, zone)

    fun upcoming() = recurring.mapNotNull { rule ->
        planner.nextOccurrence(rule, now)?.let { rule.id to it.wire() }
    }.toMap()

    fun exceptions() = temporary.exceptions.sortedBy { it.date }.groupBy { it.schedule }.mapValues { (id, changes) ->
        val rule = recurring.first { it.id == id }
        changes.mapNotNull { change -> planner.occurrence(rule, change.date)?.let(change::wire) }
    }
}

internal data class TemporaryChange(
    val data: TemporarySchedules,
    val plan: SchedulePlan,
    val history: String,
    val name: String,
    val scheduledAt: Instant?,
    val preview: Map<String, Any?>,
    val protect: Boolean,
    val resume: Boolean = false,
    val adopt: Boolean = false,
)

/** A fresh duration limit can invalidate a choice without authorizing an apply. */
internal class TemporaryDurationUnavailable(val preview: Map<String, Any?>) :
    IllegalArgumentException(preview["validation"] as String)

internal fun TemporaryPlan.change(args: Map<*, *>, state: SessionState, observed: Boolean?,
    ready: Boolean, busy: Boolean): TemporaryChange {
    val action = args["action"] as? String
    val minutes = args["minutes"] as? Int
    val previous = plan()
    val paused = state.manualUntil?.isAfter(now) == true
    if (action in setOf("start", "extend", "end")) {
        require(!busy) { "Wait for the current airplane-mode change to finish." }
        val old = temporary.quick
        val next = when (action) {
            "end" -> {
                require(old != null) { "This Quick session has ended." }
                null
            }
            "extend" -> {
                require(old != null) { "This Quick session has ended." }
                require(ready) { "Finish setup to protect the new ending time." }
                if (minutes == null || minutes !in 1..old.maxExtensionMinutes) {
                    throw TemporaryDurationUnavailable(mapOf("durationLimit" to old.maxExtensionMinutes,
                        "validation" to "A Quick session can last up to 24 hours in total."))
                }
                old.copy(endElapsed = old.endElapsed + minutes * 60_000L)
            }
            else -> {
                require(old == null) { "A Quick session already exists. Use Extend session." }
                require(ready && boot >= 0 && observed != null) { "Finish setup before starting a Quick session." }
                require(state.retryCount == 0 && state.overrideReason != OverrideReason.RECOVERY) {
                    "Finish connectivity recovery before starting a Quick session."
                }
                require(minutes != null && minutes in 1..MAX_QUICK_MINUTES) { "Choose 1 minute to 24 hours." }
                QuickSession("quick:${UUID.randomUUID()}", boot, elapsed, elapsed + minutes * 60_000L, now)
            }
        }
        val updated = temporary.copy(quick = next)
        val combined = plan(updated)
        val protect = combined.active.isNotEmpty()
        if (protect) require(combined.nextOff != null) { "These schedules have no shared ending time to protect." }
        val adopt = action == "start" && observed == true && (!state.owned || state.keepOn)
        val resume = action == "start" && paused
        val own = next?.end
        val effective = combined.nextOff.takeIf { protect }
        val token = listOf(action, old?.id, minutes, own?.epochSecond?.div(60), effective?.epochSecond?.div(60),
            paused, observed, adopt, combined.active.filter { it != next?.id }.sorted()).joinToString("|")
        val remaining = recurring.filter { it.id in combined.active }.joinToString(", ") { it.name }
        val preview = mapOf(
            "token" to token, "quickEnd" to own?.toEpochMilli(), "effectiveEnd" to effective?.toEpochMilli(),
            "adopt" to adopt, "resume" to resume, "alreadyOn" to (observed == true),
            "remaining" to remaining, "paused" to paused, "keepsManual" to (state.keepOn && observed == true),
            "durationLimit" to if (action == "extend") old?.maxExtensionMinutes else MAX_QUICK_MINUTES,
        )
        return TemporaryChange(updated, combined, "quick $action", "Quick session", own ?: old?.end, preview, protect, resume, adopt)
    }

    require(action in setOf("skip", "delay", "undo")) { "Choose a temporary schedule action." }
    val rule = recurring.firstOrNull { it.id == args["id"] }
        ?: throw IllegalArgumentException("This schedule is disabled or unavailable.")
    val date = (args["date"] as? String)?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
        ?: throw IllegalArgumentException("Choose an occurrence.")
    val occurrence = planner.occurrence(rule, date)?.takeIf { it.end > now }
        ?: throw IllegalArgumentException("This occurrence has ended or changed.")
    val existing = temporary.exceptions.firstOrNull { it.schedule == rule.id && it.date == date }
    if (action == "undo") {
        require(existing != null) { "This temporary change no longer exists." }
    } else {
        require(planner.nextOccurrence(rule, now)?.date == date) { "The upcoming occurrence changed. Open it again." }
    }
    val replacement = when (action) {
        "skip" -> OccurrenceException(rule.id, rule.revision, date, null)
        "delay" -> {
            val limit = occurrence.maxDelayMinutes
            if (minutes == null || minutes !in 1..limit) {
                val reason = if (limit == 0) "This session is too short to delay."
                    else "Choose a delay from 1 to $limit minutes."
                throw TemporaryDurationUnavailable(occurrence.wire() + mapOf(
                    "durationLimit" to limit, "validation" to reason))
            }
            OccurrenceException(rule.id, rule.revision, date, minutes)
        }
        else -> null
    }
    val updated = temporary.copy(exceptions = temporary.exceptions - listOfNotNull(existing).toSet() + listOfNotNull(replacement))
    val combined = plan(updated)
    val startsNow = action == "undo" && rule.id in combined.active && observed != true && !paused
    if (startsNow) require(ready && !busy && observed == false) { "Finish setup and wait for pending changes before restoring this occurrence." }
    val protect = startsNow || combined.active.isNotEmpty() && previous.nextOff != combined.nextOff
    if (protect) require(combined.nextOff != null) { "This change would leave no protected ending time." }
    val adjusted = replacement?.adjust(occurrence)
    val affectedEnd = adjusted ?: occurrence.end
    val other = planner.overlaps(rules, rule.id, occurrence.start, affectedEnd, updated.exceptions)
    val token = listOf(action, rule.id, rule.revision, date, occurrence.start, occurrence.end, existing?.delay,
        existing != null, minutes, startsNow, combined.nextOff, other).joinToString("|")
    val preview = occurrence.wire() + mapOf(
        "token" to token, "adjusted" to adjusted?.toEpochMilli(), "other" to other,
        "startsNow" to startsNow, "effectiveEnd" to combined.nextOff?.toEpochMilli(), "changesActiveEnd" to protect,
        "durationLimit" to occurrence.maxDelayMinutes, "delayMinutes" to replacement?.delay,
    )
    return TemporaryChange(updated, combined, "exception $action", rule.name, occurrence.start, preview, protect)
}
