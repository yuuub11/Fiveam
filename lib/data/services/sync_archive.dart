part of 'sync_service.dart';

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

  Future<String?> _freshR2AccessToken() async {
    final auth = _supabase?.auth;
    if (auth == null) return null;
    var session = auth.currentSession;
    if (session == null) return null;
    if (session.isExpired) {
      try {
        final res =
            await auth.refreshSession().timeout(SyncService._requestTimeout);
        session = res.session ?? auth.currentSession;
      } catch (e) {
        ErrorLog.note('SYNC R2 REFRESH', e);
        return null;
      }
    }
    final token = session?.accessToken ?? '';
    return token.isEmpty ? null : token;
  }

  Future<void> _offloadArchiveMonthsToR2(
    List<Map<String, dynamic>> months,
  ) async {
    final r2 = R2ArchiveService();
    if (!r2.isConfigured || !isConfigured) return;
    final token = await _freshR2AccessToken();
    if (token == null) return;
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

  @visibleForTesting
  Future<int> flushR2DeletesForTest(String token) async {
    await _flushR2Deletes(token);
    return _pendingR2Deletes.length;
  }

  Future<bool> pullR2Archive() async =>
      (await _pullR2ArchiveDetailed()).ok;

  Future<({int applied, bool ok})> _pullR2ArchiveDetailed() async {
    final r2 = R2ArchiveService();
    if (!isConfigured || !r2.isConfigured) {
      return (applied: 0, ok: !r2.isConfigured);
    }
    final token = await _freshR2AccessToken();
    if (token == null) return (applied: 0, ok: false);
    await _loadSyncState();
    final owner = _activePairKey;
    await _flushR2Deletes(token);
    final beforeHead = ErrorLog.entries.isEmpty ? null : ErrorLog.entries.first;
    final res = await r2.pullArchives(
      accessToken: token,
      sinceCursor: _cursors['r2_archive'],
    );
    if (owner != _activePairKey) return (applied: 0, ok: false);
    final failure = res.failure;
    if (failure != null) {
      _noteFailure(failure);
      return (applied: 0, ok: false);
    }
    final afterHead = ErrorLog.entries.isEmpty ? null : ErrorLog.entries.first;
    final hadError = afterHead != beforeHead &&
        afterHead != null &&
        (afterHead.contains('[R2 ARCHIVE:') || afterHead.contains('[NETWORK]'));
    if (hadError && res.months.isEmpty && res.cursor == null) {
      return (applied: 0, ok: false);
    }
    _lastR2PullAt = DateTime.now();
    final applied =
        res.months.isEmpty ? 0 : await _applyArchiveMonths(res.months);
    if (owner != _activePairKey) return (applied: applied, ok: false);
    if (res.cursor != null) {
      _commitCursor('r2_archive', res.cursor);
    }
    return (applied: applied, ok: true);
  }

  Future<({int applied, bool r2Ok})> _pullArchiveWithR2({
    bool pullR2 = true,
  }) async {
    if (!isConfigured) return (applied: 0, r2Ok: false);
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
    if (!pullR2) return (applied: supabaseApplied, r2Ok: false);
    final r2 = await _pullR2ArchiveDetailed();
    return (applied: supabaseApplied + r2.applied, r2Ok: r2.ok);
  }

  Future<int> pullArchive({bool pullR2 = true}) async =>
      (await _pullArchiveWithR2(pullR2: pullR2)).applied;

  @visibleForTesting
  List<TaskItem> archiveTasksForTest(List<Map<String, dynamic>> months) =>
      _archiveTasks(months);

  @visibleForTesting
  List<ScheduleSlotItem> archiveSlotsForTest(
          List<Map<String, dynamic>> months) =>
      _archiveSlots(months);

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
