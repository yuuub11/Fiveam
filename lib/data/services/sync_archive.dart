part of 'sync_service.dart';

/// Months of past records: the Supabase archive and its R2 copy.
extension SyncArchive on SyncService {
  Future<int> _applyArchiveMonths(List<Map<String, dynamic>> months) async {
    final tasks = _archiveTasks(months, markSynced: false);
    final slots = _archiveSlots(months, markSynced: false);
    final subjects = _archiveSubjectTasks(months, markSynced: false);
    final store = TasksStorageService();
    var applied = 0;
    if (tasks.isNotEmpty) {
      applied += await store.applyRemoteTasks(tasks);
      for (final t in tasks) {
        _noteSynced('task:${t.id}', t.toMap());
      }
    }
    if (slots.isNotEmpty) {
      applied += await store.applyRemoteSlots(slots);
      for (final s in slots) {
        _noteSynced('slot:${s.id}', s.toMap());
      }
    }
    if (subjects.isNotEmpty) {
      applied += await SubjectTasksService().applyRemoteTasks(subjects);
      for (final s in subjects) {
        _noteSynced('subject:${s.id}', s.toMap());
      }
    }
    return applied;
  }

  /// Copies Supabase `study_os_archive` months to Cloudflare R2 (the Worker
  /// merges by `id`). The Supabase rows stay: clients may only read them.
  Future<void> _offloadArchiveMonthsToR2(
    List<Map<String, dynamic>> months,
  ) async {
    final r2 = R2ArchiveService();
    if (!r2.isConfigured || !isConfigured) return;
    final token = _supabase?.auth.currentSession?.accessToken ?? '';
    if (token.isEmpty) return;
    final owner = _activePairKey;
    if (owner.isEmpty) return;

    for (final m in months) {
      final kind = m['kind']?.toString() ?? '';
      final month = m['month']?.toString() ?? '';
      final rawItems = m['items'];
      if (kind.isEmpty || month.isEmpty || rawItems is! List) continue;
      final items = [
        for (final e in rawItems)
          if (e is Map && !_isDeleted(kind, '${e['id']}'))
            Map<String, dynamic>.from(e),
      ];
      if (items.isEmpty) continue;
      await r2.uploadMonth(
        accessToken: token,
        kind: kind,
        month: month,
        items: items,
      );
      if (owner != _activePairKey) return;
    }
  }

  /// Sends the queued deletes to the R2 archive. A failed part stays queued.
  Future<void> _flushR2Deletes(String token) async {
    await _loadTombstones();
    final r2 = R2ArchiveService();
    if (_pendingR2Deletes.isEmpty || !r2.isConfigured) return;
    final owner = _activePairKey;
    var changed = false;
    for (final kind in SyncService._archivedKinds) {
      final ids = [
        for (final k in _pendingR2Deletes)
          if (k.startsWith('$kind:')) k.substring(kind.length + 1),
      ];
      for (var i = 0; i < ids.length; i += R2ArchiveService.maxDeleteIds) {
        final part = ids.sublist(
            i, math.min(i + R2ArchiveService.maxDeleteIds, ids.length));
        final ok =
            await r2.removeItems(accessToken: token, kind: kind, ids: part);
        if (owner != _activePairKey) return;
        if (!ok) continue;
        _pendingR2Deletes.removeAll([for (final id in part) '$kind:$id']);
        changed = true;
      }
    }
    if (changed) await _saveTombstones();
  }

  /// Tests: one flush; returns how many deletes still wait.
  @visibleForTesting
  Future<int> flushR2DeletesForTest(String token) async {
    await _flushR2Deletes(token);
    return _pendingR2Deletes.length;
  }

  /// Pulls archived months stored in Cloudflare R2 (dual-read alongside
  /// Supabase `study_os_archive`; deduplicated by `id` in local stores).
  Future<int> pullR2Archive() async {
    final r2 = R2ArchiveService();
    if (!isConfigured || !r2.isConfigured) return 0;
    final token = _supabase?.auth.currentSession?.accessToken ?? '';
    if (token.isEmpty) return 0;
    await _loadSyncState();
    final owner = _activePairKey;
    await _flushR2Deletes(token);
    final res = await r2.pullArchives(
      accessToken: token,
      sinceCursor: _cursors['r2_archive'],
    );
    // Another account signed in meanwhile: these months are not its own.
    if (owner != _activePairKey) return 0;
    final applied =
        res.months.isEmpty ? 0 : await _applyArchiveMonths(res.months);
    if (owner != _activePairKey) return applied;
    if (res.cursor != null) {
      _commitCursor('r2_archive', res.cursor);
    }
    return applied;
  }

  /// Pulls archive rows changed since the last pull: undone past tasks and all
  /// past plan items. Marked as synced, so they do not go back to the live
  /// tables.
  Future<int> pullArchive({bool pullR2 = true}) async {
    if (!isConfigured) return 0;
    final supabaseApplied = await _pullKind<Map<String, dynamic>>(
      'archive',
      (m) => m,
      (months) async {
        final applied = await _applyArchiveMonths(months);
        await _offloadArchiveMonthsToR2(months);
        return applied;
      },
      pageSize: 4,
      trackHashes: false,
    );
    final r2Applied = pullR2 ? await pullR2Archive() : 0;
    return supabaseApplied + r2Applied;
  }

  @visibleForTesting
  List<TaskItem> archiveTasksForTest(List<Map<String, dynamic>> months) =>
      _archiveTasks(months);

  @visibleForTesting
  List<ScheduleSlotItem> archiveSlotsForTest(
          List<Map<String, dynamic>> months) =>
      _archiveSlots(months);

  /// Not-done tasks of archive months, marked as synced.
  List<TaskItem> _archiveTasks(
    List<Map<String, dynamic>> months, {
    bool markSynced = true,
  }) {
    final list = <TaskItem>[
      for (final item in _archiveItems(months, 'task'))
        if (_tryParse('archive', item, TaskItem.fromMap) case final t?
            when !t.isCompleted)
          t,
    ];
    if (markSynced) {
      for (final t in list) {
        _noteSynced('task:${t.id}', t.toMap());
      }
    }
    return list;
  }

  /// Plan items of archive months (done or not: the plan keeps its past),
  /// marked as synced.
  List<ScheduleSlotItem> _archiveSlots(
    List<Map<String, dynamic>> months, {
    bool markSynced = true,
  }) {
    final list = <ScheduleSlotItem>[
      for (final item in _archiveItems(months, 'slot'))
        ?_tryParse('archive', item, ScheduleSlotItem.fromMap),
    ];
    if (markSynced) {
      for (final s in list) {
        _noteSynced('slot:${s.id}', s.toMap());
      }
    }
    return list;
  }

  /// Subject tasks of archive months, marked as synced.
  List<SubjectTask> _archiveSubjectTasks(
    List<Map<String, dynamic>> months, {
    bool markSynced = true,
  }) {
    final list = <SubjectTask>[
      for (final item in _archiveItems(months, 'subject'))
        ?_tryParse('archive', item, SubjectTask.fromMap),
    ];
    if (markSynced) {
      for (final s in list) {
        _noteSynced('subject:${s.id}', s.toMap());
      }
    }
    return list;
  }

  /// The items of [kind] in archive months, without deleted ones.
  Iterable<Map<String, dynamic>> _archiveItems(
      List<Map<String, dynamic>> months, String kind) sync* {
    for (final m in months) {
      if (m['kind'] != kind || m['items'] is! List) continue;
      for (final e in m['items'] as List) {
        if (e is! Map) continue;
        final item = Map<String, dynamic>.from(e);
        final id = '${item['id'] ?? ''}';
        if (id.isEmpty || _isDeleted(kind, id)) continue;
        yield item;
      }
    }
  }
}
