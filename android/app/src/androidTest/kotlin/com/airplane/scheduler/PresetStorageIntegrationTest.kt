package com.airplane.scheduler

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.time.Instant
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PresetStorageIntegrationTest {
    @Test fun repeatedCreationAndReenablePreserveCustomizedPresetAcrossReopen() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val name = "preset-integration-${UUID.randomUUID()}.db"
        val now = Instant.parse("2026-11-30T15:00:00Z")
        val evening = SchedulePreset.WIND_DOWN
        val executor = Executors.newFixedThreadPool(2)
        try {
            DatabaseHelper(context, name).use { db ->
                val calls = List(2) { executor.submit<String> { db.enablePreset(evening, null, now) } }
                assertEquals(listOf(evening.id, evening.id), calls.map { it.get(10, TimeUnit.SECONDS) })
                db.save(evening.defaults() + mapOf(
                    "name" to "Reading", "description" to "Quiet time",
                    "enableTime" to """{"hour":18,"minute":30}""",
                    "daysOfWeek" to """[true,false,true,false,false,false,false]""",
                ), now)
                db.setEnabled(evening.id, false)
            }
            DatabaseHelper(context, name).use { reopened ->
                assertEquals(evening.id, reopened.enablePreset(evening, null, now))
                val row = reopened.schedules().single()
                assertEquals("Reading", row["name"])
                assertEquals("Quiet time", row["description"])
                assertEquals("""{"hour":18,"minute":30}""", row["enableTime"])
                assertEquals("""[true,false,true,false,false,false,false]""", row["daysOfWeek"])
                assertEquals(1L, row["isEnabled"])
            }
        } finally {
            executor.shutdownNow()
            context.deleteDatabase(name)
        }
    }
}
