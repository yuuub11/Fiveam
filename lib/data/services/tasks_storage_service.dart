import '../../core/utils/error_log.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/models/planner_entities.dart';
import '../../core/utils/clock_age.dart';
import '../../core/utils/json_list.dart';
import '../db/record_store.dart';
import 'corrupt_copy.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../core/utils/run_limited.dart';
import '../../core/utils/stable_hash.dart';
import 'alarm_service.dart';
import 'calendar_outbox.dart';
import 'device_calendar_gateway.dart' show EventRemovedByUser;
import 'external_calendar_service.dart';
import 'google_calendar_service.dart';
import 'phone_calendar_service.dart';
import 'phone_event_ids.dart';
import 'settings_service.dart';
import 'sync_port.dart';
import '../../domain/models/schedule_slot.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/server_clock.dart';

export '../../domain/models/schedule_slot.dart';


class TasksStorageService extends ChangeNotifier {
  static const String _tasksKey = RecordStore.tasks;
  static const String _slotsKey = RecordStore.slots;
  static const String _taskOrderKey = 'app_task_manual_order_v1';

  static final ValueNotifier<bool> corruptionDetected = ValueNotifier<bool>(false);

  Future<void>? _queue;

  Future<T> _serial<T>(Future<T> Function() job) {
    final prev = _queue;
    final next = prev == null ? job() : prev.then((_) => job());
    late final Future<void> tail;
    tail = next.then((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_queue, tail)) _queue = null;
    });
    _queue = tail;
    return next;
  }

  List<String> _taskOrder = [];

  List<String> get taskOrder => UnmodifiableListView(_taskOrder);

  Object get taskOrderStamp => _taskOrder;

  Future<void> setTaskOrder(List<String> ids) => _serial(() async {
    _taskOrder = [...ids];
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_taskOrderKey, _taskOrder);
    notifyListeners();
  });

  Future<void> _pruneTaskOrder([SharedPreferences? prefs]) async {
    if (_taskOrder.isEmpty) return;
    final live = {for (final t in _tasksCache) t.id};
    final next = [for (final id in _taskOrder) if (live.contains(id)) id];
    if (next.length == _taskOrder.length) return;
    _taskOrder = next;
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      await p.setStringList(_taskOrderKey, _taskOrder);
    } catch (e, st) {
      ErrorLog.record(e, st);
    }
  }

  static final TasksStorageService _instance = TasksStorageService._internal();
  factory TasksStorageService() => _instance;
  TasksStorageService._internal();

  static String normalizeTime(String? raw) =>
      ScheduleSlotItem.normalizeTime(raw);

  List<TaskItem> _tasksCache = [];
  List<ScheduleSlotItem> _slotsCache = [];
  final Map<String, List<ScheduleSlotItem>> _slotsByDate = {};
  final Map<String, ScheduleSlotItem> _slotById = {};
  bool _isInitialized = false;

  bool get isInitialized => _isInitialized;
  List<TaskItem> get allTasks => UnmodifiableListView(_tasksCache);
  List<ScheduleSlotItem> get allSlots => UnmodifiableListView(_slotsCache);

  void _invalidateSlotIndexes() {
    _slotsByDate.clear();
    _slotById.clear();
  }

  void _rebuildSlotIndexes() {
    _slotsByDate.clear();
    _slotById.clear();
    for (final s in _slotsCache) {
      _slotById[s.id] = s;
      (_slotsByDate[s.logicalDate] ??= []).add(s);
    }
  }

  List<ScheduleSlotItem> slotsForDate(String date) {
    if (_slotsByDate.isEmpty && _slotsCache.isNotEmpty) _rebuildSlotIndexes();
    final list = _slotsByDate[date];
    return list == null ? const [] : UnmodifiableListView(list);
  }

  List<ScheduleSlotItem> slotsInMonth(int year, int month) {
    if (_slotsByDate.isEmpty && _slotsCache.isNotEmpty) _rebuildSlotIndexes();
    final prefix = '$year-${month.toString().padLeft(2, '0')}-';
    final out = <ScheduleSlotItem>[];
    for (final e in _slotsByDate.entries) {
      if (e.key.startsWith(prefix)) out.addAll(e.value);
    }
    return out;
  }

  ScheduleSlotItem? slotById(String id) {
    if (_slotById.isEmpty && _slotsCache.isNotEmpty) _rebuildSlotIndexes();
    return _slotById[id];
  }

  Future<void> saveTasks(
    List<TaskItem> tasks, {
    bool pushToCloud = false,
  }) =>
      _serial(() async {
        final now = ServerClock.now();
        _tasksCache = pushToCloud
            ? [for (final t in tasks) t.copyWith(updatedAt: now)]
            : List.from(tasks);
        await _persist(slots: false);
        await _pruneTaskOrder();
        if (pushToCloud) unawaited(SyncPort.instance.pushTasks(_tasksCache));
        notifyListeners();
      });

  Future<void> saveScheduleSlots(
    List<ScheduleSlotItem> slots, {
    bool pushToCloud = false,
  }) =>
      _serial(() async {
        final now = ServerClock.now();
        _slotsCache = pushToCloud
            ? [for (final s in slots) s.copyWith(updatedAt: now)]
            : List.from(slots);
        _invalidateSlotIndexes();
        await _persist(tasks: false);
        if (pushToCloud) unawaited(SyncPort.instance.pushSlots(_slotsCache));
        notifyListeners();
      });

  Future<void> reviveDeleted() => _serial(() async {
        final now = ServerClock.now();
        final taskGone = await SyncPort.instance.deletedTest('task');
        final slotGone = await SyncPort.instance.deletedTest('slot');
        final tasks = [
          for (final t in _tasksCache)
            if (taskGone(t.id)) t.copyWith(updatedAt: now),
        ];
        final slots = [
          for (final s in _slotsCache)
            if (slotGone(s.id)) s.copyWith(updatedAt: now),
        ];
        if (tasks.isEmpty && slots.isEmpty) return;
        final taskOf = {for (final t in tasks) t.id: t};
        final slotOf = {for (final s in slots) s.id: s};
        _tasksCache = [for (final t in _tasksCache) taskOf[t.id] ?? t];
        _slotsCache = [for (final s in _slotsCache) slotOf[s.id] ?? s];
        _invalidateSlotIndexes();
        await _persist();
        unawaited(SyncPort.instance.pushTasks(tasks));
        unawaited(SyncPort.instance.pushSlots(slots));
        notifyListeners();
      });

  Future<int> deleteUpcomingCalendarEvents() async {
    if (!SettingsService().cachedSettings.isCalendarSyncEnabled) return 0;
    final today = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    final ids = [
      for (final s in _slotsCache)
        if ((s.calendarEventId ?? '').isNotEmpty &&
            s.logicalDate.compareTo(today) >= 0)
          (s.calendarEventId!, s.id, s.logicalDate),
    ];
    if (ids.isEmpty) return 0;
    try {
      final results = await Future.wait([
        for (final (ev, id, day) in ids)
          GoogleCalendarService()
              .deleteSlotEvent(calendarEventId: ev, slotId: id, day: day)
              .catchError((_) => false),
      ]).timeout(const Duration(seconds: 15));
      return results.where((ok) => ok).length;
    } catch (e) {
      ErrorLog.note('RESET CALENDAR', e);
      return 0;
    }
  }

  Future<void> clearAll() => _serial(() async {
    if (AlarmService.isReady) {
      for (final s in _slotsCache) {
        unawaited(AlarmService().cancelAlarm(s.alarmId));
      }
      for (final t in _tasksCache) {
        unawaited(AlarmService().cancelAlarm(kpiReminderId(t.id)));
      }
    }
    for (final t in _calendarRetryTimers.values) {
      t.cancel();
    }
    _calendarRetryTimers.clear();
    _calendarRetries.clear();
    _outbox.clear();
    await PhoneEventIds.shared.clear();
    _tasksCache = [];
    _slotsCache = [];
    _invalidateSlotIndexes();
    _taskOrder = [];
    _doneCounts.clear();
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_taskOrderKey);
      await p.remove(doneCountsKey);
      await p.remove(_taskEventIdsKey);
    } catch (e, st) {
      ErrorLog.record(e, st);
    }
    _loadFailed = false;
    await _persist();
    notifyListeners();
  });

  Future<void> reloadFromStorage() => _serial(_reloadFromStorageLocked);

  Future<void> _reloadFromStorageLocked() async {
    _isInitialized = false;
    await _initLocked();
  }

  Future<void>? _initRun;

  bool _loadFailed = false;

  bool get loadFailed => _loadFailed;

  Future<void> init() {
    if (_isInitialized) return Future<void>.value();
    return _initRun ??= _serial(_initLocked).whenComplete(() => _initRun = null);
  }

  Future<void> _initLocked() async {
    try {
      final p = await SharedPreferences.getInstance();
      _taskOrder = p.getStringList(_taskOrderKey) ?? [];
    } catch (e, st) {
      ErrorLog.record(e, st);
    }
    if (_isInitialized) return;
    _loadFailed = false;
    await _readDoneCounts();
    try {
      final prefs = await SharedPreferences.getInstance();

      final tasks = await _decodeList(
        prefs,
        _tasksKey,
        (m) => TaskItem.fromMap(m),
      );
      final slots = await _decodeList(
        prefs,
        _slotsKey,
        (m) => ScheduleSlotItem.fromMap(m),
      );
      final unsent = await _unsentTasks();
      await _outbox.load();
      if (PhoneCalendarService.supported) {
        await PhoneEventIds.shared.seed(slots);
      }
      _tasksCache = tasks;
      if (!_isSortedByStartTime(slots)) {
        slots.sort(
          (a, b) => LogicalDateHelper.compareTimes(a.startTime, b.startTime),
        );
      }
      _slotsCache = slots;
      _invalidateSlotIndexes();

      final didMigrate = _migrateAndPurgeTimedTasks();
      final didPurge = purgeCompletedTasksFromPastDays(unsent: unsent);
      if (didMigrate || didPurge) {
        try {
          await _persist(restore: false, slots: didMigrate);
          await _saveDoneCounts();
        } on StorageWriteException catch (e) {
          ErrorLog.note('TASKS STORAGE: clean-up not saved', e);
        }
      }
      await _pruneTaskOrder(prefs);
    } catch (e) {
      _loadFailed = true;
      ErrorLog.note('TASKS STORAGE INIT', e);
    }

    _isInitialized = true;
    notifyListeners();
  }

  bool isShadowedBySlot(TaskItem task) => _slotsCache.any(
        (s) => s.linkedTaskId == task.id || s.id == 'slot_${task.id}',
      );

  bool Function(TaskItem) shadowedBySlotTest() {
    final byId = {for (final t in _tasksCache) t.id: t};
    final shadowed = <String>{};
    for (final s in _slotsCache) {
      final linked = s.linkedTaskId;
      if (linked != null && byId.containsKey(linked)) shadowed.add(linked);
      if (s.id.startsWith('slot_')) {
        final id = s.id.substring(5);
        if (byId.containsKey(id)) shadowed.add(id);
      }
    }
    return (t) => identical(byId[t.id], t)
        ? shadowed.contains(t.id)
        : isShadowedBySlot(t);
  }

  bool _anyTaskToMigrate() {
    if (_tasksCache.isEmpty) return false;
    final ids = <String>{};
    for (final t in _tasksCache) {
      if (t.scheduledTime != null) return true;
      ids.add(t.id);
    }
    for (final s in _slotsCache) {
      final linked = s.linkedTaskId;
      if (linked != null && ids.contains(linked)) return true;
      if (s.id.startsWith('slot_') && ids.contains(s.id.substring(5))) {
        return true;
      }
    }
    return false;
  }

  bool _migrateAndPurgeTimedTasks() {
    if (!_anyTaskToMigrate()) return false;
    bool changed = false;
    final tasksToKeep = <TaskItem>[];
    final linkedIds = <String>{};
    final atTime = <String>{};
    void index(ScheduleSlotItem s) {
      final linked = s.linkedTaskId;
      if (linked != null) linkedIds.add(linked);
      if (s.id.startsWith('slot_')) linkedIds.add(s.id.substring(5));
      atTime.add(
          '${s.logicalDate}|${s.startTime}|${s.title.trim().toLowerCase()}');
    }

    for (final s in _slotsCache) {
      index(s);
    }

    for (final task in _tasksCache) {
      final normTaskTitle = task.title.trim().toLowerCase();
      final isLinked = linkedIds.contains(task.id);
      if (task.scheduledTime != null || isLinked) {
        changed = true;
        if (!isLinked && task.scheduledTime != null) {
          final timeStr = hhmm(
            task.scheduledTime!.hour,
            task.scheduledTime!.minute,
          );
          final alreadyExists = atTime.contains(
            '${task.logicalDate}|$timeStr|$normTaskTitle',
          );
          if (!alreadyExists) {
            final made = (ScheduleSlotItem(
              id: 'slot_${task.id}',
              logicalDate: task.logicalDate,
              startTime: timeStr,
              endTime: addMinutesToTime(timeStr, task.durationMinutes),
              title: task.title,
              category: task.category,
              iconCodePoint: 0xe58b,
              colorHex: '#4F6BFF',
              isDone: task.isCompleted,
              alarmEnabled: task.alarmRequired,
              description: task.description,
            ));
            _slotsCache.add(made);
            _invalidateSlotIndexes();
            index(made);
          }
        }
      } else {
        tasksToKeep.add(task);
      }
    }

    if (changed) {
      final kept = {for (final t in tasksToKeep) t.id};
      final gone = [
        for (final t in _tasksCache)
          if (!kept.contains(t.id)) t.id,
      ];
      unawaited(SyncPort.instance.deleteTasks(gone));
      if (AlarmService.isReady) {
        for (final id in gone) {
          unawaited(AlarmService().cancelAlarm(kpiReminderId(id)));
        }
      }
      _tasksCache = tasksToKeep;
      _slotsCache =
          _slotsCache
              .map(
                (s) => s.linkedTaskId == null
                    ? s
                    : s.copyWith(clearLinkedTask: true),
              )
              .toList()
            ..sort(
              (a, b) =>
                  LogicalDateHelper.compareTimes(a.startTime, b.startTime),
            );
      _invalidateSlotIndexes();
    }

    return changed;
  }

  static bool _isSortedByStartTime(List<ScheduleSlotItem> slots) {
    for (var i = 1; i < slots.length; i++) {
      if (LogicalDateHelper.compareTimes(
            slots[i - 1].startTime,
            slots[i].startTime,
          ) >
          0) {
        return false;
      }
    }
    return true;
  }

  static Future<List<T>> _decodeList<T>(
    SharedPreferences prefs,
    String key,
    T Function(Map<String, dynamic>) fromMap,
  ) async {
    final rowStrings = await RecordStore.readRowStrings(key);
    if (rowStrings != null) {
      final out = <T>[];
      var broken = false;
      for (final rowJson in rowStrings) {
        try {
          final decoded = jsonDecode(rowJson);
          if (decoded is Map<String, dynamic>) {
            out.add(fromMap(decoded));
          } else if (decoded is Map) {
            out.add(fromMap(Map<String, dynamic>.from(decoded)));
          } else {
            broken = true;
            ErrorLog.note('TASKS CORRUPT', FormatException('non-map row in $key'));
          }
        } catch (err) {
          broken = true;
          ErrorLog.note('TASKS CORRUPT', err);
          debugPrint('[TASKS STORAGE] skipped a broken item in $key: $err');
        }
      }
      if (broken) {
        corruptionDetected.value = true;
        await _keepBackup(prefs, key, '[${rowStrings.join(',')}]');
      }
      return out;
    }

    final raw = await RecordStore.readJson(key);
    if (raw == null || raw.isEmpty) return <T>[];
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (e) {
      ErrorLog.note('TASKS CORRUPT', e);
      corruptionDetected.value = true;
      debugPrint('[TASKS STORAGE] unreadable $key, backup kept: $e');
      await _keepBackup(prefs, key, raw);
      return <T>[];
    }
    var broken = false;
    final out = decodeEach<T>(
      decoded,
      fromMap,
      onSkip: (err) {
        broken = true;
        ErrorLog.note('TASKS CORRUPT', err);
        debugPrint('[TASKS STORAGE] skipped a broken item in $key: $err');
      },
    );
    if (broken) {
      corruptionDetected.value = true;
      await _keepBackup(prefs, key, raw);
    }
    return out;
  }

  static Future<void> _keepBackup(
    SharedPreferences prefs,
    String key,
    String raw,
  ) => keepCorruptCopy(prefs, key, raw);

  Future<void> _persist({
    bool tasks = true,
    bool slots = true,
    bool restore = true,
    TaskItem? changedTask,
    String? removedTaskId,
    bool newTaskOnTop = false,
    ScheduleSlotItem? changedSlot,
    String? removedSlotId,
  }) async {
    if (_loadFailed) {
      debugPrint('[TASKS STORAGE] not saved: the last read failed');
      RecordStore.reportSkippedSave();
      if (restore) await _reloadFromStorageLocked();
      throw const StorageWriteException('tasks', 'the last read failed');
    }
    try {
      List<Map<String, dynamic>> allTasks() => [
        for (final t in _tasksCache) t.toMap(),
      ];
      if (tasks && (changedTask != null || removedTaskId != null)) {
        await RecordStore.writeRows(
          _tasksKey,
          upserts: [?changedTask?.toMap()],
          deleteIds: [?removedTaskId],
          all: allTasks,
          prepend: newTaskOnTop,
        );
      } else if (tasks) {
        await RecordStore.writeList(_tasksKey, [
          for (final t in _tasksCache) t.toMap(),
        ]);
      }
      if (slots && (changedSlot != null || removedSlotId != null)) {
        await RecordStore.writeRows(
          _slotsKey,
          upserts: [?changedSlot?.toMap()],
          deleteIds: [?removedSlotId],
          all: () => [for (final s in _slotsCache) s.toMap()],
        );
      } else if (slots) {
        await RecordStore.writeList(_slotsKey, [
          for (final s in _slotsCache) s.toMap(),
        ]);
      }
    } catch (e) {
      ErrorLog.note('TASKS STORAGE SAVE', e);
      if (restore) await _reloadFromStorageLocked();
      throw StorageWriteException('tasks', e);
    }
  }

  Future<void> addTask(TaskItem task) => _serial(() async {
    if (task.scheduledTime != null) {
      final timeStr = hhmm(
        task.scheduledTime!.hour,
        task.scheduledTime!.minute,
      );
      final slot = ScheduleSlotItem(
        id: 'slot_${task.id}',
        logicalDate: task.logicalDate,
        startTime: timeStr,
        endTime: addMinutesToTime(timeStr, task.durationMinutes),
        title: task.title,
        category: task.category,
        iconCodePoint: 0xe58b,
        colorHex: '#4F6BFF',
        alarmEnabled: task.alarmRequired,
        isDone: task.isCompleted,
        description: task.description,
      );
      await _addScheduleSlotsLocked([slot]);
      return;
    }

    final twins = _tasksCache
        .where(
          (t) =>
              t.id != task.id &&
              t.logicalDate == task.logicalDate &&
              t.deadline == task.deadline &&
              t.title.trim().toLowerCase() == task.title.trim().toLowerCase(),
        )
        .map((t) => t.id)
        .toList();
    final isNew = !_tasksCache.any((t) => t.id == task.id);
    _tasksCache.removeWhere((t) => t.id == task.id || twins.contains(t.id));
    _tasksCache.insert(0, task);

    if (isNew && twins.isEmpty) {
      await _persist(slots: false, changedTask: task, newTaskOnTop: true);
    } else {
      await _persist(slots: false);
    }
    for (final id in twins) {
      unawaited(SyncPort.instance.deleteTask(id));
      if (AlarmService.isReady) {
        unawaited(AlarmService().cancelAlarm(kpiReminderId(id)));
      }
    }
    unawaited(SyncPort.instance.pushTask(task));
    if (task.deadline != null && !task.isCompleted) _syncDeadlineAlarm(task);
    notifyListeners();
  });

  Future<void> toggleTask(String taskId) => _serial(() async {
    final idx = _tasksCache.indexWhere((t) => t.id == taskId);
    if (idx == -1) return;

    final current = _tasksCache[idx];
    final willBeCompleted = !current.isCompleted;
    final todayKey = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    final updated = current.copyWith(
      isCompleted: willBeCompleted,
      completedAtDate: willBeCompleted ? todayKey : null,
      clearCompletedAtDate: !willBeCompleted,
      updatedAt: ServerClock.now(),
    );
    _tasksCache[idx] = updated;

    await _persist(slots: false, changedTask: updated);
    unawaited(SyncPort.instance.pushTask(updated));
    _syncDeadlineAlarm(updated);
    notifyListeners();
  });

  bool purgeCompletedTasksFromPastDays({bool Function(TaskItem)? unsent}) {
    final today = LogicalDateHelper.currentLogicalDate();
    final todayKey = LogicalDateHelper.formatKey(today);
    final keepFrom = LogicalDateHelper.formatKey(
      LogicalDateHelper.addDays(today, -_keepUnsentDays),
    );
    final countBefore = _tasksCache.length;

    _tasksCache.removeWhere((t) {
      if (!_isDoneBefore(t, todayKey)) return false;
      if (!_isDoneBefore(t, keepFrom) && (unsent?.call(t) ?? false)) {
        return false;
      }
      final month = _doneMonthOf(t);
      _doneCounts[month] = (_doneCounts[month] ?? 0) + 1;
      return true;
    });

    return _tasksCache.length != countBefore;
  }

  static const _keepUnsentDays = 30;

  static const doneCountsKey = 'tasks_done_by_month_v1';
  final Map<String, int> _doneCounts = {};

  static String _doneMonthOf(TaskItem t) {
    final day = t.completedAtDate ?? t.logicalDate;
    return day.length < 7 ? day : day.substring(0, 7);
  }

  int doneInMonth(String month) =>
      (_doneCounts[month] ?? 0) +
      _tasksCache.where((t) => t.isCompleted && _doneMonthOf(t) == month).length;

  Future<void> _readDoneCounts() async {
    try {
      final p = await SharedPreferences.getInstance();
      final m = jsonDecode(p.getString(doneCountsKey) ?? '{}');
      _doneCounts.clear();
      if (m is! Map) return;
      m.forEach((k, v) {
        if (v is int && v > 0) _doneCounts['$k'] = v;
      });
    } catch (e, st) {
      ErrorLog.record(e, st);
    }
  }

  Future<void> _saveDoneCounts() async {
    try {
      final p = await SharedPreferences.getInstance();
      final json = jsonEncode(_doneCounts);
      if (json == p.getString(doneCountsKey)) return;
      await p.setString(doneCountsKey, json);
      doneCountsChanged.value++;
    } catch (e, st) {
      ErrorLog.record(e, st);
    }
  }

  static final ValueNotifier<int> doneCountsChanged = ValueNotifier(0);

  Future<bool> mergeDoneCounts(Map<dynamic, dynamic> remote) async {
    await init();
    var grew = false;
    remote.forEach((month, n) {
      if (n is! num || n <= (_doneCounts['$month'] ?? 0)) return;
      _doneCounts['$month'] = n.toInt();
      grew = true;
    });
    if (grew) {
      await _saveDoneCounts();
      notifyListeners();
    }
    return _doneCounts.entries.any((e) => remote[e.key] != e.value);
  }

  Future<bool Function(TaskItem)> _unsentTasks() async {
    final test = await SyncPort.instance.unsentTest('task');
    return (t) => test(t.id, t.toMap());
  }

  static bool isDoneOnPastDay(TaskItem t) =>
      t.isCompleted &&
      _isDoneBefore(
        t,
        LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate()),
      );

  static bool _isDoneBefore(TaskItem t, String todayKey) {
    if (!t.isCompleted) return false;
    final compDate = t.completedAtDate ?? t.logicalDate;
    return compDate.compareTo(todayKey) < 0;
  }

  Future<void> startNewDay() async {
    notifyListeners();
    await checkAndPurgeCompletedPastTasks();
  }

  Future<void> checkAndPurgeCompletedPastTasks() => _serial(() async {
    final didPurge =
        purgeCompletedTasksFromPastDays(unsent: await _unsentTasks());
    if (didPurge) {
      try {
        await _persist(slots: false);
        await _saveDoneCounts();
      } on StorageWriteException catch (e) {
        ErrorLog.note('TASKS STORAGE: day clean-up not saved', e);
      }
      await _pruneTaskOrder();
      notifyListeners();
    }
  });

  Future<void> deleteTask(String taskId) => _serial(() async {
    _tasksCache.removeWhere((t) => t.id == taskId);
    await _persist(slots: false, removedTaskId: taskId);
    await _pruneTaskOrder();
    unawaited(SyncPort.instance.deleteTask(taskId));
    if (AlarmService.isReady) {
      unawaited(AlarmService().cancelAlarm(kpiReminderId(taskId)));
    }
    notifyListeners();
  });

  Future<void> updateTask(TaskItem task) => _serial(() async {
    final idx = _tasksCache.indexWhere((t) => t.id == task.id);
    if (idx != -1) {
      task = task.copyWith(updatedAt: ServerClock.now());
      _tasksCache[idx] = task;
      await _persist(slots: false, changedTask: task);
      unawaited(SyncPort.instance.pushTask(task));
      _syncDeadlineAlarm(task);
      notifyListeners();
    }
  });

  Future<void> applyRemoteTask(TaskItem task) => applyRemoteTasks([task]);

  Future<int> applyRemoteTasks(Iterable<TaskItem> tasks) => _serial(() async {
    final todayKey = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    final index = {
      for (var i = 0; i < _tasksCache.length; i++) _tasksCache[i].id: i,
    };
    final changed = <TaskItem>[];
    for (final task in tasks) {
      final idx = index[task.id];
      if (idx != null) {
        if (!task.updatedAt.isAfter(_tasksCache[idx].updatedAt)) continue;
        _tasksCache[idx] = task;
      } else {
        if (_isDoneBefore(task, todayKey)) continue;
        index[task.id] = _tasksCache.length;
        _tasksCache.add(task);
      }
      changed.add(task);
    }
    if (changed.isEmpty) return 0;
    await _persist(slots: false);
    if (AlarmService.isReady) {
      for (final task in changed) {
        _syncDeadlineAlarm(task);
      }
    }
    notifyListeners();
    return changed.length;
  });

  Future<void> applyRemoteDelete(String id) => applyRemoteDeletes([id]);

  Future<void> applyRemoteDeletes(Iterable<String> ids) => _serial(() async {
    final gone = ids.toSet();
    if (gone.isEmpty) return;
    final tBefore = _tasksCache.length, sBefore = _slotsCache.length;
    for (final s in _slotsCache.where((s) => gone.contains(s.id))) {
      if (AlarmService.isReady) {
        unawaited(AlarmService().cancelAlarm(s.alarmId));
      }
    }
    if (AlarmService.isReady) {
      for (final t in _tasksCache.where((t) => gone.contains(t.id))) {
        unawaited(AlarmService().cancelAlarm(kpiReminderId(t.id)));
      }
    }
    _tasksCache.removeWhere((t) => gone.contains(t.id));
    _slotsCache.removeWhere((s) => gone.contains(s.id));
    _invalidateSlotIndexes();
    final tasks = _tasksCache.length != tBefore;
    final slots = _slotsCache.length != sBefore;
    if (!tasks && !slots) return;
    await _persist(tasks: tasks, slots: slots);
    if (tasks) await _pruneTaskOrder();
    notifyListeners();
  });

  Future<void> applyRemoteSlot(ScheduleSlotItem slot) =>
      applyRemoteSlots([slot]);

  Future<int> applyRemoteSlots(Iterable<ScheduleSlotItem> slots) =>
      _serial(() async {
    final byId = <String, ScheduleSlotItem>{
      for (final s in _slotsCache) s.id: s,
    };
    final bySig = <String, Set<String>>{};
    for (final s in _slotsCache) {
      (bySig[_slotSig(s)] ??= {}).add(s.id);
    }
    final changed = <String, ScheduleSlotItem>{};
    for (final slot in slots) {
      final normalized = slot.copyWith(
        startTime: normalizeTime(slot.startTime),
        endTime: normalizeTime(slot.endTime),
      );
      final id = normalized.id;
      final sig = _slotSig(normalized);
      final old = byId[id];
      if (old != null) {
        final local = old.updatedAt;
        final remote = normalized.updatedAt;
        if (local != null && (remote == null || !remote.isAfter(local))) {
          continue;
        }
        bySig[_slotSig(old)]?.remove(id);
        (bySig[sig] ??= {}).add(id);
        byId[id] = normalized;
      } else {
        final twins = bySig[sig] ??= {};
        if (twins.any((t) => t.compareTo(id) < 0)) {
          unawaited(SyncPort.instance.deleteSlot(id));
          continue;
        }
        for (final t in twins.toList()) {
          final s = byId.remove(t);
          twins.remove(t);
          changed.remove(t);
          if (s != null) _dropTwinEverywhere(s, keep: normalized);
        }
        twins.add(id);
        byId[id] = normalized;
      }
      changed[id] = normalized;
    }
    if (changed.isEmpty) return 0;
    _slotsCache = byId.values.toList();
    _slotsCache.sort(
      (a, b) => LogicalDateHelper.compareTimes(a.startTime, b.startTime),
    );
    _invalidateSlotIndexes();
    await _persist(tasks: false);
    final todayKey = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    for (final s in changed.values) {
      if (s.logicalDate.compareTo(todayKey) >= 0) {
        _syncSlotAlarm(s);
      }
    }
    notifyListeners();
    return changed.length;
  });

  static int kpiReminderId(String taskId) =>
      AlarmService.planDeadlineIdBase +
      (stableHash32(taskId) % AlarmService.deadlineIdSpan);

  static const alarmHorizonDays = 14;

  static String alarmHorizonEnd() =>
      LogicalDateHelper.formatKey(_alarmHorizonEndDate());

  static DateTime _alarmHorizonEndDate() => LogicalDateHelper.addDays(
    LogicalDateHelper.currentLogicalDate(),
    alarmHorizonDays,
  );

  static bool deadlineInHorizon(DateTime deadline) => !DateTime(
    deadline.year,
    deadline.month,
    deadline.day - 1,
  ).isAfter(_alarmHorizonEndDate());

  void resyncAlarms() {
    if (!AlarmService.isReady) return;
    final today = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    final end = alarmHorizonEnd();
    for (final s in _slotsCache) {
      if (s.logicalDate.compareTo(today) >= 0 &&
          s.logicalDate.compareTo(end) <= 0) {
        _syncSlotAlarm(s);
      }
    }
    for (final t in _tasksCache) {
      if (t.deadline == null || t.isCompleted) continue;
      if (deadlineInHorizon(t.deadline!)) _syncDeadlineAlarm(t);
    }
  }

  void _syncDeadlineAlarm(TaskItem t) {
    if (!AlarmService.isReady) return;
    if (t.isCompleted ||
        t.deadline == null ||
        !deadlineInHorizon(t.deadline!)) {
      unawaited(AlarmService().cancelAlarm(kpiReminderId(t.id)));
      return;
    }
    unawaited(
      AlarmService().scheduleKpiDeadlineReminder(
        taskId: stableHash32(t.id),
        subjectName: t.category.isNotEmpty
            ? t.category
            : SettingsService().cachedSettings.resolvedNotificationLanguage ==
                    'en'
                ? 'KPI'
                : 'КПІ',
        taskTitle: t.title,
        dueDate: t.deadline!,
      ),
    );
  }

  static bool slotNotifiesHere(ScheduleSlotItem slot, String horizonEnd,
          {required bool calendarSync}) =>
      !calendarSync &&
      !slot.isDone &&
      slot.alarmEnabled &&
      slot.logicalDate.compareTo(horizonEnd) <= 0;

  bool calendarReminds(String slotId) =>
      SettingsService().cachedSettings.isCalendarSyncEnabled &&
      !_outbox.hasWrite(slotId) &&
      !_outbox.isRemoved(slotId);

  void _syncSlotAlarm(ScheduleSlotItem slot) {
    if (!AlarmService.isReady) return;
    final alarms = AlarmService();
    if (!slotNotifiesHere(slot, alarmHorizonEnd(),
        calendarSync: calendarReminds(slot.id))) {
      unawaited(alarms.cancelAlarm(slot.alarmId));
      return;
    }
    unawaited(
      alarms.scheduleSlotReminder(
        alarmId: slot.alarmId,
        title: slot.title,
        logicalDate: slot.logicalDate,
        startTime: slot.startTime,
        leadMinutes: SettingsService().cachedSettings.alarmLeadMinutes,
      ),
    );
  }

  Future<void> addScheduleSlot(
    ScheduleSlotItem slot) =>
      addScheduleSlots([slot]);

  Future<void> addScheduleSlots(List<ScheduleSlotItem> slots) =>
      _serial(() => _addScheduleSlotsLocked(slots));

  Future<void> _addScheduleSlotsLocked(List<ScheduleSlotItem> slots) async {
    if (slots.isEmpty) return;
    final now = ServerClock.now();
    final added = <ScheduleSlotItem>[];
    final sameTime = <String>{};
    var droppedTwins = false;
    for (final slot in slots) {
      var toAdd = slot.copyWith(
        startTime: normalizeTime(slot.startTime),
        endTime: normalizeTime(slot.endTime),
        updatedAt: now,
      );
      final same = _slotsCache.indexWhere((s) => s.id == toAdd.id);
      if (same != -1) {
        if (_sameTime(_slotsCache[same], toAdd)) sameTime.add(toAdd.id);
        final oldEvent = _slotsCache[same].calendarEventId;
        if ((toAdd.calendarEventId ?? '').isEmpty && oldEvent != null) {
          toAdd = toAdd.copyWith(calendarEventId: oldEvent);
        }
        _slotsCache.removeAt(same);
      }
      if (_dropSlotTwins(toAdd)) droppedTwins = true;
      _insertSlotSorted(toAdd);
      added.removeWhere((s) => s.id == toAdd.id);
      added.add(toAdd);
    }
    final migrated = _migrateAndPurgeTimedTasks();

    if (added.length == 1 && !droppedTwins && !migrated) {
      await _persist(tasks: false, changedSlot: added.single);
    } else {
      await _persist();
    }
    for (final s in added) {
      _syncSlotAlarm(s);
    }
    unawaited(SyncPort.instance.pushSlots(added));
    notifyListeners();
    for (final s in added) {
      unawaited(
          _pushSlotToCalendar(s.id, restore: !sameTime.contains(s.id)));
    }
  }

  static bool _sameTime(ScheduleSlotItem a, ScheduleSlotItem b) =>
      a.logicalDate == b.logicalDate &&
      a.startTime == b.startTime &&
      a.endTime == b.endTime;

  void _insertSlotSorted(ScheduleSlotItem slot) {
    int cmp(ScheduleSlotItem a, ScheduleSlotItem b) =>
        LogicalDateHelper.compareTimes(a.startTime, b.startTime);
    for (var i = 1; i < _slotsCache.length; i++) {
      if (cmp(_slotsCache[i - 1], _slotsCache[i]) > 0) {
        _slotsCache.sort(cmp);
        break;
      }
    }
    var lo = 0, hi = _slotsCache.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (LogicalDateHelper.compareTimes(
              _slotsCache[mid].startTime, slot.startTime) <=
          0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    _slotsCache.insert(lo, slot);
    _invalidateSlotIndexes();
  }

  static String _slotSig(ScheduleSlotItem s) =>
      '${s.logicalDate}|${s.startTime}|${s.title.trim().toLowerCase()}';

  bool _dropSlotTwins(ScheduleSlotItem keep) {
    final sig = _slotSig(keep);
    final twins = _slotsCache
        .where((s) =>
            s.id != keep.id &&
            s.logicalDate == keep.logicalDate &&
            s.startTime == keep.startTime &&
            _slotSig(s) == sig)
        .toList();
    for (final s in twins) {
      _slotsCache.removeWhere((x) => x.id == s.id);
      _invalidateSlotIndexes();
      _dropTwinEverywhere(s, keep: keep);
    }
    return twins.isNotEmpty;
  }

  void _dropTwinEverywhere(
    ScheduleSlotItem s, {
    required ScheduleSlotItem keep,
  }) {
    if (AlarmService.isReady) {
      unawaited(AlarmService().cancelAlarm(s.alarmId));
    }
    SyncPort.instance.deleteSlot(s.id);
    final ev = s.calendarEventId;
    if (ev != null &&
        ev.isNotEmpty &&
        ev != keep.calendarEventId &&
        SettingsService().cachedSettings.isCalendarSyncEnabled) {
      unawaited(_deleteSlotFromCalendar(s.id, ev, s.logicalDate));
    }
  }

  final CalendarOutbox _outbox = CalendarOutbox.shared;

  @visibleForTesting
  CalendarOutbox get outboxForTest => _outbox;

  DateTime? _lastOutboxFlush;

  Future<void> flushCalendarOutbox({bool force = false}) async {
    await init();
    if (!SettingsService().cachedSettings.isCalendarSyncEnabled) return;
    final last = _lastOutboxFlush;
    if (!force &&
        last != null &&
        !olderThan(last, const Duration(minutes: 1))) {
      return;
    }
    _lastOutboxFlush = DateTime.now();
    await _removeTaskEvents();
    var failed = 0;
    for (final e in _outbox.deletes.entries) {
      if (failed >= 3) return;
      await _deleteSlotFromCalendar(e.value.slotId, e.key, e.value.day,
          retry: true);
      if (_outbox.hasDelete(e.key)) failed++;
    }
    for (final id in _outbox.writes) {
      if (failed >= 3) return;
      await _pushSlotToCalendar(id, retry: true);
      if (_outbox.hasWrite(id)) failed++;
    }
  }

  final Map<String, int> _calendarRetries = {};
  final Map<String, Timer> _calendarRetryTimers = {};

  void _retrySlotToCalendar(String slotId) {
    final n = _calendarRetries[slotId] ?? 0;
    if (n >= 3 || !SettingsService().cachedSettings.isCalendarSyncEnabled) {
      _calendarRetries.remove(slotId);
      _calendarRetryTimers.remove(slotId)?.cancel();
      return;
    }
    _calendarRetries[slotId] = n + 1;
    const waits = [
      Duration(seconds: 30),
      Duration(minutes: 2),
      Duration(minutes: 10),
    ];
    _calendarRetryTimers.remove(slotId)?.cancel();
    _calendarRetryTimers[slotId] = Timer(waits[n], () {
      _calendarRetryTimers.remove(slotId);
      if (_slotsCache.any((s) => s.id == slotId)) unawaited(_pushSlotToCalendar(slotId, retry: true));
    });
  }

  final Map<String, Future<void>> _calendarQueue = {};

  Future<void> _pushSlotToCalendar(String slotId,
      {bool retry = false, bool restore = false}) async {
    if (!SettingsService().cachedSettings.isCalendarSyncEnabled) return;
    _outbox.addWrite(slotId, retry: retry, restore: restore);
    final prev = _calendarQueue[slotId] ?? Future<void>.value();
    late final Future<void> next;
    next = prev
        .then((_) => _writeSlotToCalendar(slotId))
        .catchError((Object e) => ErrorLog.note('PLAN CALENDAR PUSH', e))
        .whenComplete(() {
          if (identical(_calendarQueue[slotId], next)) {
            _calendarQueue.remove(slotId);
          }
        });
    _calendarQueue[slotId] = next;
    await next;
  }

  bool _slotUnchanged(ScheduleSlotItem sent) {
    final now = slotById(sent.id);
    return now == null || now.updatedAt == sent.updatedAt;
  }

  void _resyncSlotAlarm(String slotId) {
    final s = slotById(slotId);
    if (s != null) _syncSlotAlarm(s);
  }

  Future<void> _writeSlotToCalendar(String slotId) async {
    final idx = _slotsCache.indexWhere((s) => s.id == slotId);
    if (idx == -1) {
      _outbox.doneWrite(slotId);
      return;
    }
    final slot = _slotsCache[idx];
    String? eventId;
    try {
      eventId = await GoogleCalendarService().createOrUpdateSlotEvent(
        slot: slot,
        leadMinutes: SettingsService().cachedSettings.alarmLeadMinutes,
        restore: _outbox.restores(slotId),
      );
    } on EventRemovedByUser {
      _calendarRetries.remove(slotId);
      if (_slotUnchanged(slot)) _outbox.doneWrite(slotId);
      _eventRemovedByUser(slot);
      return;
    } catch (e) {
      ErrorLog.note('PLAN CALENDAR PUSH', e);
    }
    if (eventId == null || eventId.isEmpty) {
      _retrySlotToCalendar(slotId);
      _resyncSlotAlarm(slotId);
      return;
    }
    _calendarRetries.remove(slotId);
    _outbox.clearRemoved(slotId);
    if (_slotUnchanged(slot)) {
      _outbox.doneWrite(slotId);
      _resyncSlotAlarm(slotId);
    }
    await _serial(() async {
      final now = _slotsCache.indexWhere((s) => s.id == slotId);
      if (now == -1) {
        if (eventId != slot.calendarEventId) {
          unawaited(_deleteSlotFromCalendar(slotId, eventId!, slot.logicalDate));
        }
        return;
      }
      if (_slotsCache[now].calendarEventId != eventId) {
        _slotsCache[now] = _slotsCache[now].copyWith(
          calendarEventId: eventId,
          updatedAt: ServerClock.now(),
        );
        _invalidateSlotIndexes();
        try {
          await _persist(
              tasks: false, changedSlot: _slotsCache[now], restore: false);
        } on StorageWriteException catch (e) {
          ErrorLog.note('PLAN CALENDAR PUSH: event id not saved', e);
        }
        unawaited(SyncPort.instance.pushSlot(_slotsCache[now]));
        notifyListeners();
      }
    });
    ExternalCalendarService().markChanged(
      DateTime.tryParse(slot.logicalDate) ??
          LogicalDateHelper.currentLogicalDate(),
    );
  }

  Future<void> toggleScheduleSlot(String slotId) => _serial(() async {
    final idx = _slotsCache.indexWhere((s) => s.id == slotId);
    if (idx == -1) return;

    final updated = _slotsCache[idx].copyWith(
      isDone: !_slotsCache[idx].isDone,
      updatedAt: ServerClock.now(),
    );
    _slotsCache[idx] = updated;
    _invalidateSlotIndexes();

    await _persist(tasks: false, changedSlot: updated);
    _syncSlotAlarm(updated);
    unawaited(SyncPort.instance.pushSlot(updated));
    notifyListeners();
  });

  List<ScheduleSlotItem> laterInSeries(String slotId) {
    final slot = _slotsCache.where((s) => s.id == slotId).firstOrNull;
    final series = slot?.seriesId;
    if (slot == null || series == null) return const [];
    return [
      for (final s in _slotsCache)
        if (s.seriesId == series &&
            s.logicalDate.compareTo(slot.logicalDate) > 0)
          s,
    ];
  }

  Future<void> deleteScheduleSlots(List<String> slotIds) async {
    for (final id in slotIds) {
      await deleteScheduleSlot(id);
    }
  }

  Future<void> deleteScheduleSlot(String slotId) => _serial(() async {
    final slot = _slotsCache.firstWhere(
      (s) => s.id == slotId,
      orElse: () => ScheduleSlotItem(
        id: '',
        logicalDate: '',
        startTime: '',
        endTime: '',
        title: '',
        category: '',
        iconCodePoint: 0,
        colorHex: '',
      ),
    );
    String? removedTaskId;
    if (slot.id.isNotEmpty) {
      final linked = slot.linkedTaskId;
      if (linked != null && _tasksCache.any((t) => t.id == linked)) {
        _tasksCache.removeWhere((t) => t.id == linked);
        removedTaskId = linked;
      }
      if (AlarmService.isReady) {
        unawaited(AlarmService().cancelAlarm(slot.alarmId));
        if (removedTaskId != null) {
          unawaited(AlarmService().cancelAlarm(kpiReminderId(removedTaskId)));
        }
      }
    }
    _slotsCache.removeWhere((s) => s.id == slotId);
    _invalidateSlotIndexes();
    await _persist(
      tasks: removedTaskId != null,
      removedTaskId: removedTaskId,
      removedSlotId: slotId,
    );
    unawaited(SyncPort.instance.deleteSlot(slotId));
    if (removedTaskId != null) {
      unawaited(SyncPort.instance.deleteTask(removedTaskId));
    }
    notifyListeners();
    final eventId = slot.calendarEventId;
    if (slot.id.isNotEmpty && eventId != null && eventId.isNotEmpty) {
      unawaited(_deleteSlotFromCalendar(slotId, eventId, slot.logicalDate));
    }
  });

  Future<void> _deleteSlotFromCalendar(
    String slotId,
    String eventId,
    String logicalDate, {
    bool retry = false,
  }) async {
    if (!SettingsService().cachedSettings.isCalendarSyncEnabled) return;
    _outbox.addDelete(eventId, slotId: slotId, day: logicalDate, retry: retry);
    final prev = _calendarQueue[slotId] ?? Future<void>.value();
    late final Future<void> next;
    next = prev
        .then((_) async {
          if (!_outbox.hasDelete(eventId)) return;
          if (!GoogleCalendarService().canDeleteEventId(eventId)) {
            _outbox.doneDelete(eventId);
            return;
          }
          final ok = await GoogleCalendarService().deleteSlotEvent(
            calendarEventId: eventId,
            slotId: slotId,
            day: logicalDate,
          );
          if (!ok) return;
          _outbox.doneDelete(eventId);
          ExternalCalendarService().markChanged(
            DateTime.tryParse(logicalDate) ??
                LogicalDateHelper.currentLogicalDate(),
          );
        })
        .catchError((Object e) => ErrorLog.note('PLAN CALENDAR DELETE', e))
        .whenComplete(() {
          if (identical(_calendarQueue[slotId], next)) {
            _calendarQueue.remove(slotId);
          }
        });
    _calendarQueue[slotId] = next;
    await next;
  }

  Future<int> keepSlotMomentsForDayStart(int oldMinutes, int newMinutes) =>
      _serial(() async {
        if (oldMinutes == newMinutes) return 0;
        final lo = oldMinutes < newMinutes ? oldMinutes : newMinutes;
        final hi = oldMinutes < newMinutes ? newMinutes : oldMinutes;
        final shift = newMinutes < oldMinutes ? 1 : -1;
        final now = ServerClock.now();
        final moved = <ScheduleSlotItem>[];
        for (var i = 0; i < _slotsCache.length; i++) {
          final s = _slotsCache[i];
          final p = s.startTime.split(':');
          final h = p.length == 2 ? int.tryParse(p[0]) : null;
          final m = p.length == 2 ? int.tryParse(p[1]) : null;
          final day = DateTime.tryParse(s.logicalDate);
          if (h == null || m == null || day == null) continue;
          final t = h * 60 + m;
          if (t < lo || t >= hi) continue;
          final next = s.copyWith(
            logicalDate: LogicalDateHelper.formatKey(
                LogicalDateHelper.addDays(day, shift)),
            updatedAt: now,
          );
          _slotsCache[i] = next;
          moved.add(next);
        }
        if (moved.isEmpty) return 0;
        _invalidateSlotIndexes();
        try {
          await _persist(tasks: false);
        } on StorageWriteException catch (e) {
          ErrorLog.note('TASKS STORAGE: day start move not saved', e);
          return 0;
        }
        unawaited(SyncPort.instance.pushSlots(moved));
        resyncAlarms();
        notifyListeners();
        return moved.length;
      });

  Future<void> updateScheduleSlot(
    ScheduleSlotItem slot, {
    bool following = false,
  }) async {
    final later =
        following ? laterInSeries(slot.id) : const <ScheduleSlotItem>[];
    await _updateScheduleSlot(slot);
    await addScheduleSlots([for (final s in later) _likeFirst(slot, s)]);
  }

  static ScheduleSlotItem _likeFirst(
    ScheduleSlotItem first,
    ScheduleSlotItem later,
  ) =>
      ScheduleSlotItem(
        id: later.id,
        logicalDate: later.logicalDate,
        isDone: later.isDone,
        alarmId: later.alarmId,
        linkedTaskId: later.linkedTaskId,
        calendarEventId: later.calendarEventId,
        startTime: first.startTime,
        endTime: first.endTime,
        title: first.title,
        category: first.category,
        iconCodePoint: first.iconCodePoint,
        colorHex: first.colorHex,
        alarmEnabled: first.alarmEnabled,
        description: first.description,
        location: first.location,
        guests: first.guests,
        addMeet: first.addMeet,
        colorId: first.colorId,
        seriesId: first.seriesId,
        repeatDays: first.repeatDays,
      );

  Future<void> _updateScheduleSlot(ScheduleSlotItem slot) => _serial(() async {
    final idx = _slotsCache.indexWhere((s) => s.id == slot.id);
    if (idx != -1) {
      ScheduleSlotItem slotToUpdate = slot.copyWith(
        startTime: normalizeTime(slot.startTime),
        endTime: normalizeTime(slot.endTime),
        updatedAt: ServerClock.now(),
      );

      if ((slotToUpdate.calendarEventId == null ||
              slotToUpdate.calendarEventId!.isEmpty) &&
          _slotsCache[idx].calendarEventId != null) {
        slotToUpdate = slotToUpdate.copyWith(
          calendarEventId: _slotsCache[idx].calendarEventId,
        );
      }

      final oldStartTime = _slotsCache[idx].startTime;
      final sameTime = _sameTime(_slotsCache[idx], slotToUpdate);
      _slotsCache[idx] = slotToUpdate;
      final droppedTwins = _dropSlotTwins(slotToUpdate);
      if (slotToUpdate.startTime != oldStartTime) {
        _slotsCache.sort(
          (a, b) => LogicalDateHelper.compareTimes(a.startTime, b.startTime),
        );
      }
      _invalidateSlotIndexes();
      final migrated = _migrateAndPurgeTimedTasks();
      if (!droppedTwins && !migrated) {
        await _persist(tasks: false, changedSlot: slotToUpdate);
      } else {
        await _persist();
      }
      _syncSlotAlarm(slotToUpdate);
      unawaited(SyncPort.instance.pushSlot(slotToUpdate));
      notifyListeners();
      unawaited(_pushSlotToCalendar(slotToUpdate.id, restore: !sameTime));
    }
  });

  static const _taskEventIdsKey = 'task_calendar_event_ids_v1';
  static const _taskSlotPrefix = 'temp_task_slot_';

  Map<String, String> _taskEventIds(SharedPreferences p) {
    try {
      final m = jsonDecode(p.getString(_taskEventIdsKey) ?? '{}') as Map;
      return {for (final e in m.entries) '${e.key}': '${e.value}'};
    } catch (_) {
      return {};
    }
  }

  Future<void> _removeTaskEvents() async {
    final prefs = await SharedPreferences.getInstance();
    final calendar = GoogleCalendarService();
    final events = _taskEventIds(prefs)
      ..removeWhere((_, id) => !calendar.canDeleteEventId(id));
    if (events.isEmpty) return;
    final ofPlan = {for (final s in _slotsCache) ?s.calendarEventId};
    final done = <String>{};
    var failed = 0;
    await runLimited(events.entries.toList(), 4, (e) async {
      if (failed >= 3) return;
      final ok = ofPlan.contains(e.value) ||
          await calendar.deleteTaskEvent(
              eventId: e.value, slotId: '$_taskSlotPrefix${e.key}');
      ok ? done.add(e.key) : failed++;
    });
    if (done.isEmpty) return;
    final left = _taskEventIds(prefs)..removeWhere((id, _) => done.contains(id));
    if (left.isEmpty) {
      await prefs.remove(_taskEventIdsKey);
    } else {
      await prefs.setString(_taskEventIdsKey, jsonEncode(left));
    }
    ExternalCalendarService()
        .markChanged(LogicalDateHelper.currentLogicalDate());
  }

  void _eventRemovedByUser(ScheduleSlotItem slot) {
    _outbox.markRemoved(slot.id, slot.logicalDate);
    _resyncSlotAlarm(slot.id);
  }

  Future<int> syncPlanWithDeviceCalendar({bool includeTomorrow = true}) async {
    await init();
    final today = LogicalDateHelper.currentLogicalDate();
    final todayStr = LogicalDateHelper.formatKey(today);
    final tomorrowStr = LogicalDateHelper.formatKey(
      LogicalDateHelper.addDays(today, 1),
    );

    final targetSlots = _slotsCache.where((s) {
      if (s.logicalDate == todayStr) return true;
      if (includeTomorrow && s.logicalDate == tomorrowStr) return true;
      return false;
    }).toList();

    await _removeTaskEvents();
    if (targetSlots.isEmpty) return 0;

    final idMap = await GoogleCalendarService().syncDailySlots(
      slots: targetSlots,
      leadMinutes: SettingsService().cachedSettings.alarmLeadMinutes,
      restores: _outbox.restores,
      onRemoved: _eventRemovedByUser,
    );

    for (final s in targetSlots) {
      if (!idMap.containsKey(s.id) && !_outbox.isRemoved(s.id)) continue;
      if (idMap.containsKey(s.id)) _outbox.clearRemoved(s.id);
      if (_slotUnchanged(s)) {
        _outbox.doneWrite(s.id);
        _resyncSlotAlarm(s.id);
      }
    }

    if (idMap.isNotEmpty) {
      await _serial(() async {
        final changed = <ScheduleSlotItem>[];
        for (int i = 0; i < _slotsCache.length; i++) {
          final slot = _slotsCache[i];
          if (idMap.containsKey(slot.id) &&
              idMap[slot.id] != slot.calendarEventId) {
            _slotsCache[i] = slot.copyWith(
              calendarEventId: idMap[slot.id],
              updatedAt: ServerClock.now(),
            );
            changed.add(_slotsCache[i]);
          }
        }
        if (changed.isNotEmpty) {
          _invalidateSlotIndexes();
          await _persist(tasks: false);
          unawaited(SyncPort.instance.pushSlots(changed));
          notifyListeners();
        }
      });
      final calendar = ExternalCalendarService();
      calendar.markChanged(today);
      final next = LogicalDateHelper.addDays(today, 1);
      if (includeTomorrow && next.month != today.month) {
        calendar.markChanged(next);
      }
    }
    return idMap.length;
  }

  static String addMinutesToTime(String time, int minutes) {
    final parts = time.split(':');
    final h = int.tryParse(parts[0]) ?? 12;
    final m = int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0;
    final total = ((h * 60 + m + minutes) % 1440 + 1440) % 1440;
    final resH = total ~/ 60;
    final resM = total % 60;
    return hhmm(resH, resM);
  }
}
