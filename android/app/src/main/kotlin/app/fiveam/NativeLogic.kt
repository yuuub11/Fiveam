package app.fiveam

import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

/**
 * Pure logic of the widgets and the Deep Work lock screen: no Context,
 * RemoteViews or Activity, so JVM unit tests (src/test) can run it.
 * FiveamWidgets and MainActivity call these functions.
 */
object NativeLogic {
    /** Launcher icon name -> activity alias in AndroidManifest.xml. */
    val LAUNCHER_ALIASES: Map<String, String> = linkedMapOf(
        "dark" to "IconDark",
        "light" to "IconLight",
        "accent" to "IconAccent",
    )

    /** The alias of a launcher icon name, or null for an unknown name. */
    fun launcherAlias(name: String?): String? = LAUNCHER_ALIASES[name]

    /** "yyyy-MM-dd" of [c] (the key of the widget JSON). */
    fun dayKey(c: Calendar): String = String.format(
        Locale.US, "%04d-%02d-%02d",
        c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH)
    )

    /**
     * The day a widget shows at [now]: the calendar day for classes, the
     * logical day for the plan (before [dayStartMinutes] it is still the
     * day before). Wall-clock test, as LogicalDateHelper does: subtracting
     * minutes gives the wrong day on a daylight-saving change night.
     */
    fun widgetDay(now: Calendar, kind: String, dayStartMinutes: Int): Calendar {
        val c = now.clone() as Calendar
        if (kind == FiveamWidgets.KIND_PLAN) {
            val nowMin = c.get(Calendar.HOUR_OF_DAY) * 60 + c.get(Calendar.MINUTE)
            if (nowMin < dayStartMinutes) c.add(Calendar.DAY_OF_YEAR, -1)
        }
        return c
    }

    /**
     * When the widgets must redraw next: 00:00:05 (classes) or the next
     * day start + 5 s (plan), whichever comes first among the placed kinds.
     * Null when no widget is placed. Calendar fields, not added
     * milliseconds: a 23- or 25-hour day still lands on the wall clock.
     */
    fun nextWidgetRefresh(
        now: Calendar,
        hasKpi: Boolean,
        hasPlan: Boolean,
        dayStartMinutes: Int,
    ): Long? {
        if (!hasKpi && !hasPlan) return null
        val midnight = (now.clone() as Calendar).apply {
            add(Calendar.DAY_OF_YEAR, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 5)
            set(Calendar.MILLISECOND, 0)
        }
        val dayStart = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, dayStartMinutes / 60)
            set(Calendar.MINUTE, dayStartMinutes % 60)
            set(Calendar.SECOND, 5)
            set(Calendar.MILLISECOND, 0)
            if (!after(now)) add(Calendar.DAY_OF_YEAR, 1)
        }
        return when {
            hasKpi && hasPlan -> minOf(midnight.timeInMillis, dayStart.timeInMillis)
            hasKpi -> midnight.timeInMillis
            else -> dayStart.timeInMillis
        }
    }

    /** Minutes shown on the lock screen: rounded up, like the Dart screen. */
    fun lockMinutes(leftMs: Long): Long = (leftMs.coerceAtLeast(0L) + 59_999L) / 60_000L

    /**
     * Delay to the next lock screen tick: the moment the shown minute
     * changes (+50 ms), a full minute on an exact boundary, null when the
     * time is up.
     */
    fun lockNextDelay(leftMs: Long): Long? {
        if (leftMs <= 0L) return null
        val toNext = leftMs % 60_000L
        return if (toNext == 0L) 60_000L else toNext + 50L
    }

    /**
     * The queue of widget taps after the app applied the first [count]:
     * the JSON text to keep, or null when nothing is left (the key goes).
     * A broken queue throws JSONException, as before (the caller reports).
     */
    fun clearPendingDone(rawJson: String?, count: Int): String? {
        val all = JSONArray(rawJson ?: "[]")
        val n = count.coerceIn(0, all.length())
        val rest = JSONArray()
        for (i in n until all.length()) rest.put(all.get(i))
        return if (rest.length() == 0) null else rest.toString()
    }

    /** The queue with one more tap ([id] on [day] is now [done]). */
    fun appendPendingDone(rawJson: String?, id: String, day: String, done: Boolean): String {
        // A damaged queue must not block every later tap.
        val pending = try {
            JSONArray(rawJson ?: "[]")
        } catch (_: org.json.JSONException) {
            JSONArray()
        }
        pending.put(JSONObject().put("id", id).put("day", day).put("done", done))
        return pending.toString()
    }

    /** The day [key] of the widget JSON, or null when it has none. */
    fun parseDay(json: String?, key: String): FiveamWidgets.Day? {
        if (json == null) return null
        return try {
            val d = JSONObject(json).optJSONObject(key) ?: return null
            val arr = d.optJSONArray("items") ?: JSONArray()
            val items = (0 until arr.length()).map { i ->
                val o = arr.getJSONObject(i)
                FiveamWidgets.Item(
                    start = o.optString("start"),
                    end = o.optString("end"),
                    title = o.optString("title"),
                    teacher = o.optString("teacher"),
                    room = o.optString("room"),
                    url = o.optString("url"),
                    done = o.optString("done").isNotEmpty(),
                    id = o.optString("id"),
                    type = o.optString("type"),
                    color = o.optLong("color", 0L).toInt(),
                )
            }
            FiveamWidgets.Day(d.optString("dayName"), d.optString("dateText"), items, false)
        } catch (_: Exception) {
            null
        }
    }
}
