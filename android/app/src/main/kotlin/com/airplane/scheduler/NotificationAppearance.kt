package com.airplane.scheduler

import android.app.Notification
import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.os.Bundle
import android.text.Spannable
import android.text.SpannableString
import android.text.style.ForegroundColorSpan
import android.view.View
import android.widget.RemoteViews
import androidx.annotation.ChecksSdkIntAtLeast
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import androidx.datastore.preferences.core.stringPreferencesKey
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

    // The plain wording, independent of its color or ranges, is the presentation key.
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

    fun apply(builder: NotificationCompat.Builder, title: String, body: NoticeText, expanded: NoticeText, problem: Boolean) {
        val systemDark = systemDark()
        val stored = runCatching {
            // Reuse Flutter's singleton DataStore after scheduling, with a bounded native fallback.
            runBlocking { withTimeoutOrNull(500L) { context.sharedPreferencesDataStore.data.first() } }
                ?.let { noticeAppearance(it[APPEARANCE], systemDark) }
        }.onFailure { log("Notification appearance unavailable type=${it.javaClass.simpleName}") }
        val selected = stored.getOrNull()
        selected?.let { appearance ->
            val icon = if (problem) context.getColor(if (appearance.dark) R.color.notice_dark_error else R.color.notice_light_error)
                else accent(appearance)
            builder.setColor(icon)
        } ?: run {
            if (stored.isSuccess) log("Notification appearance preference read timed out")
        }
        builder.setContentText(body.value)
            .setStyle(NotificationCompat.BigTextStyle().bigText(expanded.value))
        if (selected == null || problem || (body.clock == null && expanded.clock == null) ||
            !supportsClockContent(context.resources.configuration)) return

        runCatching {
            val compact = clockContent(R.layout.notice_clock_compact, title, body, selected.palette)
            val detailed = clockContent(R.layout.notice_clock_expanded, title, expanded, selected.palette)
            builder.setCustomContentView(compact).setCustomBigContentView(detailed)
                .setStyle(NotificationCompat.DecoratedCustomViewStyle())
                .addExtras(Bundle().apply { putCharSequence(Notification.EXTRA_BIG_TEXT, expanded.value) })
        }.onFailure { log("Notification clock layout unavailable type=${it.javaClass.simpleName}") }
    }

    @RequiresApi(Build.VERSION_CODES.S)
    private fun clockContent(layout: Int, title: String, body: NoticeText, palette: NoticePalette): RemoteViews =
        RemoteViews(context.packageName, layout).apply {
            val titleId = if (layout == R.layout.notice_clock_expanded) R.id.notice_clock_expanded_title else R.id.notice_clock_title
            setTextViewText(titleId, title)
            setColorInt(titleId, "setTextColor", 0xff1a1b20.toInt(), 0xfffcfaff.toInt())
            for ((id, dark) in listOf(R.id.notice_clock_body_light to false, R.id.notice_clock_body_dark to true)) {
                setTextViewText(id, body.styled(accent(NoticeAppearance(palette, dark))))
                setTextColor(id, if (dark) 0xffc9cad4.toInt() else 0xff42444d.toInt())
                // The documented night-mode integer action resolves when SystemUI applies
                // the view. GONE keeps the inactive sentence out of layout and accessibility.
                setColorInt(id, "setVisibility", if (dark) View.GONE else View.VISIBLE,
                    if (dark) View.VISIBLE else View.GONE)
            }
        }

    @ChecksSdkIntAtLeast(api = Build.VERSION_CODES.S)
    internal fun supportsClockContent(configuration: Configuration) =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && configuration.screenWidthDp >= 360 &&
            configuration.orientation == Configuration.ORIENTATION_PORTRAIT && configuration.fontScale <= 1.2f

    private fun systemDark(): Boolean = when (context.getSystemService(UiModeManager::class.java)?.nightMode) {
        UiModeManager.MODE_NIGHT_YES -> true
        UiModeManager.MODE_NIGHT_NO -> false
        else -> Resources.getSystem().configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    }

    companion object {
        internal val APPEARANCE = stringPreferencesKey("appearance.v1")
    }
}
