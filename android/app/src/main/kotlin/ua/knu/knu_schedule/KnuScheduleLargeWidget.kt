package ua.knu.knu_schedule

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import es.antonborri.home_widget.HomeWidgetProvider

class KnuScheduleLargeWidget : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        KnuScheduleWidgetRenderer.update(
            context,
            appWidgetManager,
            appWidgetIds,
            widgetData,
            R.layout.widget_large
        )
    }
}
