import '../../core/utils/error_log.dart';
import '../../core/config/app_config.dart';
import '../db/record_store.dart';
import '../../core/localization/app_strings.dart';
import '../../core/utils/clock_age.dart';
import '../../core/utils/server_clock.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../domain/models/planner_entities.dart';
import 'cloud_kv_service.dart';
import 'tasks_storage_service.dart';
import 'habits_storage_service.dart';
import 'r2_archive_service.dart';
import 'subject_tasks_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/utils/pending_saves.dart';
import '../../core/utils/year_bits.dart';
import 'secure_session_storage.dart';
import 'sync_echo_guard.dart';
import 'sync_codec.dart';
import 'sync_account_switch.dart';
import 'sync_port.dart';
import 'update_service.dart';
import 'sync_failure.dart';

part 'sync_archive.dart';
part 'sync_habit_days.dart';

class SyncService implements SyncPort {
  static void register() => SyncPort.instance = _instance;

  static final SyncService _instance = SyncService._internal();
  factory SyncService() => _instance;
  SyncService._internal() {
    PendingSaves.add(_flushStateSave);
  }

  Future<void> _flushStateSave() async {
    final t = _stateSave;
    if (t == null || !t.isActive) return;
    t.cancel();
    await _saveSyncState();
  }

  static const String fallbackSupabaseUrl = AppConfig.supabaseUrl;
  static const String fallbackAnonKey = AppConfig.supabaseAnonKey;

  SupabaseClient? _supabase;
  RealtimeChannel? _subscription;
  bool _isInitialized = false;

  static final ValueNotifier<String?> lastError = ValueNotifier(null);
  String _activePairKey = '';
  int _sessionEpoch = 0;
  bool _wipePaused = false;
  bool _restorePaused = false;

  @visibleForTesting
  int get sessionEpochForTest => _sessionEpoch;

  bool get isConfigured =>
      _isInitialized &&
      _supabase != null &&
      _activePairKey.trim().isNotEmpty &&
      !UpdateService().syncBlocked.value &&
      !_wipePaused;

  static String _redactId(String id) =>
      id.length <= 4 ? '***' : '${id.substring(0, 4)}***';

  static const Duration _requestTimeout = Duration(seconds: 20);

  void _log(String message) {
    if (kDebugMode) {
      debugPrint(message);
    }
  }

  final Map<String, Future<void>> _queues = {};
  final Map<String, int> _keyMutations = {};

  Future<void> _serial(String key, Future<void> Function() op) {
    final prev = _queues[key] ?? Future<void>.value();
    final next = prev
        .then((_) => op())
        .catchError((Object e) => ErrorLog.note('SYNC QUEUE', e));
    _queues[key] = next;
    next.whenComplete(() {
      if (identical(_queues[key], next)) _queues.remove(key);
    });
    return next;
  }

  final SyncEchoGuard _echo = SyncEchoGuard();

  @visibleForTesting
  int get echoEntriesForTest => _echo.entries;

  @visibleForTesting
  void sweepEchoesForTest(DateTime now) => _echo.sweep(now, force: true);

  void _remember(String key, Map<String, dynamic> data, {String? text}) =>
      _echo.rememberPush(key, data, text: text);

  @visibleForTesting
  void rememberPushForTest(String key, Map<String, dynamic> data) =>
      _remember(key, data);

  @visibleForTesting
  bool isOwnEchoForTest(String key, Map<String, dynamic> data) =>
      _isOwnEcho(key, data);

  bool _isOwnDeleteEcho(String key) => _echo.isOwnDelete(key);

  bool _isOwnEcho(String key, Map<String, dynamic> data) =>
      _echo.isOwnPush(key, data);

  static const _deletedTable = 'study_os_deleted';
  static const _tombKey = 'sync_tombstones_v1';
  static const _pendingKey = 'sync_pending_deletes_v1';
  static const _lastUserKey = 'sync_last_user_id_v1';
  static const _lastEmailKey = 'sync_last_user_email_v1';
  static const _backupOwnerKey = 'sync_account_backup_owner_v1';

  static const _backupAtKey = 'sync_account_backup_at_v1';

  static const accountBackupKeepDays = 90;

  static Future<void> pruneAccountBackup({DateTime? now}) async {
    final p = await SharedPreferences.getInstance();
    if (!p.containsKey(_backupOwnerKey)) return;
    if (p.containsKey(AccountSwitch.pendingKey)) return;
    final t = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final at = p.getInt(_backupAtKey);
    if (at == null) {
      await p.setInt(_backupAtKey, t);
      return;
    }
    if (t - at < const Duration(days: accountBackupKeepDays).inMilliseconds) {
      return;
    }
    await RecordStore.removeTexts(
        (k) => k.startsWith('${accountSwitchBackupKey}_'));
    await p.remove(_backupOwnerKey);
    await p.remove(_backupAtKey);
  }

  static const accountSwitchBackupKey = 'sync_account_switch_backup_v1';

  static const _tombKeepDays = 400;
  final Map<String, int> _tombstones = {};
  final Set<String> _pendingDeletes = {};
  final Set<String> _pendingUndeletes = {};
  static const _undeleteKey = 'sync_pending_undeletes_v1';
  final Set<String> _pendingR2Deletes = {};
  static const _r2DeleteKey = 'sync_pending_r2_deletes_v1';
  static const _archivedKinds = {'task', 'slot', 'subject'};

  void _queueR2Delete(String kind, String id) {
    if (_archivedKinds.contains(kind) && R2ArchiveService().isConfigured) {
      _pendingR2Deletes.add('$kind:$id');
    }
  }
  Future<void>? _tombLoad;
  Future<void>? _tombSavePending;

  Future<void> _loadTombstones() => _tombLoad ??= () async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = await RecordStore.readText(_tombKey);
      if (raw != null) {
        final m = jsonDecode(raw);
        if (m is Map) {
          final cutoff = DateTime.now()
              .subtract(const Duration(days: _tombKeepDays))
              .millisecondsSinceEpoch;
          m.forEach((k, v) {
            if (v is int && v >= cutoff) _tombstones[k.toString()] = v;
          });
        }
      }
      _pendingDeletes.addAll(p.getStringList(_pendingKey) ?? const []);
      _pendingUndeletes.addAll(p.getStringList(_undeleteKey) ?? const []);
      _pendingR2Deletes.addAll(p.getStringList(_r2DeleteKey) ?? const []);
    } catch (e) {
      ErrorLog.note('SYNC TOMBSTONES LOAD', e);
    }
  }();

  Future<void> _saveTombstones({bool rethrowErrors = false}) async {
    try {
      final p = await SharedPreferences.getInstance();
      await Future.wait([
        RecordStore.writeText(_tombKey, jsonEncode(_tombstones)),
        p.setStringList(_pendingKey, _pendingDeletes.toList()),
        p.setStringList(_undeleteKey, _pendingUndeletes.toList()),
        p.setStringList(_r2DeleteKey, _pendingR2Deletes.toList()),
      ]);
    } catch (e) {
      ErrorLog.note('SYNC TOMBSTONES SAVE', e);
      RecordStore.reportSkippedSave();
      if (rethrowErrors) rethrow;
    }
  }

  @visibleForTesting
  void handleRemoteTombstoneForTest(Map<String, dynamic> newRecord) =>
      _handleRemoteTombstone(
        PostgresChangePayload(
          schema: 'public',
          table: _deletedTable,
          commitTimestamp: DateTime.now(),
          eventType: PostgresChangeEvent.insert,
          newRecord: newRecord,
          oldRecord: const {},
          errors: null,
        ),
      );

  @visibleForTesting
  void resetTombstonesForTest() {
    _tombstones.clear();
    _recreatedAt.clear();
    _pendingDeletes.clear();
    _pendingUndeletes.clear();
    _pendingR2Deletes.clear();
    _unparsedSince.clear();
    _lastR2PullAt = null;
    cloudLimit.value = null;
    _tombLoad = null;
  }

  @visibleForTesting
  bool isDeletedForTest(String kind, String id) => _isDeleted(kind, id);

  @visibleForTesting
  bool hasPendingDeleteForTest(String kind, String id) =>
      _pendingDeletes.contains('$kind:$id');

  @visibleForTesting
  Future<bool> clearIfAccountChangedForTest(String userId, [String? email]) =>
      _clearIfAccountChanged(userId, email);

  bool _isDeleted(String kind, String id) =>
      _tombstones.containsKey('$kind:$id');

  Future<void> _applyDeleteLocally(String kind, String id) async {
    _stateVersion++;
    _hashes.remove('$kind:$id');
    try {
      switch (kind) {
        case 'task':
        case 'slot':
          await TasksStorageService().applyRemoteDelete(id);
        case 'habit':
          await HabitsStorageService().applyRemoteHabitDelete(id);
        case 'subject':
          await SubjectTasksService().applyRemoteDelete(id);
        case 'log':
          final cut = id.lastIndexOf('_');
          if (cut > 0 && cut < id.length - 1) {
            await HabitsStorageService().removeLogRecord(
              id.substring(0, cut),
              id.substring(cut + 1),
            );
          }
      }
    } catch (e) {
      _log('[SYNC APPLY DELETE ERROR] $kind:$id $e');
    }
  }

  Future<int> pullTombstones() async {
    if (!isConfigured) return 0;
    await _loadTombstones();
    try {
      final owner = _activePairKey;
      final page = await _changedRows('tomb', _deletedTable, 'deleted_at');
      if (owner != _activePairKey) return 0;
      final byKind = <String, List<String>>{};
      final addedKeys = <String>{};
      for (final r in page.rows) {
        final kind = r['kind']?.toString() ?? '';
        final id = r['id']?.toString() ?? '';
        if (kind.isEmpty || id.isEmpty) continue;
        final at = DateTime.tryParse(r['deleted_at']?.toString() ?? '');
        final key = '$kind:$id';
        if (_pendingUndeletes.contains(key)) continue;
        _stateVersion++;
        _hashes.remove(key);
        if (_tombstones.containsKey(key)) continue;
        _tombstones[key] = (at ?? ServerClock.now()).millisecondsSinceEpoch;
        (byKind[kind] ??= []).add(id);
        addedKeys.add(key);
      }
      try {
        await _applyDeletesLocally(byKind);
      } catch (_) {
        _tombstones.removeWhere((k, _) => addedKeys.contains(k));
        rethrow;
      }
      final n = byKind.values.fold<int>(0, (a, l) => a + l.length);
      if (n > 0) {
        try {
          await _saveTombstones(rethrowErrors: true);
        } catch (_) {
          _tombstones.removeWhere((k, _) => addedKeys.contains(k));
          rethrow;
        }
      }
      _commitCursor('tomb', page.cursor);
      return n;
    } catch (e) {
      _noteFailure(e);
      ErrorLog.note('SYNC PULL TOMBSTONES', e);
      return 0;
    }
  }

  Future<void> _applyDeletesLocally(Map<String, List<String>> byKind) async {
    final plan = [...?byKind['task'], ...?byKind['slot']];
    final habits = byKind['habit'] ?? const <String>[];
    final logs = byKind['log'] ?? const <String>[];
    final subjects = byKind['subject'] ?? const <String>[];
    await Future.wait([
      if (plan.isNotEmpty) TasksStorageService().applyRemoteDeletes(plan),
      if (habits.isNotEmpty || logs.isNotEmpty)
        HabitsStorageService().applyRemoteDeletes(
          habitIds: habits,
          logIds: logs,
        ),
      if (subjects.isNotEmpty)
        SubjectTasksService().applyRemoteDeletes(subjects),
    ]);
  }

  final Map<String, DateTime> _recreatedAt = {};

  void _noteRecreated(String key) {
    final now = ServerClock.now();
    _recreatedAt.removeWhere((_, t) => now.difference(t).inHours >= 24);
    _recreatedAt[key] = now;
  }

  void _handleRemoteTombstone(PostgresChangePayload payload) {
    final r = payload.newRecord;
    if (r.isEmpty) {
      final old = payload.oldRecord;
      final owner = old['sync_user_id'];
      if (owner != null && owner != _activePairKey) return;
      final kind = old['kind']?.toString() ?? '';
      final id = old['id']?.toString() ?? '';
      if (kind.isEmpty || id.isEmpty) return;
      if (_tombstones.remove('$kind:$id') != null) unawaited(_saveTombstones());
      return;
    }
    if (r['sync_user_id'] != _activePairKey) return;
    final kind = r['kind']?.toString() ?? '';
    final id = r['id']?.toString() ?? '';
    if (kind.isEmpty || id.isEmpty) return;
    if (_isOwnDeleteEcho('$kind:$id')) return;
    final again = _recreatedAt['$kind:$id'];
    final markedAt = DateTime.tryParse(r['deleted_at']?.toString() ?? '');
    if (again != null && markedAt != null && markedAt.isBefore(again)) return;
    _tombstones['$kind:$id'] = ServerClock.now().millisecondsSinceEpoch;
    unawaited(_saveTombstones());
    unawaited(_applyDeleteLocally(kind, id));
  }

  static String accountBackupKey(String userId) =>
      '${accountSwitchBackupKey}_$userId';

  Future<bool> _clearIfAccountChanged(String userId, [String? email]) async {
    final p = await SharedPreferences.getInstance();
    final last = p.getString(_lastUserKey) ?? '';
    final lastEmail = (p.getString(_lastEmailKey) ?? '').trim().toLowerCase();
    final nextEmail = (email ?? '').trim().toLowerCase();
    final accountChanged =
        (last.isNotEmpty && last != userId) ||
        (last.isEmpty &&
            lastEmail.isNotEmpty &&
            nextEmail.isNotEmpty &&
            lastEmail != nextEmail);
    if (accountChanged) {
      _sessionEpoch++;
      final backupId = last.isNotEmpty ? last : lastEmail;
      _log('[SYNC] Account changed: clearing local data of the previous one');
      if (!await AccountSwitch.backupAndClearLocal(
        p,
        accountBackupKey(backupId),
        _log,
      )) {
        return false;
      }
      await p.setString(_backupOwnerKey, '$backupId|$lastEmail');
      await p.setInt(_backupAtKey, DateTime.now().millisecondsSinceEpoch);
      _tombstones.clear();
      _recreatedAt.clear();
      _pendingDeletes.clear();
      _pendingUndeletes.clear();
      _pendingR2Deletes.clear();
      _echo.clear();
      _tooLarge.clear();
      tooLarge.value = 0;
      _keyMutations.clear();
      await _loadDayOps();
      _dayOps.clear();
      await _saveDayOps();
      await _loadSyncState();
      _stateVersion++;
      _cursors.clear();
      _stateVersion++;
      _hashes.clear();
      _unparsedSince.clear();
      _lastR2PullAt = null;
      cloudLimit.value = null;
      await _saveUnparsed();
      await _saveSyncState();
      await _saveTombstones();
      CloudKvService.deepWorkChanged.value++;
    }
    await p.setString(_lastUserKey, userId);
    if (nextEmail.isNotEmpty) await p.setString(_lastEmailKey, nextEmail);
    await p.remove(AccountSwitch.pendingKey);
    return true;
  }

  Future<void> forgetDeletedAccount({bool dropCopy = false}) async {
    _sessionEpoch++;
    _wipePaused = false;
    final p = await SharedPreferences.getInstance();
    final last = p.getString(_lastUserKey) ?? '';
    final owner = (p.getString(_backupOwnerKey) ?? '').split('|');
    final email = (p.getString(_lastEmailKey) ?? '').trim().toLowerCase();
    final sameEmail = owner.length == 2 && email.isNotEmpty && owner[1] == email;
    if (dropCopy && last.isNotEmpty) {
      await RecordStore.writeText(accountBackupKey(last), null);
      if (sameEmail) {
        await RecordStore.writeText(accountBackupKey(owner[0]), null);
      }
      if (sameEmail || owner[0] == last) await p.remove(_backupOwnerKey);
    }
    await p.remove(_lastUserKey);
    if (email.isNotEmpty) {
      await p.setString(_lastEmailKey, email);
    } else {
      await p.remove(_lastEmailKey);
    }
    await p.remove(AccountSwitch.pendingKey);
    await _loadTombstones();
    await _loadDayOps();
    await _loadSyncState();
    _tombstones.clear();
    _recreatedAt.clear();
    _pendingDeletes.clear();
    _pendingUndeletes.clear();
    _pendingR2Deletes.clear();
    _echo.clear();
    _tooLarge.clear();
    tooLarge.value = 0;
    _keyMutations.clear();
    _dayOps.clear();
    _cursors.clear();
    _hashes.clear();
    _unparsedSince.clear();
    _lastR2PullAt = null;
    cloudLimit.value = null;
    _stateVersion++;
    await _saveUnparsed();
    await _saveDayOps();
    await _saveSyncState();
    await _saveTombstones();
    await CloudKvService.forgetSyncMarks(p);
  }

  @override
  Future<bool Function(String id, Map<String, dynamic> data)> unsentTest(
    String kind,
  ) async {
    final p = await SharedPreferences.getInstance();
    if ((p.getString(_lastUserKey) ?? '').isEmpty) return (_, _) => false;
    await _loadSyncState();
    return (id, data) => _hashes['$kind:$id'] != _hashOf(data);
  }

  @override
  Future<bool Function(String id)> deletedTest(String kind) async {
    await _loadTombstones();
    return (id) => _isDeleted(kind, id);
  }

  @override
  final ValueNotifier<String?> cloudLimit = ValueNotifier(null);

  Future<void> _checkQuota() async {
    if (!isConfigured || _activePairKey.isEmpty) return;
    try {
      final r = await _supabase!
          .rpc('study_os_quota_status')
          .timeout(_requestTimeout);
      cloudLimit.value = quotaReason(
        r is Map ? Map<String, dynamic>.from(r) : null,
      );
    } catch (e) {
      ErrorLog.note('SYNC QUOTA', e);
    }
  }

  @visibleForTesting
  static String? quotaReason(Map<String, dynamic>? s) =>
      SyncCodec.quotaReason(s);

  Future<String?> accountBackupOf(String userId) =>
      RecordStore.readText(accountBackupKey(userId));

  Future<String?> ownBackupId() async {
    final p = await SharedPreferences.getInstance();
    final user = p.getString(_lastUserKey) ?? '';
    if (user.isEmpty) return null;
    final owner = (p.getString(_backupOwnerKey) ?? '').split('|');
    final email = p.getString(_lastEmailKey) ?? '';
    final id = owner.length == 2 && email.isNotEmpty && owner[1] == email
        ? owner[0]
        : user;
    return await accountBackupOf(id) == null ? null : id;
  }

  Future<int?> mergeOwnBackup() async {
    final id = await ownBackupId();
    final json = id == null ? null : await accountBackupOf(id);
    if (json == null) return null;
    await _loadTombstones();
    try {
      final n = await AccountSwitch.mergeBackup(json, _isDeleted);
      await RecordStore.writeText(accountBackupKey(id!), null);
      if (isConfigured) unawaited(syncAll());
      return n;
    } catch (e, st) {
      ErrorLog.record(e, st);
      return null;
    }
  }

  final List<DateTime> _syncHistory = [];

  int checkSyncRateLimitSeconds() {
    final now = DateTime.now();
    _syncHistory.removeWhere((t) {
      final age = now.difference(t);
      return age.isNegative || age.inSeconds >= 60;
    });
    if (_syncHistory.length >= 2) {
      final oldestInWindow = _syncHistory.first;
      final remaining = 60 - now.difference(oldestInWindow).inSeconds;
      return remaining > 0 ? remaining : 1;
    }
    return 0;
  }

  void recordSyncAttempt() {
    final now = DateTime.now();
    _syncHistory.removeWhere((t) {
      final age = now.difference(t);
      return age.isNegative || age.inSeconds >= 60;
    });
    _syncHistory.add(now);
  }

  Future<String?> checkConnection() async {
    if (_supabase == null) {
      lastError.value = tr(
        'Синхронізацію не налаштовано',
        'Sync is not set up',
      );
      return lastError.value;
    }
    try {
      final session = _supabase!.auth.currentSession;
      if (session != null && session.isExpired) {
        await _supabase!.auth.refreshSession().timeout(
          const Duration(seconds: 8),
        );
      }
      await _supabase!
          .from('study_os_tasks')
          .select('id')
          .limit(1)
          .timeout(const Duration(seconds: 8));
      lastError.value = null;
      return null;
    } catch (e) {
      ErrorLog.note('SYNC CHECK', e);
      lastError.value = SyncFailure.of(e).text;
    }
    return lastError.value;
  }

  StreamSubscription<AuthState>? _authSub;

  void _listenToAuth() {
    if (_authSub != null || _supabase == null) return;
    _authSub = _supabase!.auth.onAuthStateChange.listen((state) async {
      if (state.event == AuthChangeEvent.signedIn) {
        final id = state.session?.user.id ?? '';
        if (id.isEmpty || (id == _activePairKey && _isInitialized)) return;
        if (await initialize(pull: false)) unawaited(syncAll());
      } else if (state.event == AuthChangeEvent.signedOut) {
        _sessionEpoch++;
        _wipePaused = false;
        _retryTimer?.cancel();
        _retryTimer = null;
        _incomingFlush?.cancel();
        _incomingFlush = null;
        _incoming.clear();
        unawaited(CloudKvService().stop());
        unawaited(_subscription?.unsubscribe());
        _subscription = null;
        _activePairKey = '';
        _isInitialized = false;
        lastError.value = null;
      }
    }, onError: (Object e) {
      ErrorLog.note('SYNC AUTH', e);
      lastError.value = tr('Помилка авторизації', 'Auth error');
    });
  }

  Future<bool> initialize({
    String? supabaseUrl,
    String? anonKey,
    bool pull = true,
  }) {
    final running = _initRun;
    if (running != null) return running;
    final run = _initializeOnce(
      supabaseUrl: supabaseUrl,
      anonKey: anonKey,
      pull: pull,
    );
    _initRun = run;
    return run.whenComplete(() {
      if (identical(_initRun, run)) _initRun = null;
    });
  }

  Future<bool>? _initRun;

  static Future<void> initSupabaseClient(String url, String key) =>
      Supabase.initialize(
        url: url,
        publishableKey: key,
        realtimeClientOptions: const RealtimeClientOptions(eventsPerSecond: 10),
        authOptions: kIsWeb
            ? const FlutterAuthClientOptions()
            : FlutterAuthClientOptions(
                localStorage: SecureSessionStorage(
                  SecureSessionStorage.keyFor(url),
                ),
              ),
      );

  Future<bool> _initializeOnce({
    String? supabaseUrl,
    String? anonKey,
    required bool pull,
  }) async {
    final effectiveUrl = supabaseUrl?.trim().isNotEmpty == true
        ? supabaseUrl!.trim()
        : fallbackSupabaseUrl;
    final effectiveKey = anonKey?.trim().isNotEmpty == true
        ? anonKey!.trim()
        : fallbackAnonKey;

    try {
      try {
        _supabase = Supabase.instance.client;
      } catch (_) {
        await initSupabaseClient(effectiveUrl, effectiveKey);
        _supabase = Supabase.instance.client;
      }
      _listenToAuth();
      _life ??= AppLifecycleListener(
        onHide: _pauseLive,
        onShow: _resumeLive,
        onResume: () {
          if (isConfigured) {
            unawaited(autoSync());
          } else {
            _retryStart();
          }
        },
      );
      _activePairKey = _supabase!.auth.currentUser?.id ?? '';
      if (_activePairKey.isNotEmpty) {
        await _loadTombstones();
        if (!await _clearIfAccountChanged(
            _activePairKey, _supabase!.auth.currentUser?.email)) {
          _isInitialized = false;
          return false;
        }
        if (await checkConnection() != null) {
          _isInitialized = false;
          _scheduleRetry();
          return false;
        }
        _retryTimer?.cancel();
        _retryCount = 0;
        _isInitialized = true;
        _log('[SYNC] Supabase initialized (${_redactId(_activePairKey)})');
        subscribeToRemoteChanges();
        await _flushPendingDeletes();
        if (pull) unawaited(autoSync());
        unawaited(CloudKvService().start());
        return true;
      } else {
        _isInitialized = false;
        _log('[SYNC] Supabase client ready, waiting for Google sign-in');
        return false;
      }
    } catch (e) {
      ErrorLog.note('SYNC: Initialization failed', e);
      _isInitialized = false;
      try {
        if (_supabase?.auth.currentUser != null) _scheduleRetry();
      } catch (e, st) {
        ErrorLog.record(e, st);
      }
      return false;
    }
  }

  static final RegExp _channelCleanRe = RegExp(r'[^a-zA-Z0-9_]');
  DateTime? _lastR2PullAt;
  static const Duration _r2PullInterval = Duration(minutes: 15);

  void subscribeToRemoteChanges() {
    if (!isConfigured) return;
    try {
      _subscription?.unsubscribe();
      final channelName =
          'public:study_os_sync_${_activePairKey.replaceAll(_channelCleanRe, '_')}';

      final userFilter = PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'sync_user_id',
        value: _activePairKey,
      );

      var channel = _supabase!.channel(channelName);
      for (final kind in ['task', 'slot', 'habit', 'log', 'subject', 'year']) {
        channel = channel
            .onPostgresChanges(
              event: PostgresChangeEvent.insert,
              schema: 'public',
              table: _tables[kind]!,
              filter: userFilter,
              callback: (p) => _onRemoteRow(kind, p),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.update,
              schema: 'public',
              table: _tables[kind]!,
              filter: userFilter,
              callback: (p) => _onRemoteRow(kind, p),
            );
      }
      _subscription = channel
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: _deletedTable,
            filter: userFilter,
            callback: _handleRemoteTombstone,
          )
          .subscribe((status, _) {
            if (status == RealtimeSubscribeStatus.subscribed && isConfigured) {
              unawaited(autoSync());
            }
          });
      _log('[SYNC] Subscribed to realtime channel');
    } catch (e) {
      ErrorLog.note('SYNC REALTIME', e);
    }
  }

  static const _batchWindow = Duration(milliseconds: 200);
  final Map<String, Map<String, Map<String, dynamic>>> _incoming = {};
  Timer? _incomingFlush;

  @visibleForTesting
  void onRemoteRowForTest(String kind, Map<String, dynamic> record) =>
      _onRemoteRecord(kind, record);

  @visibleForTesting
  Future<void> flushRemoteRowsForTest() => _flushIncoming();

  void _onRemoteRow(String kind, PostgresChangePayload payload) =>
      _onRemoteRecord(kind, payload.newRecord);

  void _onRemoteRecord(String kind, Map<String, dynamic> record) {
    try {
      if (record.isEmpty) return;
      if (record['sync_user_id'] != _activePairKey) return;
      final id = '${record['id'] ?? ''}';
      if (id.isEmpty || record['data'] == null) return;
      final data = _dataOf(record['data']);
      if (_isOwnEcho('$kind:$id', data)) return;
      if (_isDeleted(kind, id)) return;
      (_incoming[kind] ??= {})[id] = data;
      _incomingFlush ??= Timer(_batchWindow, () {
        unawaited(_flushIncoming());
      });
    } catch (e) {
      ErrorLog.note('SYNC REMOTE $kind', e);
    }
  }

  Future<void> _flushIncoming() async {
    _incomingFlush?.cancel();
    _incomingFlush = null;
    final batch = Map.of(_incoming);
    _incoming.clear();
    final owner = _activePairKey;
    for (final kind in ['task', 'slot', 'habit', 'subject', 'year', 'log']) {
      final rows = batch[kind];
      if (rows == null) continue;
      rows.removeWhere((id, _) => _isDeleted(kind, id));
      if (rows.isEmpty) continue;
      if (owner != _activePairKey) return;
      try {
        await _applyBatch(kind, rows.values.toList());
        if (owner != _activePairKey) return;
        for (final e in rows.entries) {
          _noteSynced('$kind:${e.key}', e.value);
        }
      } catch (e) {
        ErrorLog.note('SYNC APPLY $kind', e);
      }
    }
    _saveSyncStateSoon();
  }

  Future<int> _applyBatch(String kind, List<Map<String, dynamic>> rows) {
    List<T> parse<T extends Object>(T Function(Map<String, dynamic>) f) => [
      for (final r in rows) ?_tryParse(kind, r, f),
    ];
    switch (kind) {
      case 'task':
        return TasksStorageService().applyRemoteTasks(parse(TaskItem.fromMap));
      case 'slot':
        return TasksStorageService().applyRemoteSlots(
          parse(ScheduleSlotItem.fromMap),
        );
      case 'habit':
        return HabitsStorageService().applyRemoteHabits(
          parse(StoredHabit.fromMap),
        );
      case 'subject':
        return SubjectTasksService().applyRemoteTasks(
          parse(SubjectTask.fromMap),
        );
      case 'log':
        return HabitsStorageService().applyRemoteLogs(
          parse(HabitLogRecord.fromMap),
        );
      case 'year':
        return HabitsStorageService().applyRemoteYears([
          for (final y in parse(_yearOf))
            if (!_isDeleted('habit', y.$1)) y,
        ], keep: _dayOps.keys.toSet());
    }
    return Future.value(0);
  }

  T? _tryParse<T extends Object>(
    String kind,
    Map<String, dynamic> row,
    T Function(Map<String, dynamic>) f,
  ) {
    try {
      return f(row);
    } catch (e) {
      ErrorLog.note('SYNC $kind BAD ROW', e);
      return null;
    }
  }

  static (String, int, String) _yearOf(Map<String, dynamic> m) =>
      SyncCodec.yearOf(m);

  static Map<String, dynamic> _dataOf(Object? raw) => SyncCodec.dataOf(raw);

  static const _tables = {
    'task': 'study_os_tasks',
    'slot': 'study_os_slots',
    'habit': 'study_os_habits',
    'log': 'study_os_habit_logs',
    'subject': 'study_os_subject_tasks',
    'year': 'study_os_habit_years',
    'archive': 'study_os_archive',
  };

  Future<void> _push(String kind, String id, Map<String, dynamic> data) async {
    final key = '$kind:$id';
    _keyMutations[key] = (_keyMutations[key] ?? 0) + 1;
    await _loadTombstones();
    final hadMarker = _tombstones.remove(key) != null;
    if (hadMarker) {
      _noteRecreated(key);
      final wasOnlyLocal = _pendingDeletes.remove(key);
      _pendingR2Deletes.remove(key);
      if (!wasOnlyLocal) _pendingUndeletes.add(key);
      await _saveTombstones();
    }
    if (!isConfigured) return;
    final encoded = SyncCodec.canonicalText(data);
    final hash = SyncCodec.hashOfText(encoded);
    _remember(key, data, text: encoded);
    final clearMarker = hadMarker || _pendingUndeletes.contains(key);
    final owner = _activePairKey;
    return _serial(key, () async {
      if (owner != _activePairKey) return;
      try {
        if (clearMarker) {
          await _supabase!
              .from(_deletedTable)
              .delete()
              .match({'sync_user_id': _activePairKey, 'kind': kind, 'id': id})
              .timeout(_requestTimeout);
          if (owner != _activePairKey) return;
          if (_pendingUndeletes.remove(key)) await _saveTombstones();
        }
        final fits = fitsServerLimit(kind, encoded);
        _noteSize(key, fits: fits);
        if (!fits) {
          _log('[SYNC $kind] $id is too large for the cloud, kept local only');
          return;
        }
        if (cloudLimit.value != null) return;
        final sentAt = DateTime.now();
        final row = await _supabase!
            .from(_tables[kind]!)
            .upsert({'id': id, 'sync_user_id': _activePairKey, 'data': data})
            .select('updated_at')
            .maybeSingle()
            .timeout(_requestTimeout);
        if (owner != _activePairKey) return;
        if (row == null) {
          _log('[SYNC PUSH $kind] $id skipped by the server quota');
          unawaited(_checkQuota());
          return;
        }
        _observeServerTime(row['updated_at'], sentAt);
        _noteSynced(key, data, hash: hash);
        _saveSyncStateSoon();
        _log('[SYNC PUSH $kind] $id');
      } on PostgrestException catch (e) {
        if (e.code == 'PGRST116' ||
            (e.code == '406' && e.message.contains('PGRST116'))) {
          _log('[SYNC PUSH $kind] $id skipped by the server quota');
          unawaited(_checkQuota());
          return;
        }
        _noteFailure(e);
        ErrorLog.note('SYNC PUSH $kind', e);
      } catch (e) {
        _noteFailure(e);
        ErrorLog.note('SYNC PUSH $kind', e);
      }
    });
  }

  void _observeServerTime(Object? updatedAt, DateTime sentAt) {
    final server = DateTime.tryParse('${updatedAt ?? ''}');
    if (server == null) return;
    unawaited(
      ServerClock.observe(
        serverTime: server,
        sentAt: sentAt,
        receivedAt: DateTime.now(),
      ),
    );
  }

  @visibleForTesting
  Future<void> drainPendingWritesForTest() async {
    while (_dayOpsPending != null || _tombSavePending != null) {
      await _dayOpsPending;
      await _tombSavePending;
    }
  }

  Future<void> _delete(String kind, String id) {
    final prev = _tombSavePending;
    Future<void> run() async {
      if (prev != null) await prev;
      final key = '$kind:$id';
      _keyMutations[key] = (_keyMutations[key] ?? 0) + 1;
      await _loadTombstones();
      _echo.rememberDelete(key);
      _noteSize(key, fits: true);
      _tombstones[key] = ServerClock.now().millisecondsSinceEpoch;
      _pendingUndeletes.remove(key);
      _pendingDeletes.add(key);
      _incoming[kind]?.remove(id);
      _queueR2Delete(kind, id);
      await _saveTombstones();
    }
    late final Future<void> f;
    f = run().whenComplete(() {
      if (identical(_tombSavePending, f)) _tombSavePending = null;
    });
    _tombSavePending = f;
    return f.then((_) async {
      if (!isConfigured) return;
      final owner = _activePairKey;
      await _serial('$kind:$id', () => _uploadDelete(kind, id, owner));
    });
  }

  Future<void> _deleteMany(String kind, Iterable<String> ids) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return;
    if (list.length == 1) return _delete(kind, list.single);
    for (final id in list) {
      final key = '$kind:$id';
      _keyMutations[key] = (_keyMutations[key] ?? 0) + 1;
    }
    await _loadTombstones();
    final now = ServerClock.now().millisecondsSinceEpoch;
    for (final id in list) {
      final key = '$kind:$id';
      _echo.rememberDelete(key);
      _noteSize(key, fits: true);
      _tombstones[key] = now;
      _pendingUndeletes.remove(key);
      _pendingDeletes.add(key);
      _queueR2Delete(kind, id);
    }
    await _saveTombstones();
    if (!isConfigured) return;
    return _uploadDeletes(kind, list, _activePairKey);
  }

  static const _deleteChunk = 100;

  Future<void> _uploadDeletes(String kind, List<String> ids, String owner) {
    final keys = [for (final id in ids) '$kind:$id'];
    final before = [
      for (final k in keys)
        if (_queues[k] != null) _queues[k]!,
    ];
    final batch = Future.wait(before)
        .then((_) => _uploadDeleteChunks(kind, ids, owner))
        .catchError((Object e, StackTrace st) =>
            ErrorLog.note('CLOUD DELETE', e, st));
    for (final k in keys) {
      _queues[k] = batch;
    }
    batch.whenComplete(() {
      for (final k in keys) {
        if (identical(_queues[k], batch)) _queues.remove(k);
      }
    });
    return batch;
  }

  Future<void> _uploadDeleteChunks(
      String kind, List<String> ids, String owner) async {
    var sent = false;
    for (var i = 0; i < ids.length; i += _deleteChunk) {
      if (!isConfigured || owner != _activePairKey) break;
      final chunk = ids.sublist(i, math.min(i + _deleteChunk, ids.length));
      try {
        await Future.wait([
          _supabase!
              .from(_deletedTable)
              .upsert([
                for (final id in chunk)
                  {'sync_user_id': owner, 'kind': kind, 'id': id},
              ])
              .timeout(_requestTimeout),
          _supabase!
              .from(_tables[kind]!)
              .delete()
              .eq('sync_user_id', owner)
              .inFilter('id', chunk)
              .timeout(_requestTimeout),
        ]);
        if (owner != _activePairKey) return;
        for (final id in chunk) {
          final key = '$kind:$id';
          _pendingDeletes.remove(key);
          _hashes.remove(key);
        }
        _stateVersion++;
        sent = true;
      } catch (e) {
        _noteFailure(e);
        _log('[SYNC DELETE $kind x${chunk.length} ERROR] $e');
      }
    }
    if (sent && owner == _activePairKey) await _saveTombstones();
  }

  Future<void> _uploadDelete(String kind, String id, String owner) async {
    if (!isConfigured || owner != _activePairKey) return;
    final key = '$kind:$id';
    try {
      await Future.wait([
        _supabase!
            .from(_deletedTable)
            .upsert({'sync_user_id': owner, 'kind': kind, 'id': id})
            .timeout(_requestTimeout),
        _supabase!
            .from(_tables[kind]!)
            .delete()
            .match({'id': id, 'sync_user_id': owner})
            .timeout(_requestTimeout),
      ]);
      if (owner != _activePairKey) return;
      _pendingDeletes.remove(key);
      _stateVersion++;
      _hashes.remove(key);
      await _saveTombstones();
    } catch (e) {
      _noteFailure(e);
      ErrorLog.note('SYNC DELETE $kind', e);
    }
  }

  Future<void> _flushPendingDeletes() async {
    await _loadTombstones();
    final owner = _activePairKey;
    final ops = <Future<void>>[];
    for (final key in _pendingUndeletes.toList()) {
      final cut = key.indexOf(':');
      if (cut <= 0) continue;
      final kind = key.substring(0, cut), id = key.substring(cut + 1);
      ops.add(
        _serial(key, () async {
          if (!isConfigured || owner != _activePairKey) return;
          try {
            await _supabase!
                .from(_deletedTable)
                .delete()
                .match({'sync_user_id': owner, 'kind': kind, 'id': id})
                .timeout(_requestTimeout);
            if (owner != _activePairKey) return;
            _pendingUndeletes.remove(key);
            await _saveTombstones();
          } catch (e) {
            _noteFailure(e);
            ErrorLog.note('SYNC UNDELETE', e);
          }
        }),
      );
    }
    final byKind = <String, List<String>>{};
    for (final key in _pendingDeletes.toList()) {
      final cut = key.indexOf(':');
      if (cut <= 0) continue;
      final kind = key.substring(0, cut);
      if (!_tables.containsKey(kind)) {
        _pendingDeletes.remove(key);
        continue;
      }
      (byKind[kind] ??= []).add(key.substring(cut + 1));
    }
    for (final e in byKind.entries) {
      ops.add(e.value.length == 1
          ? _serial('${e.key}:${e.value.single}',
              () => _uploadDelete(e.key, e.value.single, owner))
          : _uploadDeletes(e.key, e.value, owner));
    }
    await Future.wait(ops);
  }

  @override
  Future<void> pushTask(TaskItem task) => _push('task', task.id, task.toMap());

  @override
  Future<void> deleteTask(String taskId) => _delete('task', taskId);

  @override
  Future<void> deleteTasks(Iterable<String> taskIds) =>
      _deleteMany('task', taskIds);

  @override
  Future<void> pushSlot(ScheduleSlotItem slot) =>
      _push('slot', slot.id, slot.toMap());

  @override
  Future<void> pushSlots(List<ScheduleSlotItem> slots) =>
      _pushMany('slot', [for (final s in slots) (s.id, s.toMap())]);

  @override
  Future<void> pushTasks(List<TaskItem> tasks) =>
      _pushMany('task', [for (final t in tasks) (t.id, t.toMap())]);

  @override
  Future<void> pushSubjectTasks(List<SubjectTask> tasks) =>
      _pushMany('subject', [for (final t in tasks) (t.id, t.toMap())]);

  Future<void> _pushMany(
    String kind,
    List<(String, Map<String, dynamic>)> items,
  ) async {
    if (items.isEmpty) return;
    if (items.length == 1) {
      return _push(kind, items.single.$1, items.single.$2);
    }
    await _loadTombstones();
    final batch = <(String, Map<String, dynamic>)>[];
    final withMarker = <Future<void>>[];
    for (final (id, data) in items) {
      if (_isDeleted(kind, id) || _pendingUndeletes.contains('$kind:$id')) {
        withMarker.add(
          _push(kind, id, data).catchError((Object e) {
            ErrorLog.note('SYNC PUSH $kind', e);
          }),
        );
      } else {
        batch.add((id, data));
      }
    }
    if (batch.isNotEmpty && isConfigured) {
      await _loadSyncState();
      final n = await _pushChanged(kind, batch);
      if (n > 0) _saveSyncStateSoon();
    }
    await Future.wait(withMarker);
  }

  @override
  Future<void> deleteSlot(String slotId) => _delete('slot', slotId);

  @override
  Future<void> pushHabit(StoredHabit habit) =>
      _push('habit', habit.id, habit.toMap());

  @override
  Future<void> deleteHabit(String habitId) => _delete('habit', habitId);

  @override
  Future<void> pushHabitLog(HabitLogRecord record) =>
      _queueDay(record.habitId, record.logicalDate, true);

  @override
  Future<void> pushHabitYears() async {
    await _loadSyncState();
    await _mergeHabitYears();
  }

  @override
  Future<void> deleteHabitLog(String habitId, String logicalDate) =>
      _queueDay(habitId, logicalDate, false);

  static const _dayOpsKey = 'sync_habit_day_ops_v1';

  static const dayOpsChunk = 500;
  static const yearsChunk = 500;

  final Map<String, bool> _dayOps = {};
  Future<void>? _dayOpsLoad;
  Future<void>? _dayOpsPending;

  Future<void>? _dayFlush;

  bool _mergeYearsBatchUnavailable = false;

  @override
  Future<void> pushSubjectTask(SubjectTask task) =>
      _push('subject', task.id, task.toMap());

  @override
  Future<void> deleteSubjectTask(String id) => _delete('subject', id);

  static const _cursorKey = 'sync_pull_cursor_v1';
  static const _hashKey = 'sync_hashes_v1';

  final Map<String, String> _cursors = {};
  final Map<String, int> _hashes = {};
  Future<void>? _stateLoad;
  Timer? _stateSave;

  Future<void> _loadSyncState() => _stateLoad ??= () async {
    try {
      final c = jsonDecode(await RecordStore.readText(_cursorKey) ?? '{}');
      if (c is Map) c.forEach((k, v) => _cursors['$k'] = '$v');
      final h = jsonDecode(await RecordStore.readText(_hashKey) ?? '{}');
      if (h is Map) {
        h.forEach((k, v) {
          if (v is int) _hashes['$k'] = v;
        });
      }
    } catch (e) {
      ErrorLog.note('SYNC STATE LOAD', e);
    }
    await _loadUnparsed();
  }();

  int _stateVersion = 0;
  int _savedStateVersion = 0;
  Future<void> _stateSaveQueue = Future<void>.value();

  Future<void> _saveSyncState() {
    _stateSave?.cancel();
    final run = _stateSaveQueue.then((_) async {
      final version = _stateVersion;
      if (version == _savedStateVersion) return;
      try {
        await Future.wait([
          RecordStore.writeText(_cursorKey, jsonEncode(_cursors)),
          RecordStore.writeText(_hashKey, jsonEncode(_hashes)),
        ]);
        _savedStateVersion = version;
      } catch (e) {
        ErrorLog.note('SYNC STATE SAVE', e);
      }
    });
    _stateSaveQueue = run;
    return run;
  }

  void _saveSyncStateSoon() {
    _stateSave?.cancel();
    _stateSave = Timer(const Duration(seconds: 3), () {
      unawaited(_saveSyncState());
    });
  }

  static int _hashOf(Map<String, dynamic> data) => SyncCodec.hashOf(data);

  void _noteSynced(String key, Map<String, dynamic> data, {int? hash}) {
    final h = hash ?? _hashOf(data);
    if (_hashes[key] == h) return;
    _hashes[key] = h;
    _stateVersion++;
  }

  final Expando<int> _objHash = Expando('syncHash');

  final Expando<String> _textOf = Expando('syncText');

  List<(String, Map<String, dynamic>)> _changedOnly(
    String kind,
    Iterable<(String, Object, Map<String, dynamic> Function())> items,
  ) {
    final out = <(String, Map<String, dynamic>)>[];
    for (final (id, obj, toMap) in items) {
      final key = '$kind:$id';
      final known = _objHash[obj];
      if (known != null && _hashes[key] == known && !_queues.containsKey(key)) {
        continue;
      }
      final data = toMap();
      final text = SyncCodec.canonicalText(data);
      _textOf[data] = text;
      _objHash[obj] = SyncCodec.hashOfText(text);
      out.add((id, data));
    }
    return out;
  }

  @visibleForTesting
  List<String> changedOnlyForTest(
    String kind,
    Iterable<(String, Object, Map<String, dynamic> Function())> items,
  ) => [for (final (id, _) in _changedOnly(kind, items)) id];

  @visibleForTesting
  static int hashOfForTest(Map<String, dynamic> data) => _hashOf(data);

  @visibleForTesting
  bool needsPushForTest(String key, Map<String, dynamic> data) =>
      _needsPush(key, data);

  @visibleForTesting
  void noteSyncedForTest(String key, Map<String, dynamic> data) =>
      _noteSynced(key, data);

  @visibleForTesting
  void useClientForTest(SupabaseClient? client, String owner) {
    final nextOwner = client == null ? '' : owner;
    if (client == null || nextOwner != _activePairKey) {
      _sessionEpoch++;
    }
    _wipePaused = false;
    _supabase = client;
    _activePairKey = nextOwner;
    _isInitialized = client != null;
    if (client == null) {
      _incomingFlush?.cancel();
      _incomingFlush = null;
      _incoming.clear();
    }
  }

  @visibleForTesting
  Future<void> pushForTest(String kind, String id, Map<String, dynamic> data) =>
      _push(kind, id, data);

  @visibleForTesting
  Future<int> pushChangedForTest(
    String kind,
    List<(String, Map<String, dynamic>)> items,
  ) => _pushChanged(kind, items);

  bool _needsPush(String key, Map<String, dynamic> data, {int? hash}) =>
      !_queues.containsKey(key) && _hashes[key] != (hash ?? _hashOf(data));

  static const _pageSize = 1000;

  Future<({List rows, String? cursor})> _changedRows(
    String name,
    String table,
    String timeColumn, {
    int pageSize = _pageSize,
  }) async {
    await _loadSyncState();
    final rawSince = _cursors[name];
    final parsedSince = rawSince == null ? null : DateTime.tryParse(rawSince);
    final since = parsedSince == null
        ? rawSince
        : parsedSince.toUtc().subtract(SyncCodec.cursorOverlap).toIso8601String();
    final askedAt = ServerClock.now().toUtc();
    final byId = <String, dynamic>{};
    String? lastTime = since;
    String? lastId;
    String? lastKind;
    final isDeleted = table == _deletedTable;
    for (;;) {
      var q = _supabase!
          .from(table)
          .select()
          .eq('sync_user_id', _activePairKey);
      if (lastTime != null) {
        if (lastId != null) {
          if (isDeleted && lastKind != null) {
            q = q.or(
              '$timeColumn.gt.$lastTime,'
              'and($timeColumn.eq.$lastTime,id.gt.$lastId),'
              'and($timeColumn.eq.$lastTime,id.eq.$lastId,kind.gt.$lastKind)',
            );
          } else {
            q = q.or(
                '$timeColumn.gt.$lastTime,and($timeColumn.eq.$lastTime,id.gt.$lastId)');
          }
        } else {
          q = q.gte(timeColumn, lastTime);
        }
      }
      var ordered = q
          .order(timeColumn, ascending: true)
          .order('id', ascending: true);
      if (isDeleted) ordered = ordered.order('kind', ascending: true);
      final List page = await ordered
          .limit(pageSize)
          .timeout(_requestTimeout);
      for (final r in page) {
        final m = r as Map;
        final key = '${m['kind'] ?? ''}:${m['id']}';
        byId.remove(key);
        byId[key] = r;
      }
      if (page.length < pageSize) break;
      final tail = page.last as Map;
      final nextTime = tail[timeColumn]?.toString();
      final nextId = tail['id']?.toString();
      final nextKind = isDeleted ? tail['kind']?.toString() : null;
      if (nextTime == null ||
          nextId == null ||
          (nextTime == lastTime &&
              nextId == lastId &&
              (!isDeleted || nextKind == lastKind))) {
        break;
      }
      lastTime = nextTime;
      lastId = nextId;
      lastKind = nextKind;
    }
    final rows = byId.values.toList();
    DateTime? newest;
    for (final r in rows) {
      final t = DateTime.tryParse('${r[timeColumn]}');
      if (t != null && (newest == null || t.isAfter(newest))) newest = t;
    }
    final exactCursor = newest == null
        ? null
        : (newest.toUtc().isAfter(askedAt) ? askedAt : newest.toUtc())
            .toIso8601String();
    return (rows: rows, cursor: exactCursor);
  }

  @visibleForTesting
  static String? cursorFor(DateTime? newest, DateTime askedAtUtc) =>
      SyncCodec.cursorFor(newest, askedAtUtc);

  static const _unparsedKey = 'sync_unparsed_since_v1';
  static const _build = String.fromEnvironment(
    'FLUTTER_BUILD_NUMBER',
    defaultValue: '1',
  );

  final Map<String, String> _unparsedSince = {};
  String _unparsedBuild = _build;

  void _noteUnparsed(String kind, Object? updatedAt) {
    final at = DateTime.tryParse('${updatedAt ?? ''}');
    if (at == null) return;
    final old = DateTime.tryParse(_unparsedSince[kind] ?? '');
    if (old == null || at.isBefore(old)) {
      _unparsedSince[kind] = at.toUtc().toIso8601String();
      _unparsedBuild = _build;
      unawaited(_saveUnparsed());
    }
  }

  Future<void> _saveUnparsed() async {
    try {
      await RecordStore.writeText(
        _unparsedKey,
        jsonEncode({'build': _unparsedBuild, 'since': _unparsedSince}),
      );
    } catch (e) {
      ErrorLog.note('SYNC UNPARSED SAVE', e);
    }
  }

  Future<void> _loadUnparsed() async {
    try {
      final raw = jsonDecode(await RecordStore.readText(_unparsedKey) ?? '{}');
      if (raw is! Map || raw['since'] is! Map) return;
      final since = Map<String, dynamic>.from(raw['since'] as Map);
      if ('${raw['build']}' == _build) {
        since.forEach((k, v) => _unparsedSince[k] = '$v');
        return;
      }
      since.forEach((kind, v) {
        final at = DateTime.tryParse('$v');
        final cur = DateTime.tryParse(_cursors[kind] ?? '');
        if (at != null && (cur == null || at.isBefore(cur))) {
          _cursors[kind] = at
              .subtract(const Duration(milliseconds: 1))
              .toUtc()
              .toIso8601String();
          _stateVersion++;
        }
      });
      await RecordStore.writeText(_unparsedKey, '{}');
    } catch (e) {
      ErrorLog.note('SYNC UNPARSED LOAD', e);
    }
  }

  @visibleForTesting
  Future<void> loadUnparsedForTest() => _loadUnparsed();

  @visibleForTesting
  void noteUnparsedForTest(String kind, String updatedAt) =>
      _noteUnparsed(kind, updatedAt);

  @visibleForTesting
  Map<String, String> get unparsedForTest => _unparsedSince;

  void _commitCursor(String name, String? cursor) {
    if (cursor == null) return;
    final old = DateTime.tryParse(_cursors[name] ?? '');
    final next = DateTime.parse(cursor);
    if (old == null || next.isAfter(old)) {
      _cursors[name] = cursor;
      _stateVersion++;
    }
  }

  @visibleForTesting
  Map<String, String> get cursorsForTest => _cursors;

  void forgetSyncState() {
    _stateSave?.cancel();
    _stateVersion++;
    _cursors.clear();
    _stateVersion++;
    _hashes.clear();
    _stateLoad = Future.value();
    _tombstones.clear();
    _recreatedAt.clear();
    _pendingDeletes.clear();
    _pendingUndeletes.clear();
    _pendingR2Deletes.clear();
    _echo.clear();
    _tooLarge.clear();
    tooLarge.value = 0;
    _keyMutations.clear();
    _unparsedSince.clear();
    _lastR2PullAt = null;
    cloudLimit.value = null;
    _tombLoad = null;
    _dayOps.clear();
    unawaited(_saveDayOps());
  }

  @override
  Future<void> resyncAfterRestore() async {
    await _loadSyncState();
    await _forgetPulls();
    if (_activePairKey.isEmpty) return;
    final running = _syncAllRun;
    if (running != null) {
      try {
        await running;
      } catch (e, st) {
        ErrorLog.note('SYNC RESET', e, st);
      }
      await _forgetPulls();
    }
    await syncAll();
  }

  Future<void> _forgetPulls() {
    _cursors.removeWhere((name, _) => name != 'tomb');
    _lastR2PullAt = null;
    _stateVersion++;
    return _saveSyncState();
  }

  Future<int> _pullKind<T>(
    String kind,
    T Function(Map<String, dynamic>) parse,
    Future<int> Function(List<T> items) apply, {
    int pageSize = _pageSize,
    bool trackHashes = true,
  }) async {
    if (!isConfigured) return 0;
    final owner = _activePairKey;
    try {
      await _loadTombstones();
      if (owner != _activePairKey) return 0;
      final page = await _changedRows(
        kind,
        _tables[kind]!,
        'updated_at',
        pageSize: pageSize,
      );
      if (owner != _activePairKey) return 0;
      final items = <T>[];
      final seen = <(String, Map<String, dynamic>)>[];
      final held = <String, Map<String, dynamic>>{};
      var skippedInFlight = false;
      for (final row in page.rows) {
        if (row['id'] == null || row['data'] == null) continue;
        final id = row['id'].toString();
        final key = '$kind:$id';
        if (_queues.containsKey(key)) {
          skippedInFlight = true;
          continue;
        }
        if (_isDeleted(kind, id)) {
          if (!_pendingDeletes.contains(key)) held[id] = row;
          continue;
        }
        try {
          final data = _dataOf(row['data']);
          items.add(parse(data));
          seen.add((key, data));
        } catch (e) {
          ErrorLog.note('SYNC PULL $kind BAD ROW', e);
          _noteUnparsed(kind, row['updated_at']);
        }
      }
      final checked = await _liftedMarkers(kind, held.keys);
      if (owner != _activePairKey) return 0;
      final keepCursor = checked == null || skippedInFlight;
      final lifted = <String>[];
      for (final id in checked ?? const <String>[]) {
        final rowUpdated = DateTime.tryParse(
          '${held[id]?['updated_at'] ?? ''}',
        )?.toUtc().millisecondsSinceEpoch;
        final tombMs = _tombstones['$kind:$id'];
        if (rowUpdated == null || tombMs == null || rowUpdated > tombMs) {
          _tombstones.remove('$kind:$id');
          lifted.add(id);
        }
      }
      if (lifted.isNotEmpty) {
        await _saveTombstones();
        if (owner != _activePairKey) return 0;
      }
      for (final id in lifted) {
        final key = '$kind:$id';
        try {
          final data = _dataOf(held[id]!['data']);
          items.add(parse(data));
          seen.add((key, data));
        } catch (e) {
          ErrorLog.note('SYNC PULL $kind BAD ROW', e);
          _noteUnparsed(kind, held[id]!['updated_at']);
        }
      }
      final n = items.isEmpty ? 0 : await apply(items);
      if (owner != _activePairKey) return 0;
      if (trackHashes) {
        for (final (key, data) in seen) {
          _noteSynced(key, data);
        }
      }
      if (!keepCursor) _commitCursor(kind, page.cursor);
      return n;
    } catch (e) {
      _unreadKinds.add(kind);
      _noteFailure(e);
      ErrorLog.note('SYNC PULL $kind', e);
      return 0;
    }
  }

  final Set<String> _unreadKinds = {};

  Future<List<String>?> _liftedMarkers(
    String kind,
    Iterable<String> ids,
  ) async {
    final all = ids.toList();
    if (all.isEmpty) return const [];
    final onServer = <String>{};
    try {
      for (var i = 0; i < all.length; i += 200) {
        final part = all.sublist(i, math.min(i + 200, all.length));
        final List rows = await _supabase!
            .from(_deletedTable)
            .select('id')
            .eq('sync_user_id', _activePairKey)
            .eq('kind', kind)
            .inFilter('id', part)
            .timeout(_requestTimeout);
        for (final r in rows) {
          onServer.add('${(r as Map)['id']}');
        }
      }
    } catch (e) {
      ErrorLog.note('SYNC MARKER CHECK $kind', e);
      return null;
    }
    final lifted = [
      for (final id in all)
        if (!onServer.contains(id)) id,
    ];
    if (lifted.isNotEmpty) {
      _log('[SYNC] $kind: ${lifted.length} record(s) made again elsewhere');
    }
    return lifted;
  }

  Future<int> pullTasks() => _pullKind(
    'task',
    TaskItem.fromMap,
    TasksStorageService().applyRemoteTasks,
  );

  Future<int> pullSlots() => _pullKind(
    'slot',
    ScheduleSlotItem.fromMap,
    TasksStorageService().applyRemoteSlots,
  );

  Future<int> pullHabits() => _pullKind(
    'habit',
    StoredHabit.fromMap,
    HabitsStorageService().applyRemoteHabits,
  );

  Future<int> pullHabitLogs() => _pullKind(
    'log',
    HabitLogRecord.fromMap,
    HabitsStorageService().applyRemoteLogs,
  );

  Future<int> pullSubjectTasks() => _pullKind(
    'subject',
    SubjectTask.fromMap,
    SubjectTasksService().applyRemoteTasks,
  );

  bool _digestUnavailable = false;

  Future<Map<String, dynamic>?> _fetchSyncDigest() async {
    if (!isConfigured || _digestUnavailable) return null;
    try {
      final sentAt = DateTime.now();
      final res = await _supabase!
          .rpc('study_os_sync_digest')
          .timeout(_requestTimeout);
      final receivedAt = DateTime.now();
      if (res is Map) {
        final map = Map<String, dynamic>.from(res);
        final serverTime = DateTime.tryParse('${map['server_time'] ?? ''}');
        if (serverTime != null) {
          unawaited(ServerClock.observe(
            serverTime: serverTime,
            sentAt: sentAt,
            receivedAt: receivedAt,
          ));
        }
        return map;
      }
      return null;
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883' || e.code == '404') {
        _digestUnavailable = true;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  bool needsPullFromDigest(
    Map<String, dynamic>? digest,
    String digestKey,
    String cursorName,
  ) {
    if (digest == null) return true;
    if (digest.containsKey(digestKey) && digest[digestKey] == null) {
      return false;
    }
    final curRaw = _cursors[cursorName];
    if (curRaw == null || curRaw.isEmpty) return true;
    final serverRaw = digest[digestKey];
    if (serverRaw == null) return false;
    final serverMax = DateTime.tryParse('$serverRaw');
    final cur = DateTime.tryParse(curRaw);
    if (serverMax == null || cur == null) return true;
    return serverMax.isAfter(cur);
  }

  Future<Map<String, int>> pullAll({
    Map<String, dynamic>? digest,
    bool tombstonesPulled = false,
  }) async {
    await _loadSyncState();
    final d = digest ?? await _fetchSyncDigest();
    if (!tombstonesPulled && needsPullFromDigest(d, 'deleted', 'tomb')) {
      await pullTombstones();
    }
    var logs = 0;
    final slotsPulled = needsPullFromDigest(d, 'slots', 'slot')
        ? pullSlots()
        : Future.value(0);
    final r = await Future.wait([
      (needsPullFromDigest(d, 'tasks', 'task') ? pullTasks() : Future.value(0))
          .then((n) async {
        await slotsPulled;
        final now = DateTime.now();
        final r2Due = _lastR2PullAt == null ||
            now.difference(_lastR2PullAt!) >= _r2PullInterval;
        final archiveDirty = needsPullFromDigest(d, 'archive', 'archive');
        int arch;
        var r2Ok = false;
        if (archiveDirty) {
          final res = await _pullArchiveWithR2(pullR2: r2Due);
          arch = res.applied;
          r2Ok = res.r2Ok;
        } else if (r2Due) {
          final res = await _pullR2ArchiveDetailed();
          arch = res.applied;
          r2Ok = res.ok;
        } else {
          arch = 0;
        }
        if (r2Due && r2Ok) {
          _lastR2PullAt = now;
        }
        return n + arch;
      }),
      slotsPulled,
      (needsPullFromDigest(d, 'habits', 'habit')
              ? pullHabits()
              : Future.value(0))
          .then((n) async {
        if (needsPullFromDigest(d, 'habit_years', 'year')) {
          logs = await pullHabitYears();
        }
        if (needsPullFromDigest(d, 'habit_logs', 'log')) {
          logs += await pullHabitLogs();
        }
        return n;
      }),
      needsPullFromDigest(d, 'subject_tasks', 'subject')
          ? pullSubjectTasks()
          : Future.value(0),
    ]);
    await _saveSyncState();
    return {
      'tasks': r[0],
      'slots': r[1],
      'habits': r[2],
      'logs': logs,
      'subjects': r[3],
    };
  }

  Future<int> _pushChanged(
    String kind,
    Iterable<(String, Map<String, dynamic>)> items,
  ) async {
    if (!isConfigured) return 0;
    if (cloudLimit.value != null) return 0;
    if (_unreadKinds.contains(kind)) return 0;
    final owner = _activePairKey;
    if (owner.isEmpty) return 0;
    final rows = <Map<String, dynamic>>[];
    final sent = <(String, Map<String, dynamic>)>[];
    final sentHashes = <int>[];
    final mutationsBefore = <int>[];
    for (final (id, data) in items) {
      final key = '$kind:$id';
      if (_isDeleted(kind, id)) continue;
      final encoded = _textOf[data] ?? SyncCodec.canonicalText(data);
      final hash = SyncCodec.hashOfText(encoded);
      if (!_needsPush(key, data, hash: hash)) continue;
      final fits = fitsServerLimit(kind, encoded);
      _noteSize(key, fits: fits);
      if (!fits) {
        _log('[SYNC $kind] $id is too large for the cloud, kept local only');
        continue;
      }
      _remember(key, data, text: encoded);
      rows.add({'id': id, 'sync_user_id': owner, 'data': data});
      sent.add((key, data));
      sentHashes.add(hash);
      mutationsBefore.add(_keyMutations[key] ?? 0);
    }
    var n = 0;
    for (var i = 0; i < rows.length; i += 500) {
      if (owner != _activePairKey) return n;
      final end = math.min(i + 500, rows.length);
      try {
        final back = await _supabase!
            .from(_tables[kind]!)
            .upsert(rows.sublist(i, end))
            .select('id')
            .timeout(_requestTimeout);
        if (owner != _activePairKey) return n;
        final saved = syncedInBatch(rows.sublist(i, end), back);
        for (var j = i; j < end; j++) {
          if (!saved.contains(j - i)) continue;
          final key = sent[j].$1;
          if ((_keyMutations[key] ?? 0) != mutationsBefore[j] ||
              _queues.containsKey(key)) {
            continue;
          }
          _noteSynced(key, sent[j].$2, hash: sentHashes[j]);
          n++;
        }
        if (saved.length < end - i) {
          _log(
            '[SYNC BATCH $kind] ${end - i - saved.length} skipped by the server quota',
          );
          await _checkQuota();
          return n;
        }
      } catch (e) {
        if (owner != _activePairKey) return n;
        _noteFailure(e);
        ErrorLog.note('SYNC BATCH $kind', e);
        if (e is! PostgrestException || isTransientServerError(e.code)) {
          return n;
        }
        for (var j = i; j < end; j++) {
          if (owner != _activePairKey) return n;
          try {
            final back = await _supabase!
                .from(_tables[kind]!)
                .upsert(rows[j])
                .select('id')
                .timeout(_requestTimeout);
            if (owner != _activePairKey) return n;
            if (syncedInBatch([rows[j]], back).isEmpty) {
              await _checkQuota();
              return n;
            }
            final key = sent[j].$1;
            if ((_keyMutations[key] ?? 0) == mutationsBefore[j] &&
                !_queues.containsKey(key)) {
              _noteSynced(key, sent[j].$2, hash: sentHashes[j]);
            }
            n++;
          } on PostgrestException catch (e) {
            ErrorLog.note('SYNC $kind', e);
            if (isTransientServerError(e.code)) return n;
          } catch (e) {
            ErrorLog.note('SYNC $kind', e);
            return n;
          }
        }
      }
    }
    return n;
  }

  @visibleForTesting
  static Set<int> syncedInBatch(
    List<Map<String, dynamic>> rows,
    Object? returned,
  ) {
    final ids = <String>{
      if (returned is List)
        for (final r in returned)
          if (r is Map && r['id'] != null) '${r['id']}',
    };
    return {
      for (var i = 0; i < rows.length; i++)
        if (ids.contains('${rows[i]['id']}')) i,
    };
  }

  @visibleForTesting
  static bool fitsServerLimit(String kind, String encoded) {
    final limit = kind == 'log' ? 8192 : 32768;
    final bytes = utf8.encode(encoded).length;
    return bytes + bytes ~/ 8 <= limit;
  }

  AppLifecycleListener? _life;
  Timer? _retryTimer;
  bool _retrying = false;
  bool _hidden = false;

  int _retryCount = 0;

  @visibleForTesting
  static Duration retryDelay(int failures) =>
      Duration(minutes: math.min(30, 1 << math.min(failures, 5)));

  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (_hidden) return;
    _retryTimer = Timer(retryDelay(_retryCount++), _retryStart);
  }

  void _pauseLive() {
    _hidden = true;
    _retryTimer?.cancel();
    unawaited(_flushIncoming());
    final ch = _subscription;
    _subscription = null;
    if (ch != null) unawaited(ch.unsubscribe());
    unawaited(CloudKvService().pauseLive());
  }

  void _resumeLive() {
    _hidden = false;
    if (!isConfigured || _restorePaused) return;
    if (_subscription == null) subscribeToRemoteChanges();
    CloudKvService().resumeLive();
  }

  Future<void> pauseForWipe() async {
    _wipePaused = true;
    _incomingFlush?.cancel();
    _incomingFlush = null;
    _incoming.clear();
    final ch = _subscription;
    _subscription = null;
    if (ch != null) {
      try {
        await ch.unsubscribe();
      } catch (e) {
        ErrorLog.note('SYNC PAUSE WIPE', e);
      }
    }
    final running = _syncAllRun;
    if (running != null) {
      try {
        await running;
      } catch (e, st) {
        ErrorLog.note('SYNC PAUSE WIPE', e, st);
      }
    }
  }

  void resumeAfterWipe() {
    _wipePaused = false;
    if (isConfigured && !_hidden && !_restorePaused && _subscription == null) {
      subscribeToRemoteChanges();
    }
  }

  Future<T> runPausedForRestore<T>(Future<T> Function() action) async {
    _restorePaused = true;
    _incomingFlush?.cancel();
    _incomingFlush = null;
    _incoming.clear();
    final ch = _subscription;
    final wasSubscribed = ch != null;
    _subscription = null;
    if (ch != null) {
      try {
        await ch.unsubscribe();
      } catch (e) {
        ErrorLog.note('SYNC PAUSE RESTORE', e);
      }
    }
    final running = _syncAllRun;
    if (running != null) {
      try {
        await running;
      } catch (e, st) {
        ErrorLog.note('SYNC PAUSE RESTORE', e, st);
      }
    }
    try {
      return await action();
    } finally {
      _restorePaused = false;
      if (wasSubscribed && isConfigured && !_hidden && _subscription == null) {
        subscribeToRemoteChanges();
      }
    }
  }

  void _retryStart() {
    if (_retrying || isConfigured) return;
    if (_supabase?.auth.currentUser == null) return;
    _retrying = true;
    unawaited(
      initialize()
          .then((ok) {
            if (!ok && _supabase?.auth.currentUser != null) _scheduleRetry();
          })
          .catchError((Object e) {
            ErrorLog.note('SYNC RETRY', e);
            _scheduleRetry();
          })
          .whenComplete(() => _retrying = false),
    );
  }

  Future<void>? _autoSyncRun;
  DateTime? _lastAutoSync;

  Future<void> autoSync() {
    final running = _autoSyncRun;
    if (running != null) return running;
    final last = _lastAutoSync;
    if (last != null && !olderThan(last, _autoSyncGap)) {
      return Future<void>.value();
    }
    _lastAutoSync = DateTime.now();
    final run = syncAll().then(
      (_) {},
      onError: (Object e) {
        ErrorLog.note('SYNC AUTO', e);
      },
    );
    _autoSyncRun = run;
    return run.whenComplete(() => _autoSyncRun = null);
  }

  static const Duration _autoSyncGap = Duration(seconds: 20);

  Future<Map<String, int>> syncAll() {
    final running = _syncAllRun;
    if (running != null && _syncAllEpoch == _sessionEpoch) {
      return running;
    }
    final epoch = _sessionEpoch;
    late final Future<Map<String, int>> run;
    run = _syncAllOnce().whenComplete(() {
      if (identical(_syncAllRun, run)) {
        _syncAllRun = null;
        _syncAllEpoch = -1;
      }
    });
    _syncAllRun = run;
    _syncAllEpoch = epoch;
    return run;
  }

  Future<Map<String, int>>? _syncAllRun;
  int _syncAllEpoch = -1;

  int _runErrors = 0;

  SyncFailure? _runFailure;

  void _noteFailure(Object e) {
    _runErrors++;
    _runFailure ??= SyncFailure.of(e);
  }

  static final ValueNotifier<int> tooLarge = ValueNotifier(0);
  final Set<String> _tooLarge = {};

  void _noteSize(String key, {required bool fits}) {
    if (fits ? _tooLarge.remove(key) : _tooLarge.add(key)) {
      tooLarge.value = _tooLarge.length;
    }
  }

  bool get lastSyncFailed => _lastSyncFailed;
  bool _lastSyncFailed = false;

  @visibleForTesting
  static bool isTransientServerError(String? code) {
    final n = int.tryParse(code ?? '');
    if (n == null || code!.length != 3) return false;
    return n == 429 || n == 408 || (n >= 500 && n <= 599);
  }

  Future<Map<String, int>> _syncAllOnce() async {
    const none = {
      'tasks': 0,
      'slots': 0,
      'habits': 0,
      'logs': 0,
      'subjects': 0,
    };
    _runErrors = 0;
    _runFailure = null;
    _unreadKinds.clear();
    _lastSyncFailed = false;
    if (!isConfigured) {
      final success = await initialize(pull: false);
      if (!success) {
        _lastSyncFailed = true;
        return none;
      }
    }
    final owner = _activePairKey;
    final epoch = _sessionEpoch;
    bool stale() => epoch != _sessionEpoch || owner != _activePairKey;
    if (owner.isEmpty) return none;
    try {
      await _loadSyncState();
      if (stale()) return none;
      final digest = await _fetchSyncDigest();
      if (stale()) return none;
      if (needsPullFromDigest(digest, 'deleted', 'tomb')) {
        await pullTombstones();
      }
      if (stale()) return none;
      await _flushPendingDeletes();
      if (stale()) return none;
      await _flushDayOps();
      if (stale()) return none;
      final mergedLogs = await _mergeHabitYears();
      if (stale()) return none;
      final pulled = await pullAll(digest: digest, tombstonesPulled: true);
      if (stale()) return none;
      if (cloudLimit.value != null) await _checkQuota();
      if (stale()) return none;
      final tasks = TasksStorageService();
      final habits = HabitsStorageService();
      final pushed = await Future.wait([
        _pushChanged(
          'task',
          _changedOnly('task', [
            for (final t in tasks.allTasks) (t.id, t, t.toMap),
          ]),
        ),
        _pushChanged(
          'slot',
          _changedOnly('slot', [
            for (final x in tasks.allSlots) (x.id, x, x.toMap),
          ]),
        ),
        _pushChanged(
          'habit',
          _changedOnly('habit', [
            for (final h in habits.allHabits) (h.id, h, h.toMap),
          ]),
        ),
        _pushChanged(
          'subject',
          _changedOnly('subject', [
            for (final t in SubjectTasksService().allTasks) (t.id, t, t.toMap),
          ]),
        ),
      ]);
      if (stale()) return none;
      await _saveSyncState();
      if (stale()) return none;
      if (_queues.isEmpty && _keyMutations.length > 2000) {
        _keyMutations.clear();
      }
      final counts = {
        'tasks': pulled['tasks']! + pushed[0],
        'slots': pulled['slots']! + pushed[1],
        'habits': pulled['habits']! + pushed[2],
        'logs': pulled['logs']! + mergedLogs,
        'subjects': pulled['subjects']! + pushed[3],
      };
      if (stale()) return none;
      _lastSyncFailed = _runErrors > 0;
      lastError.value = _runFailure?.text;
      _log('[SYNC ALL COMPLETE] $counts errors=$_runErrors');
      final totalPushed = pushed.fold<int>(mergedLogs, (a, b) => a + b);
      if (totalPushed > 0 || cloudLimit.value != null) {
        unawaited(_checkQuota());
      }
      return counts;
    } catch (e) {
      if (stale()) return none;
      _lastSyncFailed = true;
      lastError.value = SyncFailure.of(e).text;
      ErrorLog.note('SYNC ALL', e);
      return none;
    }
  }

  void dispose() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _incomingFlush?.cancel();
    _incomingFlush = null;
    _incoming.clear();
    _stateSave?.cancel();
    _stateSave = null;
    unawaited(_authSub?.cancel());
    _authSub = null;
    _life?.dispose();
    _life = null;
    unawaited(_subscription?.unsubscribe());
    _subscription = null;
  }
}
