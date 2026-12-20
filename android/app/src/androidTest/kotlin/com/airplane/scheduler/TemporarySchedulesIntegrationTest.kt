package com.airplane.scheduler

import android.app.AlarmManager
import android.content.Context
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.time.ZonedDateTime
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TemporarySchedulesIntegrationTest {
    @Test fun temporaryActionsShareTheNativePlanAndKeepProtectedOff() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("temporaryFixture") == "true")
        require(Build.HARDWARE in setOf("ranchu", "goldfish"))
        val instrument = InstrumentationRegistry.getInstrumentation()
        val context = instrument.targetContext
        requireFixturePermissions(context)
        val alarm = requireNotNull(context.getSystemService(AlarmManager::class.java))
        val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
        fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(
            instrument.uiAutomation.executeShellCommand(command),
        ).bufferedReader().use { it.readText() }
        fun call(method: String, args: Map<String, Any?> = emptyMap()): Map<String, Any?> {
            val reply = CompletableFuture<Map<String, Any?>>()
            SchedulerRuntime.get(context).call(method, args) { reply.complete(it) }
            return reply.get(10, TimeUnit.SECONDS).also { assertNull(it.toString(), it["error"]) }
        }
        fun apply(args: Map<String, Any?>): Map<String, Any?> {
            var preview = call("temporaryPreview", args)
            repeat(3) {
                val result = call("temporaryApply", args + ("token" to preview["token"]))
                @Suppress("UNCHECKED_CAST")
                preview = result["temporaryPreview"] as? Map<String, Any?> ?: return result
            }
            error("The temporary schedule preview changed repeatedly")
        }
        shell("cmd connectivity airplane-mode enable")
        check(prefs.edit().putBoolean("rootAllowed", true).commit())
        val start = mapOf("action" to "start", "minutes" to 30)
        assertEquals(true, call("temporaryPreview", start)["adopt"])
        assertNull(TemporarySchedules.read(prefs).quick)
        assertNotNull(call("temporaryApply", start + ("token" to "stale"))["temporaryPreview"])
        assertNull(TemporarySchedules.read(prefs).quick)
        val started = apply(start)
        assertEquals(true, started["restorationOwned"])
        val quick = requireNotNull(TemporarySchedules.read(prefs).quick)
        assertEquals(quick.end.toEpochMilli(), alarm.nextAlarmClock.triggerTime)
        apply(mapOf("action" to "extend", "minutes" to 15))
        val longer = requireNotNull(TemporarySchedules.read(prefs).quick)
        assertEquals(quick.id, longer.id)
        assertEquals(quick.endElapsed + 900_000L, longer.endElapsed)
        assertEquals(longer.end.toEpochMilli(), alarm.nextAlarmClock.triggerTime)
        val now = ZonedDateTime.now()
        fun time(t: ZonedDateTime) = """{"hour":${t.hour},"minute":${t.minute}}"""
        val saved = call("saveSchedule", SchedulePreset.WIND_DOWN.defaults() + mapOf(
            "name" to "Sleep", "enableTime" to time(now.minusHours(1)), "disableTime" to time(now.plusHours(4)),
        ))
        val id = saved["savedId"] as String
        assertEquals(saved["nextOff"], alarm.nextAlarmClock.triggerTime)
        assertEquals(true, apply(mapOf("action" to "end"))["observed"])
        assertNull(TemporarySchedules.read(prefs).quick)
        assertEquals(saved["nextOff"], alarm.nextAlarmClock.triggerTime)
        val latest = call("snapshot")
        val occurrence = ((latest["upcomingOccurrences"] as Map<*, *>)[id] as Map<*, *>)
        val dated = mapOf("id" to id, "date" to occurrence["date"])
        apply(dated + ("action" to "skip"))
        assertNull(TemporarySchedules.read(prefs).exceptions.single().delay)
        val delayed = apply(dated + mapOf("action" to "delay", "minutes" to 5))
        assertEquals(5, TemporarySchedules.read(prefs).exceptions.single().delay)
        val adjusted = ((delayed["occurrenceExceptions"] as Map<*, *>)[id] as List<*>).single() as Map<*, *>
        assertEquals((occurrence["start"] as Long) + 300_000L, adjusted["adjusted"])
        assertEquals(occurrence["end"], adjusted["end"])
        val invalid = dated + mapOf("action" to "delay", "minutes" to 300)
        val invalidPreview = call("temporaryPreview", invalid)
        assertEquals(299, invalidPreview["durationLimit"])
        assertNull(invalidPreview["token"])
        val rejected = call("temporaryApply", invalid + ("token" to "former preview"))["temporaryPreview"] as Map<*, *>
        assertEquals(invalidPreview, rejected)
        assertEquals(5, TemporarySchedules.read(prefs).exceptions.single().delay)
        apply(dated + mapOf("action" to "delay", "minutes" to 299))
        assertEquals(299, TemporarySchedules.read(prefs).exceptions.single().delay)
        apply(dated + ("action" to "undo"))
        assertTrue(TemporarySchedules.read(prefs).exceptions.isEmpty())
        assertEquals(saved["nextOff"], alarm.nextAlarmClock.triggerTime)
        assertTrue(call("diagnosticReport")["report"].toString().contains("root switching jobs=0"))
        assertTrue(call("diagnosticReport")["report"].toString().contains("Temporary schedule change action=quick end"))
        shell("cmd connectivity airplane-mode disable")
    }
}
