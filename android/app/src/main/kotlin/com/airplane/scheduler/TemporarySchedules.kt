package com.airplane.scheduler

import android.content.SharedPreferences
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import kotlin.math.abs
import org.json.JSONArray
import org.json.JSONObject

internal const val MAX_QUICK_MINUTES = 24 * 60

internal data class QuickSession(
    val id: String,
    val boot: Int,
    val startElapsed: Long,
    val endElapsed: Long,
    val startWall: Instant,
) {
    val end: Instant get() = startWall.plusMillis(endElapsed - startElapsed)
    val maxExtensionMinutes get() = MAX_QUICK_MINUTES - ((endElapsed - startElapsed) / 60_000L).toInt()

    fun active(bootCount: Int, elapsed: Long) = boot == bootCount && bootCount >= 0 &&
        elapsed >= startElapsed && elapsed < endElapsed

    fun projected(now: Instant, elapsed: Long): QuickSession {
        val wall = now.minusMillis(elapsed - startElapsed)
        return if (abs(wall.toEpochMilli() - startWall.toEpochMilli()) > 1000 ||
            end <= now && elapsed < endElapsed) copy(startWall = wall) else this
    }

    fun rule(zone: ZoneId) = ScheduleRule(id, "Quick session", LocalTime.MIDNIGHT, LocalTime.MIDNIGHT, emptySet(),
        "$id:$endElapsed:${end.toEpochMilli()}",
        ScheduleOccurrence(startWall.atZone(zone).toLocalDate(), startWall, end), elapsedOff = endElapsed)
}

internal data class OccurrenceException(
    val schedule: String,
    val revision: String,
    val date: LocalDate,
    val delay: Int?,
) {
    fun adjust(occurrence: ScheduleOccurrence): Instant? =
        delay?.takeIf { it in 1..occurrence.maxDelayMinutes }?.let { occurrence.start.plusSeconds(it * 60L) }

    fun wire(occurrence: ScheduleOccurrence) = occurrence.wire() +
        mapOf("adjusted" to adjust(occurrence)?.toEpochMilli(), "skip" to (delay == null))
}

internal data class TemporarySchedules(
    val quick: QuickSession? = null,
    val exceptions: List<OccurrenceException> = emptyList(),
) {
    fun plan(planner: SchedulePlanner, rules: List<ScheduleRule>, now: Instant, zone: ZoneId): SchedulePlan =
        planner.plan(rules + listOfNotNull(quick?.rule(zone)), now, exceptions)

    fun valid(rules: List<ScheduleRule>, planner: SchedulePlanner, now: Instant, boot: Int, elapsed: Long) =
        copy(
            quick = quick?.takeIf { it.active(boot, elapsed) }?.projected(now, elapsed),
            exceptions = exceptions.filter { exception ->
                val rule = rules.firstOrNull { it.id == exception.schedule && it.revision == exception.revision }
                val occurrence = rule?.let { planner.occurrence(it, exception.date) }
                occurrence != null && occurrence.end > now &&
                    (exception.delay == null || exception.adjust(occurrence) != null)
            },
        )

    fun write(edit: SharedPreferences.Editor) {
        if (quick == null && exceptions.isEmpty()) {
            edit.remove(KEY)
            return
        }
        val window = quick?.let {
            JSONObject().put("id", it.id).put("boot", it.boot).put("startElapsed", it.startElapsed)
                .put("endElapsed", it.endElapsed).put("startWall", it.startWall.toEpochMilli())
        }
        val changes = JSONArray(exceptions.map {
            JSONObject().put("schedule", it.schedule).put("revision", it.revision)
                .put("date", it.date.toString()).put("delay", it.delay)
        })
        edit.putString(KEY, JSONObject().put("quick", window).put("exceptions", changes).toString())
    }

    companion object {
        private const val KEY = "temporarySchedules"

        fun read(prefs: SharedPreferences): TemporarySchedules {
            val raw = prefs.getString(KEY, null) ?: return TemporarySchedules()
            val json = JSONObject(raw)
            val quick = json.optJSONObject("quick")?.let {
                QuickSession(it.getString("id"), it.getInt("boot"), it.getLong("startElapsed"),
                    it.getLong("endElapsed"), Instant.ofEpochMilli(it.getLong("startWall")))
            }
            val changes = json.getJSONArray("exceptions")
            return TemporarySchedules(quick, (0 until changes.length()).map { index ->
                val item = changes.getJSONObject(index)
                OccurrenceException(item.getString("schedule"), item.getString("revision"), LocalDate.parse(item.getString("date")),
                    if (item.isNull("delay")) null else item.getInt("delay"))
            })
        }
    }
}
