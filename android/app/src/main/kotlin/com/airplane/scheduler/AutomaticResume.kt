package com.airplane.scheduler

import android.app.KeyguardManager
import android.content.Context
import android.os.PowerManager
import java.time.Instant
import java.util.UUID
import org.json.JSONObject

internal const val RESUME_MINUTE = 60_000L
internal const val MINIMUM_REMAINING = 5 * RESUME_MINUTE

internal enum class ResumePolicy {
    MANUAL, TIMED, SMART;

    val wire get() = name.lowercase()

    companion object {
        fun read(value: String?) = entries.firstOrNull { it.wire == value } ?: MANUAL
        val delays = setOf(5, 10, 15, 30, 60)
    }
}

internal enum class SmartFollowUp(val wire: String) {
    STANDARD("standard"), ANDROID_MANAGED("android_managed");

    companion object {
        fun read(value: String?) = entries.firstOrNull { it.wire == value } ?: STANDARD
    }
}

internal enum class ResumeTrigger { ALARM, OBSERVATION, IDLE_JOB, OPPORTUNITY }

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
    val opportunityUsed: Boolean = false,
    val fallback: String? = null,
) {
    val managed get() = followUp == SmartFollowUp.ANDROID_MANAGED && fallback == null
    private val waiting get() = managed && evaluations > 0
    val alarmAt get() = next.takeUnless { waiting }
    fun canUseOpportunity(elapsed: Long) =
        waiting && elapsed >= earliest && !opportunityUsed && evaluations < 3

    fun due(elapsed: Long, periodicObservation: Boolean): Boolean =
        !waiting && (next?.let { elapsed >= it }
            ?: (periodicObservation && policy == ResumePolicy.SMART && evaluations == 3))

    fun evaluated(elapsed: Long, trigger: ResumeTrigger = ResumeTrigger.ALARM): ResumeRequest {
        if (evaluations >= 3) return this
        val count = evaluations + 1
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
            opportunityUsed = opportunityUsed || trigger == ResumeTrigger.OPPORTUNITY,
        )
    }

    fun standard(reason: String? = null) = copy(
        followUp = if (reason == null) SmartFollowUp.STANDARD else followUp,
        deferredGeneration = null, deferredRegistered = false, fallback = reason,
    )

    fun encode() = JSONObject().put("policy", policy.wire).put("pause", pause).put("boot", boot)
        .put("detected", detectedElapsed).put("earliest", earliest).put("next", next)
        .put("evaluations", evaluations).put("followUp", followUp.wire)
        .put("job", deferredGeneration).put("jobRegistered", deferredRegistered)
        .put("jobFinished", deferredFinished).put("opportunityUsed", opportunityUsed).put("fallback", fallback)

    companion object {
        fun create(policy: ResumePolicy, pause: String, boot: Int, elapsed: Long, minutes: Int,
            followUp: SmartFollowUp = SmartFollowUp.STANDARD): ResumeRequest? {
            if (policy == ResumePolicy.MANUAL || boot < 0 || minutes !in ResumePolicy.delays) return null
            val earliest = elapsed + minutes * RESUME_MINUTE
            return ResumeRequest(policy, pause, boot, elapsed, earliest, earliest,
                followUp = if (policy == ResumePolicy.SMART) followUp else SmartFollowUp.STANDARD)
        }

        fun read(json: JSONObject): ResumeRequest? {
            val policy = ResumePolicy.read(json.optString("policy"))
            if (policy == ResumePolicy.MANUAL) return null
            val evaluations = json.getInt("evaluations")
            if (evaluations !in 0..3) return null
            return ResumeRequest(policy, json.getString("pause"), json.getInt("boot"),
                json.getLong("detected"), json.getLong("earliest"),
                if (json.isNull("next")) null else json.getLong("next"), evaluations,
                SmartFollowUp.read(json.optString("followUp")), json.optString("job").ifEmpty { null },
                json.optBoolean("jobRegistered"), json.optBoolean("jobFinished"), json.optBoolean("opportunityUsed"),
                json.optString("fallback").ifEmpty { null })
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
