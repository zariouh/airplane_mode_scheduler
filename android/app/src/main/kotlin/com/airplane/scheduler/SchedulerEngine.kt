package com.airplane.scheduler

import java.time.Duration
import java.time.Instant
import java.util.UUID

internal enum class Outcome { SUCCESS, PARTIAL, FAILED, UNSUPPORTED, SKIPPED }

internal data class Operation(
    val outcome: Outcome,
    val reason: String? = null,
    val observed: Boolean? = null,
    val pending: Boolean = false,
    val evidence: String? = null,
) {
    fun wire(): Map<String, Any?> = mapOf(
        "outcome" to outcome.name.lowercase(), "reason" to reason, "observed" to observed, "pending" to pending,
    )
}

internal fun verifyToggle(requested: Boolean, writeOk: Boolean, notifyOk: Boolean, observed: Boolean?): Operation =
    when {
        writeOk && notifyOk && observed == requested -> Operation(Outcome.SUCCESS, observed = observed)
        writeOk -> Operation(Outcome.PARTIAL, "Android did not confirm the setting and broadcast", observed)
        else -> Operation(Outcome.FAILED, "Android rejected the airplane-mode setting", observed)
    }

internal enum class OverrideReason { MANUAL_OFF, MANUAL_ON, ANDROID_OFF, UNCONFIRMED_OFF, RECOVERY }
internal enum class CommandPhase { RUNNING, STALLED, SETTLING, UNCERTAIN }
internal enum class CommandPurpose { SCHEDULE_START, RESTORE, MANUAL }
internal data class ModeCommand(
    val id: String,
    val target: Boolean,
    val startedAt: Instant,
    val phase: CommandPhase = CommandPhase.RUNNING,
    val purpose: CommandPurpose = CommandPurpose.RESTORE,
) {
    val waiting get() = phase == CommandPhase.RUNNING || phase == CommandPhase.STALLED
}

internal data class SessionState(
    val owned: Boolean = false,
    val pendingOn: Boolean = false,
    val observed: Boolean? = null,
    val manualUntil: Instant? = null,
    val retryCount: Int = 0,
    val retryAt: Instant? = null,
    val overrideReason: OverrideReason? = null,
    val command: ModeCommand? = null,
    val scheduledOffAt: Instant? = null,
    val keepOn: Boolean = false,
)

internal fun SchedulePlan.automationBoundary(): Instant? = if (active.isEmpty()) nextOn else nextOff

internal interface SchedulerPort {
    fun save(state: SessionState)
    fun observe(): Boolean?
    fun execute(command: ModeCommand): Operation
    fun awaiting(command: ModeCommand): Boolean = false
    fun armRestoration(at: Instant?): Boolean
    fun armRetry(at: Instant?): Boolean
    fun record(enable: Boolean, result: Operation)
    fun trace(message: String) {}
    fun now(): Instant? = null
    fun busy(): Boolean = false
}

/** A schedule can protect its OFF deadline even when it did not switch airplane mode on. */
internal class SchedulerEngine(private val port: SchedulerPort) {
    fun reconcile(
        previous: SessionState,
        plan: SchedulePlan,
        now: Instant,
        alarmsReady: Boolean,
        rebaseOverride: Boolean = false,
        resume: Boolean = false,
        scheduleEdited: Boolean = false,
        confirmedWindow: Boolean = false,
        observationOnly: Boolean = false,
        adoptObservedOn: Boolean = false,
        accessRestored: Boolean = false,
        delegated: Boolean = false,
    ): SessionState {
        val observed = port.observe()
        if (observationOnly) {
            val reading = previous.copy(observed = observed)
            val busy = port.busy()
            val current = if (busy) reading else applyUnexpectedOff(previous, reading, plan, now, confirmedWindow)
            // Publish the sample, but preserve the last known setting across an unknown
            // read or a command fence. A read-only wakeup never executes a transition.
            val durable = if (observed == null || previous.command != null || previous.pendingOn || busy) {
                current.copy(observed = previous.observed)
            } else current
            persist(previous, durable)
            return current
        }
        val boundary = plan.automationBoundary()
        val command = previous.command
        val settling = command?.phase == CommandPhase.SETTLING &&
            now >= command.startedAt && now < command.startedAt.plusSeconds(SETTLING_SECONDS)
        var state = previous.copy(observed = observed, command = command?.takeUnless {
            it.phase == CommandPhase.SETTLING && !settling
        })
        val existingPause = previous.manualUntil?.takeIf { it > now && boundary != null && !resume }
        state = state.copy(
            manualUntil = if (rebaseOverride && existingPause != null) boundary else existingPause,
            overrideReason = if (existingPause == null) null else previous.overrideReason ?: OverrideReason.MANUAL_OFF,
        )
        val scheduledOffDue = plan.active.isEmpty() && !scheduleEdited &&
            state.scheduledOffAt?.let { it <= now } == true
        if (command?.waiting == true && port.awaiting(command)) {
            if (state.owned && command.target && alarmsReady && plan.active.isNotEmpty()) {
                plan.nextOff?.let(port::armRestoration)
            } else if ((state.owned || scheduledOffDue) && state.retryAt?.let { it > now } != true) {
                // The original OFF alarm may have fired while ON is still
                // executing. Keep one wakeup if the process dies before the result.
                val wake = command.startedAt.plusSeconds(COMMAND_LIMIT_SECONDS + 1)
                if (wake > now) {
                    port.armRetry(wake)
                    state = state.copy(retryAt = wake)
                }
            }
            return state.also { persist(previous, it) }
        }
        if (port.busy()) {
            if ((scheduledOffDue || state.owned && (plan.active.isEmpty() || !alarmsReady)) &&
                state.retryAt?.let { it > now } != true
            ) {
                val wake = now.plusSeconds(COMMAND_LIMIT_SECONDS)
                port.armRetry(wake)
                state = state.copy(retryAt = wake)
            }
            return state.also { persist(previous, it) }
        }
        if (command?.waiting == true && command.orphanDeadline(now) != null) {
            // A child of a dead process may still be finishing. Do not
            // issue an opposite write until the command's bounded lifetime.
            port.armRetry(command.orphanDeadline(now))
            return state.also { persist(previous, it) }
        }
        if (command?.waiting == true) {
            port.trace("Completion lost across process recreation id=${command.id}")
            state = state.copy(command = command.copy(phase = CommandPhase.UNCERTAIN))
        }
        if (previous.owned && command?.phase == CommandPhase.SETTLING && !command.target) {
            if (settling) return state.also { persist(previous, it) }
            if (observed == false) {
                val scheduledOffAt = plan.nextOff?.takeIf { plan.active.isNotEmpty() && alarmsReady }
                return trackScheduledOff(
                    relinquish(state.copy(scheduledOffAt = scheduledOffAt), false),
                    plan, now, alarmsReady, scheduleEdited,
                )
            }
            if (observed == true && confirmedWindow && command.purpose == CommandPurpose.MANUAL &&
                state.overrideReason == OverrideReason.MANUAL_OFF && state.retryCount == 0) {
                // A confirmed manual OFF was reversed during its settlement window.
                port.armRetry(null)
                return state.copy(retryAt = null).also(port::save)
            }
            port.trace("OFF settlement did not confirm setting=$observed; restoration retained")
        }
        if (previous.pendingOn || previous.owned &&
            (command?.waiting == true || command?.phase == CommandPhase.UNCERTAIN)
        ) {
            // This includes old persisted pendingOn records. The command could have
            // changed services even when the setting still reads OFF.
            state = state.copy(owned = true, pendingOn = false)
            port.trace("Incomplete command id=${command?.id}; preserving restoration")
            if (state.retryCount == 0) {
                if (state.retryAt?.let { it > now } == true) return state.also { persist(previous, it) }
                return restore(pause(state, boundary, OverrideReason.RECOVERY), now)
            }
        }

        if (adoptObservedOn && observed == true && !state.owned && plan.active.isNotEmpty()) {
            val end = plan.nextOff
            if (alarmsReady && end != null && port.armRestoration(end)) {
                return state.copy(owned = true, keepOn = false, manualUntil = null,
                    overrideReason = null, scheduledOffAt = end).also(port::save)
            }
            port.record(true, Operation(Outcome.FAILED, "A restorable end alarm could not be registered", observed))
            return previous
        }
        if (!resume) state = applyUnexpectedOff(previous, state, plan, now, confirmedWindow)
        persist(previous, state)

        if (state.owned) {
            val end = plan.nextOff
            // A pause on an ambiguous OFF suppresses re-enabling, never restoration.
            if (state.retryCount == 0 && plan.active.isNotEmpty() && alarmsReady && end != null &&
                port.armRestoration(end)
            ) {
                return if (resume && observed == false) start(state, now, end) else state
            }
            // Manual recovery in Android settings remains possible even after revocation.
            if (delegated && observed == false && state.retryCount > 0 &&
                command?.purpose == CommandPurpose.RESTORE && command.phase == CommandPhase.UNCERTAIN) {
                val checking = command.copy(phase = CommandPhase.SETTLING, startedAt = now)
                return awaitOffConfirmation(state.copy(command = checking), now)
            }
            // One final OFF when a non-root service returns after the retry budget.
            // restore() persists the increment before dispatch. No new retry chain.
            val exhausted = RETRY_DELAYS.size + 1
            if (state.retryCount >= exhausted) {
                if (accessRestored && state.retryCount == exhausted && observed == true &&
                    plan.active.isEmpty() && !state.keepOn && !port.busy()) return restore(state, now)
                return state
            }
            if (!accessRestored && state.retryAt?.let { it > now } == true) {
                port.armRetry(state.retryAt)
                return state
            }
            val recovery = if (plan.active.isNotEmpty() && state.manualUntil == null) {
                pause(state, boundary, OverrideReason.RECOVERY)
            } else state
            return restore(recovery, now)
        }
        if (state.manualUntil != null || observed != false || plan.active.isEmpty() || !alarmsReady || settling && !resume) {
            state = trackScheduledOff(state, plan, now, alarmsReady, scheduleEdited)
            if (scheduledOffDue && state.scheduledOffAt != null) {
                val due = state.copy(scheduledOffAt = null)
                if (observed == false) {
                    return trackScheduledOff(relinquish(due, false), plan, now, alarmsReady)
                }
                return restore(due.copy(owned = true), now)
            }
            return state
        }
        if (plan.nextOff != null) {
            if (port.armRestoration(plan.nextOff)) return start(state, now, plan.nextOff)
            // The ordinary OFF alarm is still registered even if the watchdog failed.
            state = state.copy(scheduledOffAt = plan.nextOff, keepOn = false).also(port::save)
        }
        port.record(true, Operation(Outcome.FAILED, "A restorable end alarm could not be registered", observed))
        return state
    }

    private fun applyUnexpectedOff(
        previous: SessionState,
        state: SessionState,
        plan: SchedulePlan,
        now: Instant,
        confirmedWindow: Boolean,
    ): SessionState {
        val end = plan.nextOff ?: return state
        if (plan.active.isEmpty() || end <= now || state.observed != false ||
            state.manualUntil != null || state.pendingOn || state.command != null ||
            state.retryCount != 0 || state.retryAt != null
        ) return state
        if (!previous.owned && previous.observed != true) return state

        val confirmed = confirmedWindow && previous.owned
        port.trace("Observed Android OFF; confirmed interruption=$confirmed; ownership retained=${state.owned}")
        return pause(state, end, if (confirmed) OverrideReason.ANDROID_OFF else OverrideReason.UNCONFIRMED_OFF)
    }

    /** Update the deadline from a setting read without issuing ON or OFF. */
    fun trackScheduledOff(
        previous: SessionState,
        plan: SchedulePlan,
        now: Instant,
        alarmsReady: Boolean,
        scheduleEdited: Boolean = false,
    ): SessionState {
        if (previous.owned || previous.command?.waiting == true) return previous
        val keepOn = previous.keepOn && previous.observed != false
        val active = plan.active.isNotEmpty()
        val end = if (active) plan.nextOff else plan.nextSessionEnd
        val existing = previous.scheduledOffAt
        val deadline = when {
            keepOn -> null
            !active && !scheduleEdited && existing != null && existing <= now -> existing
            end != null && (existing != null || alarmsReady) -> end
            else -> null
        }
        val state = previous.copy(scheduledOffAt = deadline, keepOn = keepOn)
        persist(previous, state)
        if (deadline != existing) port.trace("Scheduled OFF deadline now=$deadline previous=$existing")
        if (deadline == null && existing != null) port.armRestoration(null)
        if (deadline == end && deadline != null && alarmsReady) port.armRestoration(deadline)
        return state
    }

    fun manual(
        state: SessionState,
        plan: SchedulePlan,
        now: Instant,
        enable: Boolean,
        takeOver: Boolean = false,
        recover: Boolean = false,
    ): Pair<SessionState, Operation> {
        val before = port.observe()
        val boundary = plan.automationBoundary()
        if (port.busy() || state.command?.orphanDeadline(now) != null) return state to Operation(
            Outcome.PARTIAL, "The previous command is still running. Wait for it to finish.", before, pending = true,
        )
        if (takeOver) {
            if ((!state.owned && state.scheduledOffAt == null) || before != true || state.pendingOn ||
                state.command?.let { it.phase != CommandPhase.SETTLING && now < it.startedAt.plusSeconds(10) } == true
            ) {
                return state to Operation(Outcome.SKIPPED, "Airplane mode is not ready to hand over", before)
            }
            val transferred = relinquish(state.copy(scheduledOffAt = null, keepOn = true), true)
            port.trace("User explicitly took ownership of ON")
            return transferred to Operation(Outcome.SUCCESS, "Airplane mode will stay on until you turn it off", true)
        }
        if (recover && state.owned) {
            val paused = pause(state.copy(retryCount = 0, retryAt = null), boundary, OverrideReason.MANUAL_OFF)
            var operation = Operation(Outcome.FAILED, "Connectivity restoration has not finished", before)
            val restored = restore(paused, now) { operation = it }
            return restored to operation
        }
        if (before == null) return state to Operation(Outcome.FAILED, "Could not read the starting setting")
        if (before == enable) {
            return state to Operation(Outcome.SKIPPED, "Airplane mode is already ${if (enable) "on" else "off"}", before)
        }
        val requested = pause(state.copy(observed = before), boundary, if (enable) OverrideReason.MANUAL_ON else OverrideReason.MANUAL_OFF)
        val (after, result) = switch(requested, enable, now, CommandPurpose.MANUAL)
        return if (result.outcome == Outcome.SUCCESS) {
            (if (!enable && after.owned) awaitOffConfirmation(after, now) else after) to result
        } else {
            after to result
        }
    }

    private fun start(state: SessionState, now: Instant, end: Instant): SessionState {
        val (after, result) = switch(
            state.copy(owned = true, pendingOn = true, scheduledOffAt = null, keepOn = false),
            true, now, CommandPurpose.SCHEDULE_START,
        )
        if (result.pending) return after
        val finished = after.copy(pendingOn = false)
        if (result.outcome == Outcome.SUCCESS) return finished.also(port::save)
        return restore(pause(finished, end, OverrideReason.RECOVERY), port.now() ?: now)
    }

    private fun restore(state: SessionState, now: Instant, result: (Operation) -> Unit = {}): SessionState {
        val retryAt = RETRY_DELAYS.getOrNull(state.retryCount)?.let(now::plus)
        val attempt = state.copy(pendingOn = false, retryCount = state.retryCount + 1, retryAt = retryAt)
        port.save(attempt)
        val retryArmed = retryAt != null && port.armRetry(retryAt)
        val (after, outcome) = switch(attempt, false, now, CommandPurpose.RESTORE)
        result(outcome)
        if (outcome.outcome == Outcome.SUCCESS) return awaitOffConfirmation(after, now)
        if (retryAt != null && !retryArmed) {
            port.record(false, Operation(Outcome.FAILED, "Connectivity recovery alarm could not be registered", outcome.observed))
        }
        return after
    }

    private fun awaitOffConfirmation(state: SessionState, now: Instant): SessionState {
        // Keep a durable wakeup for the second read even if the process dies.
        val confirmAt = (port.now() ?: now).plusSeconds(SETTLING_SECONDS)
        val confirming = state.copy(retryAt = confirmAt)
        port.save(confirming)
        port.armRetry(confirmAt)
        return confirming
    }

    fun complete(state: SessionState, id: String, result: Operation, plan: SchedulePlan, now: Instant): SessionState {
        val command = state.command
        if (command?.id != id || !command.waiting || result.pending) {
            port.trace("Ignored stale completion id=$id current=${command?.id}")
            return state
        }
        val wakingForOn = command.purpose == CommandPurpose.SCHEDULE_START && state.retryCount == 0 && state.retryAt != null
        val ready = state.copy(pendingOn = false, retryAt = if (wakingForOn) null else state.retryAt)
        val after = finish(ready, command, result, now)
        if (wakingForOn) port.armRetry(null)
        if (result.outcome == Outcome.SUCCESS) {
            return if (!command.target && after.owned) awaitOffConfirmation(after, now) else after
        }
        if (command.purpose == CommandPurpose.SCHEDULE_START) {
            // Only a terminal result or a lost process can trigger an ON rollback.
            return restore(pause(after, plan.automationBoundary(), OverrideReason.RECOVERY), now)
        }
        return after
    }

    private fun switch(
        state: SessionState, enable: Boolean, now: Instant, purpose: CommandPurpose,
    ): Pair<SessionState, Operation> {
        val command = ModeCommand(UUID.randomUUID().toString(), enable, now, purpose = purpose)
        val running = state.copy(command = command)
        port.save(running)
        port.trace("Command id=${command.id} requested=$enable before=${state.observed} owned=${state.owned}")
        val result = port.execute(command)
        return (if (result.pending) running else finish(running, command, result, now)) to result
    }

    private fun finish(state: SessionState, command: ModeCommand, result: Operation, now: Instant): SessionState {
        val phase = if (result.outcome == Outcome.SUCCESS) CommandPhase.SETTLING else CommandPhase.UNCERTAIN
        val after = state.copy(observed = result.observed, command = command.copy(
            startedAt = port.now() ?: now, phase = phase,
        ))
        port.save(after)
        port.trace("Consumed completion id=${command.id} outcome=${result.outcome} after=${result.observed} purpose=${command.purpose} target=${command.target} ${result.evidence.orEmpty()}")
        port.record(command.target, result)
        return after
    }

    private fun relinquish(state: SessionState, observed: Boolean): SessionState {
        val finished = state.copy(owned = false, pendingOn = false, observed = observed, retryCount = 0, retryAt = null)
        // Publish the outcome before disarming recovery, so a persistence failure leaves a wakeup.
        port.save(finished)
        if (finished.scheduledOffAt == null) port.armRestoration(null)
        port.armRetry(null)
        port.trace("Ownership released after confirmed command or explicit handover")
        return finished
    }

    private fun pause(state: SessionState, until: Instant?, reason: OverrideReason) =
        state.copy(manualUntil = until, overrideReason = reason.takeIf { until != null })

    private fun persist(before: SessionState, after: SessionState) {
        if (before != after) port.save(after)
    }

    private fun ModeCommand.orphanDeadline(now: Instant): Instant? =
        startedAt.plusSeconds(COMMAND_LIMIT_SECONDS).takeIf { waiting && now >= startedAt && now < it }

    internal companion object {
        const val SETTLING_SECONDS = 3L
        const val COMMAND_LIMIT_SECONDS = 45L
        val RETRY_DELAYS = listOf(Duration.ofMinutes(1), Duration.ofMinutes(5), Duration.ofMinutes(15))
    }
}
