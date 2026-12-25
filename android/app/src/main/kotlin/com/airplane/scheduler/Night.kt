package com.airplane.scheduler

import android.content.ComponentName
import android.content.Context
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Binder
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.os.Parcel
import android.os.SystemClock
import rikka.shizuku.Shizuku
import rikka.shizuku.ShizukuProvider
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit.MILLISECONDS

// The shell UID is part of the trust boundary. A package name alone is insufficient.
// Avoid automatic Sui/root initialization in the SDK's provider.
class NightProvider : ShizukuProvider() {
    override fun onCreate() = true

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        val c = context ?: return null
        if (Binder.getCallingUid() != 2000) return null
        val identity = Binder.clearCallingIdentity()
        return try {
            if (Night.trustIssue(c) != null) null else {
                val prefs = c.getSharedPreferences("native_scheduler", 0)
                if (Switching.selected(prefs) == Switching.NIGHT) SchedulerRuntime.get(c).listenForNight()
                super.call(method, arg, extras)
            }
        } finally {
            Binder.restoreCallingIdentity(identity)
        }
    }
}

internal object Night {
    const val MANAGER = "kerneldroid.nightzuku"
    private const val STUB = "moe.shizuku.privileged.api"
    private const val PERMISSION = "kerneldroid.nightzuku.permission.API"
    private const val SIGNER = "979d6f3eb2c27974ea35deb11a464c053c390511e575cf9a941be47308b60563"
    private val certificate = SIGNER.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    fun trustIssue(c: Context): String? {
        if (Build.VERSION.SDK_INT < 28) return "unsupported"
        val pm = c.packageManager
        for (name in listOf(MANAGER, STUB)) {
            try {
                if (!pm.getApplicationInfo(name, 0).enabled) return "offline"
                if (!pm.hasSigningCertificate(name, certificate, PackageManager.CERT_INPUT_SHA256)) return "untrusted"
            } catch (_: PackageManager.NameNotFoundException) {
                return if (name == MANAGER) "missing" else "stub"
            }
        }
        return if (runCatching { pm.getPermissionInfo(PERMISSION, 0).packageName }.getOrNull() == MANAGER)
            null else "untrusted"
    }

    fun access(c: Context) = trustIssue(c) == null && c.checkSelfPermission(PERMISSION) == PackageManager.PERMISSION_GRANTED

    fun status(c: Context): String = trustIssue(c) ?: runCatching {
        when {
            !Shizuku.pingBinder() -> "offline"
            Shizuku.getUid() != 2000 -> "untrusted"
            c.checkSelfPermission(PERMISSION) != PackageManager.PERMISSION_GRANTED || Shizuku.checkSelfPermission() != 0 -> "permission"
            else -> "ready"
        }
    }.getOrDefault("offline")

    fun listen(c: Context) {
        fun refresh() {
            val prefs = c.getSharedPreferences("native_scheduler", 0)
            if (Switching.selected(prefs) == Switching.NIGHT) SchedulerRuntime.get(c).authorityChanged()
        }
        Shizuku.addBinderReceivedListener { refresh() }
        Shizuku.addBinderDeadListener { refresh() }
        Shizuku.addRequestPermissionResultListener { _, _ -> refresh() }
    }

    fun switch(c: Context, request: SwitchRequest, wifi: Boolean = false): Operation? {
        val attached = CountDownLatch(1)
        val listener = Shizuku.OnBinderReceivedListener { attached.countDown() }
        Shizuku.addBinderReceivedListenerSticky(listener)
        try {
            check(attached.await(3000, MILLISECONDS) && status(c) == "ready")
        } finally {
            Shizuku.removeBinderReceivedListener(listener)
        }
        val server = Shizuku.getBinder()
        val args = Shizuku.UserServiceArgs(ComponentName(c, NightSwitch::class.java))
            .daemon(false).processNameSuffix(if (wifi) "wifi" else "switch").version(1)
        if (wifi) args.tag("com.airplane.scheduler.wifi")
        val pending = ArrayBlockingQueue<IBinder>(1)
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, service: IBinder) { pending.offer(service) }
            override fun onServiceDisconnected(name: ComponentName) = Unit
        }
        try {
            Shizuku.bindUserService(args, connection)
            val service = checkNotNull(pending.poll(3500, MILLISECONDS))
            check(Shizuku.getBinder() === server && status(c) == "ready")
            val data = Parcel.obtain()
            val reply = Parcel.obtain()
            try {
                data.writeInterfaceToken(NightSwitch.TAG)
                data.writeLong(minOf(request.until, SystemClock.elapsedRealtime() + 2000))
                request.authorize()?.let { return it }
                check(!request.expired())
                request.dispatched()
                check(service.transact((if (request.target) 1 else 2) + (if (wifi) 2 else 0), data, reply, 0))
                reply.readException()
                check(reply.readInt() == 2000 && reply.readInt() == 0)
            } finally {
                reply.recycle()
                data.recycle()
            }
        } finally {
            runCatching { Shizuku.unbindUserService(args, connection, true) }
        }
        return null
    }
}
