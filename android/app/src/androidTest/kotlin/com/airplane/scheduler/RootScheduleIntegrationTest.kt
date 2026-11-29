package com.airplane.scheduler

import android.os.SystemClock
import android.provider.Settings
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.time.ZonedDateTime
import java.time.temporal.ChronoUnit
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Explicitly opt in on an isolated rooted device. This test really switches airplane mode. */
@RunWith(AndroidJUnit4::class)
class RootScheduleIntegrationTest {
    @Test
    fun actualAlarmsKeepAirplaneModeOnForTwoMinutesAndRestoreIt() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("rootScheduleTest") == "true")
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val runtime = SchedulerRuntime.get(context)
        fun call(method: String, args: Map<String, Any> = emptyMap()): Map<String, Any?> {
            val response = CompletableFuture<Map<String, Any?>>()
            runtime.call(method, args) { response.complete(it) }
            return response.get(15, TimeUnit.SECONDS).also { check("error" !in it) { it.toString() } }
        }

        fun observed() = Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON)
        val initial = call("snapshot")
        check(initial["root"] == "authorized" && initial["exact"] == true)
        check((initial["schedules"] as List<*>).isEmpty() && initial["restorationOwned"] == false)
        assertEquals(0, observed())
        val start = ZonedDateTime.now().truncatedTo(ChronoUnit.MINUTES).plusMinutes(2)
        val end = start.plusMinutes(2)
        val days = (1..7).joinToString(",", "[", "]") { (it == start.dayOfWeek.value).toString() }
        val saved = call("saveSchedule", mapOf(
            "name" to "Rooted instrumentation test",
            "enableTime" to """{"hour":${start.hour},"minute":${start.minute}}""",
            "disableTime" to """{"hour":${end.hour},"minute":${end.minute}}""",
            "daysOfWeek" to days,
        ))
        val id = saved.getValue("savedId") as String
        fun report() = call("diagnosticReport").getValue("report") as String
        try {
            waitUntil(start.plusSeconds(30), "ON setting was not observed") { observed() == 1 }
            val endMillis = end.toInstant().toEpochMilli()
            while (System.currentTimeMillis() < endMillis) {
                assertEquals("Airplane mode ended before its scheduled OFF", 1, observed())
                SystemClock.sleep(minOf(500L, (endMillis - System.currentTimeMillis()).coerceAtLeast(1)))
            }
            waitUntil(end.plusSeconds(40), "OFF setting or ownership confirmation was missing") {
                observed() == 0 && "Restoration owned=false" in report()
            }
            val trace = report()
            check(trace.lineSequence().any { "Schedule delivery" in it && "edge=ON" in it && "accepted=true" in it })
            check(trace.lineSequence().any { "Receiver finish" in it && "deadline=false" in it })
            check(trace.lineSequence().any { "Consumed completion" in it && "outcome=SUCCESS after=false" in it })
        } finally {
            call("deleteSchedule", mapOf("id" to id))
            if (observed() != 0) call("recoverConnectivity")
        }
    }

    private fun waitUntil(deadline: ZonedDateTime, message: String, condition: () -> Boolean) {
        val maxWait = (deadline.toInstant().toEpochMilli() - System.currentTimeMillis()).coerceAtLeast(0)
        val end = SystemClock.elapsedRealtime() + maxWait
        while (SystemClock.elapsedRealtime() < end) {
            if (condition()) return
            SystemClock.sleep(500)
        }
        check(condition()) { message }
    }
}
