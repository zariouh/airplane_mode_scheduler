package com.airplane.scheduler

import android.app.KeyguardManager
import android.content.Context
import android.os.PowerManager
import java.time.Instant
import java.util.UUID
import org.json.JSONObject

internal const val RESUME_MINUTE = 60_000L
internal const val MINIMUM_REMAINING = 5 * RESUME_MINUTE
internal const val MAX_LIVE_OPPORTUNITIES = 3
internal const val KEYGUARD_SETTLE_MS = 1_000L
internal const val LIVE_CHECK_VALID_MS = 3_000L

internal enum class ResumePolicy {
    MANUAL, TIMED, SMART;

    fun accepts(minutes: Int) = minutes in delays || (this == SMART && minutes == 0)

    val wire get() = name.lowercase()

    companion object {
        fun read(value: String?) = entries.firstOrNull { it.wire == value } ?: MANUAL
        val delays = setOf(5, 10, 15, 30, 60)
    }
}

internal enum class SmartFollowUp(val wire: String) {
    STANDARD("standard"), ANDROID_MANAGED("android_managed"), ON_DEMAND("on_demand");

    companion object {
        fun read(value: String?) = entries.firstOrNull { it.wire == value } ?: STANDARD
    }
}

internal enum class ResumeTrigger { ALARM, OBSERVATION, IDLE_JOB, OPPORTUNITY, SETTLING }

internal data class LiveResumeTicket(val session: String, val pause: String, val boot: Int, val generation: Long)

internal data class ScreenOffOpportunity(val ticket: LiveResumeTicket, val cycle: Long, val delivered: Long,
    val separate: Boolean = false) {
    fun isCurrent(currentCycle: Long, elapsed: Long) =
        cycle == currentCycle && elapsed - delivered in 0..LIVE_CHECK_VALID_MS
}

internal data class ResumeRequest(
    val policy: ResumePolicy,
    val pause: String,
    val boot: Int,
    val detectedElapsed: Long,
    val earliest: Long,
    val next: Long?,
    val evaluations: Int = 0,
    val followUp: SmartFollowUp = SmartFollowUp.STANDARD,
    val deferredGeneration: String? = null,
    val deferredRegistered: Boolean = false,
    val deferredFinished: Boolean = false,
    val liveOpportunities: Int = 0,
    val settlingChecks: Int = 0,
    val fallback: String? = null,
    val observerUntil: Long? = null,
    val observerState: String? = null,
    val lastObserverEvent: Long = -1,
) {
    // Project the effective session's wall cutoff onto this boot exactly once per pause.
    // Keep an existing grant (including a 1.15.0 grant) immutable on reconciliation.
    fun withObservationWindow(window: ObservationWindow, wallNow: Long): ResumeRequest {
        if (followUp != SmartFollowUp.ON_DEMAND || observerUntil != null || observerState != null) return this
        val start = window.sessionStart
        if (start < 0 || wallNow < start || window.end <= wallNow || detectedElapsed < 0)
            return copy(observerState = "invalid session window")
        val duration = window.end - start
        // Round the reserve up to a millisecond, never extending a fractional cutoff.
        val reserve = ((duration - 1) / 5 + 1).coerceIn(MINIMUM_REMAINING, 60 * RESUME_MINUTE)
        val remaining = window.end - reserve - wallNow
        if (remaining <= 0 || remaining > Long.MAX_VALUE - detectedElapsed)
            return copy(observerState = "lease expired")
        val until = detectedElapsed + remaining
        return if (earliest < until) copy(observerUntil = until)
        else copy(observerState = "minimum wait reaches cutoff")
    }

    val managed get() = followUp != SmartFollowUp.STANDARD && fallback == null
    private val waiting get() = managed && evaluations > 0
    val immediate get() = policy == ResumePolicy.SMART && earliest == detectedElapsed
    val initialImmediate get() = immediate && evaluations == 0
    val alarmAt get() = next.takeUnless { waiting || initialImmediate }
    fun liveTicket(session: String) = LiveResumeTicket(session, pause, boot, detectedElapsed)
    fun canCheckLive(elapsed: Long, separate: Boolean = false) = elapsed >= earliest &&
        if (separate) managed && followUp == SmartFollowUp.ON_DEMAND &&
            observerUntil?.let { elapsed < it } == true else waiting

    fun canUseOpportunity(elapsed: Long, separate: Boolean = false) =
        canCheckLive(elapsed, separate) && liveOpportunities < MAX_LIVE_OPPORTUNITIES

    fun acceptsObserverEvent(event: Long, now: Long) =
        canUseOpportunity(now, separate = true) && event >= earliest && event > lastObserverEvent &&
            now - event in 0..LIVE_CHECK_VALID_MS

    fun due(elapsed: Long, opportunisticObservation: Boolean): Boolean =
        !waiting && (next?.let { elapsed >= it }
            ?: (opportunisticObservation && policy == ResumePolicy.SMART && evaluations == 3))

    fun evaluated(elapsed: Long, trigger: ResumeTrigger = ResumeTrigger.ALARM,
        separateEvent: Long? = null): ResumeRequest {
        val separate = separateEvent != null

        if (trigger == ResumeTrigger.OPPORTUNITY) return if (canUseOpportunity(elapsed, separate))
            copy(liveOpportunities = liveOpportunities + 1, lastObserverEvent = separateEvent ?: lastObserverEvent) else this
        if (trigger == ResumeTrigger.SETTLING) return if (canCheckLive(elapsed, separate) && settlingChecks < liveOpportunities)
            copy(settlingChecks = settlingChecks + 1) else this
        if (trigger == ResumeTrigger.IDLE_JOB && (deferredFinished || deferredGeneration == null)) return this
        // An upgraded request can already have three legacy evaluations. Its outstanding
        // idle job still has its own ticket and must be marked as consumed on delivery.
        if (evaluations >= 3 && trigger != ResumeTrigger.IDLE_JOB) return this
        val count = (evaluations + 1).coerceAtMost(3)
        val delay = when (count) {
            1 -> 15 * RESUME_MINUTE
            2 -> 30 * RESUME_MINUTE
            else -> null
        }
        return copy(
            evaluations = count, next = delay?.plus(elapsed),
            deferredGeneration = when {
                !managed || trigger == ResumeTrigger.IDLE_JOB -> null
                count == 1 -> UUID.randomUUID().toString()
                else -> deferredGeneration
            },
            deferredRegistered = deferredRegistered && trigger != ResumeTrigger.IDLE_JOB,
            deferredFinished = deferredFinished || trigger == ResumeTrigger.IDLE_JOB,
        )
    }

    // Keep the original pause, minimum, alarm and idle generation. A change of
    // detection cannot mint a second observer grant for the same interruption.
    fun withoutObserver() = if (followUp != SmartFollowUp.ON_DEMAND) this else
        copy(followUp = SmartFollowUp.ANDROID_MANAGED, observerUntil = null, observerState = null)

    fun standard(reason: String? = null) = copy(
        followUp = if (reason == null) SmartFollowUp.STANDARD else followUp,
        deferredGeneration = null, deferredRegistered = false, fallback = reason,
        observerUntil = null, observerState = null,
    )

    fun encode() = JSONObject().put("policy", policy.wire).put("pause", pause).put("boot", boot)
        .put("detected", detectedElapsed).put("earliest", earliest).put("next", next)
        .put("evaluations", evaluations).put("followUp", followUp.wire)
        .put("job", deferredGeneration).put("jobRegistered", deferredRegistered)
        .put("jobFinished", deferredFinished).put("liveOpportunities", liveOpportunities)
        .put("settlingChecks", settlingChecks).put("fallback", fallback)
        .put("observerUntil", observerUntil).put("observerState", observerState)
        .put("lastObserverEvent", lastObserverEvent)

    companion object {
        fun create(policy: ResumePolicy, pause: String, boot: Int, elapsed: Long, minutes: Int,
            followUp: SmartFollowUp = SmartFollowUp.STANDARD): ResumeRequest? {
            if (policy == ResumePolicy.MANUAL || boot < 0 || !policy.accepts(minutes)) return null
            val earliest = elapsed + minutes * RESUME_MINUTE
            return ResumeRequest(policy, pause, boot, elapsed, earliest, earliest,
                followUp = if (policy == ResumePolicy.SMART) followUp else SmartFollowUp.STANDARD)
        }

        fun read(json: JSONObject): ResumeRequest? {
            val policy = ResumePolicy.read(json.optString("policy"))
            if (policy == ResumePolicy.MANUAL) return null
            val evaluations = json.getInt("evaluations")
            if (evaluations !in 0..3) return null
            val live = json.optInt("liveOpportunities", if (json.optBoolean("opportunityUsed")) 1 else 0)
                .coerceIn(0, MAX_LIVE_OPPORTUNITIES)
            return ResumeRequest(policy, json.getString("pause"), json.getInt("boot"),
                json.getLong("detected"), json.getLong("earliest"),
                if (json.isNull("next")) null else json.getLong("next"), evaluations,
                SmartFollowUp.read(json.optString("followUp")), json.optString("job").ifEmpty { null },
                json.optBoolean("jobRegistered"), json.optBoolean("jobFinished"), live,
                json.optInt("settlingChecks").coerceIn(0, live),
                json.optString("fallback").ifEmpty { null },
                json.optLong("observerUntil", -1).takeIf { it >= 0 },
                json.optString("observerState").ifEmpty { null }, json.optLong("lastObserverEvent", -1))
        }
    }
}

internal fun ResumePolicy.permits(interactive: Boolean?, keyguard: Boolean?) =
    this == ResumePolicy.TIMED || this == ResumePolicy.SMART && interactive == false && keyguard == true

/** API 20 and API 16 respectively. Both are available on all supported Android versions (24+). */
internal fun ResumePolicy.permitsNow(context: Context): Boolean {
    if (this != ResumePolicy.SMART) return permits(null, null)
    return PhoneRest.read(context).rejection == null
}

internal data class PhoneRest(val interactive: Boolean?, val keyguard: Boolean?, val doze: Boolean?) {
    val keyguardMayBeSettling get() = interactive == false && keyguard == false

    val rejection get() = when {
        interactive == true -> "phone interactive"
        keyguard == false -> "keyguard not engaged"
        interactive == null || keyguard == null -> "phone lock state unknown"
        else -> null
    }

    companion object {
        fun read(context: Context): PhoneRest {
            val power = context.getSystemService(PowerManager::class.java)
            return PhoneRest(runCatching { power?.isInteractive }.getOrNull(),
                runCatching { context.getSystemService(KeyguardManager::class.java)?.isKeyguardLocked }.getOrNull(),
                runCatching { power?.isDeviceIdleMode }.getOrNull())
        }
    }
}

internal fun hasResumeTime(end: Instant?, now: Instant) =
    end != null && end.toEpochMilli() - now.toEpochMilli() >= MINIMUM_REMAINING
