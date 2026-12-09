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
        fun pending(occurrence: RecoveryOccurrence) = PendingIntent.getBroadcast(
            context, 0, Intent(context, AlarmReceiver::class.java).setAction(AlarmScheduler.ACTION)
                .setData(AlarmIdentity.recovery(context, AlarmScheduler.RESTORE, occurrence)),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
        )

        assumeTrue(scheduler.hasExactAccess())
        assumeTrue("A restoration alarm is already in use", scheduler.expectedRecovery(AlarmScheduler.RESTORE) == null)
        assumeTrue("Another app has an earlier alarm", manager.nextAlarmClock?.triggerTime
            ?.let { it > deadline.toEpochMilli() } != false)
        val replacement = try {
            assertTrue(scheduler.setRecovery(AlarmScheduler.RESTORE, deadline))
            val first = checkNotNull(scheduler.expectedRecovery(AlarmScheduler.RESTORE))
            assertNotNull(pending(first))
            assertEquals(deadline.toEpochMilli(), manager.nextAlarmClock?.triggerTime)
            assertTrue(scheduler.setRecovery(AlarmScheduler.RESTORE, deadline))
            assertEquals(first, scheduler.expectedRecovery(AlarmScheduler.RESTORE))
            assertTrue(scheduler.setRecovery(AlarmScheduler.RESTORE, deadline.plusSeconds(1)))
            val second = checkNotNull(scheduler.expectedRecovery(AlarmScheduler.RESTORE))
            assertNull(pending(first))
            assertNotNull(pending(second))
            assertTrue(!scheduler.deliveredRecovery(first, deadline))
            assertEquals(second, scheduler.expectedRecovery(AlarmScheduler.RESTORE))
            second
        } finally {
            assertTrue(scheduler.setRecovery(AlarmScheduler.RESTORE, null))
        }
        assertNull(pending(replacement))
    }
}
