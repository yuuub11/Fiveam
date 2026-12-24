part of 'sync_service.dart';

/// Habit days: sending single days, pulling and merging year rows.
extension SyncHabitDays on SyncService {
  Future<void> _loadDayOps() => _dayOpsLoad ??= () async {
    try {
      final m = jsonDecode(await RecordStore.readText(SyncService._dayOpsKey) ?? '{}');
      if (m is Map) {
        m.forEach((k, v) {
          if (v is bool) _dayOps.putIfAbsent('$k', () => v);
        });
      }
    } catch (e) {
      ErrorLog.note('SYNC DAY OPS LOAD', e);
    }
  }();

  Future<void> _saveDayOps() async {
    try {
      await RecordStore.writeText(SyncService._dayOpsKey, jsonEncode(_dayOps));
    } catch (e) {
      ErrorLog.note('SYNC DAY OPS SAVE', e);
    }
  }

  @visibleForTesting
  Map<String, bool> get dayOpsForTest => _dayOps;

  Future<void> _queueDay(String habitId, String day, bool done) async {
    await _loadDayOps();
    _dayOps['$habitId|$day'] = done;
    await _saveDayOps();
    if (isConfigured) await _flushDayOps();
  }

  /// Sends the waiting day changes, oldest first. One run at a time; a
  /// change made during the run goes with the next one.
  Future<void> _flushDayOps() {
    final running = _dayFlush;
    if (running != null) return running.then((_) => _flushDayOps());
    return _dayFlush = _flushDayOpsOnce().whenComplete(() => _dayFlush = null);
  }

  Future<void> _flushDayOpsOnce() async {
    await _loadDayOps();
    await _loadTombstones();
    final owner = _activePairKey;
    final pending = <({String key, String habitId, String day, bool done})>[];
    for (final e in _dayOps.entries.toList()) {
      final cut = e.key.lastIndexOf('|');
      if (cut <= 0) {
        _dayOps.remove(e.key);
        continue;
      }
      final habitId = e.key.substring(0, cut);
      if (_tombstones.containsKey('habit:$habitId')) {
        _dayOps.remove(e.key);
        continue;
      }
      pending.add((
        key: e.key,
        habitId: habitId,
        day: e.key.substring(cut + 1),
        done: e.value,
      ));
    }
    if (pending.isEmpty || !isConfigured || owner != _activePairKey) {
      await _saveDayOps();
      return;
    }

    for (var i = 0; i < pending.length; i += SyncService.dayOpsChunk) {
      final ok = await _sendDayOps(
        pending.sublist(
            i, math.min(i + SyncService.dayOpsChunk, pending.length)),
        owner,
      );
      if (owner != _activePairKey) return;
      if (!ok) break;
    }
    await _saveDayOps();
  }

  /// Sends one part of the waiting days. False: stop, the rest waits.
  Future<bool> _sendDayOps(
    List<({String key, String habitId, String day, bool done})> pending,
    String owner,
  ) async {
    // Try batch RPC first; fall back to single-row RPC if 404/PGRST202.
    var useFallback = false;
    try {
      final res = await _supabase!
          .rpc(
            'study_os_set_habit_days',
            params: {
              'p_ops': [
                for (final op in pending)
                  {'habit_id': op.habitId, 'day': op.day, 'done': op.done},
              ],
            },
          )
          .timeout(SyncService._requestTimeout);
      if (owner != _activePairKey) return false;
      if (res == false || res == 0) {
        unawaited(_checkQuota());
        return false;
      } else if (res is int && res == pending.length) {
        for (final op in pending) {
          if (_dayOps[op.key] == op.done) _dayOps.remove(op.key);
        }
      } else if (res is int && res > 0 && res < pending.length) {
        unawaited(_checkQuota());
        useFallback = true;
      } else {
        useFallback = true;
      }
    } on PostgrestException catch (err) {
      if (err.code == 'PGRST202' || err.code == '42883' || err.message.contains('404')) {
        useFallback = true;
      } else {
        _noteFailure(err);
        ErrorLog.note('SYNC HABIT DAYS BATCH', err);
        return false;
      }
    } catch (err) {
      _noteFailure(err);
      ErrorLog.note('SYNC HABIT DAYS BATCH', err);
      return false;
    }

    if (useFallback) {
      for (final op in pending) {
        if (!isConfigured || owner != _activePairKey) return false;
        try {
          final res = await _supabase!
              .rpc(
                'study_os_set_habit_day',
                params: {
                  'p_habit_id': op.habitId,
                  'p_day': op.day,
                  'p_done': op.done,
                },
              )
              .timeout(SyncService._requestTimeout);
          if (res == false) {
            unawaited(_checkQuota());
            return false;
          }
          if (_dayOps[op.key] == op.done) _dayOps.remove(op.key);
        } catch (err) {
          _noteFailure(err);
          ErrorLog.note('SYNC HABIT DAY', err);
          return false;
        }
      }
    }
    return true;
  }

  /// The year rows changed in the cloud since the last pull, applied here.
  /// Days with a change waiting to be sent keep the local value.
  Future<int> pullHabitYears() async {
    await _loadDayOps();
    await _loadSyncState();
    // No cursor: a full read, the first one or after a backup restore.
    final full = _cursors['year'] == null;
    return _pullKind<(String, int, String)>(
      'year',
      (m) => (
        '${m['habit_id'] ?? ''}',
        (m['year'] as num).toInt(),
        '${m['bits'] ?? ''}',
      ),
      (rows) => HabitsStorageService().applyRemoteYears([
        for (final r in rows)
          if (!_isDeleted('habit', r.$1)) r,
      ], keep: {..._dayOps.keys, if (full) ..._unmergedDays()}),
    );
  }

  /// Local days of years the cloud has not merged yet (a failed request, a
  /// quota): the pull must not take them away.
  Iterable<String> _unmergedDays() sync* {
    final habits = HabitsStorageService();
    for (final (habitId, year) in habits.doneYears) {
      final bits = habits.yearBitsOf(habitId, year);
      final data = {'habit_id': habitId, 'year': year, 'bits': bits};
      if (!_needsPush('year:${habitId}_y$year', data)) continue;
      final decoded = YearBits.decode(bits);
      if (decoded == null) continue;
      for (final day in YearBits.days(year, decoded)) {
        yield '$habitId|$day';
      }
    }
  }

  /// Sends local days the cloud rows lack; the server ORs them in. Only years
  /// that differ from the last known cloud copy.
  Future<int> _mergeHabitYears() async {
    if (!isConfigured) return 0;
    final habits = HabitsStorageService();
    final known = {for (final h in habits.allHabits) h.id};
    final owner = _activePairKey;
    final dirty = <(String, int, String, String)>[];
    for (final (habitId, year) in habits.doneYears) {
      if (!known.contains(habitId) || _isDeleted('habit', habitId)) continue;
      final bits = habits.yearBitsOf(habitId, year);
      final key = 'year:${habitId}_y$year';
      final data = {'habit_id': habitId, 'year': year, 'bits': bits};
      if (!_needsPush(key, data)) continue;
      dirty.add((habitId, year, bits, key));
    }
    if (dirty.isEmpty) return 0;

    if (!_mergeYearsBatchUnavailable && dirty.length > 1) {
      try {
        final res = await _supabase!
            .rpc(
              'study_os_merge_habit_years',
              params: {
                'p_items': [
                  for (final d in dirty)
                    {'habit_id': d.$1, 'year': d.$2, 'bits': d.$3},
                ],
              },
            )
            .timeout(SyncService._requestTimeout);
        if (owner != _activePairKey) return 0;
        if (res is List) {
          final byKey = <(String, int), String>{};
          for (final item in res) {
            if (item is Map &&
                item['habit_id'] != null &&
                item['year'] is num &&
                item['bits'] is String) {
              byKey[('${item['habit_id']}', (item['year'] as num).toInt())] =
                  item['bits'] as String;
            }
          }
          final changed = <(String, int, String)>[];
          var n = 0;
          for (final (habitId, year, bits, key) in dirty) {
            final merged = byKey[(habitId, year)];
            if (merged == null) continue;
            if (merged != bits) changed.add((habitId, year, merged));
            _noteSynced(key, {
              'habit_id': habitId,
              'year': year,
              'bits': merged,
            });
            n++;
          }
          if (changed.isNotEmpty) {
            await habits.applyRemoteYears(
              changed,
              keep: _dayOps.keys.toSet(),
            );
          }
          if (n < dirty.length) unawaited(_checkQuota());
          return n;
        }
      } on PostgrestException catch (e) {
        if (e.code == 'PGRST202' || e.code == '42883' || e.code == '404') {
          _mergeYearsBatchUnavailable = true;
        } else {
          _noteFailure(e);
          ErrorLog.note('SYNC HABIT YEARS BATCH', e);
          return 0;
        }
      } catch (e) {
        _noteFailure(e);
        ErrorLog.note('SYNC HABIT YEARS BATCH', e);
        return 0;
      }
    }

    var n = 0;
    for (final (habitId, year, bits, key) in dirty) {
      try {
        final merged = await _supabase!
            .rpc(
              'study_os_merge_habit_year',
              params: {'p_habit_id': habitId, 'p_year': year, 'p_bits': bits},
            )
            .timeout(SyncService._requestTimeout);
        if (owner != _activePairKey) return n;
        if (merged is! String) {
          unawaited(_checkQuota());
          break;
        }
        if (merged != bits) {
          await habits.applyRemoteYears([
            (habitId, year, merged),
          ], keep: _dayOps.keys.toSet());
        }
        _noteSynced(key, {
          'habit_id': habitId,
          'year': year,
          'bits': merged,
        });
        n++;
      } catch (e) {
        _noteFailure(e);
        ErrorLog.note('SYNC HABIT YEAR', e);
        return n;
      }
    }
    return n;
  }
}
