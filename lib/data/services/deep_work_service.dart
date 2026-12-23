import 'dart:convert';
import '../db/record_store.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
// window_manager 0.7 legacy API (finds the app window also while it is
// hidden or inactive); a no-op stand-in on web. See app_window.dart.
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
  // One instance: the app list and icon caches live here, and every screen
  // that wrote DeepWorkService() used to start them empty (a new native
  // call for every list and icon).
  DeepWorkService._();
  static final DeepWorkService _instance = DeepWorkService._();
  factory DeepWorkService() => _instance;

  /// Bumped when the active session must end at once (app data reset).
  static final ValueNotifier<int> resetSignal = ValueNotifier(0);

  /// Ends any running session without XP and tells the Deep Work screen.
  Future<void> abortActiveSession() async {
    await stopLockOverlay();
    resetSignal.value++;
  }

  static const MethodChannel _channel =
      MethodChannel('com.dailytracker/deep_work');
  /// Local storage keys of the focus history; cloud sync uses them too.
  static const String sessionsKey = RecordStore.deepWorkSessions;
  static const String xpKey = 'deep_work_total_xp_v1';
  /// XP per device (see XpLedger); [xpKey] holds its total for the UI.
  static const String xpLedgerKey = 'deep_work_xp_ledger_v1';
  /// This install's id in the ledger. Not in backups: a restore on another
  /// device must not share it.
  static const String deviceIdKey = 'deep_work_device_id_v1';

  static XpLedger readLedger(SharedPreferences p) {
    final raw = p.getString(xpLedgerKey);
    if (raw != null) {
      try {
        return XpLedger.fromJson(jsonDecode(raw));
      } catch (_) {
        // A broken ledger: [xpKey] holds its total, so taking it as old XP
        // would count it twice after a merge. The cloud copy brings the parts
        // back.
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
    // Android copies the prefs to a new phone: the id lives in the key store.
    // An old id in the prefs may be another phone's, so it is not reused (its
    // XP stays in the ledger).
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

  /// Keeps a ledger that cannot be read: the next write replaces it.
  static Future<void> _keepBrokenLedger(SharedPreferences p) async {
    final raw = p.getString(xpLedgerKey);
    if (raw == null) return;
    try {
      jsonDecode(raw);
    } catch (_) {
      await keepCorruptCopy(p, xpLedgerKey, '$raw|xp=${p.getInt(xpKey) ?? 0}');
    }
  }

  /// The last session that got its XP.
  static const _xpSessionKey = 'deep_work_active_xp_session_v1';

  /// The id of a session: its planned end. A session finished again after
  /// the app was killed has the same id.
  static String sessionIdFor(DateTime end) =>
      'session_${end.millisecondsSinceEpoch}';

  /// Adds [xp] earned on this device, once per [sessionId]. Returns the
  /// new total.
  Future<int> addXp(int xp, {String? sessionId}) async {
    final p = await SharedPreferences.getInstance();
    final device = await deviceId(p);
    await _keepBrokenLedger(p);
    // No await from here to the write: two calls at once cannot lose XP.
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

  /// Sets XP to 0 on every device (the newest reset wins when merging).
  Future<void> resetXp() async {
    final p = await SharedPreferences.getInstance();
    // The server's time: a phone with a wrong clock must not win or lose
    // against a reset made on another device.
    await writeLedger(p, XpLedger.reset(ServerClock.now().millisecondsSinceEpoch));
  }
  static const String _activeEndEpochKey = 'deep_work_active_end_epoch_ms';
  static const String _activeDurationMinsKey = 'deep_work_active_duration_mins';
  static const String _allowedAppsKey = 'deep_work_allowed_apps_v1';

  /// Apps the user may open from the lock screen (Android package names).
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
  // Capped: a phone can have hundreds of apps, and each icon is a PNG.
  final LruCache<String, Future<Uint8List?>> _icons = LruCache(256);

  /// Allowed apps first, then the rest, each part sorted by name. Returns a
  /// new list.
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

  /// The icon of one app (small PNG), loaded once and kept (the 256 most
  /// recent).
  Future<Uint8List?> appIcon(String package) {
    if (kIsWeb || !Platform.isAndroid) return Future.value(null);
    return _icons.putIfAbsent(package, () => _channel
        .invokeMethod<Uint8List>('appIcon', {'package': package})
        .then((b) => (b == null || b.isEmpty) ? null : b)
        .catchError((_) {
      // A failed load is not kept: the next call tries again.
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
    } catch (_) {}
  }

  /// Android: true when battery optimisation does not hold the app back
  /// (Samsung "sleeping apps" make reminders late).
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

  /// True only the first time: the start of a session asks once.
  Future<bool> takeBatteryAsk() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool(_batteryAskedKey) ?? false) return false;
    await p.setBool(_batteryAskedKey, true);
    return true;
  }

  /// Opens the battery settings, where the user can set Fiveam to
  /// unrestricted.
  Future<void> openBatterySettings() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('openBatterySettings');
    } catch (_) {}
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
    } catch (_) {}
  }

  Future<void> bringToFront() async {
    if (kIsWeb) return;
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('bringToFront');
      } catch (_) {}
    } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      try {
        await windowManager.show();
        await windowManager.focus();
      } catch (_) {}
    }
  }

  static final Stopwatch _steady = Stopwatch()..start();

  /// Milliseconds of a clock the user cannot change; null when unknown.
  /// Android: a Stopwatch stands still in deep sleep, so the system is asked.
  Future<int?> steadyMs() async {
    // The browser clock may stop while the computer sleeps.
    if (kIsWeb) return null;
    if (!Platform.isAndroid) return _steady.elapsedMilliseconds;
    try {
      return await _channel.invokeMethod<int>('elapsedRealtime');
    } catch (_) {
      return null;
    }
  }

  /// The session end after the system clock was changed: it moves by the
  /// same step. Small corrections (network time) are left alone.
  static DateTime endAfterClockChange({
    required DateTime end,
    required Duration passedByClock,
    required Duration passed,
  }) {
    final step = passedByClock - passed;
    return step.abs() < const Duration(seconds: 5) ? end : end.add(step);
  }

  /// Stores the moved end of the running session.
  Future<void> moveActiveEnd(DateTime end) async {
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey(_activeEndEpochKey)) return;
    await prefs.setInt(_activeEndEpochKey, end.millisecondsSinceEpoch);
  }

  /// Saves the running session and turns on the lock. False when the lock
  /// could not start (the timer still runs; the screen tells the user).
  Future<bool> startLockOverlay(
      {required String timeStr,
      required int durationMinutes,
      int? endEpochMs}) async {
    final prefs = await SharedPreferences.getInstance();
    // A restored session keeps its original end time.
    final endEpoch = endEpochMs ??
        DateTime.now()
            .add(Duration(minutes: durationMinutes))
            .millisecondsSinceEpoch;
    await prefs.setInt(_activeEndEpochKey, endEpoch);
    await prefs.setInt(_activeDurationMinsKey, durationMinutes);

    if (kIsWeb) return true;
    if (Platform.isAndroid) {
      try {
        // The lock screen uses the app theme and the UI language.
        await _channel.invokeMethod('startLockOverlay', {
          'timeStr': timeStr,
          // The lock screen counts down from this by itself.
          'endEpochMs': endEpoch,
          'allowedApps': await getAllowedApps(),
          'colors': {
            'bg': colorToHex(AppTheme.bg),
            'text': colorToHex(AppTheme.text),
            'text2': colorToHex(AppTheme.text2),
            'surface': colorToHex(AppTheme.surface2),
            // With its alpha: a thin see-through border, as in the app.
            'line': '#${AppTheme.line.toARGB32().toRadixString(16).padLeft(8, '0')}',
            'accent': colorToHex(AppTheme.accentFill),
            'accentFg': colorToHex(AppTheme.accentFg),
          },
          'texts': {
            'badge': tr('Глибокий фокус', 'Deep focus'),
            'subtitle': tr('Телефон заблоковано до кінця сесії.',
                'The phone is locked until the session ends.'),
            'back': tr('Повернутися до фокусу', 'Back to focus'),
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
    } catch (_) {}
  }

  Future<void> showLockOverlayNow(String timeStr) async {
    if (kIsWeb) return;
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('showLockOverlayNow', {'timeStr': timeStr});
      } catch (_) {}
    } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      try {
        await windowManager.setAlwaysOnTop(true);
        await windowManager.show();
        await windowManager.focus();
      } catch (_) {}
    }
  }

  /// [keepSession]: the finished session was not saved; the next start tries
  /// again.
  Future<void> stopLockOverlay({bool keepSession = false}) async {
    if (!keepSession) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_activeEndEpochKey);
      await prefs.remove(_activeDurationMinsKey);
    }

    if (kIsWeb) return;
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('stopLockOverlay');
      } catch (_) {}
    } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      try {
        await windowManager.setAlwaysOnTop(false);
      } catch (_) {}
    }
  }

  Future<({int? endEpochMs, int? durationMinutes})>
      getActiveSessionState() async {
    final prefs = await SharedPreferences.getInstance();
    final endEpoch = prefs.getInt(_activeEndEpochKey);
    final durationMins = prefs.getInt(_activeDurationMinsKey);
    return (endEpochMs: endEpoch, durationMinutes: durationMins);
  }

  Future<List<DeepWorkSession>> getCompletedSessions() async {
    final jsonStr = await RecordStore.readJson(sessionsKey);
    if (jsonStr == null) return [];
    try {
      // One broken session is skipped; the history still shows.
      return decodeEach(jsonDecode(jsonStr), DeepWorkSession.fromMap);
    } catch (_) {
      return [];
    }
  }

  /// Saves run one after another: each reads the history, adds a session
  /// and writes it back, so two at once would lose one session.
  Future<void> _recordQueue = Future<void>.value();

  Future<void> recordSession(DeepWorkSession session) {
    final next = _recordQueue.then((_) => _recordSession(session));
    _recordQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _recordSession(DeepWorkSession session) async {
    // SQLite: one new row on top. Rewriting the history took
    // 117 ms with 3 000 sessions.
    if (await RecordStore.prependRowIfSqlite(sessionsKey, session.toMap())) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = await RecordStore.readJson(sessionsKey);
    // Read once. A broken record (or unreadable text) is dropped by the
    // write below, so its text is kept first, even when the rest is fine.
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
    // Every different broken copy is kept (corrupt_copy.dart), not only the
    // first: the write below replaces the stored history.
    if (broken) await keepCorruptCopy(prefs, sessionsKey, raw!);
    current.removeWhere((s) => s.id == session.id);
    current.insert(0, session);
    await RecordStore.writeList(
        sessionsKey, [for (final s in current) s.toMap()]);
  }
}
