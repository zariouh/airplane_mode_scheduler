package com.airplane.scheduler

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SetupPreferencesIntegrationTest {
    @Test fun deniedPromptBudgetAndSetupExitSurviveStoreRecreation() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val key = "setup-test-${UUID.randomUUID()}"
        val isolated = object : ContextWrapper(app) {
            override fun getSharedPreferences(name: String, mode: Int): SharedPreferences =
                super.getSharedPreferences(key, mode)
        }
        try {
            val initial = LaunchSetupStore(isolated)
            initial.save(LaunchStage.REVIEW)
            assertTrue(initial.claimNotificationPrompt())
            val reopened = LaunchSetupStore(isolated)
            assertEquals(LaunchStage.REVIEW, reopened.stage())
            assertFalse(reopened.claimNotificationPrompt())
            reopened.save(LaunchStage.SKIPPED)
            assertEquals(LaunchStage.SKIPPED, LaunchSetupStore(isolated).stage())
        } finally {
            app.deleteSharedPreferences(key)
        }
    }
}
