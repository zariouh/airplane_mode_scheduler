package com.airplane.scheduler

import android.app.Notification
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.text.Spannable
import android.text.SpannableString
import android.text.style.ForegroundColorSpan
import android.widget.RemoteViews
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

internal enum class NoticeLayout { NATIVE, ACCENT, DECORATED, HYBRID }

internal fun decoratedNoticeFits(api: Int, widthDp: Int, fontScale: Float, landscape: Boolean): Boolean =
    api >= 31 && widthDp >= 360 && fontScale <= 1.30f && !landscape

internal class NotificationAppearance(
    private val context: Context,
    private val layout: NoticeLayout,
    private val log: (String) -> Unit,
) {
    private data class Colors(val accent: Int, val tint: Int, val ink: Int, val muted: Int, val error: Int)

    private fun colors(appearance: NoticeAppearance): Colors {
        val dark = appearance.dark
        return when (appearance.palette) {
            NoticePalette.VIOLET -> if (dark) colors(R.color.notice_violet_dark_accent, R.color.notice_violet_dark_tint,
                R.color.notice_violet_dark_ink, R.color.notice_violet_dark_muted, dark)
                else colors(R.color.notice_violet_light_accent, R.color.notice_violet_light_tint,
                    R.color.notice_violet_light_ink, R.color.notice_violet_light_muted, dark)
            NoticePalette.BLUE -> if (dark) colors(R.color.notice_blue_dark_accent, R.color.notice_blue_dark_tint,
                R.color.notice_blue_dark_ink, R.color.notice_blue_dark_muted, dark)
                else colors(R.color.notice_blue_light_accent, R.color.notice_blue_light_tint,
                    R.color.notice_blue_light_ink, R.color.notice_blue_light_muted, dark)
            NoticePalette.MINT -> if (dark) colors(R.color.notice_mint_dark_accent, R.color.notice_mint_dark_tint,
                R.color.notice_mint_dark_ink, R.color.notice_mint_dark_muted, dark)
                else colors(R.color.notice_mint_light_accent, R.color.notice_mint_light_tint,
                    R.color.notice_mint_light_ink, R.color.notice_mint_light_muted, dark)
        }
    }

    private fun colors(accent: Int, tint: Int, ink: Int, muted: Int, dark: Boolean) = Colors(
        context.getColor(accent), context.getColor(tint), context.getColor(ink), context.getColor(muted),
        context.getColor(if (dark) R.color.notice_dark_error else R.color.notice_light_error),
    )

    fun apply(builder: NotificationCompat.Builder, title: String, body: String, expanded: String,
        problem: Boolean, emphasis: String?) {
        builder.setStyle(NotificationCompat.BigTextStyle().bigText(expanded))
        if (layout == NoticeLayout.NATIVE) return
        val config = context.resources.configuration
        val systemDark = config.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val stored = runCatching {
            // Reuse Flutter's singleton DataStore. This is after scheduling and is
            // bounded so slow or unavailable storage can fall back to native text.
            runBlocking { withTimeoutOrNull(500L) { context.sharedPreferencesDataStore.data.first() } }
                ?.let { noticeAppearance(it[APPEARANCE], systemDark) }
        }.onFailure { log("Notification appearance unavailable type=${it.javaClass.simpleName}") }
        val selected = stored.getOrNull() ?: run {
            if (stored.isSuccess) log("Notification appearance preference read timed out")
            return
        }
        val palette = runCatching { colors(selected) }.getOrNull() ?: return
        builder.setColor(if (problem) palette.error else palette.accent)
        if (layout == NoticeLayout.ACCENT || !decoratedNoticeFits(Build.VERSION.SDK_INT, config.screenWidthDp,
                config.fontScale, config.orientation == Configuration.ORIENTATION_LANDSCAPE)) return

        // Construct and validate both contents before changing the Android template.
        // SystemUI still owns the outer surface, header, actions and privacy.
        val views = runCatching {
            val big = content(title, expanded, palette, problem, emphasis)
            val small = if (layout == NoticeLayout.DECORATED) content(title, body, palette, problem, emphasis) else null
            big to small
        }.getOrNull() ?: return
        builder.setCustomBigContentView(views.first)
        views.second?.let(builder::setCustomContentView)
        builder.setStyle(NotificationCompat.DecoratedCustomViewStyle())
        builder.extras.putCharSequence(Notification.EXTRA_BIG_TEXT, expanded)
    }

    private fun content(title: String, body: String, colors: Colors, problem: Boolean, emphasis: String?): RemoteViews {
        val details = SpannableString(body)
        val start = emphasis?.let(body::lastIndexOf) ?: -1
        if (start >= 0 && emphasis != null) {
            details.setSpan(ForegroundColorSpan(colors.accent), start, start + emphasis.length,
                Spannable.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        return RemoteViews(context.packageName, R.layout.notification_themed).apply {
            setInt(R.id.notice_surface, "setBackgroundColor", colors.tint)
            setInt(R.id.notice_accent, "setBackgroundColor", if (problem) colors.error else colors.accent)
            setTextColor(R.id.notice_title, colors.ink)
            setTextColor(R.id.notice_details, colors.muted)
            setTextViewText(R.id.notice_title, title)
            setTextViewText(R.id.notice_details, details)
        }
    }

    companion object {
        internal val APPEARANCE = stringPreferencesKey("appearance.v1")
    }
}
