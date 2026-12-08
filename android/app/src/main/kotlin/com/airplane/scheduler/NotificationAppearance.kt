package com.airplane.scheduler

import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import android.text.Spannable
import android.text.SpannableString
import android.text.style.ForegroundColorSpan
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.core.app.NotificationCompat
import io.flutter.plugins.sharedpreferences.sharedPreferencesDataStore
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull

internal enum class NoticePalette { VIOLET, BLUE, MINT }

internal data class NoticeAppearance(val palette: NoticePalette, val dark: Boolean)

internal fun noticeAppearance(saved: String?, systemDark: Boolean): NoticeAppearance {
    val parts = saved?.split('/')?.takeIf { it.size == 2 }
    val palette = when (parts?.first()) {
        "blue" -> NoticePalette.BLUE
        "mint" -> NoticePalette.MINT
        else -> NoticePalette.VIOLET
    }
    val dark = when (parts?.last()) {
        "light" -> false
        "dark" -> true
        else -> systemDark
    }
    return NoticeAppearance(palette, dark)
}

internal data class NoticeText(val value: String, val clock: IntRange? = null) {
    fun styled(color: Int?): CharSequence {
        val range = clock ?: return value
        if (color == null) return value
        return SpannableString(value).apply {
            setSpan(ForegroundColorSpan(color), range.first, range.last + 1, Spannable.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
    }

    // Preserve the presentation key used to deduplicate previously posted notifications.
    override fun toString() = value
}

internal data class NoticeTime(val clock: String, val dateSuffix: String = "") {
    fun inSentence(prefix: String, suffix: String = "."): NoticeText =
        NoticeText(prefix + clock + dateSuffix + suffix, prefix.length until prefix.length + clock.length)
}

internal class NotificationAppearance(
    private val context: Context,
    private val log: (String) -> Unit,
) {
    private fun accent(appearance: NoticeAppearance): Int = context.getColor(when (appearance.palette) {
        NoticePalette.VIOLET -> if (appearance.dark) R.color.notice_violet_dark_accent else R.color.notice_violet_light_accent
        NoticePalette.BLUE -> if (appearance.dark) R.color.notice_blue_dark_accent else R.color.notice_blue_light_accent
        NoticePalette.MINT -> if (appearance.dark) R.color.notice_mint_dark_accent else R.color.notice_mint_light_accent
    })

    fun apply(builder: NotificationCompat.Builder, body: NoticeText, expanded: NoticeText, problem: Boolean) {
        var timingColor: Int? = null
        val systemDark = systemDark()
        val stored = runCatching {
            // Reuse Flutter's singleton DataStore after scheduling, with a bounded native fallback.
            runBlocking { withTimeoutOrNull(500L) { context.sharedPreferencesDataStore.data.first() } }
                ?.let { noticeAppearance(it[APPEARANCE], systemDark) }
        }.onFailure { log("Notification appearance unavailable type=${it.javaClass.simpleName}") }
        stored.getOrNull()?.let { selected ->
            val icon = if (problem) context.getColor(if (selected.dark) R.color.notice_dark_error else R.color.notice_light_error)
                else accent(selected)
            builder.setColor(icon)
            if (!problem) timingColor = accent(selected.copy(dark = systemDark))
        } ?: run {
            if (stored.isSuccess) log("Notification appearance preference read timed out")
        }
        builder.setContentText(body.styled(timingColor))
            .setStyle(NotificationCompat.BigTextStyle().bigText(expanded.styled(timingColor)))
    }

    private fun systemDark(): Boolean = when (context.getSystemService(UiModeManager::class.java)?.nightMode) {
        UiModeManager.MODE_NIGHT_YES -> true
        UiModeManager.MODE_NIGHT_NO -> false
        else -> Resources.getSystem().configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    }

    companion object {
        internal val APPEARANCE = stringPreferencesKey("appearance.v1")
    }
}
