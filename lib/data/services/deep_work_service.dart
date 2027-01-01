import 'dart:convert';
import '../db/record_store.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore_for_file: deprecated_member_use
import '../../core/utils/server_clock.dart';
import '../../core/platform/app_window.dart';
import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/planner_entities.dart';
import '../../core/utils/color_hex.dart';
import '../../core/utils/json_list.dart';
import '../../core/utils/lru_cache.dart';
import 'corrupt_copy.dart';
import 'secret_store.dart';
import 'xp_ledger.dart';
import '../../core/utils/error_log.dart';
import '../../core/utils/text_fold.dart';

class DeepWorkService {
  DeepWorkService._();
  static final DeepWorkService _instance = DeepWorkService._();
  factory DeepWorkService() => _instance;

  static final ValueNotifier<int> resetSignal = ValueNotifier(0);

  Future<void> abortActiveSession() async {
    await stopLockOverlay();
    resetSignal.value++;
  }

  static const MethodChannel _channel =
      MethodChannel('com.dailytracker/deep_work');
  static const String sessionsKey = RecordStore.deepWorkSessions;
  static const String xpKey = 'deep_work_total_xp_v1';
  static const String xpLedgerKey = 'deep_work_xp_ledger_v1';
  static const String deviceIdKey = 'deep_work_device_id_v1';

  static XpLedger readLedger(SharedPreferences p) {
    final raw = p.getString(xpLedgerKey);
    if (raw != null) {
      try {
        return XpLedger.fromJson(jsonDecode(raw));
      } catch (_) {
        return XpLedger.fromJson(null);
      }
    }
    return XpLedger.fromJson(null, legacyXp: p.getInt(xpKey) ?? 0);
  }

  static Future<void> writeLedger(SharedPreferences p, XpLedger l) async {
    await p.setString(xpLedgerKey, jsonEncode(l.toJson()));
    await p.setInt(xpKey, l.total);
  }

  static String _newDeviceId() =>
      'd${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  static Future<String> deviceId(SharedPreferences p) async {
    if (!kIsWeb && Platform.isAndroid) {
      final id = await SecretStore.deviceId(_newDeviceId);
      if (id != null) {
        await p.remove(deviceIdKey);
        return id;
      }
    }
    final old = p.getString(deviceIdKey);
    if (old != null && old.isNotEmpty) return old;
    final id = _newDeviceId();
    await p.setString(deviceIdKey, id);
    return id;
  }

  static Future<void> _keepBrokenLedger(SharedPreferences p) async {
    final raw = p.getString(xpLedgerKey);
    if (raw == null) return;
    try {
      jsonDecode(raw);
    } catch (_) {
      await keepCorruptCopy(p, xpLedgerKey, '$raw|xp=${p.getInt(xpKey) ?? 0}');
    }
  }

  static const _xpSessionKey = 'deep_work_active_xp_session_v1';

  static String sessionIdFor(DateTime end) =>
      'session_${end.millisecondsSinceEpoch}';

  Future<int> addXp(int xp, {String? sessionId}) async {
    final p = await SharedPreferences.getInstance();
    final device = await deviceId(p);
    await _keepBrokenLedger(p);
    final l = readLedger(p);
    if (sessionId != null && p.getString(_xpSessionKey) == sessionId) {
      return l.total;
    }
    final next = l.add(device, xp);
    await Future.wait([
      writeLedger(p, next),
      if (sessionId != null) p.setString(_xpSessionKey, sessionId),
    ]);
    return next.total;
  }

  Future<void> resetXp() async {
    final p = await SharedPreferences.getInstance();
    await writeLedger(p, XpLedger.reset(ServerClock.now().millisecondsSinceEpoch));
  }
  static const String _activeEndEpochKey = 'deep_work_active_end_epoch_ms';
  static const String _activeDurationMinsKey = 'deep_work_active_duration_mins';
  static const String _activeAnchorWallKey = 'deep_work_active_anchor_wall_ms';
  static const String _activeAnchorSteadyKey =
      'deep_work_active_anchor_steady_ms';
  static const String _activeAnchorRunKey = 'deep_work_active_anchor_run_id';
  static const String _allowedAppsKey = 'deep_work_allowed_apps_v1';
  static final String _processRunId =
      'r${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  static const accountKeys = [xpKey, xpLedgerKey, _xpSessionKey, _allowedAppsKey];

  Future<List<String>> getAllowedApps() async {
    final p = await SharedPreferences.getInstance();
    return p.getStringList(_allowedAppsKey) ?? const [];
  }

  Future<void> setAllowedApps(List<String> packages) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_allowedAppsKey, packages);
  }

  List<({String package, String label})>? _apps;
  Future<List<({String package, String label})>>? _appsLoading;
  final LruCache<String, Future<Uint8List?>> _icons = LruCache(256);

  static List<T> orderAllowedFirst<T>(
    List<T> apps,
    Set<String> allowed, {
    required String Function(T) packageOf,
    required String Function(T) labelOf,
  }) {
    int byName(T a, T b) => compareUk(labelOf(a), labelOf(b));
    final on = apps.where((a) => allowed.contains(packageOf(a))).toList()
      ..sort(byName);
    final off = apps.where((a) => !allowed.contains(packageOf(a))).toList()
      ..sort(byName);
    return [...on, ...off];
  }

  Future<List<({String package, String label})>> listApps() {
    if (kIsWeb || !Platform.isAndroid) return Future.value(const []);
    final cached = _apps;
    if (cached != null) return Future.value(cached);
    return _appsLoading ??=
        _loadApps().whenComplete(() => _appsLoading = null);
  }

  Future<List<({String package, String label})>> _loadApps() async {
    try {
      final raw = await _channel.invokeMethod<List>('listApps') ?? const [];
      final list = [
        for (final m in raw.cast<Map>())
          (package: '${m['package']}', label: '${m['label']}'),
      ];
      if (list.isNotEmpty) _apps = list;
      return list;
    } catch (_) {
      return const [];
    }
  }

  Future<Uint8List?> appIcon(String package) {
    if (kIsWeb || !Platform.isAndroid) return Future.value(null);
    return _icons.putIfAbsent(package, () => _channel
        .invokeMethod<Uint8List>('appIcon', {'package': package})
        .timeout(const Duration(seconds: 5))
        .then((b) => (b == null || b.isEmpty) ? null : b)
        .catchError((_) {
      _icons.remove(package);
      return null;
    }));
  }

  Future<bool> checkOverlayPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final res = await _channel.invokeMethod<bool>('checkOverlayPermission');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestOverlayPermission() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('requestOverlayPermission');
    } catch (e, st) {
      ErrorLog.note('DEEP WORK SYSTEM', e, st);
    }
  }

  Future<bool> checkBatteryUnrestricted() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('checkBatteryUnrestricted') ??
          false;
    } catch (_) {
      return false;
    }
  }

  static const _batteryAskedKey = 'deep_work_battery_asked_v1';

  Future<bool> takeBatteryAsk() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool(_batteryAskedKey) ?? false) return false;
    await p.setBool(_batteryAskedKey, true);
    return true;
  }

  Future<void> openBatterySettings() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('openBatterySettings');
    } catch (e, st) {
      ErrorLog.note('DEEP WORK SYSTEM', e, st);
    }
  }

  Future<bool> checkUsageStatsPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final res =
          await _channel.invokeMethod<bool>('checkUsageStatsPermission');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestUsageStatsPermission() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('requestUsageStatsPermission');
    } catch (e, st) {
      ErrorLog.note('DEEP WORK SYSTEM', e, st);
    }
  }

  Future<void> bringToFront() async {
    if (kIsWeb) return;
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('bringToFront');
      } catch (e, st) {
        ErrorLog.note('DEEP WORK SYSTEM', e, st);
      }
    } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      try {
        await windowManager.show();
        await windowManager.focus();
      } catch (e, st) {
        ErrorLog.note('DEEP WORK SYSTEM', e, st);
      }
    }
  }

  static final Stopwatch _steady = Stopwatch()..start();

  Future<int?> steadyMs() async {
    if (kIsWeb || !Platform.isAndroid) return _steady.elapsedMilliseconds;
    try {
      return await _channel.invokeMethod<int>('elapsedRealtime') ??
          _steady.elapsedMilliseconds;
    } catch (_) {
      return _steady.elapsedMilliseconds;
    }
  }

  static DateTime endAfterClockChange({
    required DateTime end,
    required Duration passedByClock,
    required Duration passed,
  }) {
    final step = passedByClock - passed;
    return step.abs() < const Duration(seconds: 5) ? end : end.add(step);
  }

  Future<void> _saveAnchor(SharedPreferences prefs, int nowMs) async {
    final steady = await steadyMs();
    if (steady == null) return;
    await prefs.setInt(_activeAnchorWallKey, nowMs);
    await prefs.setInt(_activeAnchorSteadyKey, steady);
    if (kIsWeb || !Platform.isAndroid) {
      await prefs.setString(_activeAnchorRunKey, _processRunId);
    } else {
      await prefs.remove(_activeAnchorRunKey);
    }
  }

  Future<void> moveActiveEnd(DateTime end) async {
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey(_activeEndEpochKey)) return;
    await prefs.setInt(_activeEndEpochKey, end.millisecondsSinceEpoch);
    await _saveAnchor(prefs, DateTime.now().millisecondsSinceEpoch);
  }

  Future<bool> startLockOverlay(
      {required String timeStr,
      required int durationMinutes,
      int? endEpochMs}) async {
    final prefs = await SharedPreferences.getInstance();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final endEpoch = endEpochMs ??
        DateTime.now()
            .add(Duration(minutes: durationMinutes))
            .millisecondsSinceEpoch;
    await prefs.setInt(_activeEndEpochKey, endEpoch);
    await prefs.setInt(_activeDurationMinsKey, durationMinutes);
    await _saveAnchor(prefs, nowMs);

    if (kIsWeb) return true;
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('startLockOverlay', {
          'timeStr': timeStr,
          'endEpochMs': endEpoch,
          'allowedApps': await getAllowedApps(),
          'colors': {
            'bg': colorToHex(AppTheme.bg),
            'text': colorToHex(AppTheme.text),
            'text2': colorToHex(AppTheme.text2),
            'surface': colorToHex(AppTheme.surface2),
            'line': '#${AppTheme.line.toARGB32().toRadixString(16).padLeft(8, '0')}',
            'accent': colorToHex(AppTheme.accentFill),
            'accentFg': colorToHex(AppTheme.accentFg),
          },
          'texts': {
            'badge': tr('Глибокий фокус', 'Deep focus'),
            'subtitle': tr('Телефон заблоковано до кінця сесії.',
                'The phone is locked until the session ends.'),
            'back': tr('Повернутися до фокусу', 'Back to focus'),
            'phone': tr('Телефон', 'Phone'),
            'apps': tr('Дозволені додатки', 'Allowed apps'),
            'needUsage': tr(
                'Щоб відкрити додаток, дайте Fiveam доступ до статистики використання',
                'To open an app, give Fiveam usage access'),
            'min': tr('хв', 'min'),
          },
        });
      } catch (e) {
        ErrorLog.note('DEEP WORK: lock overlay did not start', e);
        return false;
      }
    } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      try {
        await windowManager.setAlwaysOnTop(true);
        await windowManager.focus();
      } catch (e) {
        ErrorLog.note('DEEP WORK: always-on-top did not start', e);
        return false;
      }
    }
    return true;
  }

  Future<void> updateLockOverlay(String timeStr) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('updateLockOverlay', {'timeStr': timeStr});
    } catch (e, st) {
      ErrorLog.note('DEEP WORK SYSTEM', e, st);
    }
  }

  Future<void> showLockOverlayNow(String timeStr) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('showLockOverlayNow', {'timeStr': timeStr});
    } catch (e, st) {
      ErrorLog.note('DEEP WORK SYSTEM', e, st);
    }
  }

  Future<void> stopLockOverlay({bool keepSession = false}) async {
    if (!keepSession) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_activeEndEpochKey);
      await prefs.remove(_activeDurationMinsKey);
      await prefs.remove(_activeAnchorWallKey);
      await prefs.remove(_activeAnchorSteadyKey);
      await prefs.remove(_activeAnchorRunKey);
    }

    if (kIsWeb) return;
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('stopLockOverlay');
      } catch (e, st) {
        ErrorLog.note('DEEP WORK SYSTEM', e, st);
      }
    } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      try {
        await windowManager.setAlwaysOnTop(false);
      } catch (e, st) {
        ErrorLog.note('DEEP WORK SYSTEM', e, st);
      }
    }
  }

  Future<({int? endEpochMs, int? durationMinutes})> getActiveSessionState({
    DateTime? now,
    int? steadyNowMs,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    var endEpoch = prefs.getInt(_activeEndEpochKey);
    final durationMins = prefs.getInt(_activeDurationMinsKey);
    if (endEpoch == null || durationMins == null) {
      return (endEpochMs: endEpoch, durationMinutes: durationMins);
    }
    final anchorWall = prefs.getInt(_activeAnchorWallKey);
    final anchorSteady = prefs.getInt(_activeAnchorSteadyKey);
    final anchorRun = prefs.getString(_activeAnchorRunKey);
    final sameSteadyDomain = (!kIsWeb && Platform.isAndroid) ||
        (anchorRun != null && anchorRun == _processRunId);
    final steady = steadyNowMs ?? await steadyMs();
    final currentWallMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (sameSteadyDomain &&
        anchorWall != null &&
        anchorSteady != null &&
        steady != null &&
        steady >= anchorSteady) {
      final fixed = endAfterClockChange(
        end: DateTime.fromMillisecondsSinceEpoch(endEpoch),
        passedByClock: Duration(milliseconds: currentWallMs - anchorWall),
        passed: Duration(milliseconds: steady - anchorSteady),
      );
      if (fixed.millisecondsSinceEpoch != endEpoch) {
        endEpoch = fixed.millisecondsSinceEpoch;
        await prefs.setInt(_activeEndEpochKey, endEpoch);
        await prefs.setInt(_activeAnchorWallKey, currentWallMs);
        await prefs.setInt(_activeAnchorSteadyKey, steady);
      }
    }
    final maxEndMs =
        currentWallMs + Duration(minutes: durationMins).inMilliseconds;
    if (endEpoch > maxEndMs) {
      endEpoch = maxEndMs;
      await prefs.setInt(_activeEndEpochKey, endEpoch);
    }
    return (endEpochMs: endEpoch, durationMinutes: durationMins);
  }

  Future<List<DeepWorkSession>> getCompletedSessions() async {
    final jsonStr = await RecordStore.readJson(sessionsKey);
    if (jsonStr == null) return [];
    try {
      return decodeEach(jsonDecode(jsonStr), DeepWorkSession.fromMap);
    } catch (_) {
      return [];
    }
  }

  Future<void> _recordQueue = Future<void>.value();

  Future<void> recordSession(DeepWorkSession session) {
    final next = _recordQueue.then((_) => _recordSession(session));
    _recordQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _recordSession(DeepWorkSession session) async {
    if (await RecordStore.prependRowIfSqlite(sessionsKey, session.toMap())) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = await RecordStore.readJson(sessionsKey);
    var broken = false;
    var current = <DeepWorkSession>[];
    if (raw != null) {
      try {
        current = decodeEach(jsonDecode(raw), DeepWorkSession.fromMap,
            onSkip: (_) => broken = true);
      } catch (_) {
        broken = true;
      }
    }
    if (broken) await keepCorruptCopy(prefs, sessionsKey, raw!);
    current.removeWhere((s) => s.id == session.id);
    current.insert(0, session);
    await RecordStore.writeList(
        sessionsKey, [for (final s in current) s.toMap()]);
  }
}
