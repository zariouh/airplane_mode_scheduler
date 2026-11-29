package com.airplane.scheduler

import android.content.Context
import android.provider.Settings
import com.topjohnwu.superuser.Shell
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

internal enum class RootAccess { UNAVAILABLE, AVAILABLE, AUTHORIZED, DENIED }

internal class AirplaneModeManager(private val context: Context) {
    private val preferences = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
    private val rootWorker = Executors.newSingleThreadExecutor()
    // Accessed by the scheduler worker. A timed-out caller cannot stop a root
    // shell job that has already started, so never queue a competing write.
    private var inFlight: Future<Operation>? = null

    fun busy(): Boolean = inFlight?.isDone == false

    init {
        Shell.setDefaultBuilder(Shell.Builder.create().setTimeout(8))
    }

    fun observe(): Boolean? = runCatching {
        Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON) == 1
    }.getOrNull()

    fun access(): RootAccess {
        if (Shell.getCachedShell()?.isRoot == true && preferences.getBoolean("rootAllowed", false)) {
            return RootAccess.AUTHORIZED
        }
        val available = System.getenv("PATH").orEmpty().split(File.pathSeparator)
            .filter(String::isNotEmpty).any { File(it, "su").exists() }
        if (!available && !preferences.getBoolean("rootAllowed", false)) return RootAccess.UNAVAILABLE
        return if (preferences.getBoolean("rootDenied", false)) RootAccess.DENIED else RootAccess.AVAILABLE
    }

    fun requestRoot(): Operation = rootOperation(15) {
        if (Shell.getCachedShell()?.isRoot == false) Shell.getCachedShell()?.close()
        if (Shell.getShell().isRoot) {
            setAuthorization(true)
            Operation(Outcome.SUCCESS)
        } else {
            setAuthorization(false)
            Operation(Outcome.UNSUPPORTED, "Root was denied or no root manager authorized the request")
        }
    }

    fun verifyAuthorization(): Boolean {
        if (!authorizedBefore()) return false
        if (Shell.getCachedShell()?.isRoot == true) return true
        return rootOperation(3) {
            if (Shell.getShell().isRoot) {
                Operation(Outcome.SUCCESS)
            } else {
                setAuthorization(false)
                Operation(Outcome.UNSUPPORTED, "Root authorization was revoked")
            }
        }.outcome == Outcome.SUCCESS
    }

    private fun authorizedBefore(): Boolean = preferences.getBoolean("rootAllowed", false)

    fun checkControl(): Operation {
        if (!authorizedBefore()) return Operation(Outcome.UNSUPPORTED, "Root is not authorized", observe())
        return rootOperation(4) {
            val shell = Shell.getShell()
            if (!shell.isRoot) return@rootOperation Operation(Outcome.UNSUPPORTED, "Root is unavailable", observe())
            val output = mutableListOf<String>()
            val probe = shell.newJob().add("cmd connectivity airplane-mode").to(output).exec()
            val reported = output.firstOrNull()?.trim()?.lowercase()
            val supported = probe.isSuccess && reported in setOf("enabled", "disabled")
            Operation(Outcome.SUCCESS, "Root and setting checked. Radio connectivity was not tested.", observe(),
                evidence = "connectivityCommandQuery=$supported code=${probe.code} serviceState=${reported.takeIf { supported }}")
        }
    }

    fun toggle(enable: Boolean): Operation {
        if (!authorizedBefore()) {
            return Operation(Outcome.UNSUPPORTED, "Authorize root in Settings to switch airplane mode", observe())
        }
        return rootOperation(4) {
            val started = android.os.SystemClock.elapsedRealtime()
            val shell = Shell.getShell()
            if (!shell.isRoot) {
                setAuthorization(false)
                return@rootOperation Operation(Outcome.UNSUPPORTED, "Root authorization was denied or revoked", observe())
            }
            val radio = if (enable) "1" else "0"
            val write = shell.newJob().add("settings put global airplane_mode_on $radio").exec()
            val notify = if (write.isSuccess) shell.newJob()
                .add("am broadcast -a android.intent.action.AIRPLANE_MODE --ez state $enable")
                .exec() else null
            val samples = mutableListOf(observe())
            while (notify?.isSuccess == true && samples.size < 5 &&
                !(samples.size >= 2 && samples.takeLast(2).all { it == enable })
            ) {
                Thread.sleep(150)
                samples.add(observe())
            }
            val confirmed = samples.size >= 2 && samples.takeLast(2).all { it == enable }
            val observed = samples.last()
            verifyToggle(enable, write.isSuccess, notify?.isSuccess == true, observed)
                .let { operation ->
                    if (operation.outcome == Outcome.SUCCESS && !confirmed) {
                        Operation(Outcome.PARTIAL, "The Android setting did not settle", observed)
                    } else operation
                }.copy(evidence = "legacy settingExit=${write.code} broadcastExit=${notify?.code} " +
                    "samples=$samples durationMs=${android.os.SystemClock.elapsedRealtime() - started} radios=unverified")
        }
    }

    private fun setAuthorization(allowed: Boolean) {
        check(preferences.edit().putBoolean("rootAllowed", allowed).putBoolean("rootDenied", !allowed).commit())
    }

    private fun rootOperation(seconds: Long, action: () -> Operation): Operation {
        if (busy()) return Operation(Outcome.PARTIAL, "Previous root command is still running", observe(), pending = true)
        val future = rootWorker.submit<Operation>(action)
        inFlight = future
        return try {
            future.get(seconds, TimeUnit.SECONDS)
        } catch (_: TimeoutException) {
            Operation(Outcome.PARTIAL, "Root timed out and may still complete", observe(), pending = true)
        } catch (_: Exception) {
            Operation(Outcome.FAILED, "Android could not complete the root operation", observe())
        }
    }
}
