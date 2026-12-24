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
import '../../core/utils/stable_hash.dart';
import 'alarm_service.dart';
import 'calendar_outbox.dart';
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
  // Collections in RecordStore (SQLite on Android and Windows).
  static const String _tasksKey = RecordStore.tasks;
  static const String _slotsKey = RecordStore.slots;
  static const String _taskOrderKey = 'app_task_manual_order_v1';

  /// Task ids in the order the user dragged them (Plan → Tasks).
  List<String> _taskOrder = [];

  /// A read-only view (no copy on every build; setTaskOrder makes a new list).
  List<String> get taskOrder => UnmodifiableListView(_taskOrder);

  /// Changes with every new manual order (screens keep sorted lists).
  Object get taskOrderStamp => _taskOrder;

  Future<void> setTaskOrder(List<String> ids) async {
    _taskOrder = [...ids];
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_taskOrderKey, _taskOrder);
    notifyListeners();
  }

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

  /// [pushToCloud]: a backup restore. Each item gets a new change time and
  /// goes to the cloud, so the older cloud copies do not replace it at the
  /// next sync.
  Future<void> saveTasks(
    List<TaskItem> tasks, {
    bool pushToCloud = false,
  }) async {
    final now = ServerClock.now();
    _tasksCache = pushToCloud
        ? [for (final t in tasks) t.copyWith(updatedAt: now)]
        : List.from(tasks);
    await _persist(slots: false);
    await _pruneTaskOrder();
    if (pushToCloud) unawaited(SyncPort.instance.pushTasks(_tasksCache));
    notifyListeners();
  }

  Future<void> saveScheduleSlots(
    List<ScheduleSlotItem> slots, {
    bool pushToCloud = false,
  }) async {
    final now = ServerClock.now();
    _slotsCache = pushToCloud
        ? [for (final s in slots) s.copyWith(updatedAt: now)]
        : List.from(slots);
    _invalidateSlotIndexes();
    await _persist(tasks: false);
    if (pushToCloud) unawaited(SyncPort.instance.pushSlots(_slotsCache));
    notifyListeners();
  }

  /// Full reset: plan items of today and later are removed from Google
  /// Calendar; earlier ones stay there as history. Returns how many were
  /// removed. Runs before the local data is cleared (it needs the ids).
  Future<int> deleteUpcomingCalendarEvents() async {
    if (!SettingsService().cachedSettings.isCalendarSyncEnabled) return 0;
    final today = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    // All at once with one time limit: offline, the reset does not wait
    // 10 s per event.
    final ids = [
      for (final s in _slotsCache)
        if ((s.calendarEventId ?? '').isNotEmpty &&
            s.logicalDate.compareTo(today) >= 0) // the past stays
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

  Future<void> clearAll() async {
    // Reminders of the old data must not ring after a reset or an account
    // change.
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
    // The manual order holds the old task ids: it goes too.
    _taskOrder = [];
    _doneCounts.clear();
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_taskOrderKey);
      await p.remove(doneCountsKey);
      await p.remove(_taskEventIdsKey);
    } catch (e, st) {
      // Not silent: kept in the error log (type and place only).
      ErrorLog.record(e, st);
    }
    // An explicit reset: the store must be empty, read or not.
    _loadFailed = false;
    await _persist();
    notifyListeners();
  }

  /// Reads tasks and plan items again from storage (after a backup
  /// restore wrote them there).
  Future<void> reloadFromStorage() async {
    // A read that started earlier finishes first: its older result must
    // not land after this one.
    await _initRun;
    _isInitialized = false;
    await init();
  }

  /// The read in progress: calls at the same time share it.
  Future<void>? _initRun;

  /// True when the last read of storage failed. Nothing is written then:
  /// the memory lists may be empty, and a save would replace the stored
  /// tasks and plan items with them (RecordStore deletes the missing rows).
  bool _loadFailed = false;

  /// True when the last read failed (the widget taps wait then).
  bool get loadFailed => _loadFailed;

  Future<void> init() =>
      _initRun ??= _init().whenComplete(() => _initRun = null);

  Future<void> _init() async {
    try {
      final p = await SharedPreferences.getInstance();
      _taskOrder = p.getStringList(_taskOrderKey) ?? [];
    } catch (e, st) {
      // Not silent: kept in the error log (type and place only).
      ErrorLog.record(e, st);
    }
    if (_isInitialized) return;
    _loadFailed = false;
    await _readDoneCounts();
    try {
      final prefs = await SharedPreferences.getInstance();

      // One broken record must not wipe the list: parse each item on its
      // own and skip the broken ones. If the whole value is unreadable,
      // keep a copy of the raw text before anything overwrites it.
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
      // Both lists change at once, after every await: a save between the
      // two reads (after a restore) would write the old plan items over
      // the restored ones.
      _tasksCache = tasks;
      // By time, as every change keeps them: single-row saves add a new
      // plan item at the end of the stored list.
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
          // No read back here: this is the read (it would wait for itself).
          await _persist(restore: false, slots: didMigrate);
          await _saveDoneCounts();
        } on StorageWriteException catch (e) {
          // The lists were read fine; only the clean-up is not stored yet.
          // The next save writes it.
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

  /// True when a plan item stands for [task]: linked, made from it, or the
  /// same title on the same day. Then only the plan item is shown and kept.
  bool isShadowedBySlot(TaskItem task) {
    final title = task.title.trim().toLowerCase();
    return _slotsCache.any(
      (s) =>
          s.linkedTaskId == task.id ||
          s.id == 'slot_${task.id}' ||
          // Same title on the same day only: a task "Gym" must not be
          // hidden because some old day had a "Gym" plan item.
          (s.logicalDate == task.logicalDate &&
              s.title.trim().toLowerCase() == title),
    );
  }

  /// The same test as [isShadowedBySlot] for a whole task list: the slot
  /// index is built once, so a list costs O(tasks + slots) instead of
  /// O(tasks x slots). Use it only while the slots do not change.
  bool Function(TaskItem) shadowedBySlotTest() {
    // Indexed by the few tasks, not the many plan items: years of plan
    // items made one lowercase "day|title" string each on every plan
    // screen reload. A slot's title is read only on a day that has tasks.
    final byId = {for (final t in _tasksCache) t.id: t};
    final titlesByDay = <String, Map<String, List<String>>>{};
    for (final t in _tasksCache) {
      (titlesByDay[t.logicalDate] ??= {})
          .putIfAbsent(t.title.trim().toLowerCase(), () => [])
          .add(t.id);
    }
    final shadowed = <String>{};
    for (final s in _slotsCache) {
      final linked = s.linkedTaskId;
      if (linked != null && byId.containsKey(linked)) shadowed.add(linked);
      if (s.id.startsWith('slot_')) {
        final id = s.id.substring(5);
        if (byId.containsKey(id)) shadowed.add(id);
      }
      final titles = titlesByDay[s.logicalDate];
      if (titles != null) {
        final ids = titles[s.title.trim().toLowerCase()];
        if (ids != null) shadowed.addAll(ids);
      }
    }
    // A task that is not the stored one (another copy): the full test.
    return (t) => identical(byId[t.id], t)
        ? shadowed.contains(t.id)
        : isShadowedBySlot(t);
  }

  /// True when [_migrateAndPurgeTimedTasks] would change something: the
  /// same conditions, indexed by the few tasks instead of years of plan
  /// items (it built three strings per plan item on every add and load).
  bool _anyTaskToMigrate() {
    if (_tasksCache.isEmpty) return false;
    final ids = <String>{};
    final titlesByDay = <String, Set<String>>{};
    for (final t in _tasksCache) {
      if (t.scheduledTime != null) return true;
      ids.add(t.id);
      (titlesByDay[t.logicalDate] ??= {}).add(t.title.trim().toLowerCase());
    }
    for (final s in _slotsCache) {
      final linked = s.linkedTaskId;
      if (linked != null && ids.contains(linked)) return true;
      if (s.id.startsWith('slot_') && ids.contains(s.id.substring(5))) {
        return true;
      }
      final titles = titlesByDay[s.logicalDate];
      if (titles != null && titles.contains(s.title.trim().toLowerCase())) {
        return true;
      }
    }
    return false;
  }

  bool _migrateAndPurgeTimedTasks() {
    if (!_anyTaskToMigrate()) return false;
    bool changed = false;
    final tasksToKeep = <TaskItem>[];
    // Indexes built once: O(tasks + slots) instead of a scan of every slot
    // per task. Kept up to date below when a slot is added, so the result
    // is the same as the old per-task scans.
    final linkedIds = <String>{};
    final sameDay = <String>{};
    final atTime = <String>{};
    void index(ScheduleSlotItem s) {
      final linked = s.linkedTaskId;
      if (linked != null) linkedIds.add(linked);
      if (s.id.startsWith('slot_')) linkedIds.add(s.id.substring(5));
      sameDay.add('${s.logicalDate}|${s.title.trim().toLowerCase()}');
      atTime.add('${s.logicalDate}|${s.startTime}|${s.title.toLowerCase()}');
    }

    for (final s in _slotsCache) {
      index(s);
    }

    for (final task in _tasksCache) {
      final normTaskTitle = task.title.trim().toLowerCase();
      // A task due on another day is its own task, not the plan item of the
      // day it was made.
      final due = task.deadline;
      final dueElsewhere = due != null &&
          LogicalDateHelper.formatKey(LogicalDateHelper.getLogicalDate(due)) !=
              task.logicalDate;
      final isLinkedOrDuplicateSlot =
          linkedIds.contains(task.id) ||
          (!dueElsewhere &&
              sameDay.contains('${task.logicalDate}|$normTaskTitle'));
      if (task.scheduledTime != null || isLinkedOrDuplicateSlot) {
        changed = true;
        if (!isLinkedOrDuplicateSlot && task.scheduledTime != null) {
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
      // The removed tasks must be deleted in the cloud too: else the next
      // pull brings them back, this migration removes them again, and so
      // on. (The new and changed slots go up with the next sync's push.)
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
      // The linked tasks are gone now: drop only the link. Every other
      // field (place, guests, Meet, colour) stays.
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
          }
        } catch (err) {
          broken = true;
          debugPrint('[TASKS STORAGE] skipped a broken item in $key: $err');
        }
      }
      if (broken) await _keepBackup(prefs, key, '[${rowStrings.join(',')}]');
      return out;
    }

    final raw = await RecordStore.readJson(key);
    if (raw == null || raw.isEmpty) return <T>[];
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (e) {
      debugPrint('[TASKS STORAGE] unreadable $key, backup kept: $e');
      await _keepBackup(prefs, key, raw);
      return <T>[];
    }
    // The shared per-item parser (one broken item does not drop the list).
    // A broken item is dropped from memory and the next save removes it
    // from the store: keep the full text first so nothing is lost for good.
    var broken = false;
    final out = decodeEach<T>(
      decoded,
      fromMap,
      onSkip: (err) {
        broken = true;
        debugPrint('[TASKS STORAGE] skipped a broken item in $key: $err');
      },
    );
    if (broken) await _keepBackup(prefs, key, raw);
    return out;
  }

  /// Keeps every different unreadable copy of [key] (corrupt_copy.dart).
  static Future<void> _keepBackup(
    SharedPreferences prefs,
    String key,
    String raw,
  ) => keepCorruptCopy(prefs, key, raw);

  /// Saves the lists; false for one that did not change. Throws
  /// [StorageWriteException]; with [restore] the memory lists are read back
  /// first.
  /// [changedTask] / [removedTaskId], [changedSlot] / [removedSlotId]: write
  /// only this row. [newTaskOnTop]: a new task that is first in the list.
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
      // The memory lists may be empty: a save would replace the stored
      // tasks and plan items with them. Read again; the change is not saved.
      debugPrint('[TASKS STORAGE] not saved: the last read failed');
      RecordStore.reportSkippedSave();
      if (restore) await reloadFromStorage();
      throw const StorageWriteException('tasks', 'the last read failed');
    }
    try {
      // Only the changed records are written (RecordStore compares).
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
        // The stored order of plan items does not matter: they are sorted
        // by time on load.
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
      // RecordStore counted the failure (the app shows a message). Back to
      // the stored state.
      if (restore) await reloadFromStorage();
      throw StorageWriteException('tasks', e);
    }
  }

  // ==========================================
  // TASK OPERATIONS
  // ==========================================

  Future<void> addTask(TaskItem task) async {
    // Strict rule: if a task has a scheduledTime, it belongs ONLY in Розклад дня (slots), NEVER in Завдання!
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
      await addScheduleSlot(slot);
      return;
    }

    // A task with the same title, day and deadline is the same task: the old
    // copy is removed everywhere, so sync does not bring it back.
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

    // Saved first: nothing goes to the cloud when the save failed. A new
    // task alone is one row (on top, as the list has it).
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
    // Guarded (isReady) and with errors caught, like every other reminder.
    if (task.deadline != null && !task.isCompleted) _syncDeadlineAlarm(task);
    notifyListeners();
  }

  Future<void> toggleTask(String taskId) async {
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
    // Done: cancels the reminder; not done with a deadline: plans it again.
    _syncDeadlineAlarm(updated);
    notifyListeners();
  }

  /// Deletes done tasks of past days; undone ones stay. A done task the cloud
  /// does not have ([unsent]) waits, [_keepUnsentDays] at most, hidden by the
  /// screens.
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

  /// Done tasks already deleted at a day change, by month ("2026-12"): the
  /// statistics still count them.
  static const doneCountsKey = 'tasks_done_by_month_v1';
  final Map<String, int> _doneCounts = {};

  static String _doneMonthOf(TaskItem t) {
    final day = t.completedAtDate ?? t.logicalDate;
    return day.length < 7 ? day : day.substring(0, 7);
  }

  /// Tasks done in the month ("2026-12"), the deleted ones too.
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
      await p.setString(doneCountsKey, jsonEncode(_doneCounts));
    } catch (e, st) {
      ErrorLog.record(e, st);
    }
  }

  Future<bool Function(TaskItem)> _unsentTasks() async {
    final test = await SyncPort.instance.unsentTest('task');
    return (t) => test(t.id, t.toMap());
  }

  /// Done on an earlier day: kept only until its upload, not shown.
  static bool isDoneOnPastDay(TaskItem t) =>
      t.isCompleted &&
      _isDoneBefore(
        t,
        LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate()),
      );

  /// Done on an earlier logical day (such tasks are purged at day change).
  static bool _isDoneBefore(TaskItem t, String todayKey) {
    if (!t.isCompleted) return false;
    final compDate = t.completedAtDate ?? t.logicalDate;
    return compDate.compareTo(todayKey) < 0;
  }

  /// A new logical day: old done tasks go, and the open screens redraw.
  Future<void> startNewDay() async {
    notifyListeners();
    await checkAndPurgeCompletedPastTasks();
  }

  Future<void> checkAndPurgeCompletedPastTasks() async {
    final didPurge =
        purgeCompletedTasksFromPastDays(unsent: await _unsentTasks());
    if (didPurge) {
      try {
        await _persist(slots: false);
        await _saveDoneCounts();
      } on StorageWriteException catch (e) {
        // Runs from a timer: nobody waits for it. The app shows a message.
        ErrorLog.note('TASKS STORAGE: day clean-up not saved', e);
      }
      await _pruneTaskOrder();
      notifyListeners();
    }
  }

  Future<void> deleteTask(String taskId) async {
    _tasksCache.removeWhere((t) => t.id == taskId);
    await _persist(slots: false, removedTaskId: taskId);
    await _pruneTaskOrder();
    unawaited(SyncPort.instance.deleteTask(taskId));
    if (AlarmService.isReady) {
      unawaited(AlarmService().cancelAlarm(kpiReminderId(taskId)));
    }
    notifyListeners();
  }

  Future<void> updateTask(TaskItem task) async {
    final idx = _tasksCache.indexWhere((t) => t.id == task.id);
    if (idx != -1) {
      // An edit is newer than every other copy: without a new change time
      // another device keeps its old copy.
      task = task.copyWith(updatedAt: ServerClock.now());
      _tasksCache[idx] = task;
      await _persist(slots: false, changedTask: task);
      unawaited(SyncPort.instance.pushTask(task));
      // Also cancels the reminder when the deadline was cleared.
      _syncDeadlineAlarm(task);
      notifyListeners();
    }
  }

  /// Applies a task from the cloud. No push and no calendar: the other device
  /// did that. An older copy is ignored.
  Future<void> applyRemoteTask(TaskItem task) => applyRemoteTasks([task]);

  /// Many cloud tasks at once: one save and one update of the screens.
  /// Returns how many changed here.
  Future<int> applyRemoteTasks(Iterable<TaskItem> tasks) async {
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
        // A task finished on an earlier day was purged here on purpose.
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
        // Also cancels the reminder when the deadline was cleared elsewhere.
        _syncDeadlineAlarm(task);
      }
    }
    notifyListeners();
    return changed.length;
  }

  /// A task or plan item was deleted on another device: drop it here only
  /// (no cloud delete, no Google Calendar call).
  Future<void> applyRemoteDelete(String id) => applyRemoteDeletes([id]);

  /// Many deletes from other devices: one save and one screen update.
  Future<void> applyRemoteDeletes(Iterable<String> ids) async {
    final gone = ids.toSet();
    if (gone.isEmpty) return;
    final tBefore = _tasksCache.length, sBefore = _slotsCache.length;
    for (final s in _slotsCache.where((s) => gone.contains(s.id))) {
      if (AlarmService.isReady) {
        unawaited(AlarmService().cancelAlarm(s.alarmId));
      }
    }
    // A task deleted on another device must not keep its deadline reminder.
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
  }

  /// Applies a plan item that came from the cloud. No push back, no
  /// Google Calendar call (see [applyRemoteTask]).
  Future<void> applyRemoteSlot(ScheduleSlotItem slot) =>
      applyRemoteSlots([slot]);

  /// Many cloud plan items at once: one save and one screen update.
  /// Returns how many changed here.
  Future<int> applyRemoteSlots(Iterable<ScheduleSlotItem> slots) async {
    // Indexes by id and by (day, start, title), made once: a search of the
    // whole list per incoming item took 0.5-2 s for 1000 items.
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
        // An older copy from the cloud must not undo a newer local change.
        final local = old.updatedAt;
        final remote = normalized.updatedAt;
        if (local != null && (remote == null || !remote.isAfter(local))) {
          continue;
        }
        bySig[_slotSig(old)]?.remove(id);
        (bySig[sig] ??= {}).add(id);
        byId[id] = normalized;
      } else {
        // The same item made on two devices: both keep the smaller id, so
        // they agree without asking each other.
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
  }

  // ==========================================
  // SCHEDULE SLOT OPERATIONS
  // ==========================================

  /// KPI deadline reminder id of a task (same formula as AlarmService).
  static int kpiReminderId(String taskId) =>
      AlarmService.planDeadlineIdBase +
      (stableHash32(taskId) % AlarmService.deadlineIdSpan);

  /// Reminders are planned only this far ahead: Android keeps about 500 alarms
  /// per app. Each new day plans the next ones.
  static const alarmHorizonDays = 14;

  /// The last logical day (yyyy-MM-dd) whose reminders are planned now.
  static String alarmHorizonEnd() =>
      LogicalDateHelper.formatKey(_alarmHorizonEndDate());

  static DateTime _alarmHorizonEndDate() => LogicalDateHelper.addDays(
    LogicalDateHelper.currentLogicalDate(),
    alarmHorizonDays,
  );

  /// The deadline reminder rings the day before the deadline, so a deadline
  /// one day after the horizon still has its reminder inside it.
  static bool deadlineInHorizon(DateTime deadline) => !DateTime(
    deadline.year,
    deadline.month,
    deadline.day - 1,
  ).isAfter(_alarmHorizonEndDate());

  /// Re-plans the plan-item and deadline reminders from today to the
  /// horizon. Called at app start, at each new day and after a change of
  /// the notification switches, lead time or quiet hours.
  void resyncAlarms() {
    if (!AlarmService.isReady) return;
    final today = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    final end = alarmHorizonEnd();
    for (final s in _slotsCache) {
      // Later items have no alarm yet: nothing to cancel either.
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

  /// Keeps the deadline reminder of a task in step with the task: none for a
  /// done task or a task without a deadline.
  void _syncDeadlineAlarm(TaskItem t) {
    if (!AlarmService.isReady) return;
    // Past the horizon: no alarm yet (a moved deadline loses its old one).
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

  /// Plan items get the app's own notification only without a calendar:
  /// with calendar sync on, the calendar reminds of them (no doubles).
  static bool slotNotifiesHere(ScheduleSlotItem slot, String horizonEnd,
          {required bool calendarSync}) =>
      !calendarSync &&
      !slot.isDone &&
      slot.alarmEnabled &&
      slot.logicalDate.compareTo(horizonEnd) <= 0;

  /// Keeps the notification of a plan item in step with the item.
  void _syncSlotAlarm(ScheduleSlotItem slot) {
    if (!AlarmService.isReady) return; // web and tests: no notifications
    final alarms = AlarmService();
    // Past the horizon: no alarm yet (a moved item loses its old one).
    // Not in the calendar yet: the calendar cannot remind of it.
    if (!slotNotifiesHere(slot, alarmHorizonEnd(),
        calendarSync:
            SettingsService().cachedSettings.isCalendarSyncEnabled &&
                !_outbox.hasWrite(slot.id))) {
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

  /// Adds several plan items (a weekly series) with one save and one
  /// notification: per item it would sort, save and rebuild every time.
  Future<void> addScheduleSlots(List<ScheduleSlotItem> slots) async {
    if (slots.isEmpty) return;
    final now = ServerClock.now();
    final added = <ScheduleSlotItem>[];
    var droppedTwins = false;
    for (final slot in slots) {
      var toAdd = slot.copyWith(
        startTime: normalizeTime(slot.startTime),
        endTime: normalizeTime(slot.endTime),
        updatedAt: now,
      );
      // The same id again is an edit: keep its Google Calendar event.
      final same = _slotsCache.indexWhere((s) => s.id == toAdd.id);
      if (same != -1) {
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

    // One plan item that changed nothing else: only its row is written.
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
      unawaited(_pushSlotToCalendar(s.id));
    }
  }

  /// Puts [slot] at its place by start time. The list is sorted in full only
  /// when it is out of order.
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

  /// Removes other plan items with the same day, start and title as [keep],
  /// everywhere. Returns true when something was removed.
  bool _dropSlotTwins(ScheduleSlotItem keep) {
    final sig = _slotSig(keep);
    // Day and start first (plain compares): the title is lowercased only
    // for items at the same day and time, not for every item of years.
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

  /// A twin [s] of [keep] left the list: its reminder, cloud row and
  /// calendar event go too.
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

  /// Calendar changes that still wait (stored, see CalendarOutbox).
  final CalendarOutbox _outbox = CalendarOutbox.shared;

  @visibleForTesting
  CalendarOutbox get outboxForTest => _outbox;

  DateTime? _lastOutboxFlush;

  /// Sends the waiting calendar changes (app start, return to the app).
  /// Stops after a few failures: offline, the others would fail too.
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

  /// Failed calendar writes per plan item, for the retries below.
  final Map<String, int> _calendarRetries = {};
  final Map<String, Timer> _calendarRetryTimers = {};

  /// A failed write (no network, Google busy) is tried again later: after
  /// 30 s, 2 min and 10 min. It was lost until the next edit before.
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

  /// One Google Calendar write at a time per plan item: two quick edits
  /// must not create two events.
  final Map<String, Future<void>> _calendarQueue = {};

  /// Sends a plan item to Google Calendar in the background, so saving never
  /// waits for the network. The event id is stored when Google answers.
  Future<void> _pushSlotToCalendar(String slotId, {bool retry = false}) async {
    if (!SettingsService().cachedSettings.isCalendarSyncEnabled) return;
    _outbox.addWrite(slotId, retry: retry);
    final prev = _calendarQueue[slotId] ?? Future<void>.value();
    late final Future<void> next;
    next = prev
        .then((_) => _writeSlotToCalendar(slotId))
        // A failed write must not leave a failed future in the queue: the
        // next write of this item would then be skipped.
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
      _outbox.doneWrite(slotId); // deleted before its turn
      return;
    }
    final slot = _slotsCache[idx];
    String? eventId;
    try {
      eventId = await GoogleCalendarService().createOrUpdateSlotEvent(
        slot: slot,
        leadMinutes: SettingsService().cachedSettings.alarmLeadMinutes,
      );
    } catch (e) {
      ErrorLog.note('PLAN CALENDAR PUSH', e);
    }
    if (eventId == null || eventId.isEmpty) {
      _retrySlotToCalendar(slotId);
      // Meanwhile the app reminds of it itself.
      _resyncSlotAlarm(slotId);
      return;
    }
    _calendarRetries.remove(slotId);
    // An edit made during the request has its own write in the queue.
    if (_slotUnchanged(slot)) {
      _outbox.doneWrite(slotId);
      _resyncSlotAlarm(slotId);
    }
    final now = _slotsCache.indexWhere((s) => s.id == slotId);
    if (now == -1) {
      // Deleted while the request ran. A new event has no owner now.
      if (eventId != slot.calendarEventId) {
        unawaited(_deleteSlotFromCalendar(slotId, eventId, slot.logicalDate));
      }
      return;
    }
    if (_slotsCache[now].calendarEventId != eventId) {
      // A new change time: other devices take the event id only from a
      // newer copy (else they make a second event on their next edit).
      _slotsCache[now] = _slotsCache[now].copyWith(
        calendarEventId: eventId,
        updatedAt: ServerClock.now(),
      );
      _invalidateSlotIndexes();
      try {
        // No reload on failure: the id stays in memory and the next save
        // writes it (a reload would drop it).
        await _persist(
            tasks: false, changedSlot: _slotsCache[now], restore: false);
      } on StorageWriteException catch (e) {
        ErrorLog.note('PLAN CALENDAR PUSH: event id not saved', e);
      }
      unawaited(SyncPort.instance.pushSlot(_slotsCache[now]));
      notifyListeners();
    }
    ExternalCalendarService().markChanged(
      DateTime.tryParse(slot.logicalDate) ??
          LogicalDateHelper.currentLogicalDate(),
    );
  }

  Future<void> toggleScheduleSlot(String slotId) async {
    final idx = _slotsCache.indexWhere((s) => s.id == slotId);
    if (idx == -1) return;

    final updated = _slotsCache[idx].copyWith(
      isDone: !_slotsCache[idx].isDone,
      updatedAt: ServerClock.now(),
    );
    _slotsCache[idx] = updated;
    _invalidateSlotIndexes();
    // Done/not done changes no title or day: no task migration is needed.

    await _persist(tasks: false, changedSlot: updated);
    _syncSlotAlarm(updated);
    unawaited(SyncPort.instance.pushSlot(updated));
    notifyListeners();
  }

  Future<void> deleteScheduleSlot(String slotId) async {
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
      // Only the task linked to this plan item; never other tasks that
      // just share the title (they may be on other days).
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
    // Deleted in the cloud too, or the next pull brings the task back.
    if (removedTaskId != null) {
      unawaited(SyncPort.instance.deleteTask(removedTaskId));
    }
    notifyListeners();
    // The Google Calendar event goes in the background, in the same queue as
    // the writes of this item: the screen does not wait for the network.
    final eventId = slot.calendarEventId;
    if (slot.id.isNotEmpty && eventId != null && eventId.isNotEmpty) {
      unawaited(_deleteSlotFromCalendar(slotId, eventId, slot.logicalDate));
    }
  }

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
          // The item came back (undo): its event stays.
          if (!_outbox.hasDelete(eventId)) return;
          // Drop inapplicable IDs (wrong target or unsupported platform) so they
          // cannot poison-pill the outbox for 30 days.
          if (!GoogleCalendarService().canDeleteEventId(eventId)) {
            _outbox.doneDelete(eventId);
            return;
          }
          final ok = await GoogleCalendarService().deleteSlotEvent(
            calendarEventId: eventId,
            slotId: slotId,
            day: logicalDate,
          );
          if (!ok) return; // waits in the outbox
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

  /// The day start moved: items between the two times get a new logical date
  /// and keep their moment. Only for a change made here; the items sync.
  Future<int> keepSlotMomentsForDayStart(int oldMinutes, int newMinutes) async {
    if (oldMinutes == newMinutes) return 0;
    final lo = oldMinutes < newMinutes ? oldMinutes : newMinutes;
    final hi = oldMinutes < newMinutes ? newMinutes : oldMinutes;
    // Earlier start (05:00 -> 04:00): 04:30 was the night after the day,
    // now it starts the next day. Later start: the other way.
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
        logicalDate:
            LogicalDateHelper.formatKey(LogicalDateHelper.addDays(day, shift)),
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
  }

  Future<void> updateScheduleSlot(ScheduleSlotItem slot) async {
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
      // An edit must reach other devices now, not at the next full sync.
      unawaited(SyncPort.instance.pushSlot(slotToUpdate));
      notifyListeners();
      unawaited(_pushSlotToCalendar(slotToUpdate.id));
    }
  }

  /// Task id -> its calendar event. Tasks have no field for it, and without
  /// the id each sync made a new phone event.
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

  /// Syncs daily plan items (Today + Tomorrow) to Google Calendar.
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

    // Also collect tasks that have a deadline or scheduled time for Today/Tomorrow
    bool inRange(String key) =>
        key == todayStr || (includeTomorrow && key == tomorrowStr);
    // The day a task goes to: its own day, else its deadline day (an old
    // task due today must not land on its past day).
    String? dayOf(TaskItem t) {
      if (inRange(t.logicalDate)) return t.logicalDate;
      if (t.deadline == null) return null;
      final dKey = LogicalDateHelper.formatKey(t.deadline!);
      return inRange(dKey) ? dKey : null;
    }

    // Per day: a plan item today must not hide a task of the same title
    // tomorrow.
    final existingSlotTitles = targetSlots
        .map((s) => '${s.logicalDate}|${s.title.toLowerCase().trim()}')
        .toSet();
    final extraTimedTasks = <(TaskItem, String)>[];
    for (final t in _tasksCache) {
      if (t.isCompleted) continue;
      final day = dayOf(t);
      if (day == null) continue;
      if (existingSlotTitles.contains('$day|${t.title.toLowerCase().trim()}')) {
        continue;
      }
      extraTimedTasks.add((t, day));
    }

    final allSlotsToSync = List<ScheduleSlotItem>.from(targetSlots);
    final prefs = await SharedPreferences.getInstance();
    final taskEvents = _taskEventIds(prefs);
    for (final (task, taskDate) in extraTimedTasks) {
      final timeStr = task.scheduledTime != null
          ? hhmm(task.scheduledTime!.hour, task.scheduledTime!.minute)
          : '10:00';
      final endStr = TasksStorageService.addMinutesToTime(
        timeStr,
        task.durationMinutes > 0 ? task.durationMinutes : 45,
      );
      allSlotsToSync.add(
        ScheduleSlotItem(
          id: '$_taskSlotPrefix${task.id}',
          calendarEventId: taskEvents[task.id],
          logicalDate: taskDate,
          startTime: timeStr,
          endTime: endStr,
          title: task.title,
          category: task.category,
          iconCodePoint: 0,
          colorHex: '#6366F1',
          alarmEnabled: task.alarmRequired,
        ),
      );
    }

    if (allSlotsToSync.isEmpty) return 0;

    final idMap = await GoogleCalendarService().syncDailySlots(
      slots: allSlotsToSync,
      leadMinutes: SettingsService().cachedSettings.alarmLeadMinutes,
    );

    if (idMap.isNotEmpty) {
      final changed = <ScheduleSlotItem>[];
      for (int i = 0; i < _slotsCache.length; i++) {
        final slot = _slotsCache[i];
        if (idMap.containsKey(slot.id) &&
            idMap[slot.id] != slot.calendarEventId) {
          // A new change time: other devices take the id only from a newer
          // copy.
          _slotsCache[i] = slot.copyWith(
            calendarEventId: idMap[slot.id],
            updatedAt: ServerClock.now(),
          );
          changed.add(_slotsCache[i]);
        }
      }
      if (changed.isNotEmpty) {
        _invalidateSlotIndexes();
        // Only plan items got event ids: the tasks are unchanged.
        await _persist(tasks: false);
        unawaited(SyncPort.instance.pushSlots(changed));
        notifyListeners();
      }
      final known = {for (final t in _tasksCache) t.id};
      final nextEvents = {
        for (final e in taskEvents.entries)
          if (known.contains(e.key)) e.key: e.value,
        for (final e in idMap.entries)
          if (e.key.startsWith(_taskSlotPrefix))
            e.key.substring(_taskSlotPrefix.length): e.value,
      };
      await prefs.setString(_taskEventIdsKey, jsonEncode(nextEvents));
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
    // Wrapped into one day both ways: "00:10" - 30 min is "23:40".
    final total = ((h * 60 + m + minutes) % 1440 + 1440) % 1440;
    final resH = total ~/ 60;
    final resM = total % 60;
    return hhmm(resH, resM);
  }
}
