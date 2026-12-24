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


/// What [HabitsStorageService.addHabit] did.
enum HabitAdd { created, restored, existing }

class HabitsStorageService extends ChangeNotifier {
  // Collections in RecordStore (SQLite on Android and Windows).
  static const String _storageKey = RecordStore.habits;
  static const String _legacyKey = 'app_user_habits_v2';
  static const String _logsKey = RecordStore.habitLogs;
  static const String _yearsKey = RecordStore.habitYears;
  static const String _cleanSlateKey = 'clean_slate_habits_reset_v4';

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

  /// Active habits that have started: a habit said to start later (its
  /// createdAt is in the future) is not in today's list yet.
  List<StoredHabit> get startedHabits {
    final today = LogicalDateHelper.currentLogicalDate();
    // Logical day of creation: a habit made at 01:30 belongs to the day
    // that is still going on.
    return List.unmodifiable(
      activeHabits.where(
        (h) => !LogicalDateHelper.getLogicalDate(h.createdAt).isAfter(today),
      ),
    );
  }

  List<StoredHabit> get archivedHabits =>
      List.unmodifiable(_habitsCache.where((h) => h.isArchived));

  /// Reads habits and days again from storage (after a backup restore
  /// wrote them there): the memory copy must not overwrite them.
  Future<void> reloadFromStorage() async {
    // A read that started earlier finishes first: its older result must
    // not land after this one.
    await _initRun;
    _isInitialized = false;
    _aliases = null;
    // replace: lists missing in a restored backup must not stay in memory. The
    // old lists stay until the read is done, so a save meanwhile does not
    // write empty ones.
    await init(replace: true);
  }

  /// True when the last read of storage failed. Nothing is written then:
  /// the memory lists may be empty, and a save would replace the stored
  /// habits and days with them (RecordStore deletes the missing rows).
  bool _loadFailed = false;

  /// True when the last read failed (AutoBackupService then does not
  /// back up: the memory lists may be empty).
  bool get loadFailed => _loadFailed;

  /// The read in progress: calls at the same time share it, so an older
  /// read cannot finish after a newer one and put old lists back.
  Future<void>? _initRun;

  Future<void> init({bool replace = false}) {
    if (_isInitialized) return Future<void>.value();
    return _initRun ??= _init(
      replace: replace,
    ).whenComplete(() => _initRun = null);
  }

  Future<void> _init({bool replace = false}) async {
    if (_isInitialized) return;
    _loadFailed = false;
    try {
      final prefs = await SharedPreferences.getInstance();

      final hasReset = prefs.getBool(_cleanSlateKey) ?? false;
      // The old one-time wipe must not run again: it erased restored habits.
      // Only the flag is set.
      if (!hasReset) await prefs.setBool(_cleanSlateKey, true);
      {
        // 1. Load habits (try v3 first, fallback to v2)
        String? jsonStr = await RecordStore.readJson(_storageKey);
        jsonStr ??= prefs.getString(_legacyKey);

        // One broken record must not wipe all habits: parse item by item,
        // keep a raw backup if the whole value is unreadable.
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

        // 2. Load the done days: year rows (bits), and rows of the old
        // one-row-per-day form, which move into year rows below.
        final yearsStr = await RecordStore.readJson(_yearsKey);
        final legacyStr = await RecordStore.readJson(_logsKey);
        // Done days straight from the year bits: no record object per day.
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
          // An old row stored as not done (count 0) is no mark.
          _addDays(days, (await _decodeList<HabitLogRecord?>(
            prefs,
            _logsKey,
            legacyStr,
            (m) => HabitLogRecord.isDoneRow(m) ? HabitLogRecord.fromMap(m) : null,
          )).whereType<HabitLogRecord>());
        }

        // Both change at once, after every await.
        if (habits != null || replace) _habitsCache = habits ?? [];
        if (days != null || replace) {
          _doneDays = days ?? {};
          _logsChanged();
        }
        if (legacy) await _moveLegacyDays();
      }

      // 4. Reconcile today's completion status and week days based on actual logs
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
      debugPrint('[HABITS STORAGE] unreadable $key, backup kept: $e');
      await _keepBackup(prefs, key, raw);
      return <T>[];
    }
    // The shared list reader (json_list.dart); it reports every skipped item
    // and a value that is not a list at all.
    var broken = false;
    final out = decodeEach(
      decoded,
      fromMap,
      onSkip: (err) {
        broken = true;
        debugPrint('[HABITS STORAGE] skipped a broken item in $key: $err');
      },
    );
    // The next save would drop the broken items: keep the full text first.
    if (broken) await _keepBackup(prefs, key, raw);
    return out;
  }

  /// Keeps every different unreadable copy of [key] (corrupt_copy.dart).
  static Future<void> _keepBackup(
    SharedPreferences prefs,
    String key,
    String raw,
  ) => keepCorruptCopy(prefs, key, raw);

  /// Clears all habits, logs, and stored states completely (fresh start)
  Future<void> clearAllHabitsData() async {
    // An explicit reset: the user wants the store empty, read or not.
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
      // Empty lists in the store (SQLite or prefs).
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
  }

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

  // ── Done days as year rows (bits) ─────────────────────────────────────

  static String _yearRowId(String habitId, int year) => '${habitId}_y$year';

  /// Adds the done days of one stored year row to [days]; nothing for a
  /// broken row.
  static void _addYearRowDays(
      Map<String, Set<String>> days, Map<String, dynamic> row) {
    final habitId = row['habit_id'];
    final year = row['year'];
    // Not a cast: a damaged row (bits not text) must not fail the whole read.
    final raw = row['bits'];
    final bits = YearBits.decode(raw is String ? raw : null);
    if (habitId is! String || habitId.isEmpty || year is! int || bits == null) {
      return;
    }
    (days[habitId] ??= <String>{}).addAll(YearBits.days(year, bits));
  }

  /// A real 'yyyy-MM-dd' day (no DateTime is built: fast for long lists).
  static bool _isDayKey(String k) {
    final y = k.length == 10 ? int.tryParse(k.substring(0, 4)) : null;
    return y != null && YearBits.indexOfKey(k, y) != null;
  }

  /// Adds [logs] to [days]: one day per habit and date (a day stored in
  /// both forms counts once); records without a habit or a real day are
  /// skipped.
  static void _addDays(
      Map<String, Set<String>> days, Iterable<HabitLogRecord> logs) {
    for (final l in logs) {
      if (l.habitId.isEmpty || !_isDayKey(l.logicalDate)) continue;
      (days[l.habitId] ??= <String>{}).add(l.logicalDate);
    }
  }

  /// The row of [habitId] in [year], or null when no day of it is done.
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

  /// Every year row, from the day index.
  List<Map<String, dynamic>> _allYearRows() => [
        for (final (habitId, year) in doneYears) ?_yearRow(habitId, year),
      ];

  /// Days of the old one-row-per-day form go into year rows, then the old
  /// list is emptied. A failure leaves the old rows: the next start moves
  /// them again.
  Future<void> _moveLegacyDays() async {
    try {
      await RecordStore.writeList(_yearsKey, _allYearRows());
      await RecordStore.writeList(_logsKey, const []);
    } catch (e) {
      ErrorLog.note('HABITS STORAGE: old day rows not moved yet', e);
    }
  }

  Future<void> _persistHabits() => _persist(logs: false);

  /// Saves the lists. On [StorageWriteException] the memory lists are read
  /// back, so nothing unsaved is shown or sent.
  Future<void> _persist({bool habits = true, bool logs = true}) async {
    if (_loadFailed) {
      // The memory lists may be empty: a save would replace the stored
      // habits and days with them. Read again; the change is not saved.
      debugPrint('[HABITS STORAGE] not saved: the last read failed');
      RecordStore.reportSkippedSave();
      await reloadFromStorage();
      throw const StorageWriteException('habits', 'the last read failed');
    }
    try {
      if (habits) {
        _habitsCache = _deduplicateById(_habitsCache);
        // Only the changed records are written (RecordStore compares).
        await RecordStore.writeList(_storageKey, [
          for (final h in _habitsCache) h.toMap(),
        ]);
      }
      if (logs) {
        await RecordStore.writeList(_yearsKey, _allYearRows());
      }
    } catch (e) {
      ErrorLog.note('HABITS STORAGE SAVE', e);
      // RecordStore counted the failure (the app shows a message). Back to
      // the stored state.
      await reloadFromStorage();
      throw StorageWriteException('habits', e);
    }
  }

  /// Saves the year rows of the changed days: one row of 64 characters per
  /// habit and year, not the whole history. A year with no done day left
  /// is removed. Fails like [_persist].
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
      await reloadFromStorage();
      throw StorageWriteException('habits', e);
    }
  }

  Future<void> saveAllLogs(List<HabitLogRecord> logs) async {
    _doneDays = {};
    _addDays(_doneDays, logs);
    _logsChanged();
    await _persist();
    notifyListeners();
  }

  // ==========================================
  // DE-DUPLICATION ENGINE
  // ==========================================

  // Built once: normalizeTitle runs for every habit on each duplicate check.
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

  Future<StoredHabit> upsertHabitWithDeduplication(StoredHabit habit) async {
    final existing = findDuplicate(habit.title);
    if (existing != null) {
      if (existing.isArchived) {
        final unarchived = existing
            .restored(LogicalDateHelper.currentLogicalDate())
            .copyWith(updatedAt: ServerClock.now());
        final idx = _habitsCache.indexWhere((h) => h.id == existing.id);
        _habitsCache[idx] = unarchived;
        await _persistHabits();
        notifyListeners();
        _syncReminder(unarchived);
        // Other devices must see the habit come back too.
        unawaited(SyncPort.instance.pushHabit(unarchived));
        return unarchived;
      }
      return existing;
    }
    return _insertHabit(habit);
  }

  /// Adds a habit the user made by hand or by voice. An archived habit of the
  /// same title comes back with the new settings and its old marks; an active
  /// one stays as it is. [fuzzy]: a similar active title counts as the same.
  Future<({StoredHabit habit, HabitAdd result})> addHabit(
    StoredHabit habit, {
    bool fuzzy = false,
  }) async {
    if (!_isInitialized) await init();
    final title = normalizeTitle(habit.title);
    final same = title.isEmpty
        ? const <StoredHabit>[]
        : _habitsCache.where((h) => normalizeTitle(h.title) == title).toList();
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
  }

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
    // A new or changed habit: its reminder is planned (or cancelled) now,
    // not only at the next start.
    _syncReminder(habit);
    return habit;
  }

  /// The user-editable part of a habit (no derived streak/today fields and
  /// no timestamp): two habits with the same value need no sync.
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

  /// Applies a habit that came from the cloud (another device). A known id
  /// is replaced (edits, archive, colour); a new one is added unless a
  /// habit with the same title exists. Never pushes back.
  Future<void> applyRemoteHabit(StoredHabit habit) =>
      applyRemoteHabits([habit]);

  // ==========================================
  // SAME HABIT MADE ON TWO DEVICES
  // ==========================================

  /// Habit ids merged into another habit: loser id -> winner id. Habit days
  /// that still arrive for a loser are moved to its winner.
  static const String _aliasesKey = 'habit_id_aliases_v1';
  Map<String, String>? _aliases;

  /// The habit an id was merged into, following a chain (X -> T -> W) to
  /// its end. Null when [id] is not merged. A loop stops at the last new id.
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
      // Not silent: kept in the error log (type and place only). Not cached
      // and not saved over: the stored map is kept for the next read.
      ErrorLog.record(e, st);
      _aliasesBroken = true;
      return out;
    }
    _aliasesBroken = false;
    return _aliases = out;
  }

  /// The last read of the alias map failed: a save would replace the
  /// stored map with a partial one.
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

  /// The local active habit with the same title as [habit] but another id.
  /// Only an exact title match (after [normalizeTitle]) counts: similar
  /// names are different habits.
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

  /// Moves every day of [loserId] to [winnerId] and deletes the loser
  /// everywhere. Both devices pick the smaller id, so they agree.
  Future<void> _absorbHabit(String loserId, String winnerId) async {
    final winnerDays = _doneDays[winnerId] ??= <String>{};
    final moved = <HabitLogRecord>[
      // A day the winner has done already stays as it is.
      for (final day in _doneDays.remove(loserId) ?? const <String>{})
        if (winnerDays.add(day))
          HabitLogRecord(
            // The id names the owner habit and the day, as for new days.
            id: HabitLogRecord.idFor(winnerId, day),
            habitId: winnerId,
            logicalDate: day,
          ),
    ];
    _logsChanged();
    _habitsCache.removeWhere((h) => h.id == loserId);
    final aliases = await _loadAliases();
    aliases[loserId] = winnerId;
    // Aliases that pointed to the loser now point to the winner: no chain
    // ends at a habit that no longer exists.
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

  Future<int> applyRemoteHabits(Iterable<StoredHabit> habits) async {
    final aliases = await _loadAliases();
    var n = 0;
    for (final habit in habits) {
      // Merged into another habit earlier: not shown again.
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
          // The cloud habit wins: it comes in, the local twin's days move
          // to it and the twin is deleted.
          _habitsCache.insert(0, habit);
          // The local twin is merged away: its reminder goes with it.
          _cancelReminder(twin.id);
          await _absorbHabit(twin.id, habit.id);
        } else {
          // The local habit wins: the cloud twin stays out; its days are
          // moved here when they arrive (alias). Its own device deletes it.
          aliases[habit.id] = twin.id;
          await _saveAliases();
          continue;
        }
      }
      // The remote copy was applied: its reminder follows it here too
      // (archived, switched off, new time). An old copy that lost does not
      // get here.
      _syncReminder(habit);
      n++;
    }
    if (n == 0) return 0;
    _recomputeDerived();
    await _persistHabits();
    notifyListeners();
    return n;
  }

  // ==========================================
  // HABIT CRUD & ARCHIVE
  // ==========================================

  Future<void> saveAllHabits(
    List<StoredHabit> habits, {
    bool pushToCloud = false,
  }) async {
    if (!_isInitialized) await init();
    final before = {for (final h in _habitsCache) h.id: _userFields(h)};
    final stampOf = {for (final h in _habitsCache) h.id: h.updatedAt};
    final changed = <String>{};
    final deduplicated = _deduplicateById(habits);
    _habitsCache = deduplicated.map((h) {
      final isChanged = pushToCloud || before[h.id] != _userFields(h);
      if (isChanged) changed.add(h.id);
      return h.copyWith(
        // Screens rebuild habits without the stamp: keep the old one.
        // The server-corrected clock, as every other change stamp.
        updatedAt: isChanged
            ? ServerClock.now()
            : (h.updatedAt ?? stampOf[h.id]),
      );
    }).toList();
    // Streaks, week days and "done today" once, after _habitsCache holds the
    // new habits (a count before it read the old list, then was redone).
    _recomputeDerived();
    await _persistHabits();
    notifyListeners();
    // Only habits the user changed (one request per edit, not one per habit
    // on every tap).
    for (final h in _habitsCache) {
      if (!changed.contains(h.id)) continue;
      unawaited(SyncPort.instance.pushHabit(h));
      // An edit of the reminder (on/off, time) applies now, not at the
      // next start.
      _syncReminder(h);
    }
  }

  /// Saves an edit of one habit; the others stay as the store has them. A
  /// habit deleted meanwhile does not come back.
  Future<void> updateHabit(StoredHabit habit) async {
    if (!_isInitialized) await init();
    if (!_habitsCache.any((h) => h.id == habit.id)) return;
    await saveAllHabits(
        [for (final h in _habitsCache) h.id == habit.id ? habit : h]);
  }

  /// Puts the habits in the order of [ids]; habits not in it go after them.
  Future<void> reorderHabits(List<String> ids) async {
    if (!_isInitialized) await init();
    final byId = {for (final h in _habitsCache) h.id: h};
    final first = [for (final id in ids) ?byId.remove(id)];
    await saveAllHabits([...first, ...byId.values]);
  }

  /// Re-plans the reminder of every habit. Called after a change of the
  /// notification switches or quiet hours: reminders already planned must
  /// follow the new settings (scheduleAlarm checks both).
  void resyncReminders() {
    if (!AlarmService.isReady) return;
    for (final h in _habitsCache) {
      _syncReminder(h);
    }
  }

  /// The reminder of one habit follows the habit: planned when it is on
  /// and the habit is active, cancelled otherwise.
  void _syncReminder(StoredHabit h) {
    if (!AlarmService.isReady) return;
    if (h.isArchived || !h.reminderEnabled) {
      _cancelReminder(h.id);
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
          )
          .catchError((Object e) => ErrorLog.note('HABIT REMINDER RESYNC', e)),
    );
  }

  /// A deleted or archived habit must not ring any more.
  void _cancelReminder(String id) {
    if (!AlarmService.isReady) return;
    unawaited(
      AlarmService()
          .cancelHabitReminder(stableHash32(id))
          .catchError((Object e) => ErrorLog.note('HABIT REMINDER CANCEL', e)),
    );
  }

  Future<void> archiveHabit(String id, bool archive) async {
    if (!_isInitialized) await init();
    if (archive) _cancelReminder(id);
    _habitsCache = _deduplicateById(_habitsCache);
    final idx = _habitsCache.indexWhere((h) => h.id == id);
    if (idx != -1) {
      final today = LogicalDateHelper.formatKey(
        LogicalDateHelper.currentLogicalDate(),
      );
      final h = _habitsCache[idx];
      // Archived today: today and later are not expected. Back from the
      // archive: expected again from now on, the gap is a pause.
      _habitsCache[idx] = (archive
              ? h.copyWith(isArchived: true, archivedOn: today)
              : h.restored(LogicalDateHelper.currentLogicalDate()))
          .copyWith(updatedAt: ServerClock.now());
      _refreshDerived(id);
      await _persistHabits();
      notifyListeners();
      unawaited(SyncPort.instance.pushHabit(_habitsCache[idx]));
      // Back from the archive: its reminder rings again.
      if (!archive) _syncReminder(_habitsCache[idx]);
    }
  }

  /// The habit was deleted on another device: drop it here only.
  Future<void> applyRemoteHabitDelete(String id) =>
      applyRemoteDeletes(habitIds: [id]);

  /// Habits and habit days deleted on another device, all at once: one
  /// save and one screen update. [logIds] are `<habitId>_<YYYY-MM-DD>`.
  Future<void> applyRemoteDeletes({
    Iterable<String> habitIds = const [],
    Iterable<String> logIds = const [],
  }) async {
    if (!_isInitialized) await init();
    final habits = habitIds.toSet();
    // A habit deleted on another device must not keep ringing here.
    for (final id in habits) {
      _cancelReminder(id);
    }
    final days = <String>{};
    for (final id in logIds) {
      // Habit ids contain "_" too, so the date is taken from the end.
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
    // Nothing removed: the indexes and caches are still right.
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
  }

  Future<void> deleteHabitPermanently(String id) async {
    if (!_isInitialized) await init();
    _cancelReminder(id);
    _habitsCache.removeWhere((h) => h.id == id);
    _doneDays.remove(id);
    _logsChanged();
    final aliases = await _loadAliases();
    final beforeAliases = aliases.length;
    aliases.removeWhere((k, v) => k == id || v == id);
    if (aliases.length != beforeAliases) {
      await _saveAliases();
    }
    await _persist();
    notifyListeners();
    unawaited(SyncPort.instance.deleteHabit(id));
    // Its calendar events go too (they were left in Google before).
    unawaited(GoogleCalendarService().deleteHabitEvents(id));
  }

  Future<List<StoredHabit>> getArchivedHabits() async {
    if (!_isInitialized) await init();
    return _habitsCache.where((h) => h.isArchived).toList();
  }

  // ==========================================
  // HABIT COMPLETION & REAL LOGGING (05:00 CUTOFF)
  // ==========================================

  bool isExplicitlyCompletedToday(String habitId) {
    final todayKey = LogicalDateHelper.formatKey(
      LogicalDateHelper.currentLogicalDate(),
    );
    // From the index (one lookup), not a scan of every log.
    return _doneDaysFor(habitId).contains(todayKey);
  }

  bool isWeeklyGoalSatisfied(String habitId) {
    final today = LogicalDateHelper.currentLogicalDate();
    final monday = LogicalDateHelper.mondayOf(today);
    return isWeeklyGoalSatisfiedForWeek(habitId, monday);
  }

  int countCompletedDaysForWeek(String habitId, DateTime weekMonday) {
    final done = _doneDaysFor(habitId);
    int count = 0;
    for (int d = 0; d < 7; d++) {
      final dayKey = LogicalDateHelper.formatKey(
        LogicalDateHelper.addDays(weekMonday, d),
      );
      if (done.contains(dayKey)) count++;
    }
    return count;
  }

  bool isWeeklyGoalSatisfiedForWeek(String habitId, DateTime weekMonday) {
    final habit = _habitsCache.firstWhere(
      (h) => h.id == habitId,
      orElse: () => StoredHabit(
        id: '',
        title: '',
        category: '',
        colorHex: '',
        iconCodePoint: 0,
      ),
    );
    if (habit.id.isEmpty) return false;
    final target = habit.frequency > 0 ? habit.frequency : 7;
    return countCompletedDaysForWeek(habitId, weekMonday) >= target;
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

  /// Today has a mark. A met weekly or monthly goal is [isGoalMet].
  bool isCompletedToday(String habitId) => isExplicitlyCompletedToday(habitId);

  /// The weekly or monthly goal is met: nothing more is expected in it.
  bool isGoalMet(String habitId) {
    final idx = _habitsCache.indexWhere((h) => h.id == habitId);
    if (idx == -1) return false;
    final habit = _habitsCache[idx];
    final type = habit.planType.toLowerCase();
    if (type == 'weekly') {
      return isWeeklyGoalSatisfied(habitId);
    }
    if (type == 'monthly') {
      final target = habit.frequency > 0 ? habit.frequency : 1;
      final today = LogicalDateHelper.currentLogicalDate();
      return countCompletedDaysForMonth(habitId, today) >= target;
    }
    return false;
  }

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
    // Strict guard: disallow marking habits for future dates
    if (targetDay.isAfter(today)) {
      return;
    }
    // The start of that logical day: noon would belong to the previous
    // logical day when the day starts after 12:00.
    final targetTimestamp = LogicalDateHelper.getDayStartTime(targetDay);
    await toggleHabitCompletion(habitId, timestamp: targetTimestamp);
  }

  Future<void> toggleHabitCompletion(
    String habitId, {
    DateTime? timestamp,
  }) async {
    // The same clock as currentLogicalDate (tests set it).
    final targetTime = timestamp ?? LogicalDateHelper.clock();
    final logDate = LogicalDateHelper.getLogicalDate(targetTime);
    final today = LogicalDateHelper.currentLogicalDate();
    // Strict guard: disallow marking habits for future dates
    if (logDate.isAfter(today)) {
      return;
    }
    final dateKey = LogicalDateHelper.formatKey(logDate);

    HabitLogRecord? newRecord;
    if (_doneDaysFor(habitId).contains(dateKey)) {
      // Toggle off.
      _dayChanged(habitId, dateKey, done: false);
    } else {
      // Toggle on. One mark per habit and day: the same key as the cloud
      // row, and no clash of two marks made in the same millisecond.
      newRecord = HabitLogRecord(
        id: HabitLogRecord.idFor(habitId, dateKey),
        habitId: habitId,
        logicalDate: dateKey,
      );
      _dayChanged(habitId, dateKey, done: true);
    }
    // Streak, week days and "done today" of this habit only, in memory:
    // they are not stored, so the habit row is not written.
    _refreshDerived(habitId);

    // Saved here first: a change that is not stored must not reach the
    // cloud (it would come back after a restart while the device lost it).
    // Only this day's row is written.
    await _persistDays([(habitId, dateKey)]);
    notifyListeners();
    if (newRecord != null) {
      unawaited(SyncPort.instance.pushHabitLog(newRecord));
    } else {
      unawaited(SyncPort.instance.deleteHabitLog(habitId, dateKey));
    }
  }

  /// Habit days from the cloud, all at once. Unchanged days are skipped;
  /// streaks are counted again only for the habits that changed, then one
  /// save and one screen update. Returns how many changed here.
  Future<int> applyRemoteLogs(Iterable<HabitLogRecord> incoming) async {
    // Days of a habit that was merged into another one go to the winner,
    // and are sent under the winner's id.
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
    // A day is done or not: a day already done here needs nothing. Every
    // day is kept, however old (the user's decision: no history is lost).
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
  }

  /// The bits of [habitId] in [year] as stored here (base64), for a merge
  /// with the cloud row.
  String yearBitsOf(String habitId, int year) => YearBits.encode(
    YearBits.fromDays(year, _doneDaysFor(habitId)),
  );

  /// Every habit and year that has a done day here.
  Set<(String, int)> get doneYears => {
    for (final e in _doneDays.entries)
      for (final day in e.value)
        if (int.tryParse(day.substring(0, 4)) case final y?) (e.key, y),
  };

  /// Applies cloud year rows (habit, year, bits) to the days here. Days in
  /// [keep] ("habitId|yyyy-MM-dd", not sent yet) stay; an aliased habit's days
  /// go to the winner. Returns how many days changed.
  Future<int> applyRemoteYears(
    Iterable<(String, int, String)> rows, {
    Set<String> keep = const {},
  }) async {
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
      // A merged-away habit's days only add to the winner.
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
  }

  /// Removes a habit log record from remote sync or cloud.
  Future<void> removeLogRecord(String habitId, String logicalDate) =>
      applyRemoteDeletes(logIds: ['${habitId}_$logicalDate']);

  /// habitId -> logical days with a done mark: the only copy of the done
  /// days in memory (the stored form is year bits, [_yearsKey]).
  Map<String, Set<String>> _doneDays = {};

  /// Many days changed at once: every derived cache goes.
  void _logsChanged() {
    _coveredCache.clear();
    _streakCache.clear();
    _logsVersion++;
  }

  /// Change counters of the done days: all habits ([_logsChanged]) and one
  /// habit ([_dayChanged]). Every change of [_doneDays] goes through one of
  /// the two.
  int _logsVersion = 0;
  final Map<String, int> _dayVersion = {};

  /// Changes whenever the done days of [habitId] may have changed: a screen
  /// can keep a drawing of them until then.
  String daysVersionOf(String habitId) =>
      '$_logsVersion.${_dayVersion[habitId] ?? 0}';

  /// One day of one habit changed: the index and the caches of that habit
  /// change, nothing is rebuilt for the other habits.
  void _dayChanged(String habitId, String day, {required bool done}) {
    final days = _doneDays[habitId] ??= <String>{};
    done ? days.add(day) : days.remove(day);
    _dayVersion[habitId] = (_dayVersion[habitId] ?? 0) + 1;
    // One day changes only its own week (or month) of covered days: the
    // whole history was counted again on every mark, ~20 ms for a weekly
    // habit with 5 years of marks (five_years_stress_test.dart).
    _patchCovered(habitId, day);
    _streakCache.removeWhere((k, _) => k.startsWith('$habitId|'));
  }

  /// Counts the covered days again only for the week or month of [day]; same
  /// result as [coveredDaysOf] / [coveredMonthDaysOf].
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
    // Entries of an older plan of this habit are stale: drop them.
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

  /// Current and best streak per habit, plan and logical day: the cards,
  /// the detail screen and statistics ask many times per frame. Dropped
  /// with the index and for the habit whose days change.
  final Map<String, int> _streakCache = {};

  /// The key of a cached streak: the habit, what the rule reads from it,
  /// and today (an undone today does not break the streak).
  String _streakKey(StoredHabit h, String kind) =>
      '${h.id}|$kind|${h.plannedDays.join()}|${h.planType}|${h.frequency}|'
      '${h.pauses.join()}|'
      '${h.createdAt.millisecondsSinceEpoch}|'
      '${LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate())}';

  /// Streak, week days and "done today" of [habitId] again from its days.
  void _refreshDerived(String habitId) {
    final i = _habitsCache.indexWhere((h) => h.id == habitId);
    if (i == -1) return;
    _habitsCache[i] = _habitsCache[i].copyWith(
      isCompletedToday: isCompletedToday(habitId),
      streakDays: calculateCurrentStreak(habitId),
      completedWeekDays: calculateCompletedWeekDays(habitId),
    );
  }

  /// Covered days per habit and plan ("id|type|per"), dropped with the
  /// log index: cards, streaks and stats ask for them many times.
  final Map<String, Set<String>> _coveredCache = {};

  /// The UTC day of a 'yyyy-MM-dd' key, or null. Digits are read directly:
  /// parseStrict took most of the streak count at start.
  static DateTime? _utcOfKey(String k) {
    if (k.length != 10) return null;
    final y = int.tryParse(k.substring(0, 4));
    if (y == null) return null;
    final n = YearBits.indexOfKey(k, y);
    return n == null ? null : DateTime.utc(y).add(Duration(days: n));
  }

  /// A calendar day in UTC: day steps without time zone lookups (a local
  /// DateTime is slow to build on Windows) and without daylight-saving
  /// gaps. Year, month, day and weekday are the same as the local day.
  static DateTime _utcDay(DateTime d) => DateTime.utc(d.year, d.month, d.day);
  static const _oneDay = Duration(days: 1);

  /// The done days of [habitId] from the index (not a copy: read only).
  Set<String> _doneDaysFor(String habitId) =>
      _doneDays[habitId] ?? const <String>{};

  Set<String> getCompletedDateKeys(String habitId) =>
      // A copy: callers may change the set they get.
      {..._doneDaysFor(habitId)};

  /// Days of [habitId] that its weekly or monthly plan already covers
  /// (see [coveredDaysOf], [coveredMonthDaysOf]). Empty for daily and
  /// 7-per-week habits.
  Set<String> getCoveredDateKeys(String habitId) => {
        ...coveredDateKeysView(habitId),
      };

  /// Days that are not misses: covered by a met plan or spent in the archive.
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

  /// [getCompletedDateKeys] without the copy, for drawing (read only).
  Set<String> completedDateKeysView(String habitId) =>
      UnmodifiableSetView(_doneDaysFor(habitId));

  /// [getCoveredDateKeys] without the copy, for drawing (read only).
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

  /// The monthly form of [coveredDaysOf]: "4 times a month" ticked on the
  /// 1st..4th covers the unticked rest of that month. A monthly habit was
  /// counted as a daily one before (44 % with the plan met).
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
      days.sort();
      final metOn = days[perMonth - 1];
      final last = DateTime.utc(month.year, month.month + 1, 0);
      for (var d = metOn.add(_oneDay); !d.isAfter(last); d = d.add(_oneDay)) {
        final key = LogicalDateHelper.formatKey(d);
        if (!doneKeys.contains(key)) covered.add(key);
      }
    });
    return covered;
  }

  /// Unticked days after the plan of [perWeek] days was met in a Monday-based
  /// week. They are not done: the streak neither breaks nor grows on them.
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
      days.sort();
      final metOn = days[perWeek - 1];
      final sunday = monday.add(const Duration(days: 6));
      for (var d = metOn.add(_oneDay); !d.isAfter(sunday); d = d.add(_oneDay)) {
        final key = LogicalDateHelper.formatKey(d);
        if (!doneKeys.contains(key)) covered.add(key);
      }
    });
    return covered;
  }

  /// Logical day the stored streak and "done today" values were made for.
  String _derivedForDay = '';

  /// Streak, week days and "done today" belong to one logical day: remakes
  /// them after 05:00. True when the day changed.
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

  // ==========================================
  // REAL STREAK CALCULATION FORMULA
  // ==========================================

  /// Longest run of done days of [habitId]. The same rule as
  /// [calculateCurrentStreak]: only the habit's active days count.
  int calculateBestStreak(String habitId) {
    final i = _habitsCache.indexWhere((h) => h.id == habitId);
    if (i == -1) return 0;
    return _streakCache[_streakKey(_habitsCache[i], 'best')] ??=
        _computeBestStreak(i);
  }

  int _computeBestStreak(int i) {
    final habitId = _habitsCache[i].id;
    // No schedule: nothing can be missed, every mark adds.
    if (!_habitsCache[i].repeatEnabled) return _doneDaysFor(habitId).length;
    // The read-only index: no copy of the set for each count.
    return bestStreakOf(
      _doneDaysFor(habitId),
      _habitsCache[i].activeDays,
      LogicalDateHelper.currentLogicalDate(),
      covered: freeDateKeys(habitId),
    );
  }

  /// Longest run in [doneKeys]. Days outside [activeDays] (1 = Mon), [covered]
  /// days and an undone today do not break it.
  static int bestStreakOf(
    Set<String> doneKeys,
    List<int> activeDays,
    DateTime today, {
    Set<String> covered = const {},
  }) {
    // Day numbers (days since 1970-01-01), not DateTime: no parse and no
    // key text per day (20 habits with 3 years of marks took over a second).
    final done = <int>{};
    for (final k in doneKeys) {
      final n = dayNumberOfKey(k);
      // A broken date (year 1) would make the loop below walk 700 000
      // days on the UI thread.
      if (n != null && n >= _year2000) done.add(n);
    }
    if (done.isEmpty) return 0;
    final skip = <int>{
      for (final k in covered) ?dayNumberOfKey(k),
    };
    final active = List<bool>.filled(8, false);
    for (final w in activeDays) {
      if (w >= 1 && w <= 7) active[w] = true;
    }
    final first = done.reduce(math.min);
    final end = dayNumber(today.year, today.month, today.day);
    var best = 0, run = 0;
    for (var n = first; n <= end; n++) {
      if (!active[weekdayOfDayNumber(n)]) continue;
      if (done.contains(n)) {
        run++;
        if (run > best) best = run;
      } else if (n != end && !skip.contains(n)) {
        run = 0;
      }
    }
    return best;
  }

  static final int _year2000 = dayNumber(2000, 1, 1);

  /// Days from 1970-01-01 to the calendar day y-m-d (proleptic Gregorian;
  /// H. Hinnant's days_from_civil). No DateTime, no time zone.
  @visibleForTesting
  static int dayNumber(int y, int m, int d) {
    final yy = m <= 2 ? y - 1 : y;
    final era = (yy >= 0 ? yy : yy - 399) ~/ 400;
    final yoe = yy - era * 400;
    final doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) ~/ 5 + d - 1;
    final doe = yoe * 365 + yoe ~/ 4 - yoe ~/ 100 + doy;
    return era * 146097 + doe - 719468;
  }

  /// 1 = Monday .. 7 = Sunday (1970-01-01 was a Thursday).
  @visibleForTesting
  static int weekdayOfDayNumber(int n) => (n + 3) % 7 + 1;

  /// The day number of a 'yyyy-MM-dd' key; null when it is not one.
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
        _computeCurrentStreak(habit);
  }

  int _computeCurrentStreak(StoredHabit habit) {
    final habitId = habit.id;

    final completedDates = _doneDaysFor(habitId);
    if (!habit.repeatEnabled) return completedDates.length;
    final done = <int>{};
    var earliest = 0x7fffffff;
    for (final k in completedDates) {
      final n = dayNumberOfKey(k);
      if (n != null && n >= _year2000) {
        done.add(n);
        if (n < earliest) earliest = n;
      }
    }
    final todayDt = LogicalDateHelper.currentLogicalDate();
    final todayNum = dayNumber(todayDt.year, todayDt.month, todayDt.day);
    // Today counts only when done: the day is not over yet.
    var cursor = done.contains(todayNum) ? todayNum : todayNum - 1;
    // Counted back to the logical day the habit was made (a habit made at
    // 02:00 belongs to the day before), plus one day for an early mark.
    final madeDt = LogicalDateHelper.getLogicalDate(habit.createdAt);
    var stop = dayNumber(madeDt.year, madeDt.month, madeDt.day) - 1;
    // Marks older than the creation day (a clock that was ahead when the
    // habit was made, a synced habit) still count.
    if (earliest < stop) stop = earliest;
    if (stop < _year2000) stop = _year2000;
    // Days the weekly plan already covers neither count nor break it.
    final covered = freeDateKeys(habitId);
    final skip = <int>{
      for (final k in covered) ?dayNumberOfKey(k),
    };
    final active = List<bool>.filled(8, false);
    for (final w in habit.activeDays) {
      if (w >= 1 && w <= 7) active[w] = true;
    }
    var streak = 0;
    while (cursor >= stop) {
      // Days the habit is not planned for (activeDays) neither count nor
      // break the streak.
      if (active[weekdayOfDayNumber(cursor)]) {
        if (done.contains(cursor)) {
          streak++;
        } else if (!skip.contains(cursor)) {
          break;
        }
      }
      cursor--;
    }

    return streak;
  }

  /// Ready-made habit packs (Habits → Add → Presets). Common habits from
  /// popular habit lists; short names, no numbers where they are not needed.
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

  /// The habits of one pack, in the current language.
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
            // No category: categories are the user's own list.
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

/// One habit of a preset pack (Ukrainian and English text).
class HabitPreset {
  final String uk;
  final String en;
  final String ukNote;
  final String enNote;
  final String color;
  final int icon;

  /// Times per week; null = every day.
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

  /// The category the habits get (Ukrainian, English).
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

  /// "Drink water, Workout, Walk, …" for the pack list.
  String get summary => habits.map((h) => tr(h.uk, h.en)).join(', ');
}
