import '../../core/utils/logical_date_helper.dart';
import '../../core/utils/stable_hash.dart';
import '../../core/utils/time_format.dart';

enum PriorityLevel { low, medium, high, urgent }

DateTime? _parseDate(Object? v) =>
    v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

int? _parseInt(Object? v) =>
    v is num ? v.toInt() : (v == null ? null : int.tryParse(v.toString()));

String? _parseStr(Object? v) =>
    v is String ? v : (v is num || v is bool ? v.toString() : null);

final RegExp _logicalDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

String _requireLogicalDate(Object? v) {
  if (v is! String ||
      !_logicalDatePattern.hasMatch(v) ||
      LogicalDateHelper.parseStrict(v) == null) {
    throw FormatException('Invalid logical_date: $v');
  }
  return v;
}

class TaskItem {
  final String id;
  final String title;
  final String? description;
  final DateTime? scheduledTime;
  final DateTime? deadline;
  final int durationMinutes;
  final bool isCompleted;
  final String logicalDate;
  final PriorityLevel priority;
  final String category;
  final bool alarmRequired;
  final int? alarmId;
  final DateTime updatedAt;
  final String? completedAtDate;

  TaskItem({
    required this.id,
    required this.title,
    this.description,
    this.scheduledTime,
    this.deadline,
    this.durationMinutes = 30,
    this.isCompleted = false,
    required this.logicalDate,
    this.priority = PriorityLevel.medium,
    this.category = 'General',
    this.alarmRequired = false,
    this.alarmId,
    required this.updatedAt,
    this.completedAtDate,
  });

  TaskItem copyWith({
    String? id,
    String? title,
    String? description,
    DateTime? scheduledTime,
    DateTime? deadline,
    int? durationMinutes,
    bool? isCompleted,
    String? logicalDate,
    PriorityLevel? priority,
    String? category,
    bool? alarmRequired,
    int? alarmId,
    DateTime? updatedAt,
    String? completedAtDate,
    bool clearCompletedAtDate = false,
  }) {
    return TaskItem(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      scheduledTime: scheduledTime ?? this.scheduledTime,
      deadline: deadline ?? this.deadline,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      isCompleted: isCompleted ?? this.isCompleted,
      logicalDate: logicalDate ?? this.logicalDate,
      priority: priority ?? this.priority,
      category: category ?? this.category,
      alarmRequired: alarmRequired ?? this.alarmRequired,
      alarmId: alarmId ?? this.alarmId,
      updatedAt: updatedAt ?? this.updatedAt,
      completedAtDate: clearCompletedAtDate
          ? null
          : (completedAtDate ?? this.completedAtDate),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      if (description != null) 'description': description,
      if (scheduledTime != null)
        'scheduled_time': scheduledTime!.toIso8601String(),
      if (deadline != null) 'deadline': deadline!.toIso8601String(),
      if (durationMinutes != 30) 'duration_minutes': durationMinutes,
      if (isCompleted) 'is_completed': 1,
      'logical_date': logicalDate,
      if (priority != PriorityLevel.medium) 'priority': priority.name,
      if (category != 'General') 'category': category,
      if (alarmRequired) 'alarm_required': 1,
      if (alarmId != null) 'alarm_id': alarmId,
      'updated_at': updatedAt.toUtc().toIso8601String(),
      if (completedAtDate != null) 'completed_at_date': completedAtDate,
    };
  }

  factory TaskItem.fromMap(Map<String, dynamic> map) {
    return TaskItem(
      id: map['id'] as String,
      title: map['title'] as String,
      description: _parseStr(map['description']),
      scheduledTime: _parseDate(map['scheduled_time']),
      deadline: _parseDate(map['deadline']),
      durationMinutes: _parseInt(map['duration_minutes']) ?? 30,
      isCompleted: (map['is_completed'] == 1 || map['is_completed'] == true),
      logicalDate: _requireLogicalDate(map['logical_date']),
      priority: switch (map['priority']) {
        'low' => PriorityLevel.low,
        'high' => PriorityLevel.high,
        'urgent' => PriorityLevel.urgent,
        _ => PriorityLevel.medium,
      },
      category: _parseStr(map['category']) ?? 'General',
      alarmRequired:
          (map['alarm_required'] == 1 || map['alarm_required'] == true),
      alarmId: _parseInt(map['alarm_id']),
      updatedAt: _parseDate(map['updated_at']) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      completedAtDate: _parseStr(map['completed_at_date']),
    );
  }
}

class HabitLog {
  final String id;
  final String habitId;
  final String logicalDate;

  HabitLog({
    required this.id,
    required this.habitId,
    required this.logicalDate,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'habit_id': habitId,
      'logical_date': logicalDate,
    };
  }

  factory HabitLog.fromMap(Map<String, dynamic> map) {
    return HabitLog(
      id: map['id'] as String,
      habitId: map['habit_id'] as String,
      logicalDate: map['logical_date'] as String,
    );
  }
}

class KpiLesson {
  final String id;
  final String name;
  final String type;
  final String time;
  final String endTime;
  final String? lecturer;
  final String? location;
  final List<String> dates;
  final int week;
  final String day;
  final String? zoomUrl;

  KpiLesson({
    required this.id,
    required this.name,
    required this.type,
    required this.time,
    required this.endTime,
    this.lecturer,
    this.location,
    required this.dates,
    required this.week,
    required this.day,
    this.zoomUrl,
  });

  KpiLesson copyWith({String? zoomUrl}) {
    return KpiLesson(
      id: id,
      name: name,
      type: type,
      time: time,
      endTime: endTime,
      lecturer: lecturer,
      location: location,
      dates: dates,
      week: week,
      day: day,
      zoomUrl: zoomUrl ?? this.zoomUrl,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'type': type,
      'time': time,
      'end_time': endTime,
      'lecturer': lecturer,
      'location': location,
      'dates': dates,
      'week': week,
      'day': day,
      'zoom_url': zoomUrl,
    };
  }

  factory KpiLesson.fromMap(Map<String, dynamic> map) {
    return KpiLesson(
      id: map['id'] as String,
      name: map['name'] as String,
      type: map['type'] as String,
      time: map['time'] as String,
      endTime: map['end_time'] as String,
      lecturer: map['lecturer'] as String?,
      location: map['location'] as String?,
      dates: [
        if (map['dates'] is List)
          for (final d in map['dates'] as List) d.toString(),
      ],
      week: _parseInt(map['week']) ??
          (throw const FormatException('KpiLesson without week')),
      day: map['day'] as String,
      zoomUrl: map['zoom_url'] as String?,
    );
  }
}

class KpiExam {
  final String id;
  final String subject;
  final DateTime date;
  final String? time;
  final String? lecturerName;
  final String? room;
  final String type;
  final String? zoomUrl;

  KpiExam({
    required this.id,
    required this.subject,
    required this.date,
    this.time,
    this.lecturerName,
    this.room,
    this.type = 'Іспит',
    this.zoomUrl,
  });

  KpiExam copyWith({
    String? id,
    String? subject,
    DateTime? date,
    String? time,
    String? lecturerName,
    String? room,
    String? type,
    String? zoomUrl,
  }) {
    return KpiExam(
      id: id ?? this.id,
      subject: subject ?? this.subject,
      date: date ?? this.date,
      time: time ?? this.time,
      lecturerName: lecturerName ?? this.lecturerName,
      room: room ?? this.room,
      type: type ?? this.type,
      zoomUrl: zoomUrl ?? this.zoomUrl,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'subject': subject,
      'date': date.toIso8601String(),
      if (time != null) 'time': time,
      if (lecturerName != null) 'lecturerName': lecturerName,
      if (room != null) 'room': room,
      'type': type,
      if (zoomUrl != null) 'zoomUrl': zoomUrl,
    };
  }

  factory KpiExam.fromMap(Map<String, dynamic> map) {
    final parsedDate = LogicalDateHelper.parseStrict('${map['date'] ?? ''}');
    if (parsedDate == null) {
      throw FormatException('KpiExam without a valid date: ${map['date']}');
    }
    final local = parsedDate.isUtc ? parsedDate.toLocal() : parsedDate;
    final examDate = parsedDate.isUtc
        ? DateTime(local.year, local.month, local.day)
        : parsedDate;
    String? parsedTime = map['time']?.toString();
    if (parsedTime == null && (local.hour != 0 || local.minute != 0)) {
      parsedTime = hhmm(local.hour, local.minute);
    }
    return KpiExam(
      id: (map['id'] ?? stableIdFor('exam_', map)).toString(),
      subject: (map['subject'] ?? map['name'] ?? map['title'] ?? '').toString(),
      date: examDate,
      time: parsedTime ?? '10:00',
      lecturerName: (map['lecturerName'] ?? map['lecturer'] ?? map['teacher'])
          ?.toString(),
      room: (map['room'] ?? map['location'] ?? map['auditory'])?.toString(),
      type: (map['type'] ?? 'Іспит').toString(),
      zoomUrl: map['zoomUrl']?.toString() ?? map['zoom_url']?.toString(),
    );
  }
}

enum SubjectTaskStatus { notStarted, inProgress, completed }

class SubjectTask {
  final String id;
  final String subjectName;
  final String title;
  final String? description;
  final DateTime dueDate;
  final SubjectTaskStatus status;
  final DateTime createdAt;

  final DateTime updatedAt;

  SubjectTask({
    required this.id,
    required this.subjectName,
    required this.title,
    this.description,
    required this.dueDate,
    this.status = SubjectTaskStatus.notStarted,
    required this.createdAt,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? createdAt;

  SubjectTask copyWith({
    String? id,
    String? subjectName,
    String? title,
    String? description,
    DateTime? dueDate,
    SubjectTaskStatus? status,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool clearDescription = false,
  }) {
    return SubjectTask(
      id: id ?? this.id,
      subjectName: subjectName ?? this.subjectName,
      title: title ?? this.title,
      description:
          clearDescription ? null : (description ?? this.description),
      dueDate: dueDate ?? this.dueDate,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'subject_name': subjectName,
      'title': title,
      if (description != null) 'description': description,
      'due_date': dueDate.toIso8601String(),
      if (status != SubjectTaskStatus.notStarted) 'status': status.name,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
    };
  }

  factory SubjectTask.fromMap(Map<String, dynamic> map) {
    return SubjectTask(
      id: map['id'] as String,
      subjectName: map['subject_name'] as String,
      title: map['title'] as String,
      description: _parseStr(map['description']),
      dueDate: _parseDate(map['due_date']) ??
          (throw const FormatException('SubjectTask without due date')),
      status: switch (map['status']) {
        'inProgress' => SubjectTaskStatus.inProgress,
        'completed' => SubjectTaskStatus.completed,
        _ => SubjectTaskStatus.notStarted,
      },
      createdAt: _parseDate(map['created_at']) ??
          _parseDate(map['updated_at']) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      updatedAt: _parseDate(map['updated_at']),
    );
  }
}

class DeepWorkSession {
  final String id;
  final String taskGoal;
  final int durationMinutes;
  final int completedMinutes;
  final DateTime startedAt;
  final DateTime? endedAt;
  final bool isCompleted;

  DeepWorkSession({
    required this.id,
    required this.taskGoal,
    required this.durationMinutes,
    required this.completedMinutes,
    required this.startedAt,
    this.endedAt,
    this.isCompleted = false,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'task_goal': taskGoal,
      'duration_minutes': durationMinutes,
      'completed_minutes': completedMinutes,
      'started_at': startedAt.toIso8601String(),
      'ended_at': endedAt?.toIso8601String(),
      'is_completed': isCompleted ? 1 : 0,
    };
  }

  factory DeepWorkSession.fromMap(Map<String, dynamic> map) {
    return DeepWorkSession(
      id: map['id'] as String,
      taskGoal: _parseStr(map['task_goal']) ?? '',
      durationMinutes: _parseInt(map['duration_minutes']) ?? 25,
      completedMinutes: _parseInt(map['completed_minutes']) ?? 0,
      startedAt: _parseDate(map['started_at']) ??
          _parseDate(map['ended_at']) ??
          (throw const FormatException('DeepWorkSession without time')),
      endedAt: _parseDate(map['ended_at']),
      isCompleted: (map['is_completed'] == 1 || map['is_completed'] == true),
    );
  }
}

const Object _settingsUnset = Object();

class UserSettings {
  final int dayStartHour;
  final int dayStartMinute;
  final String groupCode;
  final String groupId;
  final bool groupExplicitlySelected;
  final bool googleCalendarSync;
  final String calendarSyncTarget;
  final bool googleCalendarConnected;
  final String? googleCalendarEmail;
  final String? googleCalendarAccessToken;
  final String? googleCalendarRefreshToken;
  final String? googleCalendarId;
  bool get samsungCalendarSync => googleCalendarSync;
  bool get isCalendarSyncEnabled =>
      calendarSyncTarget != 'none' && googleCalendarSync;
  bool get isDeviceCalendarTarget => calendarSyncTarget == 'device';
  bool get isGoogleCalendarTarget => calendarSyncTarget == 'google';
  final String? obsidianVaultPath;
  final String? geminiApiKey;
  final int alarmLeadMinutes;
  final bool alarmVibration;
  final bool themeModeDarkAmoled;
  final String colorPaletteId;
  final String accentColorId;
  final String dailyGoal;
  final String weeklyGoal;
  final String monthlyGoal;
  final List<String> hiddenSubjects;
  final String language;
  final String voiceOutputLanguage;
  final String notificationLanguage;

  String get resolvedNotificationLanguage {
    final mode = notificationLanguage.trim().toLowerCase();
    if (mode == 'en') return 'en';
    if (mode == 'ui') return language.trim().toLowerCase() == 'en' ? 'en' : 'uk';
    return 'uk';
  }
  final String? selectedCalendarId;
  final String? selectedCalendarName;
  final String? customAiModel;

  String get resolvedVoiceOutputLanguage {
    final mode = voiceOutputLanguage.trim().toLowerCase();
    if (mode == 'uk' || mode == 'en') return mode;
    return language.trim().toLowerCase() == 'en' ? 'en' : 'uk';
  }

  UserSettings({
    this.dayStartHour = 5,
    this.dayStartMinute = 0,
    this.groupCode = '',
    this.groupId = '',
    this.groupExplicitlySelected = false,
    bool? samsungCalendarSync,
    bool? googleCalendarSync,
    this.calendarSyncTarget = 'none',
    this.googleCalendarConnected = false,
    this.googleCalendarEmail,
    this.googleCalendarAccessToken,
    this.googleCalendarRefreshToken,
    this.googleCalendarId = 'primary',
    this.obsidianVaultPath,
    this.geminiApiKey,
    this.alarmLeadMinutes = 0,
    this.alarmVibration = true,
    this.themeModeDarkAmoled = false,
    this.colorPaletteId = 'auto',
    this.accentColorId = 'auto',
    this.dailyGoal = '',
    this.weeklyGoal = '',
    this.monthlyGoal = '',
    this.hiddenSubjects = const [],
    this.language = 'uk',
    this.voiceOutputLanguage = 'ui',
    this.notificationLanguage = 'ui',
    this.selectedCalendarId,
    this.selectedCalendarName,
    this.customAiModel,
  }) : googleCalendarSync = googleCalendarSync ?? samsungCalendarSync ?? true;

  UserSettings copyWith({
    int? dayStartHour,
    int? dayStartMinute,
    String? groupCode,
    String? groupId,
    bool? groupExplicitlySelected,
    bool? samsungCalendarSync,
    bool? googleCalendarSync,
    String? calendarSyncTarget,
    bool? googleCalendarConnected,
    Object? googleCalendarEmail = _settingsUnset,
    Object? googleCalendarAccessToken = _settingsUnset,
    Object? googleCalendarRefreshToken = _settingsUnset,
    String? googleCalendarId,
    Object? obsidianVaultPath = _settingsUnset,
    Object? geminiApiKey = _settingsUnset,
    int? alarmLeadMinutes,
    bool? alarmVibration,
    bool? themeModeDarkAmoled,
    String? colorPaletteId,
    String? accentColorId,
    String? dailyGoal,
    String? weeklyGoal,
    String? monthlyGoal,
    List<String>? hiddenSubjects,
    String? language,
    String? voiceOutputLanguage,
    String? notificationLanguage,
    Object? selectedCalendarId = _settingsUnset,
    Object? selectedCalendarName = _settingsUnset,
    Object? customAiModel = _settingsUnset,
  }) {
    return UserSettings(
      dayStartHour: dayStartHour ?? this.dayStartHour,
      dayStartMinute: dayStartMinute ?? this.dayStartMinute,
      groupCode: groupCode ?? this.groupCode,
      groupId: groupId ?? this.groupId,
      groupExplicitlySelected:
          groupExplicitlySelected ?? this.groupExplicitlySelected,
      googleCalendarSync:
          googleCalendarSync ?? samsungCalendarSync ?? this.googleCalendarSync,
      calendarSyncTarget: calendarSyncTarget ?? this.calendarSyncTarget,
      googleCalendarConnected:
          googleCalendarConnected ?? this.googleCalendarConnected,
      googleCalendarEmail: identical(googleCalendarEmail, _settingsUnset)
          ? this.googleCalendarEmail
          : googleCalendarEmail as String?,
      googleCalendarAccessToken:
          identical(googleCalendarAccessToken, _settingsUnset)
              ? this.googleCalendarAccessToken
              : googleCalendarAccessToken as String?,
      googleCalendarRefreshToken:
          identical(googleCalendarRefreshToken, _settingsUnset)
              ? this.googleCalendarRefreshToken
              : googleCalendarRefreshToken as String?,
      googleCalendarId: googleCalendarId ?? this.googleCalendarId,
      obsidianVaultPath: identical(obsidianVaultPath, _settingsUnset)
          ? this.obsidianVaultPath
          : obsidianVaultPath as String?,
      geminiApiKey: identical(geminiApiKey, _settingsUnset)
          ? this.geminiApiKey
          : geminiApiKey as String?,
      alarmLeadMinutes: alarmLeadMinutes ?? this.alarmLeadMinutes,
      alarmVibration: alarmVibration ?? this.alarmVibration,
      themeModeDarkAmoled: themeModeDarkAmoled ?? this.themeModeDarkAmoled,
      colorPaletteId: colorPaletteId ?? this.colorPaletteId,
      accentColorId: accentColorId ?? this.accentColorId,
      dailyGoal: dailyGoal ?? this.dailyGoal,
      weeklyGoal: weeklyGoal ?? this.weeklyGoal,
      monthlyGoal: monthlyGoal ?? this.monthlyGoal,
      hiddenSubjects: hiddenSubjects ?? this.hiddenSubjects,
      language: language ?? this.language,
      voiceOutputLanguage: voiceOutputLanguage ?? this.voiceOutputLanguage,
      notificationLanguage: notificationLanguage ?? this.notificationLanguage,
      selectedCalendarId: identical(selectedCalendarId, _settingsUnset)
          ? this.selectedCalendarId
          : selectedCalendarId as String?,
      selectedCalendarName: identical(selectedCalendarName, _settingsUnset)
          ? this.selectedCalendarName
          : selectedCalendarName as String?,
      customAiModel: identical(customAiModel, _settingsUnset)
          ? this.customAiModel
          : customAiModel as String?,
    );
  }
}
