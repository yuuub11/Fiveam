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
import 'tasks_storage_service.dart';
import 'ui_prefs_service.dart';
import 'update_service.dart';
import '../../core/utils/pending_saves.dart';

class CloudKvService {
  static final CloudKvService _instance = CloudKvService._internal();
  factory CloudKvService() => _instance;
  CloudKvService._internal() {
    PendingSaves.add(_flushPending);
  }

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

  static const enabledPref = 'cloud_settings_sync_v1';
  static const _tsPrefix = 'cloud_kv_ts_v2_';
  static const _dirtyPrefix = 'cloud_kv_dirty_v1_';

  static const _appSettingsKey = SettingsService.settingsKey;
  static const _sessionsKey = DeepWorkService.sessionsKey;
  static const _categoriesKey = ItemCategories.key;
  static const _categoryIconsKey = ItemCategories.iconsKey;
  static const _zoomLinksKey = KpiScheduleService.zoomLinksKey;
  static const _customLessonsKey = KpiScheduleService.customLessonsKey;

  static const sharedSettingKeys = [
    'day_start_hour', 'day_start_minute', 'group_code', 'group_id',
    'group_explicitly_selected', 'alarm_lead_minutes',
    'alarm_vibration', 'color_palette_id', 'accent_color_id',
    'theme_mode_dark_amoled', 'daily_goal', 'weekly_goal', 'monthly_goal',
    'hidden_subjects', 'language', 'voice_output_language',
    'notification_language', 'custom_ai_model',
  ];

  static final ValueNotifier<int> deepWorkChanged = ValueNotifier(0);

  RealtimeChannel? _channel;
  String _user = '';

  int _epoch = 0;

  @visibleForTesting
  int get epochForTest => _epoch;

  @visibleForTesting
  Future<void> applyRowForTest(Map row, {String user = ''}) {
    _user = user;
    return _applyRowSerial(row, fromRealtime: true);
  }

  bool _applying = false;
  int _suppressed = 0;
  bool _listening = false;
  Timer? _debounce;

  Future<T> runSuppressed<T>(Future<T> Function() action) async {
    _debounce?.cancel();
    _debounce = null;
    _localPending = false;
    _suppressed++;
    try {
      return await action();
    } finally {
      _debounce?.cancel();
      _debounce = null;
      _localPending = false;
      _suppressed--;
    }
  }

  SupabaseClient? _testClient;

  @visibleForTesting
  Future<void> applyPulledRowForTest(Map row) => _applyRowSerial(row);

  @visibleForTesting
  void useClientForTest(SupabaseClient? client, String user) {
    _testClient = client;
    _user = user;
  }

  SupabaseClient? get _client {
    if (_testClient != null) return _testClient;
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
      TasksStorageService.doneCountsChanged.addListener(_onLocalSettings);
    }
    _lastResync = DateTime.now();
    await _pullAll();
    if (_user == user) {
      _skipInitialSubscribeResync = _hasPulledOnce;
      _subscribe();
    }
  }

  String? _syncedSettings;

  static String _sig(Object? v) => jsonEncode(_canon(v));

  static Object? _canon(Object? v) => canonicalJson(v);

  void _onLocalSettings() {
    if (_suppressed > 0) return;
    if (_applying) {
      _changedWhileApplying = true;
      return;
    }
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
      await _touch(p, settingsKey);
      _localPending = false;
      await pushSettings();
    } catch (e) {
      ErrorLog.note('CLOUD KV: local settings', e);
    }
  }

  bool _localPending = false;

  Future<void> _touch(SharedPreferences p, String key) {
    _changeCount[key] = (_changeCount[key] ?? 0) + 1;
    return p.setBool('$_dirtyPrefix$key', true);
  }

  final Map<String, int> _changeCount = {};

  static Future<void> forgetSyncMarks(SharedPreferences p) async {
    for (final k in p.getKeys().toList()) {
      if (k.startsWith('cloud_kv_ts_') || k.startsWith('cloud_kv_dirty_')) {
        await p.remove(k);
      }
    }
    await p.remove(_baseSettingsKey);
    final kv = CloudKvService();
    kv._syncedSettings = null;
    kv._debounce?.cancel();
    kv._deepWorkPush?.cancel();
    kv._localPending = false;
    kv._lastKvUpdatedAt = null;
  }

  Future<void> mergeAfterRestore() async {
    final p = await SharedPreferences.getInstance();
    await forgetSyncMarks(p);
    await _touch(p, settingsKey);
    await _touch(p, deepWorkKey);
    _hasPulledOnce = false;
    await _resyncRun;
    await resync(force: true);
  }

  Map<String, Object?> _collectSettings(SharedPreferences p) {
    Map<String, dynamic> app = {};
    try {
      app =
          jsonDecode(p.getString(_appSettingsKey) ?? '{}')
              as Map<String, dynamic>;
    } catch (e, st) {
      ErrorLog.record(e, st);
    }
    return {
      'app': {
        for (final k in sharedSettingKeys)
          if (app.containsKey(k)) k: app[k],
      },
      'ui': {
        for (final k in p.getKeys().where(UiPrefsService.isPersonal))
          k: p.get(k),
      },
      'categories': p.getStringList(_categoriesKey) ?? const <String>[],
      'category_icons': _jsonMap(p.getString(_categoryIconsKey)),
      'kpi_links': _jsonMap(p.getString(_zoomLinksKey)),
      'kpi_custom': _lessonsById(p.getString(_customLessonsKey)),
      'kpi_exams': KpiScheduleService.customExamsByGroup(p),
      'done_counts':
          _jsonMap(p.getString(TasksStorageService.doneCountsKey)) ??
          const <String, Object?>{},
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

  static String? _storedText(Object? v, {bool asList = false}) {
    if (v is String) return v;
    if (v is Map) return jsonEncode(asList ? v.values.toList() : v);
    return null;
  }

  Future<void> _applySettings(Map value) async {
    final p = await SharedPreferences.getInstance();
    var cloudIsBehind = false;
    _applying = true;
    try {
      final app = value['app'];
      if (app is Map) {
        await SettingsService().updateSettings((cur) {
          int? asInt(String k) {
            final v = app[k];
            return v is num ? v.toInt() : null;
          }

          String? asStr(String k) {
            final v = app[k];
            return v is String ? v : null;
          }

          bool? asBool(String k) {
            final v = app[k];
            return v is bool ? v : null;
          }

          final paletteId = asStr('color_palette_id') ?? cur.colorPaletteId;
          final rawHidden = app['hidden_subjects'];
          final hidden = rawHidden is List
              ? rawHidden
                    .map((e) => e.toString().trim())
                    .where((s) => s.isNotEmpty)
                    .toList()
              : cur.hiddenSubjects;
          final explicit =
              asBool('group_explicitly_selected') ??
              cur.groupExplicitlySelected;
          final rawCode = asStr('group_code')?.trim();
          final rawId = asStr('group_id')?.trim();
          final code = explicit ? (rawCode ?? cur.groupCode) : '';
          final gid = explicit ? (rawId ?? cur.groupId) : '';
          final voiceLang = switch (asStr('voice_output_language')) {
            'uk' => 'uk',
            'en' => 'en',
            'ui' => 'ui',
            _ => cur.voiceOutputLanguage,
          };
          final notifLang = switch (asStr('notification_language')) {
            'uk' => 'uk',
            'en' => 'en',
            'ui' => 'ui',
            _ => cur.notificationLanguage,
          };
          final next = cur.copyWith(
            dayStartHour: (asInt('day_start_hour') ?? cur.dayStartHour).clamp(
              0,
              23,
            ),
            dayStartMinute: (asInt('day_start_minute') ?? cur.dayStartMinute)
                .clamp(0, 59),
            groupCode: code,
            groupId: gid,
            groupExplicitlySelected: explicit && code.isNotEmpty,
            alarmLeadMinutes:
                asInt('alarm_lead_minutes') ?? cur.alarmLeadMinutes,
            alarmVibration: asBool('alarm_vibration') ?? cur.alarmVibration,
            colorPaletteId: paletteId,
            accentColorId: asStr('accent_color_id') ?? cur.accentColorId,
            themeModeDarkAmoled: paletteId == 'amoled_pitch',
            dailyGoal: app.containsKey('daily_goal')
                ? SettingsService.sanitizeDailyGoal(asStr('daily_goal'))
                : cur.dailyGoal,
            weeklyGoal: app.containsKey('weekly_goal')
                ? SettingsService.sanitizeWeeklyGoal(asStr('weekly_goal'))
                : cur.weeklyGoal,
            monthlyGoal: app.containsKey('monthly_goal')
                ? SettingsService.sanitizeMonthlyGoal(asStr('monthly_goal'))
                : cur.monthlyGoal,
            hiddenSubjects: hidden,
            language: asStr('language') ?? cur.language,
            voiceOutputLanguage: voiceLang,
            notificationLanguage: notifLang,
          );
          if (app.containsKey('custom_ai_model')) {
            return next.copyWith(customAiModel: asStr('custom_ai_model'));
          }
          return next;
        });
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
      final exams = value['kpi_exams'];
      if (exams is Map) {
        await KpiScheduleService.saveCustomExamsByGroup(p, exams);
        kpiChanged = true;
      } else if (KpiScheduleService.customExamsByGroup(p).isNotEmpty) {
        cloudIsBehind = true;
      }
      if (kpiChanged) KpiScheduleService().changedElsewhere();
      if (!value.containsKey('kpi_links') &&
          (p.getString(_zoomLinksKey) ?? '').length > 2) {
        cloudIsBehind = true;
      }
      final counts = value['done_counts'];
      if (await TasksStorageService()
          .mergeDoneCounts(counts is Map ? counts : const {})) {
        cloudIsBehind = true;
      }
    } finally {
      _applying = false;
    }
    if (cloudIsBehind || _changedWhileApplying) {
      _changedWhileApplying = false;
      _onLocalSettings();
    }
  }

  bool _changedWhileApplying = false;

  static final ValueNotifier<bool> settingsTooBig = ValueNotifier(false);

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
      final sentAt = DateTime.now();
      final row = await client
          .from(_table)
          .upsert({'sync_user_id': user, 'key': key, 'value': value})
          .select('updated_at')
          .single()
          .timeout(const Duration(seconds: 20));
      if (epoch != _epoch) return false;
      final p = await SharedPreferences.getInstance();
      final ts = DateTime.tryParse(
        '${row['updated_at']}',
      )?.toUtc().millisecondsSinceEpoch;
      if (ts != null) {
        await p.setInt('$_tsPrefix$key', ts);
        unawaited(
          ServerClock.observe(
            serverTime: DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true),
            sentAt: sentAt,
            receivedAt: DateTime.now(),
          ),
        );
      }
      if ((_changeCount[key] ?? 0) == changesBefore) {
        await p.remove('$_dirtyPrefix$key');
      }
      return true;
    } catch (e) {
      ErrorLog.note('CLOUD KV: push $key', e);
      return false;
    }
  }

  static const String _baseSettingsKey = 'cloud_kv_base_settings_v1';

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

  Timer? _deepWorkPush;

  @visibleForTesting
  static Object? merge3ForTest(Object? base, Object? local, Object? remote) =>
      _merge3(base, local, remote);

  Future<void> _pushSettingsQueue = Future<void>.value();

  Future<bool> pushSettings() {
    final run = _pushSettingsQueue.then((_) => _pushSettings());
    _pushSettingsQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<bool> _pushSettings() async {
    if (!await enabled) return true;
    final p = await SharedPreferences.getInstance();
    if (_client == null || _user.isEmpty) return false;
    await _touch(p, settingsKey);
    final value = _collectSettings(p);
    if (await _upsert(settingsKey, value)) {
      _syncedSettings = _sig(value);
      await p.setString(_baseSettingsKey, jsonEncode(value));
      return true;
    }
    return false;
  }

  Future<void> _pushDeepWorkQueue = Future<void>.value();

  Future<T> _serializeDeepWork<T>(Future<T> Function() op) {
    final run = _pushDeepWorkQueue.then((_) => op());
    _pushDeepWorkQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<bool> pushDeepWork() => _serializeDeepWork(() async {
    final p = await SharedPreferences.getInstance();
    final ledger = DeepWorkService.readLedger(p);
    await _touch(p, deepWorkKey);
    return _upsert(deepWorkKey, {
      'sessions': const [],
      'xp': ledger.total,
      'ledger': ledger.toJson(),
    });
  });

  Future<Map<String, Object?>> _localDeepWork(SharedPreferences p) async {
    final List sessions;
    try {
      sessions =
          jsonDecode(await RecordStore.readJson(_sessionsKey) ?? '[]') as List;
    } catch (e, st) {
      ErrorLog.record(e, st);
      rethrow;
    }
    final ledger = DeepWorkService.readLedger(p);
    return {
      'sessions': sessions,
      'xp': ledger.total,
      'ledger': ledger.toJson(),
    };
  }

  static String _endedOf(Map s) => '${s['ended_at'] ?? s['endedAt'] ?? ''}';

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

  Future<void> _rowQueue = Future<void>.value();

  Future<void> _applyRowSerial(Map row, {bool fromRealtime = false}) {
    final epoch = _epoch;
    final run = _rowQueue.then((_) {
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
    final epoch = _epoch;
    bool stale() => epoch != _epoch;
    final p = await SharedPreferences.getInstance();
    final remoteTs =
        DateTime.tryParse(
          '${row['updated_at']}',
        )?.toUtc().millisecondsSinceEpoch ??
        0;
    final localTs = p.getInt('$_tsPrefix$key') ?? 0;
    final remoteNewer = remoteTs > localTs;
    final dirty =
        (p.getBool('$_dirtyPrefix$key') ?? false) ||
        (key == settingsKey && _localPending);

    if (key == settingsKey) {
      if (!await enabled || stale()) return;
      if (remoteNewer && !dirty) {
        _syncedSettings = _sig(value);
        await _applySettings(value);
        await p.setInt('$_tsPrefix$key', remoteTs);
        await p.setString(_baseSettingsKey, jsonEncode(value));
      } else if (dirty && (!fromRealtime || remoteNewer)) {
        if (remoteNewer) {
          final base = p.getString(_baseSettingsKey);
          Object? baseValue = const <String, Object?>{};
          if (base != null) {
            try {
              baseValue = jsonDecode(base);
            } catch (e, st) {
              ErrorLog.record(e, st);
            }
          }
          final counts = value['done_counts'];
          if (counts is Map) await TasksStorageService().mergeDoneCounts(counts);
          final merged = _merge3(baseValue, _collectSettings(p), value);
          if (merged is Map) {
            await _applySettings(merged.cast<String, dynamic>());
            await p.setInt('$_tsPrefix$key', remoteTs);
            await p.setString(_baseSettingsKey, jsonEncode(value));
          }
        }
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
          await _serializeDeepWork(() async {
            if (stale()) return;
            await _touch(p, deepWorkKey);
            await _upsert(deepWorkKey, cloudPayload);
          });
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

  Future<bool> _pullAll() async {
    final client = _client;
    if (client == null || _user.isEmpty) return false;
    final epoch = _epoch;
    var ok = true;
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
      if (epoch != _epoch) return false;
      final keys = <String>{};
      DateTime? maxAt = _lastKvUpdatedAt == null
          ? null
          : DateTime.tryParse(_lastKvUpdatedAt!);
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
          ok = false;
          ErrorLog.note('CLOUD KV: apply', e);
          if (at != null && (failedAt == null || at.isBefore(failedAt))) {
            failedAt = at;
          }
        }
      }
      if (failedAt != null && (maxAt == null || maxAt.isAfter(failedAt))) {
        maxAt = failedAt;
      }
      if (epoch != _epoch) return false;
      if (maxAt != null) {
        _lastKvUpdatedAt = maxAt.toUtc().toIso8601String();
      }
      if (!incremental) {
        _hasPulledOnce = true;
        final results = await Future.wait([
          if (!keys.contains(settingsKey)) pushSettings(),
          if (!keys.contains(deepWorkKey)) pushDeepWork(),
        ]);
        if (results.any((r) => !r)) ok = false;
      } else {
        final p = await SharedPreferences.getInstance();
        bool waits(String key) =>
            !keys.contains(key) && (p.getBool('$_dirtyPrefix$key') ?? false);
        final results = await Future.wait([
          if (waits(settingsKey)) pushSettings(),
          if (waits(deepWorkKey)) pushDeepWork(),
        ]);
        if (results.any((r) => !r)) ok = false;
      }
      return ok;
    } catch (e) {
      ErrorLog.note('CLOUD KV: pull', e);
      return false;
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
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) {
            if (_skipInitialSubscribeResync) {
              _skipInitialSubscribeResync = false;
              return;
            }
            unawaited(resync(force: true));
          }
        });
  }

  Future<void> pauseLive() async {
    _skipInitialSubscribeResync = false;
    final ch = _channel;
    _channel = null;
    await ch?.unsubscribe();
  }

  void resumeLive() {
    if (_user.isEmpty || _channel != null) return;
    _subscribe();
  }

  Future<bool>? _resyncRun;
  DateTime? _lastResync;
  bool _skipInitialSubscribeResync = false;

  Future<bool> resync({bool force = false}) {
    final running = _resyncRun;
    if (running != null) return running;
    if (_user.isEmpty) return Future<bool>.value(false);
    final last = _lastResync;
    if (!force &&
        last != null &&
        !olderThan(last, const Duration(seconds: 20))) {
      return Future<bool>.value(true);
    }
    _lastResync = DateTime.now();
    final run = _pullAll();
    _resyncRun = run;
    return run.whenComplete(() {
      if (identical(_resyncRun, run)) _resyncRun = null;
    });
  }

  Future<void> stop() async {
    _epoch++;
    _hasPulledOnce = false;
    _lastKvUpdatedAt = null;
    _debounce?.cancel();
    _debounce = null;
    _deepWorkPush?.cancel();
    _deepWorkPush = null;
    _localPending = false;
    _changedWhileApplying = false;
    _skipInitialSubscribeResync = false;
    _changeCount.clear();
    _resyncRun = null;
    _lastResync = null;
    if (_listening) {
      SettingsService().removeListener(_onLocalSettings);
      UiPrefsService().removeListener(_onLocalSettings);
      ItemCategories.changed.removeListener(_onLocalSettings);
      KpiScheduleService().removeListener(_onLocalSettings);
      TasksStorageService.doneCountsChanged.removeListener(_onLocalSettings);
      _listening = false;
    }
    await _channel?.unsubscribe();
    _channel = null;
    _user = '';
  }
}

class _Absent {
  const _Absent();
}
