package com.airplane.scheduler

/** Resolve each side independently from the effective, exception-adjusted starts. */
internal data class WifiPair(val start: String = "system", val end: String = "system") {
    companion object {
        fun choice(value: Any?): String {
            require(value is String && value in setOf("system", "on", "off")) { "Invalid Wi-Fi choice" }
            return value
        }

        fun initiating(plan: SchedulePlan, rows: List<Map<String, Any?>>): WifiPair {
            fun resolve(key: String) = plan.initiators.map { id ->
                // A standalone Quick session has no database row.
                rows.singleOrNull { it["id"] == id }?.let { choice(it[key]) } ?: "system"
            }.distinct().singleOrNull() ?: "system"
            return WifiPair(resolve("wifiStart"), resolve("wifiEnd"))
        }
    }

    fun change(ending: Boolean, current: Boolean) = target(ending)?.takeIf { it != current }

    fun target(ending: Boolean): Boolean? = when (if (ending) end else start) {
        "on" -> true
        "off" -> false
        else -> null
    }
}

/** Frozen at the first confirmed scheduled ON. Never derive it again on a refresh. */
internal data class WifiSession(val id: String, val pair: WifiPair, val deadline: Long) {
    enum class Result { KEEP, ABANDON, FINISH }

    fun reconcile(window: ObservationWindow?, state: SessionState, plan: SchedulePlan, now: Long): Result {
        if (state.keepOn || state.overrideReason == OverrideReason.MANUAL_ON) return Result.ABANDON
        if (window != null) return if (window.id == id && window.eligible) Result.KEEP else Result.ABANDON
        // Removal before the deadline (delete/disable), another session, or stale boot recovery.
        if (plan.active.isNotEmpty() || now < deadline || now - deadline > 120_000) return Result.ABANDON
        // OFF recovery and command settlement always take precedence, including after a reboot.
        // trackScheduledOff may already protect the next occurrence after release.
        val outstanding = state.scheduledOffAt?.toEpochMilli()?.let { it <= now } == true
        if (state.owned || outstanding || state.pendingOn || state.retryCount != 0 ||
            state.command != null || state.observed != false) return Result.KEEP
        return Result.FINISH
    }
}
