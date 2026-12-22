import 'dart:convert';
import 'dart:io';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';

/// One expected item of a case.
class Want {
  final String type;
  final String? time; // "HH:MM"; null = no time (habit: not checked)
  final bool checkTime;
  final int? day; // days from today; null = not checked
  final int? deadline; // deadline day from today
  final String? title;
  final int? perWeek; // habit: times a week
  final List<int>? days; // habit: 1 = Mon .. 7 = Sun
  Want.fromJson(Map<String, dynamic> j)
    : type = j['type'] as String,
      time = j['time'] as String?,
      checkTime = j.containsKey('time'),
      day = j['day'] as int?,
      deadline = j['deadline'] as int?,
      title = j['title'] as String?,
      perWeek = j['perWeek'] as int?,
      days = (j['days'] as List?)?.cast<int>();
}

class EvalCase {
  final String text;
  final List<Want> items;
  EvalCase(this.text, this.items);
}

/// The phrase set and its fixed "now".
({DateTime now, List<EvalCase> cases}) loadCases([
  String path = 'test/voice_eval/cases.json',
]) {
  final j =
      jsonDecode(File(path).readAsStringSync())
          as Map<String, dynamic>;
  return (
    now: DateTime.parse(j['now'] as String),
    cases: [
      for (final c in j['cases'] as List)
        EvalCase(c['text'] as String, [
          for (final i in c['items'] as List)
            Want.fromJson(i as Map<String, dynamic>),
        ]),
    ],
  );
}

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

int _offset(DateTime now, DateTime d) {
  final today = LogicalDateHelper.getLogicalDate(now);
  // Calendar days: a clock change night has 23 hours.
  return LogicalDateHelper.daysBetween(today, DateTime(d.year, d.month, d.day));
}

bool _fits(Want w, GeminiParsedItem g, DateTime now) {
  if (g.type != w.type) return false;
  // No number said: the app makes a daily habit.
  if (w.perWeek != null && (g.timesPerWeek ?? 7) != w.perWeek) return false;
  if (w.days != null && '${g.repeatDays}' != '${w.days}') return false;
  if (w.deadline != null) {
    if (g.deadline == null) return false;
    if (_offset(now, g.deadline!) != w.deadline) return false;
  }
  if (w.checkTime && w.type != 'habit') {
    final got = g.scheduledTime == null ? null : _hhmm(g.scheduledTime!);
    if (got != w.time) return false;
  }
  if (w.day != null) {
    final d = DateTime.tryParse(g.logicalDate);
    // A dated task of the local parser keeps its day as the deadline.
    final onDay = d != null && _offset(now, d) == w.day;
    final byDeadline =
        w.type == 'task' &&
        g.deadline != null &&
        _offset(now, g.deadline!) == w.day;
    if (!onDay && !byDeadline) return false;
  }
  if (w.title != null && !g.title.toLowerCase().contains(w.title!)) {
    return false;
  }
  return true;
}

/// Null when [got] matches [want]; else why not.
String? mismatch(List<Want> want, List<GeminiParsedItem> got, DateTime now) {
  if (got.length != want.length) {
    return 'count ${got.length} != ${want.length}';
  }
  final left = [...got];
  for (final w in want) {
    final i = left.indexWhere((g) => _fits(w, g, now));
    if (i < 0) {
      return 'no match for ${w.type} ${w.time ?? ''} day ${w.day} '
          '"${w.title ?? ''}" in ${got.map(describe).join(' | ')}';
    }
    left.removeAt(i);
  }
  return null;
}

String describe(GeminiParsedItem g) =>
    '${g.type} "${g.title}" ${g.logicalDate} '
    '${g.scheduledTime == null ? '-' : _hhmm(g.scheduledTime!)}'
    '${g.deadline == null ? '' : ' dl ${g.deadline!.toIso8601String()}'}'
    '${g.type == 'habit' ? ' days ${g.repeatDays} x${g.timesPerWeek}' : ''}';

/// A correct model answer for [w] in the schema's JSON shape.
Map<String, dynamic> idealAnswer(Want w, DateTime now) {
  final today = LogicalDateHelper.getLogicalDate(now);
  String day(int d) =>
      LogicalDateHelper.formatKey(LogicalDateHelper.addDays(today, d));
  final date = day(w.day ?? 0);
  return {
    'type': w.type,
    'title': w.title == null ? 'Справа' : 'Справа ${w.title}',
    'description': null,
    'logical_date': date,
    'scheduled_time': w.time != null && w.type != 'habit'
        // Before 05:00 is the night after the logical day.
        ? '${w.time!.compareTo('05:00') < 0 ? day((w.day ?? 0) + 1) : date}T${w.time}:00'
        : null,
    'duration_minutes': null,
    'deadline': w.deadline == null ? null : '${day(w.deadline!)}T23:59:00',
    'subject_name': w.type == 'kpi_task' ? 'Фізика' : null,
    'repeat_days': w.type == 'habit' ? w.days ?? [1, 2, 3, 4, 5, 6, 7] : null,
    'times_per_week':
        w.type == 'habit' ? w.perWeek ?? w.days?.length ?? 7 : null,
  };
}
