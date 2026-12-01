package ua.knu.knu_schedule

import android.appwidget.AppWidgetManager
import android.content.Context
import es.antonborri.home_widget.HomeWidgetPlugin
import android.appwidget.AppWidgetProvider

abstract class KnuScheduleWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        KnuScheduleWidgetRenderer.redrawAll(context)
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        val settings = HomeWidgetPlugin.getData(context).edit()
        for (id in appWidgetIds) {
            settings.remove("widget_group_$id")
        }
        settings.apply()
        KnuScheduleWidgetRenderer.redrawAll(context)
        super.onDeleted(context, appWidgetIds)
    }

    override fun onRestored(context: Context, oldWidgetIds: IntArray, newWidgetIds: IntArray) {
        val settings = HomeWidgetPlugin.getData(context)
        val edit = settings.edit()
        for ((old, new) in oldWidgetIds.zip(newWidgetIds)) {
            if (old != new) {
                edit.remove("widget_group_$old")
                edit.putString("widget_group_$new", settings.getString("widget_group_$old", null))
            }
        }
        edit.apply()
    }
}
