package app.fiveam

import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.os.Build
import android.graphics.Paint
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService

class ScheduleWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory {
        val kind = intent.getStringExtra(FiveamWidgets.EXTRA_KIND) ?: FiveamWidgets.KIND_KPI
        val id = intent.getIntExtra(
            android.appwidget.AppWidgetManager.EXTRA_APPWIDGET_ID,
            android.appwidget.AppWidgetManager.INVALID_APPWIDGET_ID
        )
        return WidgetRowsFactory(applicationContext, kind, id)
    }
}

/** Rows of one widget for the current day. */
class WidgetRowsFactory(
    private val context: Context,
    private val kind: String,
    private val widgetId: Int,
) : RemoteViewsService.RemoteViewsFactory {
    private var items: List<FiveamWidgets.Item> = emptyList()
    private var compact = false
    // Once per load, not per row: each read builds a Calendar and reads prefs.
    private var planDay = ""
    private var badges: Map<String, String> = emptyMap()

    override fun onCreate() = load()
    override fun onDataSetChanged() = load()
    override fun onDestroy() {
        items = emptyList()
    }

    private fun load() {
        items = FiveamWidgets.dayFor(context, kind).items
        compact = FiveamWidgets.isCompact(context, widgetId)
        if (kind == FiveamWidgets.KIND_KPI) {
            val p = FiveamWidgets.prefs(context)
            badges = listOf("kpiLecture", "kpiLab", "kpiPractice")
                .mapNotNull { k -> p.getString(k, null)?.let { k to it } }
                .toMap()
        } else {
            planDay = FiveamWidgets.planDayKey(context)
        }
    }

    override fun getCount(): Int = items.size

    override fun getViewAt(position: Int): RemoteViews? {
        val item = items.getOrNull(position) ?: return null
        val kpi = kind == FiveamWidgets.KIND_KPI
        val layout = when {
            kpi && compact -> R.layout.widget_kpi_item_compact
            kpi -> R.layout.widget_kpi_item
            compact -> R.layout.widget_plan_item_compact
            else -> R.layout.widget_plan_item
        }
        val v = RemoteViews(context.packageName, layout)
        v.setTextViewText(R.id.item_subject, item.title)

        if (kpi) {
            // Card and label colours by pair type, as in the KPI schedule.
            val (bg, accent, label) = kpiStyle(item.type)
            tintCard(v, bg)
            v.setTextViewText(R.id.item_start_time, item.start)
            if (!compact) {
                v.setTextViewText(R.id.item_type, label)
                v.setTextColor(R.id.item_type, accent)
                v.setViewVisibility(R.id.item_type, if (label.isEmpty()) View.GONE else View.VISIBLE)
                v.setTextViewText(R.id.item_end_time, item.end)
                v.setTextViewText(R.id.item_teacher, item.teacher)
                v.setViewVisibility(R.id.item_teacher, if (item.teacher.isEmpty()) View.GONE else View.VISIBLE)
                v.setTextViewText(R.id.item_room, item.room)
                v.setViewVisibility(R.id.item_room, if (item.room.isEmpty()) View.GONE else View.VISIBLE)
            }
            // The link button is its own tap target: it opens the link
            // directly; the rest of the row opens the app.
            if (item.url.isNotEmpty()) {
                v.setViewVisibility(R.id.item_link, View.VISIBLE)
                v.setContentDescription(
                    R.id.item_link,
                    FiveamWidgets.label(context, "widgetOpenLink", R.string.widget_open_link)
                )
                v.setOnClickFillInIntent(
                    R.id.item_link, Intent().putExtra(FiveamWidgets.EXTRA_URL, item.url)
                )
            } else {
                v.setViewVisibility(R.id.item_link, View.GONE)
            }
        } else {
            // The item's own colour: a light card with a coloured stripe.
            val c = if (item.color != 0) item.color else 0xFF6C8CFF.toInt()
            tintCard(v, tint(c))
            v.setInt(R.id.item_stripe, "setColorFilter", c)
            // The circle is its own tap target: it marks the item done.
            if (item.id.isNotEmpty()) {
                v.setOnClickFillInIntent(
                    R.id.item_check,
                    Intent().putExtra(FiveamWidgets.EXTRA_DONE_ID, item.id)
                        .putExtra(FiveamWidgets.EXTRA_DONE_DAY, planDay)
                )
            }
            v.setImageViewResource(
                R.id.item_check,
                if (item.done) R.drawable.widget_plan_done else R.drawable.widget_plan_open
            )
            v.setContentDescription(
                R.id.item_check,
                if (item.done) {
                    FiveamWidgets.label(context, "widgetMarkUndone", R.string.widget_mark_undone)
                } else {
                    FiveamWidgets.label(context, "widgetMarkDone", R.string.widget_mark_done)
                }
            )
            v.setInt(
                R.id.item_subject, "setPaintFlags",
                if (item.done) Paint.STRIKE_THRU_TEXT_FLAG or Paint.ANTI_ALIAS_FLAG
                else Paint.ANTI_ALIAS_FLAG
            )
            v.setTextColor(R.id.item_subject, if (item.done) 0xFF6B7280.toInt() else 0xFF16191E.toInt())
            if (compact) {
                v.setTextViewText(R.id.item_start_time, item.start)
            } else {
                val time = if (item.end.isNotEmpty()) "${item.start}–${item.end}" else item.start
                val sub = if (item.teacher.isNotEmpty()) "$time · ${item.teacher}" else time
                v.setTextViewText(R.id.item_teacher, sub)
            }
        }

        // Row tap: open the matching screen in the app.
        v.setOnClickFillInIntent(
            R.id.item_root, Intent().putExtra(FiveamWidgets.EXTRA_OPEN, kind)
        )
        return v
    }

    /** Tints the rounded card; Android 11 and older keep the white card. */
    private fun tintCard(v: RemoteViews, color: Int) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            v.setColorStateList(R.id.item_card, "setBackgroundTintList", ColorStateList.valueOf(color))
        }
    }

    /** Background, label colour and label of a KPI pair type. */
    private fun kpiStyle(type: String): Triple<Int, Int, String> {
        val t = type.lowercase()
        // Badge text in the app language (sent by the app with the data).
        val ukrainian = java.util.Locale.getDefault().language == "uk"
        fun badge(key: String, uk: String, en: String) = badges[key] ?: if (ukrainian) uk else en
        return when {
            t.startsWith("лек") || t.startsWith("lec") -> Triple(0xFFE6E3FA.toInt(), 0xFF4B3FB5.toInt(), badge("kpiLecture", "ЛЕКЦІЯ", "LECTURE"))
            t.startsWith("лаб") || t.startsWith("lab") -> Triple(0xFFF6EBCB.toInt(), 0xFFA0521C.toInt(), badge("kpiLab", "ЛАБОРАТОРНА", "LAB"))
            t.startsWith("прак") || t.startsWith("prac") -> Triple(0xFFFCE6EA.toInt(), 0xFFC62836.toInt(), badge("kpiPractice", "ПРАКТИКА", "PRACTICE"))
            else -> Triple(0xFFECEFF4.toInt(), 0xFF4A505A.toInt(), type.uppercase())
        }
    }

    /** A light card colour from an item colour (88% white). */
    private fun tint(c: Int): Int {
        fun mix(x: Int) = (x + (255 - x) * 0.86).toInt().coerceIn(0, 255)
        val r = mix((c shr 16) and 0xFF)
        val g = mix((c shr 8) and 0xFF)
        val b = mix(c and 0xFF)
        return (0xFF shl 24) or (r shl 16) or (g shl 8) or b
    }

    override fun getLoadingView(): RemoteViews? = null
    override fun getViewTypeCount(): Int = 2
    override fun getItemId(position: Int): Long = position.toLong()
    override fun hasStableIds(): Boolean = false
}
