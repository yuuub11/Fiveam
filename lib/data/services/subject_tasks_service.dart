import 'dart:async';
import '../db/record_store.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/models/planner_entities.dart';
import 'alarm_service.dart';
import 'corrupt_copy.dart';
import 'sync_port.dart';
import 'tasks_storage_service.dart';
import '../../core/utils/json_list.dart';
import '../../core/utils/stable_hash.dart';
import '../../core/utils/server_clock.dart';

class SubjectTasksService extends ChangeNotifier {
  static final SubjectTasksService _instance = SubjectTasksService._internal();
  factory SubjectTasksService() => _instance;
  SubjectTasksService._internal();

  // A collection in RecordStore (SQLite on Android and Windows).
  static const String _storageKey = RecordStore.subjectTasks;

  List<SubjectTask> _tasksCache = [];
  bool _isInitialized = false;
  bool _loadFailed = false;

  bool get isInitialized => _isInitialized;
  bool get loadFailed => _loadFailed;
  List<SubjectTask> get allTasks => List.unmodifiable(_tasksCache);

  /// Reads the tasks from storage (app start, after a backup restore).
  /// Reads run inside the change queue (_serial): a read never overlaps a
  /// save, and two reads at once cannot land in the wrong order.
  Future<void> init() => _serial(() async {
        await _loadFromStorage();
        _isInitialized = true;
        notifyListeners();
      });

  Future<List<SubjectTask>> _getAllTasksLocked() async {
    if (_isInitialized) return List.of(_tasksCache);
    return _loadFromStorage();
  }

  /// The tasks. After init they come from memory: every save keeps the
  /// memory copy current, and a read from storage that started before a
  /// save could put the older list back.
  Future<List<SubjectTask>> getAllTasks() async {
    if (_isInitialized) return List.of(_tasksCache);
    return _serial(_getAllTasksLocked);
  }

  Future<List<SubjectTask>> _loadFromStorage() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = await RecordStore.readJson(_storageKey);
    if (jsonStr == null || jsonStr.trim().isEmpty) {
      _loadFailed = false;
      _tasksCache = [];
      return [];
    }
    Object? decoded;
    try {
      decoded = jsonDecode(jsonStr);
      _loadFailed = false;
    } catch (e) {
      // Not JSON at all: nothing in it can be read. The text is kept as a
      // backup copy before any save replaces it.
      debugPrint('[SUBJECT TASKS LOAD ERROR] $e');
      _loadFailed = true;
      await _saveBackup(prefs, jsonStr);
      _tasksCache = [];
      return [];
    }
    // One broken record is skipped; the rest still load.
    var skipped = 0;
    final loaded = decodeEach(decoded, SubjectTask.fromMap, onSkip: (e) {
      skipped++;
      debugPrint('[SUBJECT TASKS] skipped a broken record: $e');
    });
    // Keep the original text before any rewrite drops the broken records.
    if (skipped > 0) await _saveBackup(prefs, jsonStr);

    // Purge legacy seed tasks only. (A filter on the word "алгоритми" used
    // to drop real tasks of courses such as "Алгоритми та структури
    // даних": removed.)
    final filtered = loaded.where((t) => !t.id.startsWith('seed_')).toList();
    _tasksCache = filtered;
    if (filtered.length != loaded.length) {
      // A failed clean-up write must not empty the list in memory: the
      // next save would then delete every task (it writes the full list).
      try {
        await RecordStore.writeList(
            _storageKey, [for (final t in filtered) t.toMap()]);
      } catch (e) {
        debugPrint('[SUBJECT TASKS] seed clean-up not saved: $e');
      }
    }
    return List.from(_tasksCache);
  }

  /// Keeps every different unreadable copy of the list (corrupt_copy.dart).
  /// A full storage (web quota) must not make the load fail.
  static Future<void> _saveBackup(SharedPreferences prefs, String raw) async {
    try {
      await keepCorruptCopy(prefs, _storageKey, raw);
    } catch (e) {
      debugPrint('[SUBJECT TASKS BACKUP] $e');
    }
  }

  /// All changes of the stored list run one after another: each reads the
  /// list, changes it and saves it, so two at once (a cloud update during a
  /// local edit) would lose one of them.
  Future<void> _queue = Future<void>.value();

  Future<T> _serial<T>(Future<T> Function() job) {
    final next = _queue.then((_) => job());
    _queue = next.then((_) {}, onError: (_) {});
    return next;
  }

  /// Replaces the whole list (backup restore, tests).
  Future<void> saveTasks(List<SubjectTask> tasks) =>
      _serial(() => _saveTasks(tasks));

  /// After a backup restore: every KPI task gets a new change time and goes
  /// to the cloud. Else the older cloud copies (newer times) would replace
  /// the restored tasks at the next sync (as for plan items and habits).
  Future<void> restampAndPushAll() => _serial(() async {
        final now = ServerClock.now();
        final stamped = [
          for (final t in await _getAllTasksLocked()) t.copyWith(updatedAt: now),
        ];
        await _saveTasks(stamped);
        unawaited(SyncPort.instance.pushSubjectTasks(stamped));
      });

  /// [changed] / [removedId]: a single add, update or delete. Then only
  /// that row is written (RecordStore.writeRows), not the whole list.
  /// [onTop]: [changed] is a new task, put first like in the list.
  Future<void> _saveTasks(
    List<SubjectTask> tasks, {
    SubjectTask? changed,
    String? removedId,
    bool onTop = false,
  }) async {
    if (_loadFailed) {
      RecordStore.reportSkippedSave();
      return;
    }
    final cleanTasks =
        tasks.where((t) => !t.id.startsWith('seed_')).toList();
    // Written first, then the memory list: after a failed write a retry adds
    // no second copy and nothing is sent.
    List<Map<String, dynamic>> allRows() =>
        [for (final t in cleanTasks) t.toMap()];
    if ((changed != null && !changed.id.startsWith('seed_')) ||
        removedId != null) {
      await RecordStore.writeRows(
        _storageKey,
        upserts: [?changed?.toMap()],
        deleteIds: [?removedId],
        all: allRows,
        prepend: onTop,
      );
    } else {
      await RecordStore.writeList(_storageKey, allRows());
    }
    final before = {for (final t in _tasksCache) t.id: t};
    _tasksCache = List.from(cleanTasks);
    _syncChangedDeadlines(before, _tasksCache);
    notifyListeners();
  }

  Future<void> addTask(SubjectTask task) => _serial(() async {
        final tasks = await _getAllTasksLocked();
        final stamped = task.copyWith(updatedAt: ServerClock.now());
        // The same id twice (a double tap, a repeated voice item): one copy.
        final isNew = !tasks.any((t) => t.id == task.id);
        tasks.removeWhere((t) => t.id == task.id);
        tasks.insert(0, stamped);
        // A copy that already exists keeps its stored place, but the list
        // moves it to the top: that case writes the whole list.
        await _saveTasks(
          tasks,
          changed: isNew ? stamped : null,
          onTop: true,
        );
        unawaited(SyncPort.instance.pushSubjectTask(stamped));
      });

  Future<void> updateTask(SubjectTask task) =>
      _serial(() => _updateTask(task));

  Future<void> _updateTask(SubjectTask task) async {
    final tasks = await _getAllTasksLocked();
    final index = tasks.indexWhere((t) => t.id == task.id);
    if (index != -1) {
      final stamped = task.copyWith(updatedAt: ServerClock.now());
      tasks[index] = stamped;
      await _saveTasks(tasks, changed: stamped);
      unawaited(SyncPort.instance.pushSubjectTask(stamped));
    }
  }

  Future<void> updateTaskStatus(String id, SubjectTaskStatus status) =>
      _serial(() async {
        final tasks = await _getAllTasksLocked();
        final index = tasks.indexWhere((t) => t.id == id);
        if (index != -1) {
          await _updateTask(tasks[index].copyWith(status: status));
        }
      });

  Future<void> deleteTask(String id) => _serial(() async {
        final tasks = await _getAllTasksLocked();
        tasks.removeWhere((t) => t.id == id);
        await _saveTasks(tasks, removedId: id);
        unawaited(SyncPort.instance.deleteSubjectTask(id));
      });

  /// A task from another device: saved here only, not sent back.
  /// Keeps the local copy when it is newer.
  Future<bool> applyRemoteTask(SubjectTask task) async =>
      await applyRemoteTasks([task]) > 0;

  /// Many cloud tasks at once: one save. Returns how many changed here.
  Future<int> applyRemoteTasks(Iterable<SubjectTask> remote) =>
      _serial(() => _applyRemoteTasks(remote));

  Future<int> _applyRemoteTasks(Iterable<SubjectTask> remote) async {
    final tasks = await _getAllTasksLocked();
    final index = {for (var i = 0; i < tasks.length; i++) tasks[i].id: i};
    final added = <String, SubjectTask>{};
    var n = 0;
    for (final task in remote) {
      final i = index[task.id];
      if (i == null) {
        added[task.id] = task; // newest first, like addTask
      } else {
        if (!task.updatedAt.isAfter(tasks[i].updatedAt)) continue;
        tasks[i] = task;
      }
      n++;
    }
    tasks.insertAll(0, added.values);
    if (n > 0) await _saveTasks(tasks);
    return n;
  }

  /// Deleted on another device: removed here only.
  Future<void> applyRemoteDelete(String id) => applyRemoteDeletes([id]);

  Future<void> applyRemoteDeletes(Iterable<String> ids) => _serial(() async {
        final gone = ids.toSet();
        final tasks = await _getAllTasksLocked();
        final before = tasks.length;
        tasks.removeWhere((t) => gone.contains(t.id));
        if (tasks.length != before) await _saveTasks(tasks);
      });

  Future<void> clearAllTasks() => _serial(() async {
        if (AlarmService.isReady) {
          for (final t in _tasksCache) {
            unawaited(AlarmService().cancelAlarm(deadlineReminderId(t.id)));
          }
        }
        await RecordStore.writeList(_storageKey, const []);
        _loadFailed = false;
        _tasksCache = [];
        notifyListeners();
      });

  // ------------------------------------------------- Deadline reminders

  /// Hash of a task for its deadline reminder. The prefix keeps it apart
  /// from the plan tasks, which use the same reminder range.
  static int deadlineReminderHash(String taskId) =>
      stableHash32('subject_task:$taskId');

  /// Alarm id of the deadline reminder (the formula of AlarmService).
  static int deadlineReminderId(String taskId) =>
      AlarmService.kpiTaskDeadlineIdBase +
      deadlineReminderHash(taskId) % AlarmService.deadlineIdSpan;

  /// The id the reminder had before it got its own range (to cancel it).
  static int legacyDeadlineReminderId(String taskId) =>
      800000 + deadlineReminderHash(taskId) % 90000;

  /// Re-plans the reminders of every task (app start, a restore, a change
  /// of the notification switches or quiet hours).
  Future<void> resyncAlarms() => _serial(() async {
        if (!AlarmService.isReady) return;
        for (final t in await _getAllTasksLocked()) {
          // Later deadlines have no alarm yet: nothing to cancel either.
          if (t.status == SubjectTaskStatus.completed ||
              !TasksStorageService.deadlineInHorizon(t.dueDate)) {
            continue;
          }
          _syncDeadline(t);
        }
      });

  /// After a save: new and changed tasks get their reminder planned again,
  /// removed tasks lose it.
  void _syncChangedDeadlines(
      Map<String, SubjectTask> before, List<SubjectTask> after) {
    if (!AlarmService.isReady) return;
    final ids = <String>{};
    for (final t in after) {
      ids.add(t.id);
      final old = before[t.id];
      if (old == null ||
          old.dueDate != t.dueDate ||
          old.status != t.status ||
          old.title != t.title ||
          old.subjectName != t.subjectName) {
        _syncDeadline(t);
      }
    }
    for (final id in before.keys) {
      if (!ids.contains(id)) {
        unawaited(AlarmService().cancelAlarm(deadlineReminderId(id)));
      }
    }
  }

  /// A done task has no reminder; an open one is reminded the day before
  /// its due date at 10:00 (AlarmService, switch "KPI deadlines").
  void _syncDeadline(SubjectTask t) {
    // Past the alarm horizon: no alarm yet (a moved deadline loses its old
    // one). It is planned when it comes into the horizon.
    if (t.status == SubjectTaskStatus.completed ||
        !TasksStorageService.deadlineInHorizon(t.dueDate)) {
      unawaited(AlarmService().cancelAlarm(deadlineReminderId(t.id)));
      return;
    }
    final subject = t.subjectName.trim();
    unawaited(AlarmService().scheduleKpiDeadlineReminder(
      taskId: deadlineReminderHash(t.id),
      subjectName: subject,
      taskTitle: subject.isEmpty ? t.title : '$subject: ${t.title}',
      dueDate: t.dueDate,
      idBase: AlarmService.kpiTaskDeadlineIdBase,
    ));
  }
}
