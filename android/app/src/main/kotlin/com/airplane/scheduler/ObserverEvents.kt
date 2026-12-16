package com.airplane.scheduler

import android.content.Context
import android.os.Process
import android.os.SystemClock
import java.io.File
import java.time.Instant

/**
 * An off sample at startup or during the wait isn't a delivered opportunity.
 * Android may coalesce screen broadcasts. Never latch "off" indefinitely. Without
 * positive wake evidence, merge repeats through the entire live validation window.
 */
internal class LockEdges {
    var event = -1L
        private set

    enum class Decision { WAKE, OUT_OF_ORDER, EARLY, DUPLICATE, LOCK }

    fun receive(off: Boolean, interactive: Boolean, now: Long, earliest: Long): Decision {
        if (interactive) {
            event = -1
            return Decision.WAKE
        }
        if (!off) return Decision.OUT_OF_ORDER
        if (now < earliest) return Decision.EARLY
        if (event >= 0 && now - event <= LIVE_CHECK_VALID_MS) return Decision.DUPLICATE
        event = now
        return Decision.LOCK
    }
}

/**
 * The service main thread is the only writer. The scheduler reads complete
 * snapshots only when a report is requested. Keep the previous lease separate
 * so a noisy new interruption can't evict it. This trace never grants access.
 */
internal class ObserverEvents(context: Context) {
    private val current = File(context.noBackupFilesDir, "observer-events")
    private val previous = File(current.parentFile, "observer-events.previous")
    private val temp = File(current.parentFile, "observer-events.new")
    private val entries = ArrayDeque<String>()
    private var header = ""

    fun begin(lease: ObserverLease?, started: Long, interactive: Boolean) {
        runCatching { if (current.exists()) check(current.renameTo(previous)) }
        entries.clear()
        header = "observerPid=${Process.myPid()} startedElapsed=$started interactive=$interactive lease=$lease"
    }

    fun record(message: String) {
        if (header.isEmpty()) return
        runCatching {
            val elapsed = SystemClock.elapsedRealtime()
            entries.addLast("${Instant.now()} elapsed=$elapsed uptime=${SystemClock.uptimeMillis()} ${message.take(300)}")
            // Keep promotion/registration plus the most recent transitions.
            if (entries.size > 36) entries.removeAt(2)
            temp.writeText(header + "\n" + entries.joinToString("\n"))
            check(temp.renameTo(current))
        }.onFailure { android.util.Log.w("SmartResumeObserver", "Observer trace unavailable", it) }
    }

    fun report(): String = buildString {
        for (file in listOf(previous, current)) {
            runCatching { if (file.isFile) appendLine(file.readText()) }
                .onFailure { appendLine("Observer trace unavailable") }
        }
    }
}
