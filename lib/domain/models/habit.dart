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
  final List<int> activeDays;
  final DateTime createdAt;
  final String reminderTime;
  final DateTime? updatedAt;

  final String? archivedOn;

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

  String get planType => repeatEnabled ? repeatType : 'Daily';
  List<int> get plannedDays => repeatEnabled ? activeDays : const [];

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

class HabitLogRecord {
  final String id;
  final String habitId;
  final String logicalDate;

  HabitLogRecord({
    required this.id,
    required this.habitId,
    required this.logicalDate,
  });

  static String idFor(String habitId, String logicalDate) =>
      '${habitId}_$logicalDate';

  Map<String, dynamic> toMap() => {
    'id': id,
    'habit_id': habitId,
    'logical_date': logicalDate,
  };

  factory HabitLogRecord.fromMap(Map<String, dynamic> map) => HabitLogRecord(
    id: (map['id'] as String?) ?? stableIdFor('l_', map),
    habitId: (map['habit_id'] as String?) ?? '',
    logicalDate: (map['logical_date'] as String?) ?? '',
  );

  static bool isDoneRow(Map<String, dynamic> map) {
    final c = map['completed_count'];
    return c is! num || c > 0;
  }
}
