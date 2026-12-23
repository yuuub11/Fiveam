package app.fiveam

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.util.Calendar

/**
 * Data and drawing shared by the two home-screen widgets.
 *
 * The app sends 14 days of data (see AndroidWidgetService in Dart). The
 * widget picks the current day itself: classes change at 00:00, the plan at
 * the logical day start. An alarm wakes the widgets at the next change, so
 * they never show yesterday.
 */
object FiveamWidgets {
    const val PREFS = "ScheduleWidgetPrefs"
    const val KIND_KPI = "kpi"
    const val KIND_PLAN = "plan"
    const val EXTRA_KIND = "fiveam_widget_kind"
    const val EXTRA_OPEN = "fiveam_open"
    const val EXTRA_URL = "fiveam_url"
    const val EXTRA_DONE_ID = "fiveam_done_id"
    const val EXTRA_DONE_DAY = "fiveam_done_day"
    const val ACTION_REFRESH = "app.fiveam.action.REFRESH_WIDGETS"

    data class Item(
        val start: String,
        val end: String,
        val title: String,
        val teacher: String,
        val room: String,
        val url: String,
        val done: Boolean,
        /** Plan item id (slot id); KPI pairs have none. */
        val id: String = "",
        /** KPI pair type ("Лек", "Прак", "Лаб") for the card colour. */
        val type: String = "",
        /** Plan item colour (ARGB), 0 = default. */
        val color: Int = 0,
    )

    data class Day(
        val dayName: String,
        val dateText: String,
        val items: List<Item>,
        val stale: Boolean,
    )

    fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun label(context: Context, key: String, fallback: String): String =
        prefs(context).getString(key, null) ?: fallback

    /** The text in the app language; [res] until the app has sent it. */
    fun label(context: Context, key: String, res: Int): String =
        prefs(context).getString(key, null) ?: context.getString(res)

    private fun dayKey(c: Calendar): String = NativeLogic.dayKey(c)

    /** Calendar day for classes; logical day (day start offset) for the plan. */
    private fun currentDay(context: Context, kind: String): Calendar =
        NativeLogic.widgetDay(
            Calendar.getInstance(), kind,
            prefs(context).getInt("dayStartMinutes", 5 * 60)
        )

    fun dayFor(context: Context, kind: String): Day {
        val json = prefs(context).getString("${kind}Json", null)
        val key = dayKey(currentDay(context, kind))
        // No data for today: the app was not opened for 14 days.
        return NativeLogic.parseDay(json, key) ?: Day("", "", emptyList(), true)
    }

    /**
     * A tap on a plan item's circle: flips "done" in the widget data at once
     * and queues the change; the app applies it to its data on next start
     * or return ("takePendingDone").
     */
    fun toggleDone(context: Context, id: String, day: String) {
        if (id.isEmpty() || day.isEmpty()) return
        val p = prefs(context)
        try {
            val root = JSONObject(p.getString("planJson", null) ?: return)
            val items = root.optJSONObject(day)?.optJSONArray("items") ?: return
            var newDone: Boolean? = null
            for (i in 0 until items.length()) {
                val o = items.getJSONObject(i)
                if (o.optString("id") == id) {
                    newDone = o.optString("done").isEmpty()
                    o.put("done", if (newDone) "1" else "")
                }
            }
            if (newDone == null) return
            val pending = NativeLogic.appendPendingDone(
                p.getString("pendingDone", null), id, day, newDone
            )
            // commit: the tap activity closes at once, and a killed process
            // would lose the mark.
            p.edit().putString("planJson", root.toString())
                .putString("pendingDone", pending).commit()
        } catch (_: Exception) {
            return
        }
        refreshAll(context)
    }

    /** Day key of the plan widget's current day (logical day). */
    fun planDayKey(context: Context): String = dayKey(currentDay(context, KIND_PLAN))

    private fun ids(context: Context, cls: Class<*>): IntArray =
        AppWidgetManager.getInstance(context)
            .getAppWidgetIds(ComponentName(context, cls))

    /** Redraws every placed widget of both kinds and sets the next wake-up. */
    fun refreshAll(context: Context) {
        val m = AppWidgetManager.getInstance(context)
        for (id in ids(context, ScheduleWidgetProvider::class.java)) draw(context, m, id, KIND_KPI)
        for (id in ids(context, PlanWidgetProvider::class.java)) draw(context, m, id, KIND_PLAN)
        scheduleNext(context)
    }

    /** Redraws the given widgets of one kind and sets the next wake-up. */
    fun refresh(context: Context, kind: String, widgetIds: IntArray) {
        val m = AppWidgetManager.getInstance(context)
        for (id in widgetIds) draw(context, m, id, kind)
        scheduleNext(context)
    }

    /** A 2x2-size widget: fewer lines, a smaller link button. */
    fun isCompact(context: Context, widgetId: Int): Boolean {
        val o = AppWidgetManager.getInstance(context).getAppWidgetOptions(widgetId)
        val w = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
        val h = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 180)
        return w < 200 || h < 140
    }

    private fun draw(context: Context, m: AppWidgetManager, widgetId: Int, kind: String) {
        val day = dayFor(context, kind)
        val layout = if (kind == KIND_KPI) R.layout.widget_kpi_layout else R.layout.widget_plan_layout
        val views = RemoteViews(context.packageName, layout)
        val compact = isCompact(context, widgetId)
        views.setViewVisibility(
            R.id.widget_date_text, if (compact) View.GONE else View.VISIBLE
        )
        // Texts before the app first sent its own (in the app language):
        // they follow the phone language.
        val uk = java.util.Locale.getDefault().language == "uk"
        val title = if (kind == KIND_KPI) label(context, "kpiTitle", if (uk) "Розклад" else "Schedule")
        else label(context, "planTitle", if (uk) "План дня" else "Day plan")
        // Small widget: one line "Wednesday, 18 November"; big: two lines.
        views.setTextViewText(
            R.id.widget_day_name,
            when {
                day.stale -> title
                compact -> "${day.dayName}, ${day.dateText}"
                else -> day.dayName
            }
        )
        views.setTextViewText(R.id.widget_date_text, if (day.stale) "Fiveam" else day.dateText)

        val empty = when {
            day.stale -> label(
                context, "stale",
                if (uk) "Відкрийте Fiveam, щоб оновити" else "Open Fiveam to refresh"
            )
            kind == KIND_KPI -> label(
                context, "kpiEmpty", if (uk) "Сьогодні пар немає" else "No classes today"
            )
            else -> label(
                context, "planEmpty",
                if (uk) "На сьогодні планів немає" else "Nothing planned today"
            )
        }
        views.setTextViewText(R.id.widget_empty_text, empty)
        val hasItems = day.items.isNotEmpty()
        views.setViewVisibility(R.id.widget_empty_text, if (hasItems) View.GONE else View.VISIBLE)
        views.setViewVisibility(R.id.widget_list_view, if (hasItems) View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.widget_spacer, if (hasItems) View.VISIBLE else View.GONE)

        val service = Intent(context, ScheduleWidgetService::class.java).apply {
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
            putExtra(EXTRA_KIND, kind)
            // Unique data, so each widget gets its own list factory.
            data = Uri.parse("fiveam-widget://$kind/$widgetId")
        }
        views.setRemoteAdapter(R.id.widget_list_view, service)

        // Tap on the widget: open the matching screen in the app.
        val open = Intent(context, MainActivity::class.java).apply {
            putExtra(EXTRA_OPEN, kind)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openPi = PendingIntent.getActivity(
            context, if (kind == KIND_KPI) 10 else 20, open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        views.setOnClickPendingIntent(R.id.widget_root, openPi)
        // Empty space under the rows and the "no classes" text open it too.
        views.setOnClickPendingIntent(R.id.widget_spacer, openPi)
        views.setOnClickPendingIntent(R.id.widget_empty_text, openPi)

        // Taps on rows: a fill-in adds the target (screen or link). The
        // template must be mutable for fill-ins; it is explicit, so only our
        // own trampoline activity can receive it.
        val tpl = Intent(context, WidgetClickActivity::class.java)
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            flags = flags or PendingIntent.FLAG_MUTABLE
        }
        val tplPi = PendingIntent.getActivity(
            context, if (kind == KIND_KPI) 11 else 21, tpl, flags
        )
        views.setPendingIntentTemplate(R.id.widget_list_view, tplPi)

        m.updateAppWidget(widgetId, views)
        m.notifyAppWidgetViewDataChanged(widgetId, R.id.widget_list_view)
    }

    // The wake-up goes to a private receiver: the widget providers must be
    // exported for the launcher, so any app could send them this action.
    private fun refreshIntent(context: Context, flags: Int): PendingIntent? =
        PendingIntent.getBroadcast(
            context, 30,
            Intent(context, WidgetRefreshReceiver::class.java).setAction(ACTION_REFRESH),
            flags or PendingIntent.FLAG_IMMUTABLE
        )

    /** Cancels the wake-up older versions set on the exported provider. */
    private fun cancelLegacyRefresh(context: Context, am: AlarmManager) {
        val old = PendingIntent.getBroadcast(
            context, 30,
            Intent(context, ScheduleWidgetProvider::class.java).setAction(ACTION_REFRESH),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        ) ?: return
        am.cancel(old)
        old.cancel()
    }

    /**
     * Next 00:00 (classes) or next day start (plan), whichever is first, only
     * for the widget kinds placed on the home screen. No widget: no wake-up.
     */
    private fun scheduleNext(context: Context) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        cancelLegacyRefresh(context, am)
        val hasKpi = ids(context, ScheduleWidgetProvider::class.java).isNotEmpty()
        val hasPlan = ids(context, PlanWidgetProvider::class.java).isNotEmpty()
        if (!hasKpi && !hasPlan) {
            refreshIntent(context, PendingIntent.FLAG_NO_CREATE)?.let { am.cancel(it) }
            return
        }
        val pi = refreshIntent(context, PendingIntent.FLAG_UPDATE_CURRENT) ?: return
        val at = NativeLogic.nextWidgetRefresh(
            Calendar.getInstance(), hasKpi, hasPlan,
            prefs(context).getInt("dayStartMinutes", 5 * 60)
        ) ?: return
        try {
            val exact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()
            if (exact) am.setExactAndAllowWhileIdle(AlarmManager.RTC, at, pi)
            else am.setAndAllowWhileIdle(AlarmManager.RTC, at, pi)
        } catch (_: Exception) {
            // The fallback can fail too (alarm limit on some phones): a crash
            // here would kill the widget receiver.
            try {
                am.set(AlarmManager.RTC, at, pi)
            } catch (_: Exception) {}
        }
    }

    /** Stops the wake-up when the last widget is removed. */
    fun cancelIfUnused(context: Context) {
        if (ids(context, ScheduleWidgetProvider::class.java).isNotEmpty() ||
            ids(context, PlanWidgetProvider::class.java).isNotEmpty()
        ) return
        val am = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val pi = refreshIntent(context, PendingIntent.FLAG_NO_CREATE) ?: return
        am.cancel(pi)
    }
}

/** Shared behaviour of both widget receivers. */
abstract class FiveamWidgetProvider : AppWidgetProvider() {
    /** KIND_KPI or KIND_PLAN: each receiver draws only its own widgets. */
    abstract val kind: String

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        // Only the widgets Android asked for, not both kinds.
        FiveamWidgets.refresh(context, kind, appWidgetIds)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            // Only this receiver lists the system events (the plan one does
            // not), so it redraws both kinds. ACTION_REFRESH is not handled
            // here any more: see WidgetRefreshReceiver.
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_DATE_CHANGED,
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED -> FiveamWidgets.refreshAll(context)
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: android.os.Bundle
    ) {
        // Resized: switch between the small and the full layout.
        FiveamWidgets.refresh(context, kind, intArrayOf(appWidgetId))
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        FiveamWidgets.cancelIfUnused(context)
    }
}

/** The app's own day-change wake-up for both widget kinds (not exported). */
class WidgetRefreshReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == FiveamWidgets.ACTION_REFRESH) {
            FiveamWidgets.refreshAll(context)
        }
    }
}

/** "KPI schedule" widget (class name kept, so placed widgets keep working). */
class ScheduleWidgetProvider : FiveamWidgetProvider() {
    override val kind = FiveamWidgets.KIND_KPI
}

/** "Day plan" widget. */
class PlanWidgetProvider : FiveamWidgetProvider() {
    override val kind = FiveamWidgets.KIND_PLAN
}
