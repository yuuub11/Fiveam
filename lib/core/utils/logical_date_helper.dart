class LogicalDateHelper {
  static int dayStartHour = 5;
  static int dayStartMinute = 0;

  static DateTime Function() clock = DateTime.now;

  static bool isBeforeDayStart(int hour, int minute) =>
      hour * 60 + minute < dayStartHour * 60 + dayStartMinute;

  static int compareTimes(String a, String b) {
    final start = dayStartHour * 60 + dayStartMinute;
    int pos(String t) => (clockMinutes(t) - start + 1440) % 1440;

    final d = pos(a) - pos(b);
    return d != 0 ? d : a.compareTo(b);
  }

  static bool endsLater(String start, String end) {
    final from = dayStartHour * 60 + dayStartMinute;
    int pos(String t) => (clockMinutes(t) - from + 1440) % 1440;
    final e = pos(end);
    return (e == 0 ? 1440 : e) > pos(start);
  }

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
    final beforeDayStart =
        isBeforeDayStart(timestamp.hour, timestamp.minute);
    return DateTime(timestamp.year, timestamp.month,
        timestamp.day - (beforeDayStart ? 1 : 0));
  }

  static DateTime currentLogicalDate() {
    return getLogicalDate(clock());
  }

  static DateTime currentCalendarDate() {
    final now = clock();
    return DateTime(now.year, now.month, now.day);
  }

  static DateTime addDays(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day + days);

  static int daysBetween(DateTime from, DateTime to) =>
      DateTime.utc(to.year, to.month, to.day)
          .difference(DateTime.utc(from.year, from.month, from.day))
          .inDays;

  static DateTime mondayOf(DateTime date) =>
      addDays(DateTime(date.year, date.month, date.day), -(date.weekday - 1));

  static DateTime nextLogicalDate() {
    return addDays(currentLogicalDate(), 1);
  }

  static String formatKey(DateTime date) {
    final y = date.year;
    final ys = y >= 1000 && y <= 9999 ? '$y' : y.toString().padLeft(4, '0');
    return '$ys-${_two[date.month]}-${_two[date.day]}';
  }

  static const _two = ['00', '01', '02', '03', '04', '05', '06', '07', '08', '09', '10', '11', '12', '13', '14', '15', '16', '17', '18', '19', '20', '21', '22', '23', '24', '25', '26', '27', '28', '29', '30', '31'];

  static DateTime? parseStrict(String? text) {
    if (text == null) return null;
    final t = text.trim();
    final d = DateTime.tryParse(t);
    if (d == null) return null;
    final m = _datePart.firstMatch(t);
    if (m == null) return d;
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), day = int.parse(m[3]!);
    final check = DateTime.utc(y, mo, day);
    if (check.year != y || check.month != mo || check.day != day) return null;
    return d;
  }

  static final _datePart = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');

  static DateTime getDayStartTime(DateTime logicalDate) {
    return DateTime(logicalDate.year, logicalDate.month, logicalDate.day,
        dayStartHour, dayStartMinute, 0);
  }

  static int daysFromToday(DateTime date) {
    return daysBetween(currentLogicalDate(), date);
  }

}