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
import '../../core/utils/error_log.dart';

class SubjectTasksService extends ChangeNotifier {
  static final SubjectTasksService _instance = SubjectTasksService._internal();
  factory SubjectTasksService() => _instance;
  SubjectTasksService._internal();

  static const String _storageKey = RecordStore.subjectTasks;

  List<SubjectTask> _tasksCache = [];
  bool _isInitialized = false;
  bool _loadFailed = false;

  bool get isInitialized => _isInitialized;
  bool get loadFailed => _loadFailed;
  List<SubjectTask> get allTasks => List.unmodifiable(_tasksCache);

  Future<void> init() => _serial(() async {
        await _loadFromStorage();
        _isInitialized = true;
        notifyListeners();
      });

  Future<List<SubjectTask>> _getAllTasksLocked() async {
    if (_isInitialized) return List.of(_tasksCache);
    return _loadFromStorage();
  }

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
      ErrorLog.note('SUBJECT TASKS LOAD', e);
      await _saveBackup(prefs, jsonStr);
      decoded = await RecordStore.readableRows(_storageKey);
      _loadFailed = decoded == null;
      if (decoded == null) {
        _tasksCache = [];
        return [];
      }
    }
    var skipped = 0;
    final loaded = decodeEach(decoded, SubjectTask.fromMap, onSkip: (e) {
      skipped++;
      ErrorLog.note('SUBJECT TASKS: skipped a broken record', e);
    });
    if (skipped > 0) await _saveBackup(prefs, jsonStr);

    final filtered = loaded.where((t) => !t.id.startsWith('seed_')).toList();
    _tasksCache = filtered;
    if (filtered.length != loaded.length) {
      try {
        await RecordStore.writeList(
            _storageKey, [for (final t in filtered) t.toMap()]);
      } catch (e) {
        ErrorLog.note('SUBJECT TASKS: seed clean-up not saved', e);
      }
    }
    return List.from(_tasksCache);
  }

  static Future<void> _saveBackup(SharedPreferences prefs, String raw) async {
    try {
      await keepCorruptCopy(prefs, _storageKey, raw);
    } catch (e) {
      ErrorLog.note('SUBJECT TASKS BACKUP', e);
    }
  }

  Future<void> _queue = Future<void>.value();

  Future<T> _serial<T>(Future<T> Function() job) {
    final next = _queue.then((_) => job());
    _queue = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<void> saveTasks(List<SubjectTask> tasks) =>
      _serial(() => _saveTasks(tasks));

  Future<void> reviveDeleted() => _serial(() async {
        final gone = await SyncPort.instance.deletedTest('subject');
        final now = ServerClock.now();
        final all = [
          for (final t in await _getAllTasksLocked())
            if (gone(t.id)) t.copyWith(updatedAt: now) else t,
        ];
        final revived = all.where((t) => gone(t.id)).toList();
        if (revived.isEmpty) return;
        await _saveTasks(all);
        unawaited(SyncPort.instance.pushSubjectTasks(revived));
      });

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
        final isNew = !tasks.any((t) => t.id == task.id);
        tasks.removeWhere((t) => t.id == task.id);
        tasks.insert(0, stamped);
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

  Future<bool> applyRemoteTask(SubjectTask task) async =>
      await applyRemoteTasks([task]) > 0;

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
        added[task.id] = task;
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

  static int deadlineReminderHash(String taskId) =>
      stableHash32('subject_task:$taskId');

  static int deadlineReminderId(String taskId) =>
      AlarmService.kpiTaskDeadlineIdBase +
      deadlineReminderHash(taskId) % AlarmService.deadlineIdSpan;

  static int legacyDeadlineReminderId(String taskId) =>
      800000 + deadlineReminderHash(taskId) % 90000;

  Future<void> resyncAlarms() => _serial(() async {
        if (!AlarmService.isReady) return;
        for (final t in await _getAllTasksLocked()) {
          _syncDeadline(t, resync: true);
        }
      });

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

  void _syncDeadline(SubjectTask t, {bool resync = false}) {
    if (t.status == SubjectTaskStatus.completed ||
        !TasksStorageService.deadlineInHorizon(t.dueDate)) {
      final id = deadlineReminderId(t.id);
      unawaited(resync
          ? AlarmService().cancelIfPlanned(id)
          : AlarmService().cancelAlarm(id));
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
