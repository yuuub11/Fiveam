import '../../core/utils/logical_date_helper.dart';
import '../../core/utils/stable_hash.dart';
import '../../core/utils/time_format.dart';

class ScheduleSlotItem {
  final String id;
  final String logicalDate;
  final String startTime;
  final String endTime;
  final String title;
  final String category;
  final int iconCodePoint;
  final String colorHex;
  final bool isDone;
  final bool alarmEnabled;
  final int alarmId;
  final String? linkedTaskId;
  final String? calendarEventId;
  final String? description;

  final DateTime? updatedAt;

  final String? location;
  final List<String> guests;
  final bool addMeet;

  final String? colorId;

  final String? seriesId;

  final List<int> repeatDays;

  ScheduleSlotItem({
    required this.id,
    required this.logicalDate,
    required this.startTime,
    required this.endTime,
    required this.title,
    required this.category,
    required this.iconCodePoint,
    required this.colorHex,
    this.isDone = false,
    this.alarmEnabled = true,
    int? alarmId,
    this.linkedTaskId,
    this.calendarEventId,
    this.description,
    this.updatedAt,
    this.location,
    this.guests = const [],
    this.addMeet = false,
    this.colorId,
    this.seriesId,
    this.repeatDays = const [],
  })
    : alarmId = alarmId ?? slotAlarmId(id);

  ScheduleSlotItem copyWith({
    String? id,
    String? logicalDate,
    String? startTime,
    String? endTime,
    String? title,
    String? category,
    int? iconCodePoint,
    String? colorHex,
    bool? isDone,
    bool? alarmEnabled,
    int? alarmId,
    String? linkedTaskId,
    String? calendarEventId,
    String? description,
    DateTime? updatedAt,
    String? location,
    List<String>? guests,
    bool? addMeet,
    String? colorId,
    String? seriesId,
    List<int>? repeatDays,
    bool clearLinkedTask = false,
    bool clearSeries = false,
  }) => ScheduleSlotItem(
    id: id ?? this.id,
    logicalDate: logicalDate ?? this.logicalDate,
    startTime: startTime ?? this.startTime,
    endTime: endTime ?? this.endTime,
    title: title ?? this.title,
    category: category ?? this.category,
    iconCodePoint: iconCodePoint ?? this.iconCodePoint,
    colorHex: colorHex ?? this.colorHex,
    isDone: isDone ?? this.isDone,
    alarmEnabled: alarmEnabled ?? this.alarmEnabled,
    alarmId: alarmId ?? this.alarmId,
    linkedTaskId: clearLinkedTask ? null : (linkedTaskId ?? this.linkedTaskId),
    calendarEventId: calendarEventId ?? this.calendarEventId,
    description: description ?? this.description,
    updatedAt: updatedAt ?? this.updatedAt,
    location: location ?? this.location,
    guests: guests ?? this.guests,
    addMeet: addMeet ?? this.addMeet,
    colorId: colorId ?? this.colorId,
    seriesId: clearSeries ? null : (seriesId ?? this.seriesId),
    repeatDays: clearSeries ? const [] : (repeatDays ?? this.repeatDays),
  );

  static final _seriesInId = RegExp(r'^slot_(\d+)_\d+$');

  static String? seriesOfId(String id) => _seriesInId.firstMatch(id)?.group(1);

  Map<String, dynamic> toMap() => {
    'id': id,
    'logicalDate': logicalDate,
    'startTime': startTime,
    'endTime': endTime,
    'title': title,
    if (category != 'Загальне') 'category': category,
    if (iconCodePoint != 0xe58b) 'iconCodePoint': iconCodePoint,
    if (colorHex != '#4F6BFF') 'colorHex': colorHex,
    if (isDone) 'isDone': true,
    if (!alarmEnabled) 'alarmEnabled': false,
    'alarmId': alarmId,
    if (linkedTaskId != null) 'linkedTaskId': linkedTaskId,
    if (calendarEventId != null) 'calendarEventId': calendarEventId,
    if (description != null) 'description': description,
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
    if (location != null && location!.isNotEmpty) 'location': location,
    if (guests.isNotEmpty) 'guests': guests,
    if (addMeet) 'addMeet': true,
    if (colorId != null) 'colorId': colorId,
    if (seriesId != null)
      'seriesId': seriesId
    else if (seriesOfId(id) != null)
      'seriesId': '',
    if (repeatDays.isNotEmpty) 'repeatDays': repeatDays,
  };

  static String normalizeTime(String? raw) => normalizeHhmm(raw);

  static final RegExp _logicalDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  factory ScheduleSlotItem.fromMap(Map<String, dynamic> map) {
    final rawDate = map['logicalDate'];
    if (rawDate is! String ||
        !_logicalDatePattern.hasMatch(rawDate) ||
        LogicalDateHelper.parseStrict(rawDate) == null) {
      throw FormatException('Invalid logicalDate: $rawDate');
    }
    return ScheduleSlotItem(
        id: map['id'] as String,
        logicalDate: rawDate,
        startTime: normalizeTime(map['startTime'] as String?),
        endTime: normalizeTime(map['endTime'] as String?),
        title: map['title'] as String,
        category: map['category'] as String? ?? 'Загальне',
        iconCodePoint: (map['iconCodePoint'] as num?)?.toInt() ?? 0xe58b,
        colorHex: map['colorHex'] as String? ?? '#4F6BFF',
        isDone: (map['isDone'] as bool?) ?? false,
        alarmEnabled: (map['alarmEnabled'] as bool?) ?? true,
        alarmId: switch ((map['alarmId'] as num?)?.toInt()) {
          final int a when !isLegacySlotAlarmId(a) => a,
          _ => null,
        },
        linkedTaskId: map['linkedTaskId'] as String?,
        calendarEventId: map['calendarEventId'] as String?,
        description: map['description'] as String?,
        updatedAt: DateTime.tryParse('${map['updatedAt'] ?? ''}')?.toLocal(),
        location: map['location'] as String?,
        guests: (map['guests'] is List)
            ? (map['guests'] as List).map((e) => '$e').toList()
            : const [],
        addMeet: map['addMeet'] == true,
        colorId: map['colorId'] as String?,
        seriesId: switch (map['seriesId']) {
          final String s when s.isNotEmpty => s,
          final String _ => null,
          _ => seriesOfId(map['id'] as String),
        },
        repeatDays: (map['repeatDays'] is List)
            ? [
                for (final e in map['repeatDays'] as List)
                  if (e is num && e >= 1 && e <= 7) e.toInt(),
              ]
            : const [],
      );
  }
}
