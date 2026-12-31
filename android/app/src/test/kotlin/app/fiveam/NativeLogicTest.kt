package app.fiveam

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

class NativeLogicTest {
    private val kyiv = TimeZone.getTimeZone("Europe/Kyiv")

    private fun at(y: Int, m: Int, d: Int, h: Int, min: Int, tz: TimeZone = kyiv): Calendar =
        Calendar.getInstance(tz).apply {
            clear()
            set(y, m - 1, d, h, min, 0)
        }

    private fun wall(ms: Long, tz: TimeZone = kyiv): String {
        val c = Calendar.getInstance(tz).apply { timeInMillis = ms }
        return String.format(
            "%s %02d:%02d:%02d", NativeLogic.dayKey(c),
            c.get(Calendar.HOUR_OF_DAY), c.get(Calendar.MINUTE), c.get(Calendar.SECOND)
        )
    }

    private val three = """[{"id":"a"},{"id":"b"},{"id":"c"}]"""

    @Test
    fun clearPendingDone_removesTheFirstCount() {
        val rest = NativeLogic.clearPendingDone(three, 2)
        assertEquals("c", JSONArray(rest).getJSONObject(0).getString("id"))
        assertEquals(1, JSONArray(rest).length())
    }

    @Test
    fun clearPendingDone_zeroOrNegativeKeepsAll() {
        assertEquals(3, JSONArray(NativeLogic.clearPendingDone(three, 0)).length())
        assertEquals(3, JSONArray(NativeLogic.clearPendingDone(three, -5)).length())
    }

    @Test
    fun clearPendingDone_countOverLengthEmptiesTheQueue() {
        assertNull(NativeLogic.clearPendingDone(three, 3))
        assertNull(NativeLogic.clearPendingDone(three, 99))
    }

    @Test
    fun clearPendingDone_nullOrEmptyQueue() {
        assertNull(NativeLogic.clearPendingDone(null, 1))
        assertNull(NativeLogic.clearPendingDone("[]", 0))
    }

    @Test(expected = JSONException::class)
    fun clearPendingDone_brokenJsonThrows() {
        NativeLogic.clearPendingDone("{not a list", 1)
    }

    private val plan =
        """{"2026-12-31":{"items":[{"id":"s1","done":""},{"id":"s2","done":""}]}}"""

    private fun doneMarks(json: String): List<String> {
        val items = JSONObject(json).getJSONObject("2026-12-31").getJSONArray("items")
        return (0 until items.length()).map { items.getJSONObject(it).getString("done") }
    }

    @Test
    fun applyPendingDone_keepsTheTapOverAnOlderPlan() {
        val tap = NativeLogic.appendPendingDone(null, "s2", "2026-12-31", true)
        assertEquals(listOf("", "1"), doneMarks(NativeLogic.applyPendingDone(plan, tap)))
    }

    @Test
    fun applyPendingDone_ignoresUnknownItemsAndDays() {
        val other = NativeLogic.appendPendingDone(null, "s9", "2026-12-31", true)
        val both = NativeLogic.appendPendingDone(other, "s1", "2026-01-01", true)
        assertEquals(listOf("", ""), doneMarks(NativeLogic.applyPendingDone(plan, both)))
    }

    @Test
    fun applyPendingDone_withoutAQueueOrWithABrokenOneKeepsThePlan() {
        assertEquals(plan, NativeLogic.applyPendingDone(plan, null))
        assertEquals(plan, NativeLogic.applyPendingDone(plan, "{broken"))
    }

    @Test
    fun appendPendingDone_addsAtTheEnd() {
        val once = NativeLogic.appendPendingDone(null, "s1", "2026-12-03", true)
        val twice = NativeLogic.appendPendingDone(once, "s2", "2026-12-03", false)
        val arr = JSONArray(twice)
        assertEquals(2, arr.length())
        assertEquals("s2", arr.getJSONObject(1).getString("id"))
        assertEquals(false, arr.getJSONObject(1).getBoolean("done"))
    }

    @Test
    fun launcherAlias_onlyKnownNames() {
        assertEquals("IconDark", NativeLogic.launcherAlias("dark"))
        assertEquals("IconLight", NativeLogic.launcherAlias("light"))
        assertEquals("IconAccent", NativeLogic.launcherAlias("accent"))
        assertNull(NativeLogic.launcherAlias("Dark"))
        assertNull(NativeLogic.launcherAlias(""))
        assertNull(NativeLogic.launcherAlias(null))
        assertNull(NativeLogic.launcherAlias("IconDark"))
    }

    @Test
    fun widgetDay_planBeforeDayStartIsYesterday() {
        val now = at(2026, 12, 3, 4, 59)
        assertEquals("2026-12-02", NativeLogic.dayKey(NativeLogic.widgetDay(now, "plan", 300)))
        assertEquals("2026-12-03", NativeLogic.dayKey(NativeLogic.widgetDay(now, "kpi", 300)))
        val after = at(2026, 12, 3, 5, 0)
        assertEquals("2026-12-03", NativeLogic.dayKey(NativeLogic.widgetDay(after, "plan", 300)))
    }

    @Test
    fun widgetDay_doesNotChangeTheGivenCalendar() {
        val now = at(2026, 12, 3, 1, 0)
        NativeLogic.widgetDay(now, "plan", 300)
        assertEquals(3, now.get(Calendar.DAY_OF_MONTH))
    }

    @Test
    fun nextRefresh_planAtDayStartKpiAtMidnight() {
        val now = at(2026, 12, 3, 12, 0)
        assertEquals("2026-12-04 05:00:05",
            wall(NativeLogic.nextWidgetRefresh(now, false, true, 300)!!))
        assertEquals("2026-12-04 00:00:05",
            wall(NativeLogic.nextWidgetRefresh(now, true, false, 300)!!))
        assertEquals("2026-12-04 00:00:05",
            wall(NativeLogic.nextWidgetRefresh(now, true, true, 300)!!))
        assertNull(NativeLogic.nextWidgetRefresh(now, false, false, 300))
    }

    @Test
    fun nextRefresh_beforeDayStartIsToday() {
        val now = at(2026, 12, 3, 2, 0)
        assertEquals("2026-12-03 05:00:05",
            wall(NativeLogic.nextWidgetRefresh(now, false, true, 300)!!))
        assertEquals("2026-12-03 05:00:05",
            wall(NativeLogic.nextWidgetRefresh(now, true, true, 300)!!))
    }

    @Test
    fun nextRefresh_daylightSavingNightsKeepTheWallClock() {
        val spring = at(2026, 3, 28, 12, 0)
        assertEquals("2026-03-29 05:00:05",
            wall(NativeLogic.nextWidgetRefresh(spring, false, true, 300)!!))
        assertEquals("2026-03-29 00:00:05",
            wall(NativeLogic.nextWidgetRefresh(spring, true, false, 300)!!))
        val autumn = at(2026, 10, 24, 12, 0)
        assertEquals("2026-10-25 05:00:05",
            wall(NativeLogic.nextWidgetRefresh(autumn, false, true, 300)!!))
    }

    @Test
    fun isPastAlarm_onlyForAFinishedOneTimeAlarm() {
        fun saved(start: Long, repeating: Boolean) =
            "{\"startMillis\":$start,\"repeating\":$repeating}"
        assertEquals("android_alarm_manager/persistent_alarm_42", NativeLogic.savedAlarmKey("42"))
        assertEquals(true, NativeLogic.isPastAlarm(saved(999L, false), 1000L))
        assertEquals(false, NativeLogic.isPastAlarm(saved(999L, true), 1000L))
        assertEquals(false, NativeLogic.isPastAlarm(saved(1000L, false), 1000L))
        assertEquals(false, NativeLogic.isPastAlarm("{broken", 1000L))
        assertEquals(false, NativeLogic.isPastAlarm(null, 1000L))
    }

    private fun plan(vararg done: Boolean) = FiveamWidgets.Day(
        "Monday", "7 December",
        done.mapIndexed { i, d -> FiveamWidgets.Item("08:00", "", "item $i", "", "", "", d) },
        false,
    )

    @Test
    fun withoutDone_hidesFinishedItems() {
        val day = NativeLogic.withoutDone(plan(false, true, false))
        assertEquals(listOf("item 0", "item 2"), day.items.map { it.title })
        assertEquals(false, day.allDone)
    }

    @Test
    fun withoutDone_tellsAFinishedDayFromAnEmptyOne() {
        assertEquals(true, NativeLogic.withoutDone(plan(true, true)).allDone)
        assertEquals(false, NativeLogic.withoutDone(plan()).allDone)
    }

    private fun stays(
        foreground: String?, inCall: Boolean = false, watched: Boolean = true, openForMs: Long = 600_000L,
    ) = NativeLogic.staysUnlocked(
        foreground, NativeLogic.PHONE_APPS + "app.fiveam", inCall, watched, openForMs
    )

    @Test
    fun staysUnlocked_onlyWhileThePhoneIsUsed() {
        assertEquals(true, stays("com.samsung.android.dialer"))
        assertEquals(true, stays(null))
        assertEquals(false, stays("com.sec.android.app.launcher"))
        assertEquals(true, stays("com.sec.android.app.launcher", inCall = true))
    }

    @Test
    fun staysUnlocked_withoutUsageAccessGivesOneMinute() {
        assertEquals(true, stays(null, watched = false, openForMs = 59_000L))
        assertEquals(false, stays(null, watched = false, openForMs = 60_000L))
        assertEquals(true, stays(null, watched = false, inCall = true))
    }

    @Test
    fun lockMinutes_roundsUp() {
        assertEquals(0L, NativeLogic.lockMinutes(0L))
        assertEquals(0L, NativeLogic.lockMinutes(-500L))
        assertEquals(1L, NativeLogic.lockMinutes(1L))
        assertEquals(1L, NativeLogic.lockMinutes(60_000L))
        assertEquals(2L, NativeLogic.lockMinutes(60_001L))
        assertEquals(50L, NativeLogic.lockMinutes(50 * 60_000L))
    }

    @Test
    fun lockNextDelay_atTheMinuteChange() {
        assertNull(NativeLogic.lockNextDelay(0L))
        assertNull(NativeLogic.lockNextDelay(-1L))
        assertEquals(60_000L, NativeLogic.lockNextDelay(120_000L))
        assertEquals(1_050L, NativeLogic.lockNextDelay(61_000L))
        assertEquals(51L, NativeLogic.lockNextDelay(1L))
    }

    @Test
    fun parseDay_readsTheItemsOfTheDay() {
        val json = """{"2026-12-03":{"dayName":"Чт","dateText":"3 гру","items":[
            {"id":"s1","start":"09:00","end":"10:00","title":"Read","done":"1","color":-16776961},
            {"id":"s2","start":"11:00","title":"Run","done":""}]}}"""
        val day = NativeLogic.parseDay(json, "2026-12-03")!!
        assertEquals("Чт", day.dayName)
        assertEquals(2, day.items.size)
        assertTrue(day.items[0].done)
        assertEquals(-16776961, day.items[0].color)
        assertEquals(false, day.items[1].done)
        assertEquals("", day.items[1].end)
        assertEquals(false, day.stale)
    }

    @Test
    fun parseDay_missingOrBrokenIsNull() {
        assertNull(NativeLogic.parseDay(null, "2026-12-03"))
        assertNull(NativeLogic.parseDay("{}", "2026-12-03"))
        assertNull(NativeLogic.parseDay("{broken", "2026-12-03"))
        assertNull(NativeLogic.parseDay("""{"2026-12-03":{"items":[1]}}""", "2026-12-03"))
    }

    @Test
    fun parseDay_noItemsIsAnEmptyDay() {
        val day = NativeLogic.parseDay("""{"2026-12-03":{"dayName":"Чт"}}""", "2026-12-03")!!
        assertTrue(day.items.isEmpty())
    }
}
