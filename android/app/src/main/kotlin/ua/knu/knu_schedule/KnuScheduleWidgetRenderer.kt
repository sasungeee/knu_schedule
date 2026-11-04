package ua.knu.knu_schedule

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent

internal object KnuScheduleWidgetRenderer {
    fun update(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
        layoutId: Int
    ) {
        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, layoutId).apply {
                val title = widgetData.getString("title", "Розклад КНУ") ?: "Розклад КНУ"
                val subtitle = widgetData.getString("subtitle", "") ?: ""
                val error = widgetData.getString("error", "") ?: ""
                val updated = widgetData.getString("updated_at", "") ?: ""
                val currentSubject = widgetData.getString("current_subject", "Завантаження…") ?: ""
                val currentTime = widgetData.getString("current_time", "") ?: ""
                val currentMeta = widgetData.getString("current_meta", "") ?: ""
                val nextSubject = widgetData.getString("next_subject", "") ?: ""
                val nextTime = widgetData.getString("next_time", "") ?: ""
                val nextMeta = widgetData.getString("next_meta", "") ?: ""

                setTextViewText(R.id.widget_title, title)
                setTextViewText(R.id.widget_subtitle, subtitle)
                setTextViewText(R.id.widget_updated, if (updated.isNotEmpty()) "оновлено $updated" else "")
                setTextViewText(R.id.widget_current_subject, currentSubject)
                setTextViewText(R.id.widget_current_time, currentTime)
                setTextViewText(R.id.widget_current_meta, currentMeta)
                setTextViewText(R.id.widget_next_subject, nextSubject)
                setTextViewText(R.id.widget_next_time, nextTime)
                setTextViewText(R.id.widget_next_meta, nextMeta)

                setViewVisibility(
                    R.id.widget_current_time,
                    if (currentTime.isEmpty()) View.GONE else View.VISIBLE
                )
                setViewVisibility(
                    R.id.widget_current_meta,
                    if (layoutId == R.layout.widget_small || currentMeta.isEmpty()) View.GONE else View.VISIBLE
                )
                setViewVisibility(
                    R.id.widget_next_time,
                    if (nextTime.isEmpty()) View.GONE else View.VISIBLE
                )
                setViewVisibility(
                    R.id.widget_next_meta,
                    if (layoutId == R.layout.widget_small || nextMeta.isEmpty()) View.GONE else View.VISIBLE
                )

                val hasError = error.isNotEmpty()
                setViewVisibility(R.id.widget_error, if (hasError) View.VISIBLE else View.GONE)
                setTextViewText(R.id.widget_error, error)
                setViewVisibility(R.id.widget_content, if (hasError) View.GONE else View.VISIBLE)

                val widgetGroupName = widgetData.getString("widget_group_name", null)
                val hasWidgetGroup = !widgetGroupName.isNullOrBlank()
                val clickIntent = if (hasWidgetGroup) {
                    HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java)
                } else {
                    val intent = Intent(context, MainActivity::class.java).apply {
                        action = MainActivity.ACTION_WIDGET_SETUP
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP
                    }
                    PendingIntent.getActivity(
                        context,
                        widgetId,
                        intent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                }
                setOnClickPendingIntent(R.id.widget_root, clickIntent)
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
