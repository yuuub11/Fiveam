import 'package:flutter/foundation.dart';
import '../../core/localization/app_strings.dart';
import '../../core/utils/color_hex.dart';

/// Represents an event fetched from or pushed to Google Calendar.
@immutable
class GoogleCalendarEventItem {
  final String id;
  final String summary;
  final String? description;
  final DateTime? start;
  final DateTime? end;
  final bool isAllDay;
  final String? location;

  /// Calendar that holds the event (Google calendar id or device calendar id).
  final String? calendarId;

  /// True when the user cannot change the event (shared/subscribed calendar).
  final bool readOnly;

  /// ARGB colour of the event (event colour, else its calendar colour).
  final int? colorValue;

  /// Google colorId ("1".."11"), null = calendar colour.
  final String? colorId;

  /// Set when this is one occurrence of a repeating event.
  final String? recurringEventId;

  /// 'daily' | 'weekly' | 'monthly' | 'yearly' for a repeating event.
  final String? repeat;

  /// Guest emails (Google only).
  final List<String> attendees;

  /// Google Meet link, if the event has one.
  final String? meetLink;

  /// Reminder minutes before start. null = the calendar's default reminders.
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

  /// RRULE frequency -> 'daily' / 'weekly' / 'monthly' / 'yearly'.
  static String? repeatFromRrule(List<dynamic>? rules) {
    for (final r in rules ?? const []) {
      final m = RegExp(r'FREQ=(DAILY|WEEKLY|MONTHLY|YEARLY)').firstMatch('$r');
      if (m != null) return m.group(1)!.toLowerCase();
    }
    return null;
  }

  /// Google Calendar event colours (colorId 1..11), as shown in Google apps.
  static const Map<String, int> googleEventColors = {
    '1': 0xFF7986CB, // Lavender
    '2': 0xFF33B679, // Sage
    '3': 0xFF8E24AA, // Grape
    '4': 0xFFE67C73, // Flamingo
    '5': 0xFFF6BF26, // Banana
    '6': 0xFFF4511E, // Tangerine
    '7': 0xFF039BE5, // Peacock
    '8': 0xFF616161, // Graphite
    '9': 0xFF3F51B5, // Blueberry
    '10': 0xFF0B8043, // Basil
    '11': 0xFFD50000, // Tomato
  };

  /// Extra plan colours (app only). Google Calendar has 11 event colours,
  /// so each is sent to Google as its nearest one (second value).
  static const Map<String, (int, String)> extraPlanColors = {
    'x1': (0xFFEC407A, '4'), // Pink -> Flamingo
    'x2': (0xFF7E57C2, '3'), // Deep purple -> Grape
    'x3': (0xFF26C6DA, '7'), // Cyan -> Peacock
    'x4': (0xFF9CCC65, '2'), // Lime -> Sage
    'x5': (0xFFFFA000, '5'), // Amber -> Banana
    'x6': (0xFF8D6E63, '8'), // Brown -> Graphite
    'x7': (0xFF5C6BC0, '9'), // Indigo -> Blueberry
    'x8': (0xFF00897B, '10'), // Teal -> Basil
  };

  /// Ukrainian and English names of every plan colour id. Pickers show the
  /// Google ids (Google events) or all ids (plan items) from this table.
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

  /// All plan colour ids in picker order: Google colours, then extras.
  static final List<String> planColorIds = List.unmodifiable(
    [...googleEventColors.keys, ...extraPlanColors.keys],
  );

  /// ARGB of a plan colour id (Google "1".."11" or extra "x1".."x8").
  static int? planColorValue(String? id) =>
      googleEventColors[id] ?? extraPlanColors[id]?.$1;

  /// The Google colorId to send for a plan colour id.
  static String? googleColorIdFor(String? id) =>
      googleEventColors.containsKey(id) ? id : extraPlanColors[id]?.$2;

  /// Parses "#rrggbb" into ARGB.
  static int? parseHex(String? hex) => colorFromHex(hex)?.toARGB32();

  /// Created by this app (schedule, task or habit sync), not by the user.
  bool get isFromApp {
    final d = description ?? '';
    // Only the app's own markers: a user's event that just mentions
    // "Fiveam" is theirs. Old builds marked events with the former name.
    return d.contains('Fiveam Google Calendar Sync') ||
        d.contains('Fiveam Calendar Sync') ||
        d.contains('Fiveam Habit Tracker') ||
        d.contains('DayForge');
  }

  /// Parses event from Google Calendar v3 REST API JSON response.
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

  /// Every field, for the on-device event cache (see ExternalCalendarService).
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
