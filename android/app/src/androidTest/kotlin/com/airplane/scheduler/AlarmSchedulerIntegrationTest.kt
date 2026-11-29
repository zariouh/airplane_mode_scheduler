package com.airplane.scheduler

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Intent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.time.Instant
import java.time.temporal.ChronoUnit

/** Run on an isolated Android test device with exact alarm access granted. */
@RunWith(AndroidJUnit4::class)
class AlarmSchedulerIntegrationTest {
    @Test
    fun restorationUsesAlarmClockAndKeepsItsIdentityDuringRefresh() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val manager = requireNotNull(context.getSystemService(AlarmManager::class.java))
        val scheduler = AlarmScheduler(context)
        val deadline = Instant.now().plusSeconds(120).truncatedTo(ChronoUnit.MILLIS)
        val intent = Intent(context, AlarmReceiver::class.java).setAction(AlarmScheduler.ACTION)
            .setData(AlarmIdentity.recovery(context, AlarmScheduler.RESTORE))
        fun pending() = PendingIntent.getBroadcast(
            context, 0, intent, PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
        )

        assumeTrue(scheduler.hasExactAccess())
        assumeTrue("A restoration alarm is already in use", pending() == null)
        assumeTrue("Another app has an earlier alarm", manager.nextAlarmClock?.triggerTime
            ?.let { it > deadline.toEpochMilli() } != false)
        try {
            assertTrue(scheduler.setRecovery(AlarmScheduler.RESTORE, deadline))
            assertNotNull(pending())
            assertEquals(deadline.toEpochMilli(), manager.nextAlarmClock?.triggerTime)
            assertTrue(scheduler.setRecovery(AlarmScheduler.RESTORE, deadline))
            assertEquals(deadline.toEpochMilli(), manager.nextAlarmClock?.triggerTime)
        } finally {
            assertTrue(scheduler.setRecovery(AlarmScheduler.RESTORE, null))
        }
        assertNull(pending())
    }
}
