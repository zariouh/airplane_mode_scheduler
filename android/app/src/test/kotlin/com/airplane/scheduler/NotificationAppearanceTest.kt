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

    @Test fun onlyTheStructuredClockIsHighlighted() {
        val text = NoticeTime("09:10", ", 10 Dec").inSentence("Ends at ", ". Try again in 2 minutes.")
        assertEquals("Ends at 09:10, 10 Dec. Try again in 2 minutes.", text.value)
        assertEquals("09:10", text.value.slice(requireNotNull(text.clock)))
        assertSame(text.value, text.styled(null))
        assertEquals("Session finished.", NoticeText("Session finished.").styled(0xff5740a5.toInt()))
    }

    @Test fun matchingTimesInOtherWordsStayNeutral() {
        val text = NoticeTime("9:10 AM").inSentence("At 9:10 AM a message said ends at ")
        assertEquals(text.value.lastIndexOf("9:10 AM"), requireNotNull(text.clock).first)
        assertEquals("9:10 AM", text.value.slice(requireNotNull(text.clock)))
    }
}
