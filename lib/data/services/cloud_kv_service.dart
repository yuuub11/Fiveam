import '../../core/utils/error_log.dart';
import 'dart:async';
import '../db/record_store.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/utils/canonical_json.dart';
import '../../core/utils/clock_age.dart';
import '../../core/utils/server_clock.dart';

import 'deep_work_service.dart';
import 'xp_ledger.dart';
import 'item_categories.dart';
import 'kpi_schedule_service.dart';
import 'settings_service.dart';
import 'sync_port.dart';
import 'ui_prefs_service.dart';
import 'update_service.dart';
import '../../core/utils/pending_saves.dart';

/// Syncs settings (the newest change wins) and Deep Work XP between devices
/// (table `study_os_kv`).
class CloudKvService {
  static final CloudKvService _instance = CloudKvService._internal();
  factory CloudKvService() => _instance;
  CloudKvService._internal() {
    PendingSaves.add(_flushPending);
  }

  /// A settings change or a Deep Work push still waiting in its timer goes
  /// now: the app is closing (see PendingSaves).
  Future<void> _flushPending() async {
    final settings = _debounce;
    final deepWork = _deepWorkPush;
    final jobs = <Future<void>>[];
    if (settings != null && settings.isActive) {
      settings.cancel();
      jobs.add(_sendLocalSettings());
    }
    if (deepWork != null && deepWork.isActive) {
      deepWork.cancel();
      jobs.add(pushDeepWork());
    }
    await Future.wait(jobs);
  }

  static const _table = 'study_os_kv';
  static const settingsKey = 'settings';
  static const deepWorkKey = 'deep_work';

  /// User switch in Settings → Sync. Not synced itself.
  static const enabledPref = 'cloud_settings_sync_v1';
  // Server time (updated_at) of the copy this device last sent or took.
  // v2: from the server clock only (v1 held device clock times).
  static const _tsPrefix = 'cloud_kv_ts_v2_';
  // Set when this device changed a value that the cloud does not have yet.
  static const _dirtyPrefix = 'cloud_kv_dirty_v1_';

  // Local storage keys of the synced data. Each belongs to its service.
  static const _appSettingsKey = SettingsService.settingsKey;
  static const _sessionsKey = DeepWorkService.sessionsKey;
  static const _categoriesKey = ItemCategories.key;
  static const _categoryIconsKey = ItemCategories.iconsKey;
  // Class links and the user's own classes (KPI tab).
  static const _zoomLinksKey = KpiScheduleService.zoomLinksKey;
  static const _customLessonsKey = KpiScheduleService.customLessonsKey;

  /// App settings that are the same on every device. Secrets, tokens, file
  /// paths and calendar connections stay on the device.
  static const sharedSettingKeys = [
    'day_start_hour', 'day_start_minute', 'group_code', 'group_id', //
    'group_explicitly_selected', 'alarm_lead_minutes',
    'alarm_vibration', 'color_palette_id', 'accent_color_id',
    'theme_mode_dark_amoled', 'daily_goal', 'weekly_goal', 'monthly_goal',
    'hidden_subjects', 'language', 'voice_output_language',
    'notification_language', 'custom_ai_model',
  ];

  /// Deep Work data came from another device: screens reload it.
  static final ValueNotifier<int> deepWorkChanged = ValueNotifier(0);

  RealtimeChannel? _channel;
  String _user = '';

  /// Sync session: +1 at every start() and stop(). Older work checks it after
  /// each await and stops, so account A never writes into B.
  int _epoch = 0;

  @visibleForTesting
  int get epochForTest => _epoch;

  /// Tests: queue a cloud row as realtime does, for user [user].
  @visibleForTesting
  Future<void> applyRowForTest(Map row, {String user = ''}) {
    _user = user;
    return _applyRowSerial(row, fromRealtime: true);
  }

  bool _applying = false;
  bool _listening = false;
  Timer? _debounce;

  SupabaseClient? get _client {
    // This build must update first: nothing is sent or fetched.
    if (UpdateService().syncBlocked.value) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  Future<bool> get enabled async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(enabledPref) ?? true;
  }

  Future<void> setEnabled(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(enabledPref, v);
    if (v) await start();
  }

  /// Called after sign-in (and at app start when signed in).
  Future<void> start() async {
    final client = _client;
    final user = client?.auth.currentUser?.id ?? '';
    if (client == null || user.isEmpty) return;
    _epoch++;
    _user = user;
    _hasPulledOnce = false;
    _lastKvUpdatedAt = null;
    if (!_listening) {
      _listening = true;
      SettingsService().addListener(_onLocalSettings);
      UiPrefsService().addListener(_onLocalSettings);
      ItemCategories.changed.addListener(_onLocalSettings);
      KpiScheduleService().addListener(_onLocalSettings);
    }
    _lastResync = DateTime.now();
    await _pullAll();
    if (_user == user) {
      // Offline at start: the first connection brings the data.
      _skipInitialSubscribeResync = _hasPulledOnce;
      _subscribe();
    }
  }

  // ------------------------------------------------------------ local side

  /// What the cloud has for the shared settings (last sent or received).
  /// Many listeners fire for changes that sync nothing (a refreshed Google
  /// token, the KPI week number): those must not upload.
  String? _syncedSettings;

  /// Comparable text of a JSON value. The server returns jsonb objects
  /// with their keys in its own order, so keys are sorted first.
  static String _sig(Object? v) => jsonEncode(_canon(v));

  static Object? _canon(Object? v) => canonicalJson(v);

  void _onLocalSettings() {
    if (_applying) {
      // Our own writes fire the listeners too; a user change may hide among
      // them. Checked again after the apply (see _applySettings).
      _changedWhileApplying = true;
      return;
    }
    // Known at once, before the debounce: a cloud row that arrives in the
    // next 1.2 s must merge with this change, not overwrite it.
    _localPending = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1200), _sendLocalSettings);
  }

  Future<void> _sendLocalSettings() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (_sig(_collectSettings(p)) == _syncedSettings) {
        _localPending = false;
        return;
      }
      // Marked first: if the push does not finish, the next start sends it.
      await _touch(p, settingsKey);
      _localPending = false;
      await pushSettings();
    } catch (e) {
      ErrorLog.note('CLOUD KV: local settings', e);
    }
  }

  /// A local settings change waits in the debounce (not marked dirty yet).
  bool _localPending = false;

  /// Marks a local change that must go to the cloud. No clock is used, so
  /// a device with a wrong clock cannot win or lose a change.
  Future<void> _touch(SharedPreferences p, String key) {
    _changeCount[key] = (_changeCount[key] ?? 0) + 1;
    return p.setBool('$_dirtyPrefix$key', true);
  }

  /// Local changes per key in this run. An upload clears the dirty flag
  /// only when no newer change came while it ran.
  final Map<String, int> _changeCount = {};

  /// Forgets which cloud copy this device has and which changes are not
  /// sent. Called when another account signs in: the stamps belong to the
  /// previous account's rows.
  static Future<void> forgetSyncMarks(SharedPreferences p) async {
    for (final k in p.getKeys().toList()) {
      if (k.startsWith('cloud_kv_ts_') || k.startsWith('cloud_kv_dirty_')) {
        await p.remove(k);
      }
    }
    // The merge base and the "in the cloud" mark belong to the old account.
    await p.remove(_baseSettingsKey);
    final kv = CloudKvService();
    kv._syncedSettings = null;
    // Uploads that still wait belong to the old account too.
    kv._debounce?.cancel();
    kv._deepWorkPush?.cancel();
    kv._localPending = false;
    kv._lastKvUpdatedAt = null;
  }

  Map<String, Object?> _collectSettings(SharedPreferences p) {
    Map<String, dynamic> app = {};
    try {
      app =
          jsonDecode(p.getString(_appSettingsKey) ?? '{}')
              as Map<String, dynamic>;
    } catch (e, st) {
      // Not silent: kept in the error log (type and place only).
      ErrorLog.record(e, st);
    }
    return {
      'app': {
        for (final k in sharedSettingKeys)
          if (app.containsKey(k)) k: app[k],
      },
      'ui': {
        for (final k in p.getKeys().where(
          (k) => k.startsWith('ui_') && k != UiPrefsService.appIconKey,
        ))
          k: p.get(k),
      },
      'categories': p.getStringList(_categoriesKey) ?? const <String>[],
      // Maps, not JSON text: the three-way merge then works per entry, so
      // two devices that change different links or icons keep both.
      'category_icons': _jsonMap(p.getString(_categoryIconsKey)),
      'kpi_links': _jsonMap(p.getString(_zoomLinksKey)),
      // Custom classes by id (a list would be merged as a whole).
      'kpi_custom': _lessonsById(p.getString(_customLessonsKey)),
    };
  }

  static Map<String, Object?>? _jsonMap(String? raw) {
    if (raw == null) return null;
    try {
      final v = jsonDecode(raw);
      return v is Map ? {for (final e in v.entries) '${e.key}': e.value} : null;
    } catch (_) {
      return null;
    }
  }

  static Map<String, Object?>? _lessonsById(String? raw) {
    if (raw == null) return null;
    try {
      final v = jsonDecode(raw);
      if (v is! List) return null;
      return {
        for (final l in v)
          if (l is Map && l['id'] != null) '${l['id']}': l,
      };
    } catch (_) {
      return null;
    }
  }

  /// The stored text of a synced value: a map (this version) or the JSON
  /// text older versions send. Null when it is neither.
  static String? _storedText(Object? v, {bool asList = false}) {
    if (v is String) return v;
    if (v is Map) return jsonEncode(asList ? v.values.toList() : v);
    return null;
  }

  Future<void> _applySettings(Map value) async {
    final p = await SharedPreferences.getInstance();
    var missingKpi = false;
    _applying = true;
    try {
      final app = value['app'];
      if (app is Map) {
        Map<String, dynamic> local = {};
        try {
          local =
              jsonDecode(p.getString(_appSettingsKey) ?? '{}')
                  as Map<String, dynamic>;
        } catch (e, st) {
          // Not silent: kept in the error log (type and place only).
          ErrorLog.record(e, st);
        }
        for (final k in sharedSettingKeys) {
          if (app.containsKey(k)) local[k] = app[k];
        }
        await p.setString(_appSettingsKey, jsonEncode(local));
        // Read back without a second write of the same JSON.
        await SettingsService().reloadFromStorage();
      }
      final ui = value['ui'];
      if (ui is Map) {
        await UiPrefsService().importJson(
          jsonEncode({'fiveam_settings': 1, 'values': ui}),
        );
      }
      final cats = value['categories'];
      if (cats is List) {
        await p.setStringList(_categoriesKey, cats.map((e) => '$e').toList());
        // Pickers read the list again (their copy is old now).
        ItemCategories.changed.value++;
      }
      final icons = _storedText(value['category_icons']);
      if (icons != null) {
        await p.setString(_categoryIconsKey, icons);
        await ItemCategories.loadIcons();
      }
      var kpiChanged = false;
      final links = _storedText(value['kpi_links']);
      if (links != null) {
        await p.setString(_zoomLinksKey, links);
        kpiChanged = true;
      }
      final custom = _storedText(value['kpi_custom'], asList: true);
      if (custom != null) {
        await p.setString(_customLessonsKey, custom);
        kpiChanged = true;
      }
      if (kpiChanged) KpiScheduleService().changedElsewhere();
      // An older app version sent no class links: send ours, so the other
      // devices get them.
      if (!value.containsKey('kpi_links') &&
          (p.getString(_zoomLinksKey) ?? '').length > 2) {
        missingKpi = true;
      }
    } finally {
      _applying = false;
    }
    // Listeners were muted while the cloud copy was written: check once for a
    // change the user made in that moment.
    if (missingKpi || _changedWhileApplying) {
      _changedWhileApplying = false;
      _onLocalSettings();
    }
  }

  /// A settings listener fired while a cloud copy was being applied.
  bool _changedWhileApplying = false;

  // ----------------------------------------------------------- cloud side

  /// The settings are over the cloud limit: they stay on this device.
  static final ValueNotifier<bool> settingsTooBig = ValueNotifier(false);

  /// Returns true when the cloud has [value] now.
  Future<bool> _upsert(String key, Object value) async {
    final client = _client;
    if (client == null || _user.isEmpty) return false;
    if (SyncPort.instance.cloudLimit.value != null) return false;
    final tooBig = utf8.encode(jsonEncode(value)).length > 240 * 1024;
    if (key == settingsKey) settingsTooBig.value = tooBig;
    if (tooBig) {
      ErrorLog.note('CLOUD KV: $key over 240 KB', StateError('too big'));
      return false;
    }
    final epoch = _epoch;
    final user = _user;
    final changesBefore = _changeCount[key] ?? 0;
    try {
      // updated_at is set by the server (one clock for all devices).
      final sentAt = DateTime.now();
      final row = await client
          .from(_table)
          .upsert({'sync_user_id': user, 'key': key, 'value': value})
          .select('updated_at')
          .single()
          .timeout(const Duration(seconds: 20));
      // Signed out or another account meanwhile: its marks must not be
      // set from this upload of the old account.
      if (epoch != _epoch) return false;
      // Our own change comes back by realtime: it must not count as newer.
      final p = await SharedPreferences.getInstance();
      final ts = DateTime.tryParse(
        '${row['updated_at']}',
      )?.toUtc().millisecondsSinceEpoch;
      if (ts != null) {
        await p.setInt('$_tsPrefix$key', ts);
        // How far this device's clock is off (see ServerClock).
        unawaited(
          ServerClock.observe(
            serverTime: DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true),
            sentAt: sentAt,
            receivedAt: DateTime.now(),
          ),
        );
      }
      // A change made while this upload ran still has to go up.
      if ((_changeCount[key] ?? 0) == changesBefore) {
        await p.remove('$_dirtyPrefix$key');
      }
      return true;
    } catch (e) {
      ErrorLog.note('CLOUD KV: push $key', e);
      return false;
    }
  }

  /// Last settings blob known to be in the cloud (the common ancestor for a
  /// three-way merge when this device and another both changed settings).
  static const String _baseSettingsKey = 'cloud_kv_base_settings_v1';

  /// Three-way merge per field: [local] changes (against [base]) win, other
  /// [remote] changes stay. A missing field is [_absent], not null, so a
  /// removed one stays removed.
  static Object? _merge3(Object? base, Object? local, Object? remote) {
    String sig(Object? v) => identical(v, _absent) ? '<absent>' : _sig(v);
    if (sig(local) == sig(base)) return remote;
    if (sig(remote) == sig(base)) return local;
    if (local is Map && remote is Map) {
      final b = base is Map ? base : const <Object?, Object?>{};
      final out = <String, Object?>{};
      final keys = {
        ...b.keys,
        ...local.keys,
        ...remote.keys,
      }.map((k) => '$k').toSet();
      for (final k in keys) {
        final inLocal = local.containsKey(k);
        final inRemote = remote.containsKey(k);
        if (!inLocal && !inRemote) continue;
        final m = _merge3(
          b.containsKey(k) ? b[k] : _absent,
          inLocal ? local[k] : _absent,
          inRemote ? remote[k] : _absent,
        );
        if (!identical(m, _absent)) out[k] = m;
      }
      return out;
    }
    return local;
  }

  static const Object _absent = _Absent();

  /// A delayed upload of focus sessions after a realtime merge.
  Timer? _deepWorkPush;

  @visibleForTesting
  static Object? merge3ForTest(Object? base, Object? local, Object? remote) =>
      _merge3(base, local, remote);

  /// Uploads run one after another: two at once could finish in the
  /// wrong order and leave the older copy as the cloud base.
  Future<void> _pushSettingsQueue = Future<void>.value();

  Future<void> pushSettings() {
    final run = _pushSettingsQueue.then((_) => _pushSettings());
    _pushSettingsQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _pushSettings() async {
    if (!await enabled) return;
    final p = await SharedPreferences.getInstance();
    final value = _collectSettings(p);
    if (await _upsert(settingsKey, value)) {
      _syncedSettings = _sig(value);
      await p.setString(_baseSettingsKey, jsonEncode(value));
    }
  }

  /// Uploads run one after another: two at once could finish in the
  /// wrong order and leave the older copy as the cloud base.
  Future<void> _pushDeepWorkQueue = Future<void>.value();

  Future<void> _serializeDeepWork(Future<void> Function() op) {
    final run = _pushDeepWorkQueue.then((_) => op());
    _pushDeepWorkQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Call after a session is saved or XP changes.
  Future<void> pushDeepWork() => _serializeDeepWork(() async {
    final p = await SharedPreferences.getInstance();
    final ledger = DeepWorkService.readLedger(p);
    await _touch(p, deepWorkKey);
    await _upsert(deepWorkKey, {
      'sessions': const [],
      'xp': ledger.total,
      'ledger': ledger.toJson(),
    });
  });

  /// The local sessions and XP. Throws when the sessions cannot be read:
  /// an empty list in their place would be sent up (and replace the cloud
  /// copy) or merged as "no sessions here" (and replace the local ones).
  Future<Map<String, Object?>> _localDeepWork(SharedPreferences p) async {
    final List sessions;
    try {
      sessions =
          jsonDecode(await RecordStore.readJson(_sessionsKey) ?? '[]') as List;
    } catch (e, st) {
      // Not silent: kept in the error log (type and place only).
      ErrorLog.record(e, st);
      rethrow;
    }
    final ledger = DeepWorkService.readLedger(p);
    return {
      'sessions': sessions,
      // Older app versions read only this number.
      'xp': ledger.total,
      'ledger': ledger.toJson(),
    };
  }

  /// End time of a stored session (DeepWorkSession.toMap writes
  /// "ended_at"; old test data used "endedAt").
  static String _endedOf(Map s) => '${s['ended_at'] ?? s['endedAt'] ?? ''}';

  /// Sessions: union by id (newest first). XP: the newer side wins.
  @visibleForTesting
  static Map<String, Object?> mergeDeepWork(
    Map local,
    Map remote,
    bool remoteIsNewer,
  ) {
    final byId = <String, Map>{};
    List listOf(Map m) => m['sessions'] is List ? m['sessions'] as List : [];
    for (final s in listOf(local)) {
      if (s is Map && s['id'] != null) byId.putIfAbsent('${s['id']}', () => s);
    }
    for (final s in listOf(remote)) {
      if (s is Map && s['id'] != null) byId.putIfAbsent('${s['id']}', () => s);
    }
    final list = byId.values.toList()
      ..sort((a, b) => _endedOf(b).compareTo(_endedOf(a)));
    final xp = remoteIsNewer ? remote['xp'] : local['xp'];
    return {'sessions': list, 'xp': xp is int ? xp : 0};
  }

  /// Rows are applied one at a time (pull and realtime can deliver at
  /// once): two runs would share the _applying flag and the stored values.
  Future<void> _rowQueue = Future<void>.value();

  Future<void> _applyRowSerial(Map row, {bool fromRealtime = false}) {
    final epoch = _epoch;
    final run = _rowQueue.then((_) {
      // Queued in a previous session (another account): dropped.
      if (epoch != _epoch) return null;
      final owner = row['sync_user_id'];
      if (owner != null && '$owner' != _user) return null;
      return _applyRow(row, fromRealtime: fromRealtime);
    });
    _rowQueue = run.catchError(
      (Object e) => ErrorLog.note('CLOUD KV: apply', e),
    );
    return run;
  }

  Future<void> _applyRow(Map row, {bool fromRealtime = false}) async {
    final key = row['key'];
    final value = row['value'];
    if (value is! Map) return;
    // The session this row belongs to: checked again after each wait.
    final epoch = _epoch;
    bool stale() => epoch != _epoch;
    final p = await SharedPreferences.getInstance();
    final remoteTs =
        DateTime.tryParse(
          '${row['updated_at']}',
        )?.toUtc().millisecondsSinceEpoch ??
        0;
    final localTs = p.getInt('$_tsPrefix$key') ?? 0;
    // Both times come from the server clock.
    final remoteNewer = remoteTs > localTs;
    final dirty =
        (p.getBool('$_dirtyPrefix$key') ?? false) ||
        (key == settingsKey && _localPending);

    if (key == settingsKey) {
      if (!await enabled || stale()) return;
      if (remoteNewer && !dirty) {
        // What the cloud has. When this device holds more (class links an
        // older app version did not send), the local copy differs and the
        // debounced upload in _applySettings still goes out.
        _syncedSettings = _sig(value);
        await _applySettings(value);
        await p.setInt('$_tsPrefix$key', remoteTs);
        await p.setString(_baseSettingsKey, jsonEncode(value));
      } else if (dirty && (!fromRealtime || remoteNewer)) {
        if (remoteNewer) {
          // Both sides changed: merge per field. Without a base local fields
          // win and remote-only fields stay.
          final base = p.getString(_baseSettingsKey);
          Object? baseValue = const <String, Object?>{};
          if (base != null) {
            try {
              baseValue = jsonDecode(base);
            } catch (e, st) {
              // Not silent: kept in the error log (type and place only).
              ErrorLog.record(e, st);
            }
          }
          final merged = _merge3(baseValue, _collectSettings(p), value);
          if (merged is Map) {
            await _applySettings(merged.cast<String, dynamic>());
            await p.setInt('$_tsPrefix$key', remoteTs);
            // The cloud copy is the new common base, even if the upload
            // below fails.
            await p.setString(_baseSettingsKey, jsonEncode(value));
          }
        }
        // Changed here and not sent yet: upload the (merged) local copy.
        if (stale()) return;
        await pushSettings();
      } else {
        _syncedSettings = _sig(value);
      }
    } else if (key == deepWorkKey) {
      final remoteSessions = value['sessions'];
      final hasRemoteSessions =
          remoteSessions is List && remoteSessions.isNotEmpty;
      final localLedger = DeepWorkService.readLedger(p);
      final ledger = XpLedger.merge(
        localLedger,
        XpLedger.fromJson(
          value['ledger'],
          legacyXp: value['xp'] is int ? value['xp'] as int : 0,
        ),
      );
      if (hasRemoteSessions) {
        final local = await _localDeepWork(p);
        if (stale()) return;
        final merged = {
          ...mergeDeepWork(local, value, false),
          'xp': ledger.total,
          'ledger': ledger.toJson(),
        };
        if (_sig(merged) != _sig(local)) {
          await RecordStore.writeList(_sessionsKey, [
            for (final e in (merged['sessions'] as List? ?? const []))
              if (e is Map) Map<String, dynamic>.from(e),
          ]);
          // XP earned while the sessions were written stays.
          await DeepWorkService.writeLedger(
              p, XpLedger.merge(DeepWorkService.readLedger(p), ledger));
          deepWorkChanged.value++;
        }
      } else if (_sig(ledger.toJson()) != _sig(localLedger.toJson())) {
        await DeepWorkService.writeLedger(p, ledger);
        deepWorkChanged.value++;
      }
      if (stale()) return;
      if (remoteNewer) await p.setInt('$_tsPrefix$key', remoteTs);
      final cloudPayload = <String, Object?>{
        'sessions': const [],
        'xp': ledger.total,
        'ledger': ledger.toJson(),
      };
      if (_sig(cloudPayload) != _sig(value)) {
        if (!fromRealtime) {
          await _serializeDeepWork(() => _upsert(deepWorkKey, cloudPayload));
        } else {
          _deepWorkPush?.cancel();
          _deepWorkPush = Timer(const Duration(seconds: 3), () {
            unawaited(pushDeepWork());
          });
        }
      }
    }
  }

  bool _hasPulledOnce = false;
  String? _lastKvUpdatedAt;

  Future<void> _pullAll() async {
    final client = _client;
    if (client == null || _user.isEmpty) return;
    final epoch = _epoch;
    try {
      final incremental = _hasPulledOnce && _lastKvUpdatedAt != null;
      var query = client.from(_table).select().eq('sync_user_id', _user);
      if (incremental) {
        final overlap = DateTime.tryParse(_lastKvUpdatedAt!)
            ?.toUtc()
            .subtract(const Duration(seconds: 30))
            .toIso8601String();
        query = query.gte('updated_at', overlap ?? _lastKvUpdatedAt!);
      }
      final rows = await query.timeout(const Duration(seconds: 20));
      if (epoch != _epoch) return;
      final keys = <String>{};
      DateTime? maxAt = _lastKvUpdatedAt == null
          ? null
          : DateTime.tryParse(_lastKvUpdatedAt!);
      // The cursor never passes a row that failed: it is read again.
      DateTime? failedAt;
      for (final r in rows) {
        keys.add('${r['key']}');
        final at = DateTime.tryParse('${r['updated_at'] ?? ''}');
        try {
          await _applyRowSerial(r);
          if (at != null && (maxAt == null || at.isAfter(maxAt))) {
            maxAt = at;
          }
        } catch (e) {
          ErrorLog.note('CLOUD KV: apply', e);
          if (at != null && (failedAt == null || at.isBefore(failedAt))) {
            failedAt = at;
          }
        }
      }
      if (failedAt != null && (maxAt == null || maxAt.isAfter(failedAt))) {
        maxAt = failedAt;
      }
      if (epoch != _epoch) return;
      if (maxAt != null) {
        _lastKvUpdatedAt = maxAt.toUtc().toIso8601String();
      }
      if (!incremental) {
        _hasPulledOnce = true;
        // Nothing in the cloud yet: upload this device's data (both at once).
        await Future.wait([
          if (!keys.contains(settingsKey)) pushSettings(),
          if (!keys.contains(deepWorkKey)) pushDeepWork(),
        ]);
      } else {
        // A change made offline: no cloud row came, so nothing merged it.
        final p = await SharedPreferences.getInstance();
        bool waits(String key) =>
            !keys.contains(key) && (p.getBool('$_dirtyPrefix$key') ?? false);
        await Future.wait([
          if (waits(settingsKey)) pushSettings(),
          if (waits(deepWorkKey)) pushDeepWork(),
        ]);
      }
    } catch (e) {
      ErrorLog.note('CLOUD KV: pull', e);
    }
  }

  void _subscribe() {
    final client = _client;
    if (client == null || _user.isEmpty) return;
    _channel?.unsubscribe();
    _channel = client
        .channel('kv_${_user.replaceAll('-', '_')}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: _table,
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'sync_user_id',
            value: _user,
          ),
          callback: (payload) {
            final r = payload.newRecord;
            if (r.isNotEmpty) {
              unawaited(
                _applyRowSerial(r, fromRealtime: true).catchError(
                  (Object e) => ErrorLog.note('CLOUD KV: realtime', e),
                ),
              );
            }
          },
        )
        // Reconnected after a network drop: get what was missed.
        .subscribe((status, _) {
          // Rows written between the last pull and the subscription came by no
          // event: pull now (not right after start(), which pulled already).
          if (status == RealtimeSubscribeStatus.subscribed) {
            if (_skipInitialSubscribeResync) {
              _skipInitialSubscribeResync = false;
              return;
            }
            unawaited(resync(force: true));
          }
        });
  }

  /// The app went to the background: the live channel closes (no socket
  /// kept open while hidden).
  Future<void> pauseLive() async {
    _skipInitialSubscribeResync = false;
    final ch = _channel;
    _channel = null;
    await ch?.unsubscribe();
  }

  /// Back in the app: the channel opens again; on "subscribed" it pulls
  /// what changed meanwhile.
  void resumeLive() {
    if (_user.isEmpty || _channel != null) return;
    _subscribe();
  }

  Future<void>? _resyncRun;
  DateTime? _lastResync;
  bool _skipInitialSubscribeResync = false;

  /// Pulls settings and Deep Work again (return to the app, reconnect).
  /// Calls at the same time share one run; at most one per 20 s unless
  /// [force] (the realtime channel has just connected).
  Future<void> resync({bool force = false}) {
    final running = _resyncRun;
    if (running != null) return running;
    final last = _lastResync;
    if (_user.isEmpty ||
        (!force &&
            last != null &&
            !olderThan(last, const Duration(seconds: 20)))) {
      return Future<void>.value();
    }
    _lastResync = DateTime.now();
    final run = _pullAll();
    _resyncRun = run;
    return run.whenComplete(() => _resyncRun = null);
  }

  Future<void> stop() async {
    _epoch++;
    _hasPulledOnce = false;
    _lastKvUpdatedAt = null;
    // that would beat the cloud values at the next sign-in.
    _debounce?.cancel();
    _debounce = null;
    _deepWorkPush?.cancel();
    _deepWorkPush = null;
    // A change waiting in the debounce belongs to the signed-out account:
    // it must not count as a local change for the next account.
    _localPending = false;
    _changedWhileApplying = false;
    _skipInitialSubscribeResync = false;
    _changeCount.clear();
    // The next account may pull at once.
    _resyncRun = null;
    _lastResync = null;
    if (_listening) {
      SettingsService().removeListener(_onLocalSettings);
      UiPrefsService().removeListener(_onLocalSettings);
      ItemCategories.changed.removeListener(_onLocalSettings);
      KpiScheduleService().removeListener(_onLocalSettings);
      _listening = false;
    }
    await _channel?.unsubscribe();
    _channel = null;
    _user = '';
  }
}

/// Marks a field that one side of a merge does not have.
class _Absent {
  const _Absent();
}
