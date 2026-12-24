
/// Helper for custom day rollover logic where the logical day begins at 05:00 AM
/// instead of midnight (00:00 AM).
class LogicalDateHelper {
  static int dayStartHour = 5;
  static int dayStartMinute = 0;

  /// Clock used for "today". Tests can pin it to a fixed date.
  static DateTime Function() clock = DateTime.now;

  /// True when [hour]:[minute] is before the day start, so it belongs to the
  /// previous logical day (05:00 start: 03:15 on 2 October is 1 October). The
  /// one rule for alarms, events, voice and the plan.
  static bool isBeforeDayStart(int hour, int minute) =>
      hour * 60 + minute < dayStartHour * 60 + dayStartMinute;

  /// Orders "HH:mm" times inside one logical day: 01:00 (after midnight,
  /// still the same day) comes after 23:00, not before 08:30.
  static int compareTimes(String a, String b) {
    final start = dayStartHour * 60 + dayStartMinute;
    int pos(String t) => (clockMinutes(t) - start + 1440) % 1440;

    final d = pos(a) - pos(b);
    return d != 0 ? d : a.compareTo(b);
  }

  /// True when [end] comes after [start] inside one logical day. The day
  /// start itself ("05:00") is the end of the day.
  static bool endsLater(String start, String end) {
    final from = dayStartHour * 60 + dayStartMinute;
    int pos(String t) => (clockMinutes(t) - from + 1440) % 1440;
    final e = pos(end);
    return (e == 0 ? 1440 : e) > pos(start);
  }

  /// Minutes after midnight of an "HH:mm" text (bad parts count as 0).
  /// Sorting a plan compares each time many times: the parse is kept per
  /// text (a day has at most 1440 distinct times).
  static int clockMinutes(String t) {
    final cached = _minutesOf[t];
    if (cached != null) return cached;
    final parts = t.split(':');
    final h = int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? 0;
    final m = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0;
    if (_minutesOf.length > 4096) _minutesOf.clear();
    return _minutesOf[t] = h * 60 + m;
  }

  static final Map<String, int> _minutesOf = {};

  static DateTime getLogicalDate(DateTime timestamp) {
    // Clock time, not elapsed time: on a daylight-saving day subtracting
    // hours would move one hour to the wrong day.
    final beforeDayStart =
        isBeforeDayStart(timestamp.hour, timestamp.minute);
    return DateTime(timestamp.year, timestamp.month,
        timestamp.day - (beforeDayStart ? 1 : 0));
  }

  /// Returns the current logical date based on DateTime.now()
  static DateTime currentLogicalDate() {
    return getLogicalDate(clock());
  }

  /// Today's calendar date (it changes at 00:00, whatever the day start).
  /// Only the class schedule (KPI pairs) follows it; everything else
  /// follows [currentLogicalDate].
  static DateTime currentCalendarDate() {
    final now = clock();
    return DateTime(now.year, now.month, now.day);
  }

  /// Adds whole calendar days to a date. Unlike `add(Duration(days: n))` it
  /// stays correct on daylight-saving days (a day there is 23 or 25 hours,
  /// so midnight + 24 h lands on the wrong date).
  static DateTime addDays(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day + days);

  /// Whole calendar days from [from] to [to] (times are ignored). Safe on
  /// daylight-saving days, where `difference().inDays` is one day short.
  static int daysBetween(DateTime from, DateTime to) =>
      DateTime.utc(to.year, to.month, to.day)
          .difference(DateTime.utc(from.year, from.month, from.day))
          .inDays;

  /// Monday of the week that holds [date], at 00:00.
  static DateTime mondayOf(DateTime date) =>
      addDays(DateTime(date.year, date.month, date.day), -(date.weekday - 1));

  /// Returns the logical date for "Tomorrow" (useful for Next-Day planning tab)
  static DateTime nextLogicalDate() {
    return addDays(currentLogicalDate(), 1);
  }

  /// Formats the logical date into a standardized ISO string: 'YYYY-MM-DD'
  /// "YYYY-MM-DD" with ASCII digits whatever the locale (a key, not text).
  static String formatKey(DateTime date) {
    // Runs per day in every stats and streak loop: ready-made two-digit
    // parts instead of three padLeft strings per call. Same text.
    final y = date.year;
    final ys = y >= 1000 && y <= 9999 ? '$y' : y.toString().padLeft(4, '0');
    return '$ys-${_two[date.month]}-${_two[date.day]}';
  }

  static const _two = ['00', '01', '02', '03', '04', '05', '06', '07', '08', '09', '10', '11', '12', '13', '14', '15', '16', '17', '18', '19', '20', '21', '22', '23', '24', '25', '26', '27', '28', '29', '30', '31'];


  /// DateTime.tryParse, but a date that does not exist ("2026-02-30",
  /// which tryParse turns into 2 March) gives null. A time part is kept.
  static DateTime? parseStrict(String? text) {
    if (text == null) return null;
    final t = text.trim();
    final d = DateTime.tryParse(t);
    if (d == null) return null;
    final m = _datePart.firstMatch(t);
    if (m == null) return d;
    // Checked on the written date (before any zone shift of a "Z" time).
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), day = int.parse(m[3]!);
    final check = DateTime.utc(y, mo, day);
    if (check.year != y || check.month != mo || check.day != day) return null;
    return d;
  }

  static final _datePart = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');

  /// Returns the exact real DateTime when this logical day starts (e.g. 05:00:00 or 06:30:00)
  static DateTime getDayStartTime(DateTime logicalDate) {
    return DateTime(logicalDate.year, logicalDate.month, logicalDate.day,
        dayStartHour, dayStartMinute, 0);
  }

  /// Whole days from the current logical day to the calendar day of [date]:
  /// 0 = today, 1 = tomorrow, -1 = yesterday. Before the day start
  /// (05:00) "today" is still the previous date. Safe on DST days.
  static int daysFromToday(DateTime date) {
    return daysBetween(currentLogicalDate(), date);
  }

}