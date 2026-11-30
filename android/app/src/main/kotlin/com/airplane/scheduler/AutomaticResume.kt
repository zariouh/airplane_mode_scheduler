package com.airplane.scheduler

import android.app.KeyguardManager
import android.content.Context
import android.os.PowerManager
import java.time.Instant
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

internal data class ResumeRequest(
    val policy: ResumePolicy,
    val pause: String,
    val boot: Int,
    val detectedElapsed: Long,
    val earliest: Long,
    val next: Long?,
    val evaluations: Int = 0,
) {
    fun due(elapsed: Long, periodicObservation: Boolean): Boolean =
        next?.let { elapsed >= it } ?: (periodicObservation && policy == ResumePolicy.SMART && evaluations == 3)

    fun evaluated(elapsed: Long): ResumeRequest {
        if (evaluations >= 3) return this
        val count = evaluations + 1
        val delay = when (count) {
            1 -> 15 * RESUME_MINUTE
            2 -> 30 * RESUME_MINUTE
            else -> null
        }
        return copy(evaluations = count, next = delay?.plus(elapsed))
    }

    fun encode() = JSONObject().put("policy", policy.wire).put("pause", pause).put("boot", boot)
        .put("detected", detectedElapsed).put("earliest", earliest).put("next", next)
        .put("evaluations", evaluations)

    companion object {
        fun create(policy: ResumePolicy, pause: String, boot: Int, elapsed: Long, minutes: Int): ResumeRequest? {
            if (policy == ResumePolicy.MANUAL || boot < 0 || minutes !in ResumePolicy.delays) return null
            val earliest = elapsed + minutes * RESUME_MINUTE
            return ResumeRequest(policy, pause, boot, elapsed, earliest, earliest)
        }

        fun read(json: JSONObject): ResumeRequest? {
            val policy = ResumePolicy.read(json.optString("policy"))
            if (policy == ResumePolicy.MANUAL) return null
            val evaluations = json.getInt("evaluations")
            if (evaluations !in 0..3) return null
            return ResumeRequest(policy, json.getString("pause"), json.getInt("boot"),
                json.getLong("detected"), json.getLong("earliest"),
                if (json.isNull("next")) null else json.getLong("next"), evaluations)
        }
    }
}

internal fun ResumePolicy.permits(interactive: Boolean?, keyguard: Boolean?) =
    this == ResumePolicy.TIMED || this == ResumePolicy.SMART && interactive == false && keyguard == true

/** API 20 and API 16 respectively. Both are available on all supported Android versions (24+). */
internal fun ResumePolicy.permitsNow(context: Context): Boolean {
    if (this != ResumePolicy.SMART) return permits(null, null)
    return runCatching {
        permits(context.getSystemService(PowerManager::class.java)?.isInteractive,
            context.getSystemService(KeyguardManager::class.java)?.isKeyguardLocked)
    }.getOrDefault(false)
}

internal fun hasResumeTime(end: Instant?, now: Instant) =
    end != null && end.toEpochMilli() - now.toEpochMilli() >= MINIMUM_REMAINING
