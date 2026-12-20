package com.airplane.scheduler

import android.content.Context
import android.os.SystemClock
import android.os.PowerManager
import android.provider.Settings
import com.topjohnwu.superuser.CallbackList
import com.topjohnwu.superuser.Shell
import java.io.File
import java.util.concurrent.Executor
import java.util.concurrent.Executors

internal enum class RootAccess { UNAVAILABLE, AVAILABLE, AUTHORIZED, DENIED }
internal enum class RootControl { AUTHORIZE, PROBE }

internal class AirplaneModeManager(private val context: Context) {
    private val preferences = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
    private val rootWorker = Executors.newSingleThreadExecutor()
    // Only the scheduler worker accesses these slots. A completion retains its
    // slot until that worker consumes it, including after the soft deadline.
    private class CommandRun(val id: String) {
        @Volatile var shell: Shell? = null
        @Volatile var expired = false
        @Volatile var finished = false
        @Volatile var dispatchStarted = false
    }
    private var active: CommandRun? = null
    private var controlRunning = false
    private var transportShell: Shell? = null
    private var transport: Transport? = null

    init {
        Shell.setDefaultBuilder(Shell.Builder.create().setTimeout(8))
    }

    fun busy() = active != null || controlRunning
    fun awaiting(id: String) = active?.id == id
    fun checkingRoot() = controlRunning

    fun definitelyUnwritten(id: String) = active?.let {
        it.id == id && it.finished && !it.dispatchStarted
    } == true

    fun consume(id: String): Boolean {
        if (!awaiting(id)) return false
        active = null
        return true
    }

    fun expire(id: String): Boolean {
        val run = active?.takeIf { it.id == id && !it.finished } ?: return false
        run.expired = true
        // Each child is already bounded. Close the shell off the scheduler
        // worker to unblock libsu if its job completion is stuck. The slot is
        // still fenced until the original worker actually returns.
        run.shell?.let { shell ->
            Thread({ runCatching { shell.close() } }, "scheduler-shell-close").start()
        }
        return true
    }

    fun finishControl() { controlRunning = false }

    val reads = java.util.concurrent.atomic.AtomicLong()
    val jobs = java.util.concurrent.atomic.AtomicLong()

    fun observe(): Boolean? = runCatching {
        reads.incrementAndGet()
        Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON) == 1
    }.getOrNull()

    val method get() = Switching.selected(preferences)
    fun authorizedBefore() = method.authorized(context, preferences)
    fun available() = if (method == Switching.ROOT) authorizedBefore() else method.status(context) == "ready"

    fun switchingCapability(): String =
        if (method != Switching.ROOT) (if (available()) "supported" else "unknown")
        else if (authorizedBefore()) preferences.getString("switchingCapability", "unknown") ?: "unknown" else "unknown"

    fun access(): RootAccess {
        if (method != Switching.ROOT) return if (available()) RootAccess.AUTHORIZED else RootAccess.UNAVAILABLE
        if (authorizedBefore()) return RootAccess.AUTHORIZED
        if (preferences.getBoolean("rootDenied", false)) return RootAccess.DENIED
        val available = System.getenv("PATH").orEmpty().split(File.pathSeparator)
            .filter(String::isNotEmpty).any { File(it, "su").exists() }
        return if (available) RootAccess.AVAILABLE else RootAccess.UNAVAILABLE
    }

    fun control(action: RootControl, callback: (Operation) -> Unit): Boolean {
        if (busy()) return false
        controlRunning = true
        rootWorker.execute {
            val result = safely {
                if (method != Switching.ROOT) {
                    if (available() && observe() != null) Operation(Outcome.SUCCESS, "Switching access checked.", observe())
                    else Operation(Outcome.UNSUPPORTED, "Check switching access in Permissions.", observe())
                } else when (action) {
                    RootControl.AUTHORIZE -> {
                        if (Shell.getCachedShell()?.isRoot == false) Shell.getCachedShell()?.close()
                        val root = Shell.getShell().isRoot
                        setAuthorization(root)
                        preferences.edit().remove("switchingCapability").apply()
                        if (root) Operation(Outcome.SUCCESS)
                        else Operation(Outcome.UNSUPPORTED, "Root authorization was denied")
                    }
                    RootControl.PROBE -> checkControl()
                }
            }
            callback(result)
        }
        return true
    }

    fun submit(command: ModeCommand, trace: (String) -> Unit, beforeWrite: (() -> Operation?)? = null, callback: (Operation) -> Unit): Operation {
        if (method != Switching.ROOT && command.purpose == CommandPurpose.RESTORE &&
            !command.target && !busy() && observe() == false) {
            // User restored manually, possibly after revocation. The engine still
            // retains ownership until its independent settlement read confirms OFF.
            trace("Already OFF before restoration; awaiting confirmation")
            return Operation(Outcome.SUCCESS, observed = false, evidence = "Already OFF, no command dispatched")
        }
        if (!authorizedBefore()) {
            return Operation(Outcome.UNSUPPORTED, "Check ${method.label} in Permissions to switch airplane mode", observe())
        }
        check(!busy()) { "A root operation already owns the executor" }
        val run = CommandRun(command.id)
        active = run
        val submitted = SystemClock.elapsedRealtime()
        trace("submitted elapsedMs=$submitted")
        rootWorker.execute {
            val started = SystemClock.elapsedRealtime()
            trace("execution start queueMs=${started - submitted}")
            val result = safely {
                // The wakeup permits the receiver to run. This bounded lock covers only
                // the accepted asynchronous command if the broadcast finishes first.
                val wake = beforeWrite?.let {
                    context.getSystemService(PowerManager::class.java)
                        ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "AirplaneScheduler:automaticResume")
                        ?.apply { acquire((SchedulerEngine.COMMAND_LIMIT_SECONDS + 2) * 1000) }
                }
                if (wake != null) trace("bounded automatic command wake lock acquired")
                try {
                    if (method == Switching.ROOT) toggle(command.target, run, trace, beforeWrite)
                    else delegated(command, run, trace, beforeWrite)
                } finally {
                    if (wake?.isHeld == true) wake.release()
                    if (wake != null) trace("bounded automatic command wake lock finished elapsedSinceStartMs=${SystemClock.elapsedRealtime() - started}")
                }
            }
            val elapsed = SystemClock.elapsedRealtime() - submitted
            trace("execution finished elapsedMs=$elapsed late=${elapsed >= 4000} outcome=${result.outcome}")
            run.finished = true
            callback(result)
        }
        return Operation(Outcome.PARTIAL, "Airplane-mode command pending", pending = true)
    }

    private fun delegated(command: ModeCommand, run: CommandRun, trace: (String) -> Unit,
        beforeWrite: (() -> Operation?)?): Operation {
        val selected = method
        trace("switching method=${selected.wire} target=${command.target}")
        val request = SwitchRequest(command.target, {
            val current = observe()
            when {
                run.expired || method != selected || !authorizedBefore() ->
                    Operation(Outcome.UNSUPPORTED, "Switching access changed.", current)
                current == null || current == command.target ->
                    Operation(Outcome.SKIPPED, "Airplane mode changed before dispatch.", current)
                else -> beforeWrite?.invoke()
            }
        }, { run.dispatchStarted = true })
        try {
            val blocked = when (selected) {
                Switching.ASSISTANT -> AirAssistant.switch(request)
                Switching.NIGHT -> Night.switch(context, request)
                Switching.ROOT -> error("Unexpected method")
            }
            if (blocked != null) return blocked
            // Bounded command confirmation only. Never claim radio or data connectivity.
            repeat(16) {
                if (observe() == command.target) {
                    Thread.sleep(100)
                    if (observe() == command.target) {
                        trace("${selected.wire} setting confirmed, network not measured")
                        return Operation(Outcome.SUCCESS, observed = command.target)
                    }
                }
                Thread.sleep(150)
            }
        } catch (e: Exception) {
            trace("${selected.wire} unavailable: ${e.javaClass.simpleName}, dispatched=${run.dispatchStarted}")
        }
        return Operation(if (run.dispatchStarted) Outcome.PARTIAL else Outcome.UNSUPPORTED,
            "Check ${selected.label} in Permissions. Check airplane mode in Android settings.", observe())
    }

    private fun checkControl(): Operation {
        if (!authorizedBefore()) return Operation(Outcome.UNSUPPORTED, "Root is not authorized", observe())
        val shell = Shell.getShell()
        if (!shell.isRoot) {
            setAuthorization(false)
            return Operation(Outcome.UNSUPPORTED, "Root is unavailable", observe())
        }
        val selected = selectTransport(shell) {}
        val setting = observe()
        updateSwitchingCapability(selected, setting)
        return when {
            selected == null -> Operation(Outcome.UNSUPPORTED, "No supported airplane-mode switching mechanism", setting)
            setting == null -> Operation(Outcome.FAILED, "The Android airplane-mode setting could not be read")
            else -> Operation(Outcome.SUCCESS, "Root and airplane-mode control checked.", setting,
                evidence = "selectedTransport=$selected")
        }
    }

    private fun updateSwitchingCapability(selected: Transport?, setting: Boolean?) {
        val value = when {
            selected == null -> "unsupported"
            setting == null -> "unknown"
            else -> "supported"
        }
        if (switchingCapability() != value) preferences.edit().putString("switchingCapability", value).apply()
    }

    private fun toggle(enable: Boolean, run: CommandRun, trace: (String) -> Unit, beforeWrite: (() -> Operation?)?): Operation {
        val shellStart = SystemClock.elapsedRealtime()
        trace("shell acquisition start")
        val shell = try {
            Shell.getShell()
        } catch (error: Exception) {
            trace("shell acquisition failed durationMs=${SystemClock.elapsedRealtime() - shellStart}")
            throw error
        }
        run.shell = shell
        check(!run.expired)
        trace("shell acquisition finish durationMs=${SystemClock.elapsedRealtime() - shellStart} root=${shell.isRoot}")
        if (!shell.isRoot) {
            setAuthorization(false)
            return Operation(Outcome.UNSUPPORTED, "Root authorization was denied or revoked", observe())
        }
        val selected = selectTransport(shell, trace)
        trace("transport=$selected target=$enable")
        beforeWrite?.invoke()?.let { return it }
        val write: Shell.Result
        val notifyOk: Boolean
        when (selected) {
            Transport.CONNECTIVITY -> {
                write = job(shell, run, "connectivity service", "/system/bin/cmd connectivity airplane-mode ${if (enable) "enable" else "disable"}", trace)
                notifyOk = write.isSuccess
            }
            Transport.LEGACY_ASYNC, Transport.LEGACY_WAIT -> {
                write = job(shell, run, "global setting write", "/system/bin/settings put global airplane_mode_on ${if (enable) 1 else 0}", trace)
                val flag = if (selected == Transport.LEGACY_ASYNC) " --async" else ""
                notifyOk = write.isSuccess && job(shell, run, "broadcast shell command", "/system/bin/am broadcast$flag -a android.intent.action.AIRPLANE_MODE --ez state $enable", trace).isSuccess
            }
            null -> return Operation(Outcome.UNSUPPORTED, "This device has no supported bounded root transport", observe())
        }
        val readStart = SystemClock.elapsedRealtime()
        val readUptime = SystemClock.uptimeMillis()
        fun readTiming(): String {
            val elapsed = SystemClock.elapsedRealtime() - readStart
            val awake = SystemClock.uptimeMillis() - readUptime
            return "elapsedMs=$elapsed uptimeMs=$awake elapsedMinusUptimeMs=${(elapsed - awake).coerceAtLeast(0)}"
        }
        trace("readback start elapsed=$readStart uptime=$readUptime")
        val samples = mutableListOf(observe())
        trace("readback sample=${samples.last()} ${readTiming()}")
        while (notifyOk && samples.size < 5 && !(samples.size >= 2 && samples.takeLast(2).all { it == enable })) {
            Thread.sleep(150)
            samples.add(observe())
            trace("readback sample=${samples.last()} ${readTiming()}")
        }
        val confirmed = samples.size >= 2 && samples.takeLast(2).all { it == enable }
        trace("readback finish durationMs=${SystemClock.elapsedRealtime() - readStart} ${readTiming()} confirmed=$confirmed radios=unverified")
        val result = verifyToggle(enable, write.isSuccess, notifyOk, samples.last())
        return if (result.outcome == Outcome.SUCCESS && !confirmed) {
            Operation(Outcome.PARTIAL, "The Android setting did not settle", samples.last())
        } else result
    }

    private fun selectTransport(shell: Shell, trace: (String) -> Unit): Transport? {
        if (transportShell === shell) return transport
        trace("transport capability probe start")
        if (!shell.newJob().add("test -x /system/bin/timeout").exec().isSuccess) {
            trace("transport capability probe missing Android timeout")
            return null
        }
        val output = mutableListOf<String>()
        val query = shell.newJob().add("/system/bin/timeout -k 1 3 /system/bin/cmd connectivity airplane-mode")
            .to(output).exec()
        val native = query.isSuccess && output.any { it.trim() in setOf("enabled", "disabled") }
        val selected = if (native) Transport.CONNECTIVITY else {
            val help = mutableListOf<String>()
            shell.newJob().add("/system/bin/timeout -k 1 3 /system/bin/am help").to(help).exec()
            val legacyCommands = shell.newJob().add("test -x /system/bin/settings && test -x /system/bin/am").exec().isSuccess
            if (!legacyCommands) null
            else if (help.any { "[--async]" in it }) Transport.LEGACY_ASYNC else Transport.LEGACY_WAIT
        }
        trace("transport capability probe finish connectivityQueryExit=${query.code} selected=$selected")
        transportShell = shell
        transport = selected
        return selected
    }

    private fun job(shell: Shell, run: CommandRun, stage: String, command: String, trace: (String) -> Unit): Shell.Result {
        check(!run.expired)
        jobs.incrementAndGet()
        val start = SystemClock.elapsedRealtime()
        trace("$stage start")
        // Emit the child exit before libsu finishes collecting the job. Only
        // accept the marker produced by our wrapper; never log shell output.
        val output = object : CallbackList<String>(Executor { it.run() }) {
            override fun onAddElement(value: String) {
                if (value.startsWith(EXIT_MARKER)) value.removePrefix(EXIT_MARKER).toIntOrNull()?.let {
                    trace("$stage child exit=$it durationMs=${SystemClock.elapsedRealtime() - start}")
                }
            }
        }
        // After this point even an exception may mean that Android received the write.
        run.dispatchStarted = true
        val result = shell.newJob().add(
            "/system/bin/timeout -k 2 8 $command; scheduler_rc=\$?; " +
                "printf '$EXIT_MARKER%s\\n' \"\$scheduler_rc\"; (exit \"\$scheduler_rc\")",
        ).to(output).exec()
        trace("$stage libsu finish exit=${result.code} durationMs=${SystemClock.elapsedRealtime() - start}")
        return result
    }

    private fun safely(action: () -> Operation): Operation = try {
        action()
    } catch (_: Exception) {
        Operation(Outcome.FAILED, "Android could not complete the root operation", observe())
    }

    private fun setAuthorization(allowed: Boolean) {
        check(preferences.edit().putBoolean("rootAllowed", allowed).putBoolean("rootDenied", !allowed).commit())
    }

    private enum class Transport { CONNECTIVITY, LEGACY_ASYNC, LEGACY_WAIT }

    private companion object {
        const val EXIT_MARKER = "scheduler_child_exit="
    }
}
