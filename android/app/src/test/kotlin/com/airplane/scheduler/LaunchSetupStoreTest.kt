package com.airplane.scheduler

import org.junit.Assert.assertEquals
import org.junit.Test

class LaunchSetupStoreTest {
    @Test fun firstInstallWithoutDataGetsWelcome() {
        assertEquals(LaunchStage.WELCOME, firstStage(100, 100, false))
    }

    @Test fun upgradeWithoutSchedulesAndRestoredDataBypassWelcome() {
        assertEquals(LaunchStage.COMPLETE, firstStage(100, 200, false))
        assertEquals(LaunchStage.COMPLETE, firstStage(100, 100, true))
    }

    @Test fun ambiguousInstallationMetadataBypassesWelcome() {
        assertEquals(LaunchStage.COMPLETE, firstStage(null, 100, false))
        assertEquals(LaunchStage.COMPLETE, firstStage(0, 0, false))
        assertEquals(LaunchStage.COMPLETE, firstStage(100, 99, false))
    }
}
