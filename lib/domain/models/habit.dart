import 'package:material_ui/material_ui.dart' show Icons;

import '../../core/localization/app_strings.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../core/utils/stable_hash.dart';

class StoredHabit {
  final String id;
  final String title;
  final String description;
  final String category;
  final String frequencyLabel;
  final int streakDays;
  final String colorHex;
  final int iconCodePoint;
  final List<int> completedWeekDays;
  final bool isCompletedToday;
  final bool repeatEnabled;
  final String repeatType;
  final int frequency;
  final bool reminderEnabled;
  final String routine;
  final bool isArchived;
  final List<int> activeDays; // 1 = Mon, 7 = Sun
  final DateTime createdAt;
  final String reminderTime; // e.g. "10:00"
  /// Last user change; decides which copy wins in sync (null = old data).
  final DateTime? updatedAt;

  /// Logical day ('yyyy-MM-dd') the habit went to the archive; null when it
  /// is not archived (or was archived by an old version: then [updatedAt]).
  /// Past months count the habit up to this day; a rename no longer moves it.
  final String? archivedOn;

  /// Past stays in the archive, 'from/to' logical days ([to] not included):
  /// the habit was not expected then.
  final List<String> pauses;

  StoredHabit({
    required this.id,
    required this.title,
    this.description = '',
    required this.category,
    this.frequencyLabel = 'Щодня',
    this.streakDays = 0,
    required this.colorHex,
    required this.iconCodePoint,
    this.completedWeekDays = const [],
    this.isCompletedToday = false,
    this.repeatEnabled = true,
    this.repeatType = 'Weekly',
    this.frequency = 5,
    this.reminderEnabled = false,
    this.routine = 'Ранкова рутина',
    this.isArchived = false,
    this.activeDays = const [1, 2, 3, 4, 5, 6, 7],
    DateTime? createdAt,
    this.reminderTime = '10:00',
    this.updatedAt,
    this.archivedOn,
    this.pauses = const [],
  }) : createdAt = createdAt ?? LogicalDateHelper.clock();

  StoredHabit copyWith({
    String? id,
    String? title,
    String? description,
    String? category,
    String? frequencyLabel,
    int? streakDays,
    String? colorHex,
    int? iconCodePoint,
    List<int>? completedWeekDays,
    bool? isCompletedToday,
    bool? repeatEnabled,
    String? repeatType,
    int? frequency,
    bool? reminderEnabled,
    String? routine,
    bool? isArchived,
    List<int>? activeDays,
    DateTime? createdAt,
    String? reminderTime,
    DateTime? updatedAt,
    String? archivedOn,
    List<String>? pauses,
    bool clearArchivedOn = false,
  }) {
    return StoredHabit(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
      frequencyLabel: frequencyLabel ?? this.frequencyLabel,
      streakDays: streakDays ?? this.streakDays,
      colorHex: colorHex ?? this.colorHex,
      iconCodePoint: iconCodePoint ?? this.iconCodePoint,
      completedWeekDays: completedWeekDays ?? this.completedWeekDays,
      isCompletedToday: isCompletedToday ?? this.isCompletedToday,
      repeatEnabled: repeatEnabled ?? this.repeatEnabled,
      repeatType: repeatType ?? this.repeatType,
      frequency: frequency ?? this.frequency,
      reminderEnabled: reminderEnabled ?? this.reminderEnabled,
      routine: routine ?? this.routine,
      isArchived: isArchived ?? this.isArchived,
      activeDays: activeDays ?? this.activeDays,
      createdAt: createdAt ?? this.createdAt,
      reminderTime: reminderTime ?? this.reminderTime,
      updatedAt: updatedAt ?? this.updatedAt,
      archivedOn: clearArchivedOn ? null : (archivedOn ?? this.archivedOn),
      pauses: pauses ?? this.pauses,
    );
  }

  /// The rule for scores: a habit without a schedule expects no day, only
  /// its marks count.
  String get planType => repeatEnabled ? repeatType : 'Daily';
  List<int> get plannedDays => repeatEnabled ? activeDays : const [];

  /// [pauses] as days, [to] not included.
  List<(DateTime, DateTime)> get pauseRanges => [
        for (final p in pauses) ?_parsePause(p),
      ];

  static (DateTime, DateTime)? _parsePause(String p) {
    final cut = p.indexOf('/');
    if (cut < 0) return null;
    final from = LogicalDateHelper.parseStrict(p.substring(0, cut));
    final to = LogicalDateHelper.parseStrict(p.substring(cut + 1));
    if (from == null || to == null || !from.isBefore(to)) return null;
    return (from, to);
  }

  /// Back from the archive on [today]: the days there become a pause.
  StoredHabit restored(DateTime today) {
    final from = archivedFrom(today);
    return copyWith(
      isArchived: false,
      clearArchivedOn: true,
      pauses: [
        ...pauses,
        if (from != null && from.isBefore(today))
          '${LogicalDateHelper.formatKey(from)}/${LogicalDateHelper.formatKey(today)}',
      ],
    );
  }

  /// Stored and synced fields. Streak, week days, "done today" and the
  /// last done day are not stored: they are made from the marks after each
  /// load and change (a mark no longer rewrites its habit).
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'category': category,
      'frequencyLabel': frequencyLabel,
      'colorHex': colorHex,
      'iconCodePoint': iconCodePoint,
      'repeatEnabled': repeatEnabled,
      'repeatType': repeatType,
      'frequency': frequency,
      'reminderEnabled': reminderEnabled,
      'routine': routine,
      'isArchived': isArchived,
      'activeDays': activeDays,
      'createdAt': createdAt.toIso8601String(),
      'reminderTime': reminderTime,
      // UTC with "Z": the same moment on every device and time zone.
      if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
      if (archivedOn != null) 'archivedOn': archivedOn,
      if (pauses.isNotEmpty) 'pauses': pauses,
    };
  }

  factory StoredHabit.fromMap(Map<String, dynamic> map) {
    return StoredHabit(
      id: (map['id'] as String?) ?? stableIdFor('h_', map),
      title: (map['title'] as String?) ?? tr('Звичка', 'Habit'),
      description: (map['description'] as String?) ?? '',
      category: (map['category'] as String?) ?? 'Health',
      frequencyLabel: (map['frequencyLabel'] as String?) ?? 'Щодня',
      streakDays: (map['streakDays'] as num?)?.toInt() ?? 0,
      colorHex: (map['colorHex'] as String?) ?? '#4F46E5',
      iconCodePoint:
          (map['iconCodePoint'] as num?)?.toInt() ??
          Icons.star_border.codePoint,
      completedWeekDays:
          (map['completedWeekDays'] as List?)
              ?.whereType<num>()
              .map((e) => e.toInt())
              .toList() ??
          [],
      isCompletedToday: (map['isCompletedToday'] as bool?) ?? false,
      repeatEnabled: (map['repeatEnabled'] as bool?) ?? true,
      repeatType: switch ('${map['repeatType'] ?? ''}'.toLowerCase()) {
        'daily' => 'Daily',
        'monthly' => 'Monthly',
        '' || 'weekly' => 'Weekly',
        _ => '${map['repeatType']}',
      },
      frequency: (map['frequency'] as num?)?.toInt() ?? 5,
      reminderEnabled: (map['reminderEnabled'] as bool?) ?? false,
      routine: (map['routine'] as String?) ?? 'Ранкова рутина',
      isArchived: (map['isArchived'] as bool?) ?? false,
      // No valid day (empty list, bad data) means every day: a habit with
      // no active day would never count.
      activeDays: () {
        final days =
            (map['activeDays'] as List?)
                ?.whereType<num>()
                .map((e) => e.toInt())
                .where((d) => d >= 1 && d <= 7)
                .toSet()
                .toList() ??
            const <int>[];
        return days.isEmpty ? [1, 2, 3, 4, 5, 6, 7] : (days..sort());
      }(),
      // Without a stored creation time: the change time (or epoch), which stays
      // the same at every read (now() changed the record's sync hash each time).
      createdAt: DateTime.tryParse('${map['createdAt'] ?? ''}')?.toLocal() ??
          DateTime.tryParse('${map['updatedAt'] ?? ''}')?.toLocal() ??
          DateTime(1970, 1, 1),
      reminderTime: (map['reminderTime'] as String?) ?? '10:00',
      updatedAt: DateTime.tryParse('${map['updatedAt'] ?? ''}')?.toLocal(),
      archivedOn: map['archivedOn'] is String &&
              (map['isArchived'] as bool? ?? false)
          ? map['archivedOn'] as String
          : null,
      pauses: [
        for (final p in (map['pauses'] as List?) ?? const [])
          if (p is String && _parsePause(p) != null) p,
      ],
    );
  }

  /// The first logical day the habit is not expected any more; null when it
  /// is not archived.
  DateTime? archivedFrom(DateTime today) {
    if (!isArchived) return null;
    final on =
        archivedOn == null ? null : LogicalDateHelper.parseStrict(archivedOn!);
    if (on != null) return on;
    return updatedAt != null
        ? LogicalDateHelper.getLogicalDate(updatedAt!)
        : today;
  }
}

/// One done day of a habit. A day is done or not: there are no counts and
/// no mark time (the user's decision, 6 Dec 2026). A row exists only for a
/// done day; an undone day has no row.
class HabitLogRecord {
  final String id;
  final String habitId;
  final String logicalDate; // YYYY-MM-DD

  HabitLogRecord({
    required this.id,
    required this.habitId,
    required this.logicalDate,
  });

  /// The id of the mark of [habitId] on [logicalDate] (the cloud row key).
  static String idFor(String habitId, String logicalDate) =>
      '${habitId}_$logicalDate';

  Map<String, dynamic> toMap() => {
    'id': id,
    'habit_id': habitId,
    'logical_date': logicalDate,
  };

  /// Old rows may still carry "completed_count" and "completed_at": they
  /// are ignored. A row with a count of 0 (an old undone state) is not a
  /// done day: [isDoneRow] tells.
  factory HabitLogRecord.fromMap(Map<String, dynamic> map) => HabitLogRecord(
    id: (map['id'] as String?) ?? stableIdFor('l_', map),
    habitId: (map['habit_id'] as String?) ?? '',
    logicalDate: (map['logical_date'] as String?) ?? '',
  );

  /// False for an old row stored with "completed_count": 0.
  static bool isDoneRow(Map<String, dynamic> map) {
    final c = map['completed_count'];
    return c is! num || c > 0;
  }
}
