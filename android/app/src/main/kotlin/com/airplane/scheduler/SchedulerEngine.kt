package com.airplane.scheduler

import java.time.Duration
import java.time.Instant

internal enum class Outcome { SUCCESS, PARTIAL, FAILED, UNSUPPORTED, SKIPPED }

internal data class Operation(
    val outcome: Outcome,
    val reason: String? = null,
    val observed: Boolean? = null,
) {
    fun wire(): Map<String, Any?> = mapOf("outcome" to outcome.name.lowercase(), "reason" to reason, "observed" to observed)
}

internal fun verifyToggle(requested: Boolean, writeOk: Boolean, notifyOk: Boolean, observed: Boolean?): Operation =
    when {
        writeOk && notifyOk && observed == requested -> Operation(Outcome.SUCCESS, observed = observed)
        writeOk -> Operation(Outcome.PARTIAL, "Android did not confirm the complete airplane-mode change", observed)
        else -> Operation(Outcome.FAILED, "Android rejected the airplane-mode setting", observed)
    }

internal data class SessionState(
    val owned: Boolean = false,
    val pendingOn: Boolean = false,
    val observed: Boolean? = null,
    val manualUntil: Instant? = null,
    val retryCount: Int = 0,
    val retryAt: Instant? = null,
)

internal interface SchedulerPort {
    fun save(state: SessionState)
    fun observe(): Boolean?
    fun toggle(enable: Boolean): Operation
    fun armRestoration(at: Instant?): Boolean
    fun armRetry(at: Instant?): Boolean
    fun record(enable: Boolean, result: Operation)
}

/** All calls are serialized by the Android runtime. Persist ownership before the root side effect. */
internal class SchedulerEngine(private val port: SchedulerPort) {
    fun reconcile(
        previous: SessionState,
        plan: SchedulePlan,
        now: Instant,
        alarmsReady: Boolean,
        manualOverrideUntil: Instant? = null,
    ): SessionState {
        val observed = port.observe()
        var state = previous
        if (observed != null) {
            if (state.pendingOn) {
                state = state.copy(owned = observed, pendingOn = false, observed = observed)
            } else if (state.observed != null && state.observed != observed) {
                // A toggle outside this worker supersedes its ownership.
                state = SessionState(observed = observed, manualUntil = manualOverrideUntil ?: plan.nextBoundary)
            } else {
                state = state.copy(observed = observed)
            }
        }
        val overridden = state.manualUntil?.let { it > now } == true
        if (!overridden) state = state.copy(manualUntil = null)
        port.save(state)

        val wantsOn = plan.active.isNotEmpty() && !overridden
        if (!state.owned && (overridden || observed != false || !wantsOn || !alarmsReady)) {
            port.armRestoration(null)
            port.armRetry(null)
            return state
        }
        // Restoration is registered before ON and revalidated while we own the state.
        if (wantsOn && alarmsReady && state.retryCount == 0 && plan.nextOff != null &&
            port.armRestoration(plan.nextOff)
        ) {
            if (state.owned || observed != false) return state
            val pending = state.copy(owned = true, pendingOn = true)
            port.save(pending)
            val result = port.toggle(true)
            port.record(true, result)
            if (result.outcome == Outcome.SUCCESS) {
                return pending.copy(observed = true, pendingOn = false).also(port::save)
            }
            // A partial command may already have enabled airplane mode.
            if (result.observed != false) {
                return restore(pending.copy(pendingOn = false, observed = result.observed), now)
            }
            port.armRestoration(null)
            return state.copy(observed = false).also(port::save)
        }

        if (state.owned) {
            if (state.retryCount >= RETRY_DELAYS.size + 1) return state
            if (state.retryAt?.let { it > now } == true) {
                port.armRetry(state.retryAt)
                return state
            }
            return restore(state, now)
        }
        port.armRestoration(null)
        port.record(true, Operation(Outcome.FAILED, "A restorable end alarm could not be registered", observed))
        return state
    }

    private fun restore(state: SessionState, now: Instant): SessionState {
        // Keep a retry available even if Android kills this process while the
        // restoration command is running. The durable counter bounds attempts.
        val retryAt = RETRY_DELAYS.getOrNull(state.retryCount)?.let(now::plus)
        val attempt = state.copy(pendingOn = false, retryCount = state.retryCount + 1, retryAt = retryAt)
        val retryArmed = retryAt != null && port.armRetry(retryAt)
        port.save(attempt)
        val outcome = port.toggle(false)
        port.record(false, outcome)
        if (outcome.outcome == Outcome.SUCCESS || outcome.observed == false) {
            port.armRestoration(null)
            port.armRetry(null)
            return state.copy(owned = false, pendingOn = false, observed = false, retryCount = 0, retryAt = null)
                .also(port::save)
        }
        if (retryAt != null && !retryArmed) {
            port.record(false, Operation(Outcome.FAILED, "Connectivity recovery alarm could not be registered", outcome.observed))
        }
        return attempt.copy(owned = true, observed = outcome.observed ?: state.observed).also(port::save)
    }

    private companion object {
        val RETRY_DELAYS = listOf(Duration.ofMinutes(1), Duration.ofMinutes(5), Duration.ofMinutes(15))
    }
}
