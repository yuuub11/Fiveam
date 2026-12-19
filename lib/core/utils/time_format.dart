/// Clock-time text helpers: one format ("HH:mm") for the whole app.
library;

/// [v] with a leading zero: 7 -> "07".
String pad2(int v) => v.toString().padLeft(2, '0');

/// "HH:mm" for an hour and a minute.
String hhmm(int hour, int minute) => '${pad2(hour)}:${pad2(minute)}';

/// "HH:mm" of a moment.
String hhmmOf(DateTime d) => hhmm(d.hour, d.minute);

/// "HH:mm" for minutes after midnight: 545 -> "09:05".
/// Negative minutes count back from midnight (-5 -> "23:55").
String hhmmFromMinutes(int minutes) {
  final m = minutes < 0 ? (minutes % 1440 + 1440) % 1440 : minutes;
  return hhmm(m ~/ 60, m % 60);
}

/// Minutes after midnight for "H:mm" / "HH:mm", or null when [text] is
/// not a time. "24:00" (end of the day) gives 1440.
int? parseHhmm(String text) {
  final p = text.trim().split(':');
  if (p.length != 2) return null;
  final h = int.tryParse(p[0].trim()), m = int.tryParse(p[1].trim());
  if (h == null || m == null || m < 0 || m > 59 || h < 0) return null;
  if (h > 24 || (h == 24 && m != 0)) return null;
  return h * 60 + m;
}

/// True when [now] (minutes after midnight) is inside [start]..[end). An
/// end before the start crosses midnight ("23:00-01:00"); an empty slot
/// (end == start) is never "now".
bool isNowInSlot(int now, int start, int end) {
  if (end == start) return false;
  return end > start
      ? now >= start && now < end
      : now >= start || now < end;
}

final _hoursOnly = RegExp(r'^\d{1,2}$');

/// Brings stored or typed time to "HH:mm": "8" -> "08:00",
/// "8:5" -> "08:05". Empty input gives [empty]; other text is returned
/// trimmed.
String normalizeHhmm(String? raw, {String empty = '00:00'}) {
  if (raw == null || raw.trim().isEmpty) return empty;
  final trimmed = raw.trim();
  if (_hoursOnly.hasMatch(trimmed)) {
    final h = int.parse(trimmed);
    return h <= 23 ? hhmm(h, 0) : empty;
  }
  var parts = trimmed.split(':');
  // "HH:mm:ss" (KPI schedule, calendars): the seconds are dropped.
  if (parts.length == 3 && int.tryParse(parts[2].trim()) != null) {
    parts = parts.sublist(0, 2);
  }
  if (parts.length == 2) {
    // Out-of-range or non-numeric parts ("25:99", "ab:cd") are not a time.
    final h = int.tryParse(parts[0].trim()), m = int.tryParse(parts[1].trim());
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return empty;
    }
    return hhmm(h, m);
  }
  return trimmed;
}

/// Converts a DateTime into RFC 3339 formatted ISO string with explicit timezone offset.
/// Required by Google Calendar API v3 to avoid 400 Bad Request errors.
String toRfc3339(DateTime dt) {
  final offset = dt.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final hours = pad2(offset.inHours.abs());
  final minutes = pad2(offset.inMinutes.abs() % 60);
  final formattedDate = '${dt.year.toString().padLeft(4, '0')}-'
      '${pad2(dt.month)}-'
      '${pad2(dt.day)}T'
      '${pad2(dt.hour)}:'
      '${pad2(dt.minute)}:'
      '${pad2(dt.second)}';
  return '$formattedDate$sign$hours:$minutes';
}
