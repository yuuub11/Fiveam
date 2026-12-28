package app.fiveam

import android.app.Activity
import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.os.Bundle
import android.widget.LinearLayout

class SmokeWidgetHostActivity : Activity() {
    private lateinit var host: AppWidgetHost

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        host = AppWidgetHost(this, 1)
        val manager = AppWidgetManager.getInstance(this)
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(24, 160, 24, 160)
        }
        for (cls in listOf(ScheduleWidgetProvider::class.java, PlanWidgetProvider::class.java)) {
            val provider = ComponentName(this, cls)
            val id = manager.getAppWidgetIds(provider).firstOrNull()
                ?: host.allocateAppWidgetId().also {
                    check(manager.bindAppWidgetIdIfAllowed(it, provider)) { "widget not bound" }
                }
            column.addView(
                host.createView(this, id, manager.getAppWidgetInfo(id)),
                LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f)
            )
        }
        setContentView(column)
    }

    override fun onStart() {
        super.onStart()
        host.startListening()
    }

    override fun onStop() {
        super.onStop()
        host.stopListening()
    }
}
