package ua.knu.knu_schedule

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class WidgetClockReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        KnuScheduleWidgetRenderer.redrawAll(context)
    }

    companion object {
        const val REFRESH = "ua.knu.knu_schedule.WIDGET_CLOCK"
    }
}
