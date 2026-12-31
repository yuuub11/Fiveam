package app.fiveam

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

object NativeLogic {
    val LAUNCHER_ALIASES: Map<String, String> = linkedMapOf(
        "dark" to "IconDark",
        "light" to "IconLight",
        "accent" to "IconAccent",
    )

    fun launcherAlias(name: String?): String? = LAUNCHER_ALIASES[name]

    fun dayKey(c: Calendar): String = String.format(
        Locale.US, "%04d-%02d-%02d",
        c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH)
    )

    fun widgetDay(now: Calendar, kind: String, dayStartMinutes: Int): Calendar {
        val c = now.clone() as Calendar
        if (kind == FiveamWidgets.KIND_PLAN) {
            val nowMin = c.get(Calendar.HOUR_OF_DAY) * 60 + c.get(Calendar.MINUTE)
            if (nowMin < dayStartMinutes) c.add(Calendar.DAY_OF_YEAR, -1)
        }
        return c
    }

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

    fun lockMinutes(leftMs: Long): Long = (leftMs.coerceAtLeast(0L) + 59_999L) / 60_000L

    fun lockNextDelay(leftMs: Long): Long? {
        if (leftMs <= 0L) return null
        val toNext = leftMs % 60_000L
        return if (toNext == 0L) 60_000L else toNext + 50L
    }

    fun clearPendingDone(rawJson: String?, count: Int): String? {
        val all = JSONArray(rawJson ?: "[]")
        val n = count.coerceIn(0, all.length())
        val rest = JSONArray()
        for (i in n until all.length()) rest.put(all.get(i))
        return if (rest.length() == 0) null else rest.toString()
    }

    fun applyPendingDone(planJson: String, pendingJson: String?): String {
        if (pendingJson == null) return planJson
        return try {
            val plan = JSONObject(planJson)
            val pending = JSONArray(pendingJson)
            for (i in 0 until pending.length()) {
                val mark = pending.optJSONObject(i) ?: continue
                if (!mark.optBoolean("done")) continue
                val items = plan.optJSONObject(mark.optString("day"))
                    ?.optJSONArray("items") ?: continue
                for (j in 0 until items.length()) {
                    val item = items.optJSONObject(j) ?: continue
                    if (item.optString("id") == mark.optString("id")) item.put("done", "1")
                }
            }
            plan.toString()
        } catch (_: JSONException) {
            planJson
        }
    }

    fun appendPendingDone(rawJson: String?, id: String, day: String, done: Boolean): String {
        val pending = try {
            JSONArray(rawJson ?: "[]")
        } catch (_: org.json.JSONException) {
            JSONArray()
        }
        pending.put(JSONObject().put("id", id).put("day", day).put("done", done))
        return pending.toString()
    }

    val PHONE_APPS = setOf(
        "com.android.phone",
        "com.android.server.telecom",
        "com.android.incallui",
        "com.android.contacts",
        "com.google.android.contacts",
        "com.samsung.android.incallui",
        "com.samsung.android.dialer",
        "com.samsung.android.app.contacts",
    )
    const val UNWATCHED_PHONE_MS = 60_000L

    fun staysUnlocked(
        foreground: String?,
        openApps: Set<String>,
        inCall: Boolean,
        watched: Boolean,
        openForMs: Long,
    ): Boolean = when {
        inCall -> true
        !watched -> openForMs < UNWATCHED_PHONE_MS
        else -> foreground == null || foreground in openApps
    }

    fun savedAlarmKey(id: String): String = "android_alarm_manager/persistent_alarm_$id"

    fun isPastAlarm(saved: String?, cutoffMs: Long): Boolean {
        if (saved == null) return false
        return try {
            val alarm = JSONObject(saved)
            val start = alarm.optLong("startMillis", -1L)
            !alarm.optBoolean("repeating", false) && start in 1 until cutoffMs
        } catch (_: JSONException) {
            false
        }
    }

    fun withoutDone(day: FiveamWidgets.Day): FiveamWidgets.Day {
        val open = day.items.filterNot { it.done }
        return day.copy(items = open, allDone = open.isEmpty() && day.items.isNotEmpty())
    }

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
