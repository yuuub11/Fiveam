library;

String pad2(int v) => v.toString().padLeft(2, '0');

String hhmm(int hour, int minute) => '${pad2(hour)}:${pad2(minute)}';

String hhmmOf(DateTime d) => hhmm(d.hour, d.minute);

String hhmmFromMinutes(int minutes) {
  final m = minutes < 0 ? (minutes % 1440 + 1440) % 1440 : minutes;
  return hhmm(m ~/ 60, m % 60);
}

int? parseHhmm(String text) {
  final p = text.trim().split(':');
  if (p.length != 2) return null;
  final h = int.tryParse(p[0].trim()), m = int.tryParse(p[1].trim());
  if (h == null || m == null || m < 0 || m > 59 || h < 0) return null;
  if (h > 24 || (h == 24 && m != 0)) return null;
  return h * 60 + m;
}

bool isNowInSlot(int now, int start, int end) {
  if (end == start) return false;
  return end > start
      ? now >= start && now < end
      : now >= start || now < end;
}

final _hoursOnly = RegExp(r'^\d{1,2}$');

String normalizeHhmm(String? raw, {String empty = '00:00'}) {
  if (raw == null || raw.trim().isEmpty) return empty;
  final trimmed = raw.trim();
  if (_hoursOnly.hasMatch(trimmed)) {
    final h = int.parse(trimmed);
    return h <= 23 ? hhmm(h, 0) : empty;
  }
  var parts = trimmed.split(':');
  if (parts.length == 3 && int.tryParse(parts[2].trim()) != null) {
    parts = parts.sublist(0, 2);
  }
  if (parts.length == 2) {
    final h = int.tryParse(parts[0].trim()), m = int.tryParse(parts[1].trim());
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return empty;
    }
    return hhmm(h, m);
  }
  return trimmed;
}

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
