package ua.knu.knu_schedule

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONException
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone

internal object KnuScheduleWidgetRenderer {
    private val kyiv = TimeZone.getTimeZone("Europe/Kyiv").let {
        if (it.id == "GMT") TimeZone.getTimeZone("Europe/Kiev") else it
    }
    private val locale = Locale.forLanguageTag("uk-UA")
    private const val CACHE_LIMIT_MS = 24 * 60 * 60 * 1000L
    private const val STALE_AFTER_MS = 45 * 60 * 1000L

    private data class Lesson(
        val start: Long,
        val end: Long,
        val time: String,
        val subject: String,
        val meta: String,
    )

    fun layout(manager: AppWidgetManager, id: Int): Int? =
        when (manager.getAppWidgetInfo(id)?.provider?.className) {
            KnuScheduleSmallWidget::class.java.name -> R.layout.widget_small
            KnuScheduleLargeWidget::class.java.name -> R.layout.widget_large
            else -> null
        }

    fun redrawAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val data = HomeWidgetPlugin.getData(context)
        val providers = listOf(KnuScheduleSmallWidget::class.java, KnuScheduleLargeWidget::class.java)
        val nextTransition = providers.asSequence()
            .flatMap { manager.getAppWidgetIds(ComponentName(context, it)).asSequence() }
            .mapNotNull { id -> layout(manager, id)?.let { update(context, manager, id, data, it) } }
            .minOrNull()
        scheduleTransition(context, nextTransition)
    }

    private fun update(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        data: SharedPreferences,
        layout: Int,
    ): Long? {
        val now = Date()
        val midnight = Calendar.getInstance(kyiv).apply {
            time = now
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val startOfDay = midnight.timeInMillis
        midnight.add(Calendar.DAY_OF_MONTH, 1)
        val endOfDay = midnight.timeInMillis
        val group = data.json("widget_group_$id")
        val groupId = group?.optInt("id")
        val auth = data.getString("knu_widget_auth", null)
        val schedule = groupId?.let { data.json("widget_schedule_$it") }
            ?.takeIf { auth != null && it.optString("auth") == auth }
        val fetchError = groupId?.let { data.json("widget_error_$it") }
            ?.takeIf { auth != null && it.optString("auth") == auth }
            ?.optString("message")
        val updated = schedule?.optLong("updated") ?: 0
        val age = now.time - updated
        val hasSchedule = schedule != null && age < CACHE_LIMIT_MS
        val lessons = if (hasSchedule) parseLessons(schedule) else emptyList()
        val today = lessons.filter { it.start in startOfDay until endOfDay }
        val current = today.firstOrNull { now.time >= it.start && now.time < it.end }
        val next = today.firstOrNull { it.start > now.time }
        val error = when {
            group == null -> "Натисніть, щоб обрати групу"
            auth == null -> "Увійдіть у застосунок"
            hasSchedule -> ""
            fetchError != null -> fetchError
            schedule != null -> "Очікуємо свіжий розклад"
            else -> "Завантаження розкладу…"
        }

        val views = RemoteViews(context.packageName, layout).apply {
            setTextViewText(R.id.widget_title, group?.optString("name") ?: "Розклад КНУ")
            setTextViewText(R.id.widget_subtitle, format("dd.MM").format(now))
            setTextViewText(R.id.widget_current_subject, current?.subject ?: when {
                today.isEmpty() -> "Сьогодні пар немає"
                now.time < today.first().start -> "Пари ще не почалися"
                now.time >= today.maxOf { it.end } -> "На сьогодні все"
                else -> "Перерва"
            })
            setViewVisibility(R.id.widget_next_section, if (next == null) View.GONE else View.VISIBLE)
            showText(R.id.widget_next_subject, next?.subject.orEmpty())
            showText(R.id.widget_current_time, current?.time.orEmpty())
            showText(R.id.widget_next_time, next?.time.orEmpty())
            showText(R.id.widget_current_meta,
                if (layout == R.layout.widget_large) current?.meta.orEmpty() else "")
            showText(R.id.widget_next_meta,
                if (layout == R.layout.widget_large) next?.meta.orEmpty() else "")
            showText(R.id.widget_updated, when {
                !hasSchedule -> ""
                fetchError != null || age >= STALE_AFTER_MS ->
                    "Дані " + format("dd.MM HH:mm").format(Date(updated))
                else -> "Оновлено " + format("HH:mm").format(Date(updated))
            })
            showText(R.id.widget_error, error)
            setViewVisibility(R.id.widget_content, if (error.isEmpty()) View.VISIBLE else View.GONE)
            setOnClickPendingIntent(R.id.widget_root, openApp(
                context, id,
                if (group == null) MainActivity.ACTION_WIDGET_SETUP else MainActivity.ACTION_WIDGET_OPEN,
            ))
            setOnClickPendingIntent(
                R.id.widget_settings,
                openApp(context, id, MainActivity.ACTION_WIDGET_SETUP),
            )
        }
        manager.updateAppWidget(id, views)

        return if (hasSchedule) {
            sequenceOf(endOfDay, updated + CACHE_LIMIT_MS)
                .plus(today.asSequence().flatMap { sequenceOf(it.start, it.end) })
                .filter { it > now.time }
                .minOrNull()
        } else null
    }

    private fun parseLessons(schedule: JSONObject?): List<Lesson> {
        val entries = schedule?.optJSONArray("lessons") ?: return emptyList()
        val parser = format("dd.MM.yyyy HH:mm").apply { isLenient = false }
        return (0 until entries.length()).mapNotNull { index ->
            val row = entries.optJSONObject(index) ?: return@mapNotNull null
            val date = row.optString("date")
            val start = row.optString("start")
            val end = row.optString("end")
            val startTime = runCatching { parser.parse("$date $start")?.time }.getOrNull()
            val endTime = runCatching { parser.parse("$date $end")?.time }.getOrNull()
            if (startTime == null || endTime == null || endTime <= startTime) return@mapNotNull null
            Lesson(startTime, endTime, "$start–$end", row.optString("subject"), row.optString("meta"))
        }.sortedBy { it.start }
    }

    private fun format(pattern: String) = SimpleDateFormat(pattern, locale).apply { timeZone = kyiv }

    private fun SharedPreferences.json(key: String): JSONObject? {
        val value = getString(key, null) ?: return null
        return try {
            JSONObject(value)
        } catch (_: JSONException) {
            null
        }
    }

    private fun RemoteViews.showText(view: Int, text: String) {
        setTextViewText(view, text)
        setViewVisibility(view, if (text.isEmpty()) View.GONE else View.VISIBLE)
    }

    private fun openApp(context: Context, id: Int, action: String): PendingIntent =
        PendingIntent.getActivity(
            context,
            id,
            Intent(context, MainActivity::class.java)
                .setAction(action)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    fun canScheduleExactly(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

    private fun scheduleTransition(context: Context, at: Long?) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val event = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, WidgetClockReceiver::class.java).setAction(WidgetClockReceiver.REFRESH),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        if (at == null) {
            alarms.cancel(event)
            return
        }
        try {
            if (canScheduleExactly(context)) {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, event)
                return
            }
        } catch (_: SecurityException) {
            // The user may revoke access between the check and scheduling.
        }
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, event)
    }
}
