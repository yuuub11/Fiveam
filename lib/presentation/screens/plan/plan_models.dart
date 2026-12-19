part of '../daily_tasks_screen.dart';

class _ScheduleSlotModel {
  final String id;
  String startTime;
  String endTime;
  String title;
  String category;
  IconData icon;
  Color color;
  bool isDone;
  bool alarmEnabled;
  int alarmId;
  bool isRecurring;
  List<int> recurringDays;
  String? calendarEventId;
  String description;
  String location;
  List<String> guests;
  bool addMeet;
  String? colorId;

  /// The weekly series of the item (stored); null: it does not repeat.
  String? seriesId;

  _ScheduleSlotModel({
    required this.id,
    required this.startTime,
    required this.endTime,
    required this.title,
    required this.category,
    required this.icon,
    required this.color,
    this.alarmEnabled = true,
    int? alarmId,
    this.isRecurring = false,
    List<int>? recurringDays,
    this.calendarEventId,
    this.description = '',
    this.location = '',
    List<String>? guests,
    this.addMeet = false,
    this.colorId,
    this.seriesId,
  }) : isDone = false,
       guests = guests ?? [],
       alarmId = alarmId ?? slotAlarmId(id),
       // No days given: the editor uses the item's own weekday.
       recurringDays = recurringDays ?? [];

  factory _ScheduleSlotModel.fromItem(ScheduleSlotItem item) {
    final col = colorFromHex(item.colorHex) ?? AppTheme.primaryAccent;
    final model = _ScheduleSlotModel(
      id: item.id,
      startTime: item.startTime,
      endTime: item.endTime,
      title: item.title,
      category: item.category,
      icon: HabitsStorageService.resolveIcon(item.iconCodePoint, item.category),
      color: col,
      alarmEnabled: item.alarmEnabled,
      alarmId: item.alarmId,
      calendarEventId: item.calendarEventId,
      description: item.description ?? '',
      location: item.location ?? '',
      guests: [...item.guests],
      addMeet: item.addMeet,
      colorId: item.colorId,
      seriesId: item.seriesId,
      // The editor shows "Щотижня" on for an item of a series.
      isRecurring: item.seriesId != null,
      recurringDays: [...item.repeatDays],
    );
    model.isDone = item.isDone;
    return model;
  }

  /// The same item on another day of a weekly series: a new id (and so a
  /// new reminder id), not done, no calendar event yet.
  _ScheduleSlotModel copyAsRepeat(String newId) => _ScheduleSlotModel(
    id: newId,
    startTime: startTime,
    endTime: endTime,
    title: title,
    category: category,
    icon: icon,
    color: color,
    alarmEnabled: alarmEnabled,
    isRecurring: true,
    recurringDays: [...recurringDays],
    description: description,
    location: location,
    guests: [...guests],
    addMeet: addMeet,
    colorId: colorId,
    seriesId: seriesId,
  );

  ScheduleSlotItem toItem(String logicalDate) {
    final hex = colorToHex(color);
    return ScheduleSlotItem(
      id: id,
      logicalDate: logicalDate,
      startTime: startTime,
      endTime: endTime,
      title: title,
      category: category,
      iconCodePoint: icon.codePoint,
      colorHex: hex,
      isDone: isDone,
      alarmEnabled: alarmEnabled,
      alarmId: alarmId,
      calendarEventId: calendarEventId,
      description: description.trim().isEmpty ? null : description.trim(),
      location: location.trim().isEmpty ? null : location.trim(),
      guests: guests,
      addMeet: addMeet,
      colorId: colorId,
      seriesId: isRecurring ? seriesId : null,
      repeatDays: isRecurring ? recurringDays : const [],
    );
  }
}

class _DailyTaskViewModel {
  final String id;
  final String title;
  final String? description;
  final String tag;
  final int timeMinutes;
  final PriorityLevel priority;
  bool isCompleted;
  final bool isWeeklyTask;
  final DateTime? deadline;
  final String logicalDate;
  final String? completedAtDate;
  late final DateTime effectiveDeadline = () {
    if (deadline != null) return deadline!;
    if (logicalDate.isNotEmpty) {
      final parsed = DateTime.tryParse(logicalDate);
      if (parsed != null) {
        return DateTime(parsed.year, parsed.month, parsed.day, 23, 59, 59);
      }
    }
    return LogicalDateHelper.addDays(
      LogicalDateHelper.currentLogicalDate(),
      365,
    );
  }();

  _DailyTaskViewModel({
    required this.id,
    required this.title,
    this.description,
    required this.tag,
    this.timeMinutes = 0,
    required this.priority,
    required this.isCompleted,
    this.isWeeklyTask = false,
    this.deadline,
    this.logicalDate = '',
    this.completedAtDate,
  });

  factory _DailyTaskViewModel.fromTaskItem(TaskItem item) {
    final isWeekly = item.deadline != null;
    return _DailyTaskViewModel(
      id: item.id,
      title: item.title,
      description: item.description,
      tag: item.category,
      timeMinutes: item.durationMinutes,
      priority: item.priority,
      isCompleted: item.isCompleted,
      isWeeklyTask: isWeekly,
      deadline: item.deadline,
      logicalDate: item.logicalDate,
      completedAtDate: item.completedAtDate,
    );
  }

  TaskItem toTaskItem(String logicalDate) {
    return TaskItem(
      id: id,
      title: title,
      description: description,
      category: tag,
      logicalDate: logicalDate,
      scheduledTime: null,
      durationMinutes: timeMinutes > 0 ? timeMinutes : 30,
      priority: priority,
      isCompleted: isCompleted,
      deadline: deadline,
      updatedAt: ServerClock.now(),
      completedAtDate: completedAtDate,
    );
  }
}
