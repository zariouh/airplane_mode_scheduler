package com.airplane.scheduler

import android.content.Context
import android.provider.Settings
import com.topjohnwu.superuser.Shell
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

internal enum class RootAccess { UNAVAILABLE, AVAILABLE, AUTHORIZED, DENIED }

internal class AirplaneModeManager(private val context: Context) {
    private val preferences = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
    private val rootWorker = Executors.newSingleThreadExecutor()

    init {
        Shell.setDefaultBuilder(Shell.Builder.create().setTimeout(3))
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

    fun requestRoot(): Operation = rootOperation(8) {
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

    fun toggle(enable: Boolean): Operation {
        if (!authorizedBefore()) {
            return Operation(Outcome.UNSUPPORTED, "Authorize root in Settings to switch airplane mode", observe())
        }
        return rootOperation(4) {
            val shell = Shell.getShell()
            if (!shell.isRoot) {
                setAuthorization(false)
                return@rootOperation Operation(Outcome.UNSUPPORTED, "Root authorization was denied or revoked", observe())
            }
            val radio = if (enable) "1" else "0"
            val writeOk = shell.newJob().add("settings put global airplane_mode_on $radio").exec().isSuccess
            val notifyOk = writeOk && shell.newJob()
                .add("am broadcast -a android.intent.action.AIRPLANE_MODE --ez state $enable")
                .exec().isSuccess
            val observed = observe()
            when {
                writeOk && notifyOk && observed == enable -> Operation(Outcome.SUCCESS, observed = observed)
                writeOk -> Operation(Outcome.PARTIAL, "Android did not confirm the complete airplane-mode change", observed)
                else -> Operation(Outcome.FAILED, "Android rejected the airplane-mode setting", observed)
            }
        }
    }

    private fun setAuthorization(allowed: Boolean) {
        check(preferences.edit().putBoolean("rootAllowed", allowed).putBoolean("rootDenied", !allowed).commit())
    }

    private fun rootOperation(seconds: Long, action: () -> Operation): Operation {
        val future = rootWorker.submit<Operation>(action)
        return try {
            future.get(seconds, TimeUnit.SECONDS)
        } catch (_: TimeoutException) {
            future.cancel(true)
            Operation(Outcome.FAILED, "Root operation timed out")
        } catch (_: Exception) {
            Operation(Outcome.FAILED, "Android could not complete the root operation", observe())
        }
    }
}
