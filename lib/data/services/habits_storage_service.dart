import '../../core/utils/error_log.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/localization/app_strings.dart';
import '../../core/utils/json_list.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../core/utils/stable_hash.dart';
import '../../core/utils/year_bits.dart';
import '../db/record_store.dart';
import 'sync_port.dart';
import '../../domain/models/habit.dart';
import 'google_calendar_service.dart';
import 'alarm_service.dart';
import 'corrupt_copy.dart';
import '../../core/utils/server_clock.dart';

export '../../domain/models/habit.dart';


enum HabitAdd { created, restored, existing }

class HabitsStorageService extends ChangeNotifier {
  static const String _storageKey = RecordStore.habits;
  static const String _legacyKey = 'app_user_habits_v2';
  static const String _logsKey = RecordStore.habitLogs;
  static const String _yearsKey = RecordStore.habitYears;
  static const String _cleanSlateKey = 'clean_slate_habits_reset_v4';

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

  static final HabitsStorageService _instance =
      HabitsStorageService._internal();
  factory HabitsStorageService() => _instance;
  HabitsStorageService._internal();

  List<StoredHabit> _habitsCache = [];
  bool _isInitialized = false;

  bool get isInitialized => _isInitialized;
  List<StoredHabit> get allHabits => List.unmodifiable(_habitsCache);
  List<StoredHabit> get activeHabits =>
      List.unmodifiable(_habitsCache.where((h) => !h.isArchived));

  static bool _startsLater(StoredHabit h) =>
      LogicalDateHelper.getLogicalDate(h.createdAt)
          .isAfter(LogicalDateHelper.currentLogicalDate());

  List<StoredHabit> get startedHabits =>
      List.unmodifiable(activeHabits.where((h) => !_startsLater(h)));

  List<StoredHabit> get upcomingHabits => List.unmodifiable(
        activeHabits.where(_startsLater).toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt)),
      );

  List<StoredHabit> get archivedHabits =>
      List.unmodifiable(_habitsCache.where((h) => h.isArchived));

  Future<void> reloadFromStorage() => _serial(_reloadFromStorageLocked);

  Future<void> _reloadFromStorageLocked() async {
    _isInitialized = false;
    _aliases = null;
    await _initLocked(replace: true);
  }

  Future<void> _ensureInitializedLocked() async {
    if (!_isInitialized) await _initLocked();
  }

  bool _loadFailed = false;

  bool get loadFailed => _loadFailed;

  Future<void>? _initRun;

  Future<void> init({bool replace = false}) {
    if (_isInitialized) return Future<void>.value();
    return _initRun ??= _serial(
      () => _initLocked(replace: replace),
    ).whenComplete(() => _initRun = null);
  }

  Future<void> _initLocked({bool replace = false}) async {
    if (_isInitialized) return;
    _loadFailed = false;
    try {
      final prefs = await SharedPreferences.getInstance();

      final hasReset = prefs.getBool(_cleanSlateKey) ?? false;
      if (!hasReset) await prefs.setBool(_cleanSlateKey, true);
      {
        String? jsonStr = await RecordStore.readJson(_storageKey);
        jsonStr ??= prefs.getString(_legacyKey);

        List<StoredHabit>? habits;
        if (jsonStr != null && jsonStr.isNotEmpty) {
          habits = _deduplicateById(
            await _decodeList(
              prefs,
              _storageKey,
              jsonStr,
              (m) => StoredHabit.fromMap(m),
            ),
          );
        }

        final yearsStr = await RecordStore.readJson(_yearsKey);
        final legacyStr = await RecordStore.readJson(_logsKey);
        Map<String, Set<String>>? days;
        if (yearsStr != null && yearsStr.isNotEmpty) {
          days = {};
          for (final row in await _decodeList<Map<String, dynamic>>(
            prefs,
            _yearsKey,
            yearsStr,
            (m) => m,
          )) {
            _addYearRowDays(days, row);
          }
        }
        var legacy = false;
        if (legacyStr != null && legacyStr.isNotEmpty && legacyStr != '[]') {
          legacy = true;
          days ??= {};
          _addDays(days, (await _decodeList<HabitLogRecord?>(
            prefs,
            _logsKey,
            legacyStr,
            (m) => HabitLogRecord.isDoneRow(m) ? HabitLogRecord.fromMap(m) : null,
          )).whereType<HabitLogRecord>());
        }

        if (habits != null || replace) _habitsCache = habits ?? [];
        if (days != null || replace) {
          _doneDays = days ?? {};
          _logsChanged();
        }
        if (legacy) await _moveLegacyDays();
      }

      _recomputeDerived();
    } catch (e) {
      _loadFailed = true;
      ErrorLog.note('HABITS STORAGE INIT', e);
    }

    _isInitialized = true;
    notifyListeners();
  }

  static Future<List<T>> _decodeList<T>(
    SharedPreferences prefs,
    String key,
    String raw,
    T Function(Map<String, dynamic>) fromMap,
  ) async {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (e) {
      ErrorLog.note('HABITS STORAGE: $key has unreadable data', e);
      corruptionDetected.value = true;
      debugPrint('[HABITS STORAGE] unreadable $key, backup kept: $e');
      await _keepBackup(prefs, key, raw);
      decoded = await RecordStore.readableRows(key) ?? const [];
    }
    var broken = false;
    final out = decodeEach(
      decoded,
      fromMap,
      onSkip: (err) {
        broken = true;
        ErrorLog.note('HABITS CORRUPT', err);
        debugPrint('[HABITS STORAGE] skipped a broken item in $key: $err');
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

  Future<void> clearAllHabitsData() => _serial(() async {
    _loadFailed = false;
    for (final h in _habitsCache) {
      _cancelReminder(h.id);
    }
    _habitsCache.clear();
    _doneDays = {};
    _logsChanged();
    _aliases = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await RecordStore.writeList(_storageKey, const []);
      await RecordStore.writeList(_logsKey, const []);
      await RecordStore.writeList(_yearsKey, const []);
      await prefs.remove(_legacyKey);
      await prefs.remove(_aliasesKey);
      await prefs.setBool(_cleanSlateKey, true);
    } catch (e) {
      ErrorLog.note('HABITS CLEAR', e);
    }
    notifyListeners();
  });

  static List<StoredHabit> _deduplicateById(List<StoredHabit> list) {
    final seen = <String>{};
    final result = <StoredHabit>[];
    for (final h in list) {
      if (seen.add(h.id)) {
        result.add(h);
      }
    }
    return result;
  }

  static String _yearRowId(String habitId, int year) => '${habitId}_y$year';

  static void _addYearRowDays(
      Map<String, Set<String>> days, Map<String, dynamic> row) {
    final habitId = row['habit_id'];
    final year = row['year'];
    final raw = row['bits'];
    final bits = YearBits.decode(raw is String ? raw : null);
    if (habitId is! String || habitId.isEmpty || year is! int || bits == null) {
      return;
    }
    (days[habitId] ??= <String>{}).addAll(YearBits.days(year, bits));
  }

  static bool _isDayKey(String k) {
    final y = k.length == 10 ? int.tryParse(k.substring(0, 4)) : null;
    return y != null && YearBits.indexOfKey(k, y) != null;
  }

  static void _addDays(
      Map<String, Set<String>> days, Iterable<HabitLogRecord> logs) {
    for (final l in logs) {
      if (l.habitId.isEmpty || !_isDayKey(l.logicalDate)) continue;
      (days[l.habitId] ??= <String>{}).add(l.logicalDate);
    }
  }

  Map<String, dynamic>? _yearRow(String habitId, int year) {
    final prefix = '$year-';
    final days = _doneDaysFor(habitId).where((d) => d.startsWith(prefix));
    if (days.isEmpty) return null;
    return {
      'id': _yearRowId(habitId, year),
      'habit_id': habitId,
      'year': year,
      'bits': YearBits.encode(YearBits.fromDays(year, days)),
    };
  }

  List<Map<String, dynamic>> _allYearRows() => [
        for (final (habitId, year) in doneYears) ?_yearRow(habitId, year),
      ];

  Future<void> _moveLegacyDays() async {
    try {
      await RecordStore.writeList(_yearsKey, _allYearRows());
      await RecordStore.writeList(_logsKey, const []);
    } catch (e) {
      ErrorLog.note('HABITS STORAGE: old day rows not moved yet', e);
    }
  }

  Future<void> _persistHabits() => _persist(logs: false);

  Future<void> _persist({bool habits = true, bool logs = true}) async {
    if (_loadFailed) {
      debugPrint('[HABITS STORAGE] not saved: the last read failed');
      RecordStore.reportSkippedSave();
      await _reloadFromStorageLocked();
      throw const StorageWriteException('habits', 'the last read failed');
    }
    try {
      if (habits) {
        _habitsCache = _deduplicateById(_habitsCache);
        await RecordStore.writeList(_storageKey, [
          for (final h in _habitsCache) h.toMap(),
        ]);
      }
      if (logs) {
        await RecordStore.writeList(_yearsKey, _allYearRows());
      }
    } catch (e) {
      ErrorLog.note('HABITS STORAGE SAVE', e);
      await _reloadFromStorageLocked();
      throw StorageWriteException('habits', e);
    }
  }

  Future<void> _persistDays(Iterable<(String, String)> habitDays) async {
    final keys = <(String, int)>{
      for (final (habitId, day) in habitDays)
        if (int.tryParse(day.length >= 4 ? day.substring(0, 4) : '') case final y?)
          (habitId, y),
    };
    if (keys.isEmpty) return;
    if (_loadFailed) return _persist(habits: false);
    final upserts = <Map<String, dynamic>>[];
    final deleteIds = <String>[];
    for (final (habitId, year) in keys) {
      final row = _yearRow(habitId, year);
      row == null
          ? deleteIds.add(_yearRowId(habitId, year))
          : upserts.add(row);
    }
    try {
      await RecordStore.writeRows(
        _yearsKey,
        upserts: upserts,
        deleteIds: deleteIds,
        all: _allYearRows,
      );
    } catch (e) {
      ErrorLog.note('HABITS STORAGE SAVE', e);
      await _reloadFromStorageLocked();
      throw StorageWriteException('habits', e);
    }
  }

  Future<void> saveAllLogs(List<HabitLogRecord> logs) => _serial(() async {
    _doneDays = {};
    _addDays(_doneDays, logs);
    _logsChanged();
    await _persist();
    notifyListeners();
  });

  static final RegExp _apostrophes = RegExp(r"['’`ʼ]");
  static final RegExp _nonWord = RegExp(r'[^\w\s\u0400-\u04FF]');
  static final RegExp _spaces = RegExp(r'\s+');

  static String normalizeTitle(String title) {
    return title
        .trim()
        .toLowerCase()
        .replaceAll(_apostrophes, '')
        .replaceAll(_nonWord, ' ')
        .replaceAll(_spaces, ' ')
        .trim();
  }

  static int levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    List<int> v0 = List<int>.generate(b.length + 1, (i) => i);
    List<int> v1 = List<int>.filled(b.length + 1, 0);

    for (int i = 0; i < a.length; i++) {
      v1[0] = i + 1;
      for (int j = 0; j < b.length; j++) {
        final cost = a[i] == b[j] ? 0 : 1;
        v1[j + 1] = math.min(v1[j] + 1, math.min(v0[j + 1] + 1, v0[j] + cost));
      }
      for (int j = 0; j < v0.length; j++) {
        v0[j] = v1[j];
      }
    }
    return v1[b.length];
  }

  StoredHabit? findDuplicate(String newTitle, {bool activeOnly = false}) {
    final normNew = normalizeTitle(newTitle);
    if (normNew.isEmpty) return null;

    for (final h in _habitsCache) {
      if (activeOnly && h.isArchived) continue;
      final normExisting = normalizeTitle(h.title);
      if (normExisting == normNew) return h;

      final tokensA = normNew.split(' ').toSet();
      final tokensB = normExisting.split(' ').toSet();
      final intersection = tokensA.intersection(tokensB);
      if (intersection.length >= 2 &&
          (intersection.length == tokensA.length ||
              intersection.length == tokensB.length)) {
        return h;
      }

      if (normNew.length >= 6 && normExisting.length >= 6) {
        if (levenshtein(normNew, normExisting) <= 2) {
          return h;
        }
      }
    }
    return null;
  }

  Future<StoredHabit> upsertHabitWithDeduplication(StoredHabit habit) =>
      _serial(() async {
        final existing = findDuplicate(habit.title);
        if (existing != null) {
          if (existing.isArchived) {
            final unarchived = existing
                .restored(LogicalDateHelper.currentLogicalDate())
                .copyWith(updatedAt: ServerClock.now());
            final idx = _habitsCache.indexWhere((h) => h.id == existing.id);
            _habitsCache[idx] = unarchived;
            _refreshDerived(unarchived.id);
            await _persistHabits();
            notifyListeners();
            final fresh = _habitsCache.firstWhere((h) => h.id == unarchived.id,
                orElse: () => unarchived);
            _syncReminder(fresh);
            unawaited(SyncPort.instance.pushHabit(fresh));
            return fresh;
          }
          return existing;
        }
        return _insertHabit(habit);
      });

  Future<({StoredHabit habit, HabitAdd result})> addHabit(
    StoredHabit habit, {
    bool fuzzy = false,
  }) =>
      _serial(() async {
        await _ensureInitializedLocked();
        final title = normalizeTitle(habit.title);
        final same = title.isEmpty
            ? const <StoredHabit>[]
            : _habitsCache
                .where((h) => normalizeTitle(h.title) == title)
                .toList();
        var active = same.where((h) => !h.isArchived).firstOrNull;
        if (active == null && fuzzy && same.isEmpty) {
          final like = findDuplicate(habit.title, activeOnly: true);
          if (like != null) active = like;
        }
        if (active != null) return (habit: active, result: HabitAdd.existing);
        final old = same.firstOrNull;
        if (old == null) {
          return (habit: await _insertHabit(habit), result: HabitAdd.created);
        }
        final back = habit.copyWith(
          id: old.id,
          createdAt: old.createdAt,
          isArchived: false,
          clearArchivedOn: true,
          pauses: old.restored(LogicalDateHelper.currentLogicalDate()).pauses,
          updatedAt: ServerClock.now(),
        );
        _habitsCache[_habitsCache.indexWhere((h) => h.id == old.id)] = back;
        _refreshDerived(back.id);
        await _persistHabits();
        notifyListeners();
        _syncReminder(back);
        unawaited(SyncPort.instance.pushHabit(back));
        return (habit: back, result: HabitAdd.restored);
      });

  Future<StoredHabit> _insertHabit(StoredHabit habit) async {
    habit = habit.copyWith(updatedAt: ServerClock.now());
    final idx = _habitsCache.indexWhere((h) => h.id == habit.id);
    if (idx != -1) {
      _habitsCache[idx] = habit;
    } else {
      _habitsCache.insert(0, habit);
    }
    await _persistHabits();
    notifyListeners();
    unawaited(SyncPort.instance.pushHabit(habit));
    _syncReminder(habit);
    return habit;
  }

  static String _userFields(StoredHabit h) {
    final m = h.toMap()
      ..remove('updatedAt')
      ..remove('createdAt')
      ..remove('streakDays')
      ..remove('completedWeekDays')
      ..remove('isCompletedToday')
      ..remove('lastCompletedDate');
    return jsonEncode(m);
  }

  Future<void> applyRemoteHabit(StoredHabit habit) =>
      applyRemoteHabits([habit]);

  static const String _aliasesKey = 'habit_id_aliases_v1';
  Map<String, String>? _aliases;

  @visibleForTesting
  static String? resolveAlias(Map<String, String> aliases, String id) {
    var cur = aliases[id];
    if (cur == null) return null;
    final seen = <String>{id};
    while (true) {
      final next = aliases[cur!];
      if (next == null || !seen.add(cur)) return cur;
      cur = next;
    }
  }

  Future<Map<String, String>> _loadAliases() async {
    final cached = _aliases;
    if (cached != null) return cached;
    final out = <String, String>{};
    try {
      final p = await SharedPreferences.getInstance();
      final raw = jsonDecode(p.getString(_aliasesKey) ?? '{}');
      if (raw is Map) {
        raw.forEach((k, v) {
          if (v is String) out['$k'] = v;
        });
      }
    } catch (e, st) {
      ErrorLog.record(e, st);
      _aliasesBroken = true;
      return out;
    }
    _aliasesBroken = false;
    return _aliases = out;
  }

  bool _aliasesBroken = false;

  Future<void> _saveAliases() async {
    if (_aliasesBroken) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_aliasesKey, jsonEncode(_aliases ?? const {}));
    } catch (e) {
      ErrorLog.note('HABIT ALIASES SAVE', e);
    }
  }

  StoredHabit? _sameTitleTwin(StoredHabit habit) {
    final t = normalizeTitle(habit.title);
    if (t.isEmpty) return null;
    for (final h in _habitsCache) {
      if (h.id != habit.id && !h.isArchived && normalizeTitle(h.title) == t) {
        return h;
      }
    }
    return null;
  }

  Future<void> _absorbHabit(String loserId, String winnerId) async {
    final winnerDays = _doneDays[winnerId] ??= <String>{};
    final moved = <HabitLogRecord>[
      for (final day in _doneDays.remove(loserId) ?? const <String>{})
        if (winnerDays.add(day))
          HabitLogRecord(
            id: HabitLogRecord.idFor(winnerId, day),
            habitId: winnerId,
            logicalDate: day,
          ),
    ];
    _logsChanged();
    _habitsCache.removeWhere((h) => h.id == loserId);
    final aliases = await _loadAliases();
    aliases[loserId] = winnerId;
    for (final k in aliases.keys.toList()) {
      if (aliases[k] == loserId) aliases[k] = winnerId;
    }
    await _saveAliases();
    await _persist();
    for (final m in moved) {
      unawaited(SyncPort.instance.pushHabitLog(m));
    }
    unawaited(SyncPort.instance.deleteHabit(loserId));
  }

  Future<int> applyRemoteHabits(Iterable<StoredHabit> habits) =>
      _serial(() async {
        final aliases = await _loadAliases();
        var n = 0;
        for (final habit in habits) {
          if (aliases.containsKey(habit.id)) continue;
          final idx = _habitsCache.indexWhere((h) => h.id == habit.id);
          if (idx != -1) {
            final local = _habitsCache[idx].updatedAt;
            final remote = habit.updatedAt;
            if (local != null && (remote == null || !remote.isAfter(local))) {
              continue;
            }
            _habitsCache[idx] = habit.copyWith(
              isCompletedToday: isCompletedToday(habit.id),
              streakDays: calculateCurrentStreak(habit.id),
              completedWeekDays: calculateCompletedWeekDays(habit.id),
            );
          } else {
            final twin = _sameTitleTwin(habit);
            if (twin == null) {
              _habitsCache.insert(0, habit);
            } else if (habit.id.compareTo(twin.id) < 0) {
              _habitsCache.insert(0, habit);
              _cancelReminder(twin.id);
              await _absorbHabit(twin.id, habit.id);
            } else {
              aliases[habit.id] = twin.id;
              await _saveAliases();
              continue;
            }
          }
          _syncReminder(habit);
          n++;
        }
        if (n == 0) return 0;
        _recomputeDerived();
        await _persistHabits();
        notifyListeners();
        return n;
      });

  Future<void> saveAllHabits(
    List<StoredHabit> habits, {
    bool pushToCloud = false,
  }) =>
      _serial(() => _saveAllHabitsLocked(habits, pushToCloud: pushToCloud));

  Future<void> _saveAllHabitsLocked(
    List<StoredHabit> habits, {
    bool pushToCloud = false,
  }) async {
    await _ensureInitializedLocked();
    final before = {for (final h in _habitsCache) h.id: _userFields(h)};
    final stampOf = {for (final h in _habitsCache) h.id: h.updatedAt};
    final changed = <String>{};
    final deduplicated = _deduplicateById(habits);
    _habitsCache = deduplicated.map((h) {
      final isChanged = before[h.id] != _userFields(h);
      if (isChanged) changed.add(h.id);
      return h.copyWith(
        updatedAt: isChanged
            ? ServerClock.now()
            : (h.updatedAt ?? stampOf[h.id]),
      );
    }).toList();
    _recomputeDerived();
    await _persistHabits();
    notifyListeners();
    for (final h in _habitsCache) {
      if (!changed.contains(h.id)) continue;
      unawaited(SyncPort.instance.pushHabit(h));
      _syncReminder(h);
    }
  }

  Future<void> reviveDeleted() => _serial(() async {
    await _ensureInitializedLocked();
    final gone = await SyncPort.instance.deletedTest('habit');
    final now = ServerClock.now();
    _habitsCache = [
      for (final h in _habitsCache)
        if (gone(h.id)) h.copyWith(updatedAt: now) else h,
    ];
    final revived = _habitsCache.where((h) => gone(h.id)).toList();
    if (revived.isEmpty) return;
    _recomputeDerived();
    await _persistHabits();
    for (final h in revived) {
      unawaited(SyncPort.instance.pushHabit(h));
    }
    notifyListeners();
  });

  Future<void> updateHabit(StoredHabit habit) => _serial(() async {
    await _ensureInitializedLocked();
    if (!_habitsCache.any((h) => h.id == habit.id)) return;
    await _saveAllHabitsLocked(
        [for (final h in _habitsCache) h.id == habit.id ? habit : h]);
  });

  Future<void> reorderHabits(List<String> ids) => _serial(() async {
    await _ensureInitializedLocked();
    final byId = {for (final h in _habitsCache) h.id: h};
    final first = [for (final id in ids) ?byId.remove(id)];
    await _saveAllHabitsLocked([...first, ...byId.values]);
  });

  void resyncReminders() {
    if (!AlarmService.isReady) return;
    for (final h in _habitsCache) {
      _syncReminder(h, resync: true);
    }
  }

  void _syncReminder(StoredHabit h, {bool resync = false}) {
    if (!AlarmService.isReady) return;
    if (h.isArchived || !h.reminderEnabled) {
      _cancelReminder(h.id, onlyIfPlanned: resync);
      return;
    }
    final p = h.reminderTime.split(':');
    final hour = int.tryParse(p.isNotEmpty ? p[0] : '') ?? 10;
    final minute = int.tryParse(p.length > 1 ? p[1] : '') ?? 0;
    unawaited(
      AlarmService()
          .scheduleHabitReminder(
            habitId: stableHash32(h.id),
            habitTitle: h.title,
            hour: hour.clamp(0, 23),
            minute: minute.clamp(0, 59),
            days: h.plannedDays,
            from: h.createdAt,
          )
          .catchError((Object e) => ErrorLog.note('HABIT REMINDER RESYNC', e)),
    );
  }

  void _cancelReminder(String id, {bool onlyIfPlanned = false}) {
    if (!AlarmService.isReady) return;
    unawaited(
      AlarmService()
          .cancelHabitReminder(stableHash32(id), onlyIfPlanned: onlyIfPlanned)
          .catchError((Object e) => ErrorLog.note('HABIT REMINDER CANCEL', e)),
    );
  }

  Future<void> archiveHabit(String id, bool archive) => _serial(() async {
    await _ensureInitializedLocked();
    _habitsCache = _deduplicateById(_habitsCache);
    final idx = _habitsCache.indexWhere((h) => h.id == id);
    if (idx != -1) {
      final today = LogicalDateHelper.formatKey(
        LogicalDateHelper.currentLogicalDate(),
      );
      final h = _habitsCache[idx];
      _habitsCache[idx] = (archive
              ? h.copyWith(isArchived: true, archivedOn: today)
              : h.restored(LogicalDateHelper.currentLogicalDate()))
          .copyWith(updatedAt: ServerClock.now());
      _refreshDerived(id);
      await _persistHabits();
      notifyListeners();
      unawaited(SyncPort.instance.pushHabit(_habitsCache[idx]));
      _syncReminder(_habitsCache[idx]);
    }
  });

  Future<void> applyRemoteHabitDelete(String id) =>
      applyRemoteDeletes(habitIds: [id]);

  Future<void> applyRemoteDeletes({
    Iterable<String> habitIds = const [],
    Iterable<String> logIds = const [],
  }) =>
      _serial(() async {
        await _ensureInitializedLocked();
        final habits = habitIds.toSet();
        for (final id in habits) {
          _cancelReminder(id);
        }
        final days = <String>{};
        for (final id in logIds) {
          final cut = id.lastIndexOf('_');
          if (cut > 0 && cut < id.length - 1) {
            days.add('${id.substring(0, cut)}|${id.substring(cut + 1)}');
          }
        }
        final hBefore = _habitsCache.length;
        _habitsCache.removeWhere((h) => habits.contains(h.id));
        final touched = <String>{};
        for (final id in habits) {
          if (_doneDays.remove(id) != null) touched.add(id);
        }
        for (final hd in days) {
          final cut = hd.indexOf('|');
          final habitId = hd.substring(0, cut);
          if (_doneDays[habitId]?.remove(hd.substring(cut + 1)) ?? false) {
            touched.add(habitId);
          }
        }
        if (_habitsCache.length == hBefore && touched.isEmpty) return;
        _logsChanged();
        for (var i = 0; i < _habitsCache.length; i++) {
          final h = _habitsCache[i];
          if (!touched.contains(h.id)) continue;
          _habitsCache[i] = h.copyWith(
            isCompletedToday: isCompletedToday(h.id),
            streakDays: calculateCurrentStreak(h.id),
            completedWeekDays: calculateCompletedWeekDays(h.id),
          );
        }
        await _persist();
        notifyListeners();
      });

  Future<void> deleteHabitPermanently(String id) => _serial(() async {
    await _ensureInitializedLocked();
    _habitsCache.removeWhere((h) => h.id == id);
    _doneDays.remove(id);
    _logsChanged();
    await _persist();
    _cancelReminder(id);
    final aliases = await _loadAliases();
    final beforeAliases = aliases.length;
    aliases.removeWhere((k, v) => k == id || v == id);
    if (aliases.length != beforeAliases) {
      await _saveAliases();
    }
    notifyListeners();
    unawaited(SyncPort.instance.deleteHabit(id));
    unawaited(GoogleCalendarService().deleteHabitEvents(id));
  });

  Future<List<StoredHabit>> getArchivedHabits() async {
    if (!_isInitialized) await init();
    return _habitsCache.where((h) => h.isArchived).toList();
  }

  bool isExplicitlyCompletedToday(String habitId) {
    final todayKey = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    return _doneDaysFor(habitId).contains(todayKey);
  }

  int countCompletedDaysForMonth(String habitId, DateTime day) {
    final done = _doneDaysFor(habitId);
    final prefix =
        '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-';
    var count = 0;
    for (final k in done) {
      if (k.startsWith(prefix)) count++;
    }
    return count;
  }

  bool isCompletedToday(String habitId) => isExplicitlyCompletedToday(habitId);

  List<int> calculateCompletedWeekDays(String habitId) {
    final today = LogicalDateHelper.currentLogicalDate();
    final monday = LogicalDateHelper.mondayOf(today);
    final done = _doneDaysFor(habitId);
    final completed = <int>[];
    for (int d = 0; d < 7; d++) {
      final dayKey = LogicalDateHelper.formatKey(
        LogicalDateHelper.addDays(monday, d),
      );
      if (done.contains(dayKey)) completed.add(d);
    }
    return completed;
  }

  Future<void> toggleHabitCompletionForWeekdayIndex(
    String habitId,
    int dayIndex,
  ) async {
    final today = LogicalDateHelper.currentLogicalDate();
    final monday = LogicalDateHelper.mondayOf(today);
    final targetDay = LogicalDateHelper.addDays(monday, dayIndex.clamp(0, 6));
    if (targetDay.isAfter(today)) {
      return;
    }
    final targetTimestamp = LogicalDateHelper.getDayStartTime(targetDay);
    await toggleHabitCompletion(habitId, timestamp: targetTimestamp);
  }

  Future<void> toggleHabitCompletion(
    String habitId, {
    DateTime? timestamp,
  }) =>
      _serial(() async {
        final targetTime = timestamp ?? LogicalDateHelper.clock();
        final logDate = LogicalDateHelper.getLogicalDate(targetTime);
        final today = LogicalDateHelper.currentLogicalDate();
        if (logDate.isAfter(today)) {
          return;
        }
        final dateKey = LogicalDateHelper.formatKey(logDate);

        HabitLogRecord? newRecord;
        if (_doneDaysFor(habitId).contains(dateKey)) {
          _dayChanged(habitId, dateKey, done: false);
        } else {
          newRecord = HabitLogRecord(
            id: HabitLogRecord.idFor(habitId, dateKey),
            habitId: habitId,
            logicalDate: dateKey,
          );
          _dayChanged(habitId, dateKey, done: true);
        }
        _refreshDerived(habitId);

        await _persistDays([(habitId, dateKey)]);
        notifyListeners();
        if (newRecord != null) {
          unawaited(SyncPort.instance.pushHabitLog(newRecord));
        } else {
          unawaited(SyncPort.instance.deleteHabitLog(habitId, dateKey));
        }
      });

  Future<int> applyRemoteLogs(Iterable<HabitLogRecord> incoming) =>
      _serial(() async {
        final aliases = await _loadAliases();
        final records = <HabitLogRecord>[];
        for (final r in incoming) {
          final to = resolveAlias(aliases, r.habitId);
          if (to == null) {
            records.add(r);
            continue;
          }
          final moved = HabitLogRecord(
            id: HabitLogRecord.idFor(to, r.logicalDate),
            habitId: to,
            logicalDate: r.logicalDate,
          );
          records.add(moved);
          unawaited(SyncPort.instance.pushHabitLog(moved));
        }
        final added = <HabitLogRecord>[];
        for (final r in records) {
          if (r.habitId.isEmpty || !_isDayKey(r.logicalDate)) continue;
          if (_doneDaysFor(r.habitId).contains(r.logicalDate)) continue;
          _dayChanged(r.habitId, r.logicalDate, done: true);
          added.add(r);
        }
        if (added.isEmpty) return 0;
        for (final id in {for (final r in added) r.habitId}) {
          _refreshDerived(id);
        }
        await _persistDays([for (final r in added) (r.habitId, r.logicalDate)]);
        notifyListeners();
        return added.length;
      });

  String yearBitsOf(String habitId, int year) => YearBits.encode(
    YearBits.fromDays(year, _doneDaysFor(habitId)),
  );

  Set<(String, int)> get doneYears => {
    for (final e in _doneDays.entries)
      for (final day in e.value)
        if (int.tryParse(day.substring(0, 4)) case final y?) (e.key, y),
  };

  Future<int> applyRemoteYears(
    Iterable<(String, int, String)> rows, {
    Set<String> keep = const {},
  }) =>
      _serial(() async {
        final aliases = await _loadAliases();
        final upserts = <(String, String)>[];
        var changed = 0;
        for (final (rawId, year, bitsText) in rows) {
          final bits = YearBits.decode(bitsText);
          if (bits == null || rawId.isEmpty) continue;
          final habitId = resolveAlias(aliases, rawId) ?? rawId;
          final cloud = YearBits.days(year, bits).toSet();
          final here = _doneDaysFor(habitId)
              .where((d) => d.startsWith('$year-'))
              .toSet();
          final merged = habitId != rawId;
          for (final d in cloud.difference(here)) {
            if (keep.contains('$habitId|$d')) continue;
            _dayChanged(habitId, d, done: true);
            upserts.add((habitId, d));
            changed++;
          }
          if (merged) continue;
          for (final d in here.difference(cloud)) {
            if (keep.contains('$habitId|$d')) continue;
            _dayChanged(habitId, d, done: false);
            upserts.add((habitId, d));
            changed++;
          }
        }
        if (changed == 0) return 0;
        for (final id in {for (final (h, _) in upserts) h}) {
          _refreshDerived(id);
        }
        await _persistDays(upserts);
        notifyListeners();
        return changed;
      });

  Future<void> removeLogRecord(String habitId, String logicalDate) =>
      applyRemoteDeletes(logIds: ['${habitId}_$logicalDate']);

  Map<String, Set<String>> _doneDays = {};

  void _logsChanged() {
    _coveredCache.clear();
    _streakCache.clear();
    _logsVersion++;
  }

  int _logsVersion = 0;
  final Map<String, int> _dayVersion = {};

  String daysVersionOf(String habitId) =>
      '$_logsVersion.${_dayVersion[habitId] ?? 0}';

  void _dayChanged(String habitId, String day, {required bool done}) {
    final days = _doneDays[habitId] ??= <String>{};
    done ? days.add(day) : days.remove(day);
    _dayVersion[habitId] = (_dayVersion[habitId] ?? 0) + 1;
    _patchCovered(habitId, day);
    _streakCache.removeWhere((k, _) => k.startsWith('$habitId|'));
  }

  void _patchCovered(String habitId, String day) {
    final prefix = '$habitId|';
    final i = _habitsCache.indexWhere((h) => h.id == habitId);
    final d = LogicalDateHelper.parseStrict(day);
    if (i == -1 || d == null) {
      _coveredCache.removeWhere((k, _) => k.startsWith(prefix));
      return;
    }
    final h = _habitsCache[i];
    final key = '$habitId|${h.repeatType}|${h.frequency}';
    final cached = _coveredCache[key];
    _coveredCache.removeWhere((k, _) => k.startsWith(prefix) && k != key);
    if (cached == null) return;
    final weekly = h.repeatType == 'Weekly';
    if (!weekly && h.repeatType != 'Monthly') {
      _coveredCache.remove(key);
      return;
    }
    final first = weekly
        ? _utcDay(d).subtract(Duration(days: d.weekday - 1))
        : DateTime.utc(d.year, d.month);
    final last = weekly
        ? first.add(const Duration(days: 6))
        : DateTime.utc(d.year, d.month + 1, 0);
    final done = _doneDaysFor(habitId);
    final span = <String>[
      for (var x = first; !x.isAfter(last); x = x.add(_oneDay))
        LogicalDateHelper.formatKey(x),
    ];
    final doneInSpan = {for (final k in span) if (done.contains(k)) k};
    cached
      ..removeAll(span)
      ..addAll(weekly
          ? coveredDaysOf(doneInSpan, h.frequency)
          : coveredMonthDaysOf(doneInSpan, h.frequency));
  }

  final Map<String, int> _streakCache = {};

  String _streakKey(StoredHabit h, String kind) =>
      '${h.id}|$kind|${h.plannedDays.join()}|${h.planType}|${h.frequency}|'
      '${h.pauses.join()}|${h.archivedOn}|${h.isArchived}|'
      '${h.createdAt.millisecondsSinceEpoch}|'
      '${LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate())}';

  void _refreshDerived(String habitId) {
    final i = _habitsCache.indexWhere((h) => h.id == habitId);
    if (i == -1) return;
    _habitsCache[i] = _habitsCache[i].copyWith(
      isCompletedToday: isCompletedToday(habitId),
      streakDays: calculateCurrentStreak(habitId),
      completedWeekDays: calculateCompletedWeekDays(habitId),
    );
  }

  final Map<String, Set<String>> _coveredCache = {};

  static DateTime? _utcOfKey(String k) {
    if (k.length != 10) return null;
    final y = int.tryParse(k.substring(0, 4));
    if (y == null) return null;
    final n = YearBits.indexOfKey(k, y);
    return n == null ? null : DateTime.utc(y).add(Duration(days: n));
  }

  static DateTime _utcDay(DateTime d) => DateTime.utc(d.year, d.month, d.day);
  static const _oneDay = Duration(days: 1);

  Set<String> _doneDaysFor(String habitId) =>
      _doneDays[habitId] ?? const <String>{};

  Set<String> getCompletedDateKeys(String habitId) =>
      {..._doneDaysFor(habitId)};

  Set<String> getCoveredDateKeys(String habitId) => {
        ...coveredDateKeysView(habitId),
      };

  Set<String> freeDateKeys(String habitId) {
    final h = _habitsCache.where((h) => h.id == habitId).firstOrNull;
    return {
      ...coveredDateKeysView(habitId),
      if (h != null)
        for (final (from, to) in h.pauseRanges)
          for (var d = _utcDay(from); d.isBefore(_utcDay(to)); d = d.add(_oneDay))
            LogicalDateHelper.formatKey(d),
    };
  }

  Set<String> completedDateKeysView(String habitId) =>
      UnmodifiableSetView(_doneDaysFor(habitId));

  Set<String> coveredDateKeysView(String habitId) {
    final i = _habitsCache.indexWhere((h) => h.id == habitId);
    if (i == -1) return const <String>{};
    final h = _habitsCache[i];
    if (h.planType != 'Weekly' && h.planType != 'Monthly') {
      return const <String>{};
    }
    final cached = _coveredCache['$habitId|${h.repeatType}|${h.frequency}'] ??=
        h.repeatType == 'Weekly'
        ? coveredDaysOf(_doneDaysFor(habitId), h.frequency)
        : coveredMonthDaysOf(_doneDaysFor(habitId), h.frequency);
    return UnmodifiableSetView(cached);
  }

  static Set<String> coveredMonthDaysOf(Set<String> doneKeys, int perMonth) {
    final covered = <String>{};
    if (perMonth < 1 || perMonth > 30) return covered;
    final byMonth = <DateTime, List<DateTime>>{};
    for (final k in doneKeys) {
      final d = _utcOfKey(k);
      if (d == null || d.year < 2000) continue;
      (byMonth[DateTime.utc(d.year, d.month)] ??= []).add(d);
    }
    byMonth.forEach((month, days) {
      if (days.length < perMonth) return;
      final last = DateTime.utc(month.year, month.month + 1, 0);
      for (var d = month; !d.isAfter(last); d = d.add(_oneDay)) {
        final key = LogicalDateHelper.formatKey(d);
        if (!doneKeys.contains(key)) covered.add(key);
      }
    });
    return covered;
  }

  static Set<String> coveredDaysOf(Set<String> doneKeys, int perWeek) {
    final covered = <String>{};
    if (perWeek < 1 || perWeek > 6) return covered;
    final byWeek = <DateTime, List<DateTime>>{};
    for (final k in doneKeys) {
      final day = _utcOfKey(k);
      if (day == null || day.year < 2000) continue;
      (byWeek[day.subtract(Duration(days: day.weekday - 1))] ??= []).add(day);
    }
    byWeek.forEach((monday, days) {
      if (days.length < perWeek) return;
      final sunday = monday.add(const Duration(days: 6));
      for (var d = monday; !d.isAfter(sunday); d = d.add(_oneDay)) {
        final key = LogicalDateHelper.formatKey(d);
        if (!doneKeys.contains(key)) covered.add(key);
      }
    });
    return covered;
  }

  String _derivedForDay = '';

  Future<bool> refreshForNewDay() async {
    if (!_isInitialized) return false;
    final today = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    if (today == _derivedForDay) return false;
    _streakCache.clear();
    _recomputeDerived();
    notifyListeners();
    return true;
  }

  void _recomputeDerived() {
    for (int i = 0; i < _habitsCache.length; i++) {
      final h = _habitsCache[i];
      _habitsCache[i] = h.copyWith(
        streakDays: calculateCurrentStreak(h.id),
        completedWeekDays: calculateCompletedWeekDays(h.id),
        isCompletedToday: isCompletedToday(h.id),
      );
    }
    _derivedForDay = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
  }

  int calculateBestStreak(String habitId) {
    final i = _habitsCache.indexWhere((h) => h.id == habitId);
    if (i == -1) return 0;
    return _streakCache[_streakKey(_habitsCache[i], 'best')] ??=
        _streaksOfHabit(_habitsCache[i]).best;
  }

  int bestStreakInMonth(String habitId, DateTime month) {
    final h = _habitsCache.where((h) => h.id == habitId).firstOrNull;
    if (h == null) return 0;
    if (!h.repeatEnabled) return countCompletedDaysForMonth(habitId, month);
    final today = LogicalDateHelper.currentLogicalDate();
    final last = DateTime(month.year, month.month + 1, 0);
    final done = _doneDaysFor(habitId);
    final doneInMonthAndEdgeWeeks = {
      for (var i = -6; i < last.day + 6; i++)
        LogicalDateHelper.formatKey(
            DateTime.utc(month.year, month.month, 1 + i)),
    }.intersection(done);
    return streaksOf(doneInMonthAndEdgeWeeks, h.activeDays,
            last.isBefore(today) ? last : today,
            planType: h.planType,
            goal: h.frequency,
            paused: pausedDaysOf(h, today),
            from: month)
        .best;
  }

  ({int current, int best}) _streaksOfHabit(StoredHabit h) {
    final done = _doneDaysFor(h.id);
    if (!h.repeatEnabled) return (current: done.length, best: done.length);
    final today = LogicalDateHelper.currentLogicalDate();
    return streaksOf(done, h.activeDays, today,
        planType: h.planType, goal: h.frequency, paused: pausedDaysOf(h, today));
  }

  static Set<int> pausedDaysOf(StoredHabit h, DateTime today) {
    int num(DateTime d) => dayNumber(d.year, d.month, d.day);
    final off = h.archivedFrom(today);
    return {
      for (final (from, to) in h.pauseRanges)
        for (var n = num(from); n < num(to); n++) n,
      if (off != null)
        for (var n = num(off); n <= num(today); n++) n,
    };
  }

  static ({int current, int best}) streaksOf(
    Set<String> doneKeys,
    List<int> activeDays,
    DateTime today, {
    String planType = 'Daily',
    int goal = 0,
    Set<int> paused = const {},
    DateTime? from,
  }) {
    final done = <int>{};
    var first = 0x7fffffff;
    for (final k in doneKeys) {
      final n = dayNumberOfKey(k);
      if (n == null || n < _year2000) continue;
      done.add(n);
      if (n < first) first = n;
    }
    if (done.isEmpty) return (current: 0, best: 0);
    final active = List<bool>.filled(8, false);
    for (final w in activeDays) {
      if (w >= 1 && w <= 7) active[w] = true;
    }
    final weekly = planType == 'Weekly' && goal >= 1 && goal <= 6;
    final monthly = planType == 'Monthly' && goal >= 1 && goal <= 30;
    final end = dayNumber(today.year, today.month, today.day);

    int periodEnd(int n) {
      if (weekly) return n + 7 - weekdayOfDayNumber(n);
      if (!monthly) return n;
      final d = _utcOfDayNumber(n);
      return dayNumber(d.year, d.month, 1) + _daysInMonth(d) - 1;
    }

    bool met(int last) {
      final length = weekly ? 7 : _daysInMonth(_utcOfDayNumber(last));
      var marks = 0, off = 0, days = 0;
      for (var n = last - length + 1; n <= last; n++) {
        if (done.contains(n)) {
          marks++;
          days++;
        } else if (active[weekdayOfDayNumber(n)]) {
          days++;
          if (paused.contains(n)) off++;
        }
      }
      return marks + off >= math.min(goal, days);
    }

    var run = 0, best = 0;
    var tail = 0;
    var missed = false;
    var n = first;
    if (from != null) {
      n = math.max(n, dayNumber(from.year, from.month, from.day));
    }
    var last = periodEnd(n);
    for (; n <= end; n++) {
      if (done.contains(n)) {
        if (active[weekdayOfDayNumber(n)]) {
          run++;
          tail++;
          if (run > best) best = run;
        }
      } else if (n != end &&
          active[weekdayOfDayNumber(n)] &&
          !paused.contains(n)) {
        missed = true;
        tail = 0;
      }
      if (n < last) continue;
      if (n < end) {
        if (missed && !((weekly || monthly) && met(last))) run = tail;
        last = periodEnd(n + 1);
      }
      missed = false;
      tail = 0;
    }
    return (current: run, best: best);
  }

  static DateTime _utcOfDayNumber(int n) =>
      DateTime.fromMillisecondsSinceEpoch(n * 86400000, isUtc: true);

  static int _daysInMonth(DateTime d) =>
      DateTime.utc(d.year, d.month + 1, 0).day;

  static final int _year2000 = dayNumber(2000, 1, 1);

  @visibleForTesting
  static int dayNumber(int y, int m, int d) {
    final yy = m <= 2 ? y - 1 : y;
    final era = (yy >= 0 ? yy : yy - 399) ~/ 400;
    final yoe = yy - era * 400;
    final doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) ~/ 5 + d - 1;
    final doe = yoe * 365 + yoe ~/ 4 - yoe ~/ 100 + doy;
    return era * 146097 + doe - 719468;
  }

  @visibleForTesting
  static int weekdayOfDayNumber(int n) => (n + 3) % 7 + 1;

  static int? dayNumberOfKey(String k) {
    if (k.length != 10 || k.codeUnitAt(4) != 45 || k.codeUnitAt(7) != 45) {
      return null;
    }
    int num(int from, int to) {
      var v = 0;
      for (var i = from; i < to; i++) {
        final c = k.codeUnitAt(i) - 48;
        if (c < 0 || c > 9) return -1;
        v = v * 10 + c;
      }
      return v;
    }

    final y = num(0, 4), m = num(5, 7), d = num(8, 10);
    if (y < 0 || m < 1 || m > 12 || d < 1) return null;
    final dim = const [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1] +
        (m == 2 && YearBits.isLeap(y) ? 1 : 0);
    if (d > dim) return null;
    return dayNumber(y, m, d);
  }

  int calculateCurrentStreak(String habitId) {
    final i = _habitsCache.indexWhere((h) => h.id == habitId);
    if (i == -1) return 0;
    final habit = _habitsCache[i];
    return _streakCache[_streakKey(habit, 'now')] ??=
        _streaksOfHabit(habit).current;
  }

  static final List<HabitPresetPack> presetPacks = [
    HabitPresetPack(
      id: 'kpi_student',
      uk: 'Навчання',
      en: 'Study',
      category: ('Навчання', 'Study'),
      habits: [
        HabitPreset(
          'Лабораторні та практичні',
          'Labs and practicals',
          'Зробити або здати частину роботи',
          'Do or hand in part of the work',
          '#5B8DEF',
          Icons.school.codePoint,
          weekly: 5,
        ),
        HabitPreset(
          'Deep Work: лекції та конспекти',
          'Deep Work: lectures and notes',
          'Сесія фокусу без відволікань',
          'A focus session with no distractions',
          '#6C5CE7',
          Icons.bolt.codePoint,
        ),
        HabitPreset(
          'Повторити матеріал пар',
          'Review today\'s classes',
          'Переглянути конспект після пар',
          'Go through the notes after classes',
          '#3B82F6',
          Icons.menu_book.codePoint,
        ),
        HabitPreset(
          'Перевірити дедлайни',
          'Check deadlines',
          'Що здати цього тижня',
          'What is due this week',
          '#F59E0B',
          Icons.alarm.codePoint,
        ),
      ],
    ),
    HabitPresetPack(
      id: 'health_sport',
      uk: 'Здоровʼя та спорт',
      en: 'Health and fitness',
      category: ('Здоровʼя', 'Health'),
      habits: [
        HabitPreset(
          'Пити воду',
          'Drink water',
          'Пляшка води поруч протягом дня',
          'Keep a bottle of water nearby',
          '#38BDF8',
          Icons.water_drop.codePoint,
        ),
        HabitPreset(
          'Тренування',
          'Workout',
          'Зал, біг або вправи вдома',
          'Gym, running or a home workout',
          '#EF4444',
          Icons.fitness_center.codePoint,
          weekly: 3,
        ),
        HabitPreset(
          'Прогулянка',
          'Walk',
          'Пішки на свіжому повітрі',
          'On foot, outdoors',
          '#22C55E',
          Icons.directions_run.codePoint,
        ),
        HabitPreset(
          'Розтяжка',
          'Stretching',
          'Кілька хвилин після сну або тренування',
          'A few minutes after waking up or a workout',
          '#14B8A6',
          Icons.spa.codePoint,
        ),
      ],
    ),
    HabitPresetPack(
      id: 'developer_it',
      uk: 'Програмування',
      en: 'Coding',
      category: ('Програмування', 'Coding'),
      habits: [
        HabitPreset(
          'LeetCode задача',
          'LeetCode problem',
          'Одна задача на алгоритми',
          'One algorithms problem',
          '#F59E0B',
          Icons.code.codePoint,
        ),
        HabitPreset(
          'Коміт у свій проєкт',
          'Commit to my project',
          'Маленький крок у pet-проєкті',
          'A small step in a side project',
          '#8B5CF6',
          Icons.terminal.codePoint,
        ),
        HabitPreset(
          'Deep Work: код',
          'Deep Work: coding',
          'Блок роботи без месенджерів',
          'A block of work with no messengers',
          '#6366F1',
          Icons.bolt.codePoint,
        ),
        HabitPreset(
          'Вивчити щось нове в стеку',
          'Learn something new in my stack',
          'Стаття, відео або документація',
          'An article, a video or the docs',
          '#0EA5E9',
          Icons.book.codePoint,
        ),
      ],
    ),
    HabitPresetPack(
      id: 'morning_energy',
      uk: 'Ранок',
      en: 'Morning',
      category: ('Ранок', 'Morning'),
      habits: [
        HabitPreset(
          'Ранок без телефону',
          'Phone-free morning',
          'Не відкривати соцмережі одразу після сну',
          'No social media right after waking up',
          '#F59E0B',
          Icons.wb_sunny.codePoint,
        ),
        HabitPreset(
          'Склянка води після сну',
          'Glass of water after waking up',
          'Одразу після пробудження',
          'Right after you wake up',
          '#38BDF8',
          Icons.water_drop.codePoint,
        ),
        HabitPreset(
          'Застелити ліжко',
          'Make the bed',
          'Перша маленька перемога дня',
          'The first small win of the day',
          '#A78BFA',
          Icons.star.codePoint,
        ),
        HabitPreset(
          'План головних цілей дня',
          'Plan the main goals of the day',
          'Що найважливіше сьогодні',
          'What matters most today',
          '#5B8DEF',
          Icons.star_outline.codePoint,
        ),
      ],
    ),
    HabitPresetPack(
      id: 'evening_sleep',
      uk: 'Вечір і сон',
      en: 'Evening and sleep',
      category: ('Вечір', 'Evening'),
      habits: [
        HabitPreset(
          'Без екранів перед сном',
          'No screens before bed',
          'Телефон і ноутбук відкласти',
          'Put the phone and laptop away',
          '#6366F1',
          Icons.spa.codePoint,
        ),
        HabitPreset(
          'Підготуватися до завтра',
          'Get ready for tomorrow',
          'Речі, одяг і план на ранок',
          'Bag, clothes and a plan for the morning',
          '#14B8A6',
          Icons.star.codePoint,
        ),
        HabitPreset(
          'Читання перед сном',
          'Read before bed',
          'Паперова книга або e-ink',
          'A paper book or e-ink',
          '#2E9E75',
          Icons.book.codePoint,
        ),
        HabitPreset(
          'Лягти спати вчасно',
          'Go to bed on time',
          'В один і той самий час',
          'At the same time every night',
          '#8B5CF6',
          Icons.alarm.codePoint,
        ),
      ],
    ),
    HabitPresetPack(
      id: 'mindfulness_discipline',
      uk: 'Ментальний баланс',
      en: 'Mental balance',
      category: ('Ментальне здоровʼя', 'Mind'),
      habits: [
        HabitPreset(
          'Медитація',
          'Meditation',
          'Кілька хвилин тиші й уваги до дихання',
          'A few quiet minutes, attention on the breath',
          '#14B8A6',
          Icons.spa.codePoint,
        ),
        HabitPreset(
          'Дихальна практика',
          'Breathing exercise',
          'Повільне дихання, коли напружено',
          'Slow breathing when stressed',
          '#22C55E',
          Icons.spa.codePoint,
        ),
        HabitPreset(
          'Щоденник вдячності',
          'Gratitude journal',
          'Записати, за що вдячні сьогодні',
          'Write what you are grateful for today',
          '#F59E0B',
          Icons.book.codePoint,
        ),
        HabitPreset(
          'Підсумок дня',
          'Daily reflection',
          'Що вдалося і що змінити завтра',
          'What went well and what to change',
          '#A78BFA',
          Icons.star_outline.codePoint,
        ),
      ],
    ),
    HabitPresetPack(
      id: 'languages_growth',
      uk: 'Мови та саморозвиток',
      en: 'Languages and growth',
      category: ('Саморозвиток', 'Growth'),
      habits: [
        HabitPreset(
          'Англійська',
          'English practice',
          'Урок, розмова або серіал без перекладу',
          'A lesson, a talk or a show without subtitles',
          '#5B8DEF',
          Icons.school.codePoint,
        ),
        HabitPreset(
          'Повторити слова в Anki',
          'Anki review',
          'Щоденне повторення карток',
          'The daily card review',
          '#F59E0B',
          Icons.quiz.codePoint,
        ),
        HabitPreset(
          'Читати книгу',
          'Read a book',
          'Кілька сторінок щодня',
          'A few pages every day',
          '#2E9E75',
          Icons.menu_book.codePoint,
        ),
        HabitPreset(
          'Подкаст або лекція',
          'Podcast or lecture',
          'Слухати в дорозі',
          'Listen on the way',
          '#0EA5E9',
          Icons.bolt.codePoint,
        ),
      ],
    ),
  ];

  static List<StoredHabit> getPresetPack(String packId) {
    final pack = presetPacks.where((p) => p.id == packId).firstOrNull;
    if (pack == null) return [];
    final now = DateTime.now().millisecondsSinceEpoch;
    return [
      for (var i = 0; i < pack.habits.length; i++)
        () {
          final h = pack.habits[i];
          final weekly = h.weekly;
          return StoredHabit(
            id: 'preset_${packId}_${now}_$i',
            title: tr(h.uk, h.en),
            description: tr(h.ukNote, h.enNote),
            category: '',
            colorHex: h.color,
            iconCodePoint: h.icon,
            frequencyLabel: weekly == null
                ? tr('Щодня', 'Daily')
                : tr('$weekly р / тижд', '$weekly/wk'),
            repeatEnabled: true,
            repeatType: weekly == null ? 'Daily' : 'Weekly',
            frequency: weekly ?? 7,
            routine: '',
            streakDays: 0,
          );
        }(),
    ];
  }

  static IconData resolveIcon(int codePoint, [String category = '']) {
    if (codePoint == Icons.school.codePoint) return Icons.school;
    if (codePoint == Icons.bolt.codePoint) return Icons.bolt;
    if (codePoint == Icons.quiz.codePoint) return Icons.quiz;
    if (codePoint == Icons.wb_sunny.codePoint) return Icons.wb_sunny;
    if (codePoint == Icons.water_drop.codePoint) return Icons.water_drop;
    if (codePoint == Icons.directions_run.codePoint) {
      return Icons.directions_run;
    }
    if (codePoint == Icons.code.codePoint) return Icons.code;
    if (codePoint == Icons.terminal.codePoint) return Icons.terminal;
    if (codePoint == Icons.menu_book.codePoint) return Icons.menu_book;
    if (codePoint == Icons.spa.codePoint) return Icons.spa;
    if (codePoint == Icons.fitness_center.codePoint) {
      return Icons.fitness_center;
    }
    if (codePoint == Icons.book.codePoint) return Icons.book;
    if (codePoint == Icons.alarm.codePoint) return Icons.alarm;
    if (codePoint == Icons.star.codePoint) return Icons.star;
    if (codePoint == Icons.star_border.codePoint ||
        codePoint == Icons.star_outline.codePoint) {
      return Icons.star_outline;
    }

    switch (category.toLowerCase()) {
      case 'health':
        return Icons.spa;
      case 'study':
        return Icons.school;
      case 'fitness':
      case 'sport':
        return Icons.fitness_center;
      case 'tech':
        return Icons.code;
      default:
        return Icons.star_outline;
    }
  }
}

class HabitPreset {
  final String uk;
  final String en;
  final String ukNote;
  final String enNote;
  final String color;
  final int icon;

  final int? weekly;

  const HabitPreset(
    this.uk,
    this.en,
    this.ukNote,
    this.enNote,
    this.color,
    this.icon, {
    this.weekly,
  });
}

class HabitPresetPack {
  final String id;
  final String uk;
  final String en;

  final (String, String) category;
  final List<HabitPreset> habits;

  const HabitPresetPack({
    required this.id,
    required this.uk,
    required this.en,
    required this.category,
    required this.habits,
  });

  String get title => tr(uk, en);

  String get summary => habits.map((h) => tr(h.uk, h.en)).join(', ');
}
