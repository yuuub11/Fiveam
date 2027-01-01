import '../../core/localization/date_names.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../domain/models/planner_entities.dart';
import 'settings_service.dart';

class GeminiParsedItem {
  final String type;
  final String title;
  final String? description;
  final DateTime? scheduledTime;
  final DateTime? deadline;
  final int durationMinutes;
  final bool alarmRequired;

  final bool noAlarm;
  final String category;
  final String logicalDate;
  final PriorityLevel priority;

  final String? subjectName;
  final String? lessonType;
  final String? dayOfWeek;
  final int? weekNumber;
  final String? endTimeStr;
  final int? pairNumber;
  final bool isWeekly;

  final List<int>? repeatDays;
  final int? timesPerWeek;

  GeminiParsedItem({
    required this.type,
    required this.title,
    this.description,
    this.scheduledTime,
    this.deadline,
    this.durationMinutes = 30,
    this.alarmRequired = false,
    this.noAlarm = false,
    this.category = 'General',
    required this.logicalDate,
    this.priority = PriorityLevel.low,
    this.subjectName,
    this.lessonType,
    this.dayOfWeek,
    this.weekNumber,
    this.endTimeStr,
    this.pairNumber,
    this.isWeekly = false,
    this.repeatDays,
    this.timesPerWeek,
  });

  GeminiParsedItem copyWith({
    String? type,
    String? title,
    String? description,
    DateTime? scheduledTime,
    bool clearScheduledTime = false,
    DateTime? deadline,
    int? durationMinutes,
    bool? alarmRequired,
    bool? noAlarm,
    String? category,
    String? logicalDate,
    PriorityLevel? priority,
    String? subjectName,
    bool clearSubjectName = false,
    String? lessonType,
    String? dayOfWeek,
    int? weekNumber,
    String? endTimeStr,
    int? pairNumber,
    bool? isWeekly,
    List<int>? repeatDays,
    int? timesPerWeek,
  }) {
    return GeminiParsedItem(
      type: type ?? this.type,
      title: title ?? this.title,
      description: description ?? this.description,
      scheduledTime: clearScheduledTime
          ? null
          : (scheduledTime ?? this.scheduledTime),
      deadline: deadline ?? this.deadline,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      alarmRequired: alarmRequired ?? this.alarmRequired,
      noAlarm: noAlarm ?? this.noAlarm,
      category: category ?? this.category,
      logicalDate: logicalDate ?? this.logicalDate,
      priority: priority ?? this.priority,
      subjectName: clearSubjectName ? null : (subjectName ?? this.subjectName),
      lessonType: lessonType ?? this.lessonType,
      dayOfWeek: dayOfWeek ?? this.dayOfWeek,
      weekNumber: weekNumber ?? this.weekNumber,
      endTimeStr: clearScheduledTime ? null : (endTimeStr ?? this.endTimeStr),
      pairNumber: pairNumber ?? this.pairNumber,
      isWeekly: isWeekly ?? this.isWeekly,
      repeatDays: repeatDays ?? this.repeatDays,
      timesPerWeek: timesPerWeek ?? this.timesPerWeek,
    );
  }

  static String? _str(Object? v, [int max = 200]) {
    if (v is! String) return null;
    if (v.length <= max) return v;
    var cut = max;
    if (cut > 0) {
      final lastUnit = v.codeUnitAt(cut - 1);
      if (lastUnit >= 0xD800 && lastUnit <= 0xDBFF) {
        cut--;
      }
    }
    return v.substring(0, cut);
  }

  static const maxItems = 30;

  static int? _int(Object? v) {
    if (v is num) return v.isFinite ? v.toInt() : null;
    if (v is String) {
      return int.tryParse(v.trim()) ?? double.tryParse(v.trim())?.toInt();
    }
    return null;
  }

  static const knownTypes = {
    'task',
    'scheduled_event',
    'habit',
    'kpi_task',
    'calendar_event',
  };

  static final _dateRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static String? _dateKey(Object? v) {
    final s = _str(v)?.trim() ?? '';
    if (!_dateRe.hasMatch(s)) return null;
    final d = DateTime.tryParse(s);
    if (d == null || LogicalDateHelper.formatKey(d) != s) return null;
    return s;
  }

  factory GeminiParsedItem.fromJson(Map<String, dynamic> json) {
    final rawPriority = _str(json['priority'])?.toLowerCase();
    final parsedPriority = (rawPriority == 'high' || rawPriority == 'urgent')
        ? PriorityLevel.high
        : (rawPriority == 'medium')
        ? PriorityLevel.medium
        : PriorityLevel.low;

    String? parsedDayOfWeek;
    final rawDay = json['day_of_week'];
    if (rawDay is String && rawDay.isNotEmpty) {
      parsedDayOfWeek = rawDay;
    } else if (rawDay is num && rawDay >= 1 && rawDay <= 7) {
      parsedDayOfWeek = DateNames.kpiDayKey(rawDay.toInt());
    }

    final titleLang = SettingsService().cachedSettings.resolvedVoiceOutputLanguage;
    final defaultTitle = titleLang == 'en' ? 'Untitled' : 'Без назви';
    final rawType = _str(json['type']) ?? 'task';
    final mappedType = rawType == 'kpi_lesson' ? 'kpi_task' : rawType;
    final effectiveType =
        knownTypes.contains(mappedType) ? mappedType : 'task';
    final rawDuration = _int(json['duration_minutes']);
    final duration = (rawDuration == null || rawDuration <= 0)
        ? 30
        : rawDuration.clamp(1, 1440);

    return GeminiParsedItem(
      type: effectiveType,
      title: _str(json['title']) ?? defaultTitle,
      description: (_str(json['description'], 2000)?.trim().isEmpty ?? true)
          ? null
          : _str(json['description'], 2000)!.trim(),
      scheduledTime:
          LogicalDateHelper.parseStrict(_str(json['scheduled_time']))?.toLocal(),
      deadline: LogicalDateHelper.parseStrict(_str(json['deadline']))?.toLocal(),
      durationMinutes: duration,
      alarmRequired: (json['alarm_required'] == true),
      category: _str(json['category']) ?? 'General',
      logicalDate: _dateKey(json['logical_date']) ??
          LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate()),
      priority: parsedPriority,
      subjectName: _str(json['subject_name']),
      lessonType: _str(json['lesson_type']),
      dayOfWeek: parsedDayOfWeek,
      weekNumber: _int(json['week_number']),
      endTimeStr: _str(json['end_time_str']),
      pairNumber: _int(json['pair_number']),
      isWeekly: json['is_weekly'] == true,
      repeatDays: json['repeat_days'] is List
          ? [
              for (final d in json['repeat_days'] as List)
                if (_int(d) case final n? when n >= 1 && n <= 7) n,
            ]
          : null,
      timesPerWeek: _int(json['times_per_week'])?.clamp(1, 7),
    );
  }
}
