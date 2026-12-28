import 'package:flutter/foundation.dart';
import '../../core/localization/app_strings.dart';
import '../../core/utils/color_hex.dart';

@immutable
class GoogleCalendarEventItem {
  final String id;
  final String summary;
  final String? description;
  final DateTime? start;
  final DateTime? end;
  final bool isAllDay;
  final String? location;

  final String? calendarId;

  final bool readOnly;

  final int? colorValue;

  final String? colorId;

  final String? recurringEventId;

  final String? repeat;

  final List<String> attendees;

  final String? meetLink;

  final List<int>? reminders;

  const GoogleCalendarEventItem({
    required this.id,
    required this.summary,
    this.description,
    this.start,
    this.end,
    this.isAllDay = false,
    this.location,
    this.calendarId,
    this.readOnly = false,
    this.colorValue,
    this.colorId,
    this.recurringEventId,
    this.repeat,
    this.attendees = const [],
    this.meetLink,
    this.reminders,
  });

  static String? repeatFromRrule(List<dynamic>? rules) {
    for (final r in rules ?? const []) {
      final m = RegExp(r'FREQ=(DAILY|WEEKLY|MONTHLY|YEARLY)').firstMatch('$r');
      if (m != null) return m.group(1)!.toLowerCase();
    }
    return null;
  }

  static const Map<String, int> googleEventColors = {
    '1': 0xFF7986CB,
    '2': 0xFF33B679,
    '3': 0xFF8E24AA,
    '4': 0xFFE67C73,
    '5': 0xFFF6BF26,
    '6': 0xFFF4511E,
    '7': 0xFF039BE5,
    '8': 0xFF616161,
    '9': 0xFF3F51B5,
    '10': 0xFF0B8043,
    '11': 0xFFD50000,
  };

  static const Map<String, (int, String)> extraPlanColors = {
    'x1': (0xFFEC407A, '4'),
    'x2': (0xFF7E57C2, '3'),
    'x3': (0xFF26C6DA, '7'),
    'x4': (0xFF9CCC65, '2'),
    'x5': (0xFFFFA000, '5'),
    'x6': (0xFF8D6E63, '8'),
    'x7': (0xFF5C6BC0, '9'),
    'x8': (0xFF00897B, '10'),
  };

  static const Map<String, (String, String)> planColorNames = {
    '1': ('Лаванда', 'Lavender'),
    '2': ('Шавлія', 'Sage'),
    '3': ('Виноград', 'Grape'),
    '4': ('Фламінго', 'Flamingo'),
    '5': ('Банан', 'Banana'),
    '6': ('Мандарин', 'Tangerine'),
    '7': ('Павич', 'Peacock'),
    '8': ('Графіт', 'Graphite'),
    '9': ('Чорниця', 'Blueberry'),
    '10': ('Базилік', 'Basil'),
    '11': ('Томат', 'Tomato'),
    'x1': ('Рожевий', 'Pink'),
    'x2': ('Фіолетовий', 'Purple'),
    'x3': ('Бірюзовий', 'Cyan'),
    'x4': ('Лайм', 'Lime'),
    'x5': ('Бурштин', 'Amber'),
    'x6': ('Коричневий', 'Brown'),
    'x7': ('Індиго', 'Indigo'),
    'x8': ('Морська хвиля', 'Teal'),
  };

  static final List<String> planColorIds = List.unmodifiable(
    [...googleEventColors.keys, ...extraPlanColors.keys],
  );

  static int? planColorValue(String? id) =>
      googleEventColors[id] ?? extraPlanColors[id]?.$1;

  static String? googleColorIdFor(String? id) =>
      googleEventColors.containsKey(id) ? id : extraPlanColors[id]?.$2;

  static int? parseHex(String? hex) => colorFromHex(hex)?.toARGB32();

  bool get isFromApp {
    final d = description ?? '';
    return d.contains('Fiveam Google Calendar Sync') ||
        d.contains('Fiveam Calendar Sync') ||
        d.contains('Fiveam Habit Tracker') ||
        d.contains('DayForge');
  }

  factory GoogleCalendarEventItem.fromGoogleApiJson(Map<String, dynamic> json,
      {String? calendarId, bool readOnly = false, int? calendarColor}) {
    final id = (json['id'] as String?) ?? '';
    final rawSummary = (json['summary'] as String?)?.trim() ?? '';
    final summary =
        rawSummary.isEmpty ? tr('Подія без назви', 'Untitled event') : rawSummary;
    final description = json['description'] as String?;
    final location = json['location'] as String?;

    DateTime? startDate;
    DateTime? endDate;
    bool allDay = false;

    final startObj = json['start'] as Map<String, dynamic>?;
    final endObj = json['end'] as Map<String, dynamic>?;

    if (startObj != null) {
      if (startObj['dateTime'] != null) {
        startDate =
            DateTime.tryParse(startObj['dateTime'].toString())?.toLocal();
      } else if (startObj['date'] != null) {
        startDate = DateTime.tryParse(startObj['date'].toString());
        allDay = true;
      }
    }

    if (endObj != null) {
      if (endObj['dateTime'] != null) {
        endDate = DateTime.tryParse(endObj['dateTime'].toString())?.toLocal();
      } else if (endObj['date'] != null) {
        endDate = DateTime.tryParse(endObj['date'].toString());
        allDay = true;
      }
    }

    return GoogleCalendarEventItem(
      id: id,
      summary: summary,
      description: description,
      start: startDate,
      end: endDate,
      isAllDay: allDay,
      location: location,
      calendarId: calendarId,
      readOnly: readOnly,
      colorId: json['colorId']?.toString(),
      recurringEventId: json['recurringEventId'] as String?,
      repeat: repeatFromRrule(json['recurrence'] as List?),
      attendees: [
        for (final a in (json['attendees'] as List? ?? const []))
          if (a is Map && a['self'] != true && a['email'] is String)
            a['email'] as String
      ],
      meetLink: json['hangoutLink'] as String?,
      reminders: () {
        final r = json['reminders'];
        if (r is! Map || r['useDefault'] == true) return null;
        return [
          for (final o in (r['overrides'] as List? ?? const []))
            if (o is Map && o['minutes'] is int) o['minutes'] as int
        ];
      }(),
      colorValue:
          googleEventColors[json['colorId']?.toString()] ?? calendarColor,
    );
  }

  Map<String, dynamic> toCacheJson() => {
        'id': id,
        'summary': summary,
        'description': description,
        'start': start?.toIso8601String(),
        'end': end?.toIso8601String(),
        'isAllDay': isAllDay,
        'location': location,
        'calendarId': calendarId,
        'readOnly': readOnly,
        'colorValue': colorValue,
        'colorId': colorId,
        'recurringEventId': recurringEventId,
        'repeat': repeat,
        'attendees': attendees,
        'meetLink': meetLink,
        'reminders': reminders,
      };

  static GoogleCalendarEventItem fromCacheJson(Map<String, dynamic> m) =>
      GoogleCalendarEventItem(
        id: (m['id'] as String?) ?? '',
        summary: (m['summary'] as String?) ?? '',
        description: m['description'] as String?,
        start: DateTime.tryParse('${m['start']}'),
        end: DateTime.tryParse('${m['end']}'),
        isAllDay: m['isAllDay'] == true,
        location: m['location'] as String?,
        calendarId: m['calendarId'] as String?,
        readOnly: m['readOnly'] == true,
        colorValue: (m['colorValue'] as num?)?.toInt(),
        colorId: m['colorId'] as String?,
        recurringEventId: m['recurringEventId'] as String?,
        repeat: m['repeat'] as String?,
        attendees: [for (final a in (m['attendees'] as List? ?? const [])) '$a'],
        meetLink: m['meetLink'] as String?,
        reminders: m['reminders'] is List
            ? [for (final r in m['reminders'] as List) if (r is int) r]
            : null,
      );
}
