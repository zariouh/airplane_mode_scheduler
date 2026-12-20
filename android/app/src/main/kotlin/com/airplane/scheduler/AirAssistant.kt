package com.airplane.scheduler

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.voice.VoiceInteractionService
import android.service.voice.VoiceInteractionSession
import android.service.voice.VoiceInteractionSessionService
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit.MILLISECONDS

/** A visual airplane-mode assistant. No speech input or assist data is needed. */
class AirAssistant : VoiceInteractionService() {
    override fun onReady() {
        super.onReady()
        if (active === this) return
        active = this
        pending?.let { if (!it.shown) present(it) }
        SchedulerRuntime.get(this).authorityChanged()
    }

    private fun release() {
        if (active !== this) return
        active = null
        pending?.finish(null, false)
        SchedulerRuntime.get(this).authorityChanged()
    }
    override fun onShutdown() { release(); super.onShutdown() }
    override fun onDestroy() { release(); super.onDestroy() }

    internal class Ticket(val request: SwitchRequest) {
        @Volatile var cancelled = false
        var shown = false
        val nonce = UUID.randomUUID().toString()
        val done = CountDownLatch(1)
        var blocked: Operation? = null
        var sent = false
        fun finish(result: Operation?, success: Boolean) {
            if (pending === this) pending = null
            blocked = result
            sent = success
            done.countDown()
        }
    }

    companion object {
        @Volatile internal var active: AirAssistant? = null
        private val main = Handler(Looper.getMainLooper())
        internal var pending: Ticket? = null // main looper only
        internal fun selected(c: Context) = isActiveService(c, ComponentName(c, AirAssistant::class.java))
        internal fun intent(on: Boolean) = Intent(Settings.ACTION_VOICE_CONTROL_AIRPLANE_MODE)
            .setPackage("com.android.settings").putExtra(Settings.EXTRA_AIRPLANE_MODE_ENABLED, on)
        internal fun supported(c: Context) = (android.os.Build.VERSION.SDK_INT < 29 || c.getSystemService(android.app.role.RoleManager::class.java)?.isRoleAvailable(android.app.role.RoleManager.ROLE_ASSISTANT) == true) &&
            intent(false).addCategory(Intent.CATEGORY_VOICE).resolveActivity(c.packageManager) != null

        private fun present(ticket: Ticket) {
            if (ticket.cancelled || ticket.request.expired()) return
            val service = active ?: return // onReady will continue the bounded request
            ticket.shown = true
            runCatching {
                service.showSession(Bundle().apply { putString("command", ticket.nonce) }, 0)
            }.onFailure { ticket.finish(null, false) }
        }

        // Only the command executor waits. A late or unsolicited session cannot consume a stale request.
        internal fun switch(request: SwitchRequest): Operation? {
            val ticket = Ticket(request)
            main.post {
                pending = ticket
                present(ticket)
            }
            if (!ticket.done.await(7500, MILLISECONDS)) {
                ticket.cancelled = true
                main.post { if (pending === ticket) pending = null }
                error("Assistant unavailable")
            }
            ticket.blocked?.let { return it }
            check(ticket.sent)
            return null
        }
    }
}

class AirSessions : VoiceInteractionSessionService() {
    override fun onNewSession(args: Bundle?): VoiceInteractionSession = object : VoiceInteractionSession(this) {
        override fun onCreate() {
            super.onCreate()
            setDisabledShowContext(SHOW_WITH_ASSIST or SHOW_WITH_SCREENSHOT)
        }
        override fun onShow(args: Bundle?, flags: Int) {
            super.onShow(args, flags)
            val nonce = args?.getString("command")
            if (nonce == null) {
                if (Build.VERSION.SDK_INT >= 26) setUiEnabled(true)
                setContentView(panel())
                return
            }
            if (Build.VERSION.SDK_INT >= 26) setUiEnabled(false)
            val ticket = AirAssistant.pending
            if (ticket == null || ticket.cancelled || ticket.nonce != nonce || ticket.request.expired()) { finish(); return }
            AirAssistant.pending = null
            val request = ticket.request
            try {
                check(AirAssistant.active != null && AirAssistant.selected(context))
                request.authorize()?.let { ticket.finish(it, false); finish(); return }
                check(!ticket.cancelled && !request.expired())
                request.dispatched()
                startVoiceActivity(AirAssistant.intent(request.target))
                ticket.finish(null, true)
            } catch (_: Exception) {
                ticket.finish(null, false)
                finish()
            }
        }
        override fun onTaskFinished(intent: Intent?, taskId: Int) { finish() }

        private fun panel(): View {
            val pad = (20 * context.resources.displayMetrics.density).toInt()
            return LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(pad,pad,pad,pad)
                setBackgroundColor(context.getColor(android.R.color.background_dark))
                addView(TextView(context).apply {
                    setTextColor(android.graphics.Color.WHITE)
                    textSize = 20f
                    text = when (Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON, -1)) {
                        1 -> "Airplane mode is on"
                        0 -> "Airplane mode is off"
                        else -> "Check airplane mode"
                    }
                })
                fun link(title: String, intent: Intent) = addView(Button(context).apply {
                    text = title
                    setOnClickListener {
                        runCatching { context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                        finish()
                    }
                })
                link("Airplane mode settings", Intent(Settings.ACTION_AIRPLANE_MODE_SETTINGS))
                link("View schedules", Intent(context, MainActivity::class.java))
            }
        }
    }
}
