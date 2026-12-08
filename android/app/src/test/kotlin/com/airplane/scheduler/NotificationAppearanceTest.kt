package com.airplane.scheduler

import org.junit.Assert.*
import org.junit.Test

class NotificationAppearanceTest {
    @Test fun savedPalettesSupportExplicitAndSystemAppearance() {
        for (palette in NoticePalette.entries) {
            val key = palette.name.lowercase()
            assertEquals(NoticeAppearance(palette, false), noticeAppearance("$key/light", true))
            assertEquals(NoticeAppearance(palette, true), noticeAppearance("$key/dark", false))
            for (dark in listOf(false, true)) {
                assertEquals(NoticeAppearance(palette, dark), noticeAppearance("$key/system", dark))
            }
        }
    }

    @Test fun absentAndInvalidSettingsFollowTheExistingAppDefaults() {
        assertEquals(NoticeAppearance(NoticePalette.VIOLET, true), noticeAppearance(null, true))
        assertEquals(NoticeAppearance(NoticePalette.VIOLET, false), noticeAppearance("invalid", false))
        assertEquals(NoticeAppearance(NoticePalette.VIOLET, true), noticeAppearance("invalid/dark", false))
        assertEquals(NoticeAppearance(NoticePalette.MINT, false), noticeAppearance("mint/invalid", false))
    }

    @Test fun limitedNativeSpaceFallsBackToTheSystemTemplate() {
        assertTrue(decoratedNoticeFits(35, 393, 1f, false))
        assertTrue(decoratedNoticeFits(36, 360, 1.3f, false))
        assertFalse(decoratedNoticeFits(30, 393, 1f, false))
        assertFalse(decoratedNoticeFits(36, 320, 1f, false))
        assertFalse(decoratedNoticeFits(36, 393, 1.65f, false))
        assertFalse(decoratedNoticeFits(36, 720, 1f, true))
    }
}
