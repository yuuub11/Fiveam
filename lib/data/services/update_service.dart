import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/utils/error_log.dart';

@immutable
class ReleaseInfo {
  const ReleaseInfo({
    required this.latest,
    required this.latestBuild,
    required this.minBuild,
    this.url = '',
    this.notesUk = '',
    this.notesEn = '',
  });

  final String latest;
  final int latestBuild;
  final int minBuild;
  final String url;
  final String notesUk;
  final String notesEn;

  static ReleaseInfo? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final latest = raw['latest'];
    final latestBuild = raw['latest_build'];
    final minBuild = raw['min_build'] ?? 0;
    if (latest is! String || latest.trim().isEmpty) return null;
    if (latestBuild is! int || latestBuild <= 0) return null;
    if (minBuild is! int || minBuild < 0 || minBuild > latestBuild) {
      return null;
    }
    String text(String k) => raw[k] is String ? (raw[k] as String).trim() : '';
    final url = text('url');
    final safeUrl = url.startsWith('https://') ? url : '';
    return ReleaseInfo(
      latest: latest.trim(),
      latestBuild: latestBuild,
      minBuild: minBuild,
      url: safeUrl,
      notesUk: text('notes_uk'),
      notesEn: text('notes_en'),
    );
  }

  Map<String, Object> toMap() => {
        'latest': latest,
        'latest_build': latestBuild,
        'min_build': minBuild,
        'url': url,
        'notes_uk': notesUk,
        'notes_en': notesEn,
      };
}

enum UpdateLevel {
  none,

  optional,

  required,
}

class UpdateService {
  static final UpdateService _instance = UpdateService._();
  factory UpdateService() => _instance;
  UpdateService._();

  static const int currentBuild =
      int.fromEnvironment('FLUTTER_BUILD_NUMBER', defaultValue: 1);

  static const Duration checkEvery = Duration(hours: 24);

  static const Duration timeout = Duration(seconds: 10);

  static const _rowKey = 'sync_app_release_row_v1';
  static const _checkedKey = 'sync_app_release_checked_ms_v1';
  static const _minBuildKey = 'sync_app_release_min_build_v1';
  static const _skippedKey = 'sync_app_release_skipped_build_v1';

  final ValueNotifier<bool> syncBlocked = ValueNotifier(false);

  static UpdateLevel decide({
    required int current,
    required ReleaseInfo? release,
    required bool isWeb,
    int? skippedBuild,
  }) {
    if (release == null) return UpdateLevel.none;
    if (current < release.minBuild) return UpdateLevel.required;
    if (current >= release.latestBuild) return UpdateLevel.none;
    if (!isWeb && release.url.isEmpty) return UpdateLevel.none;
    if (skippedBuild != null && skippedBuild >= release.latestBuild) {
      return UpdateLevel.none;
    }
    return UpdateLevel.optional;
  }

  static String? platformKey() {
    if (kIsWeb) return 'web';
    try {
      if (Platform.isAndroid) return 'android';
      if (Platform.isWindows) return windowsKey(Platform.version);
    } catch (e, st) {
      ErrorLog.note('UPDATE CHECK', e, st);
    }
    return null;
  }

  @visibleForTesting
  static String windowsKey(String dartVersion) =>
      dartVersion.contains('windows_arm64') ? 'windows-arm64' : 'windows-x64';

  Future<void> loadBlock() async {
    try {
      final p = await SharedPreferences.getInstance();
      syncBlocked.value = currentBuild < (p.getInt(_minBuildKey) ?? 0);
    } catch (_) {
      syncBlocked.value = false;
    }
  }

  Future<(UpdateLevel, ReleaseInfo?)> check({
    DateTime? now,
    @visibleForTesting String? platform,
  }) async {
    final key = platform ?? platformKey();
    if (key == null) return (UpdateLevel.none, null);
    try {
      final p = await SharedPreferences.getInstance();
      final t = now ?? DateTime.now();
      var release = _cached(p);
      final last = p.getInt(_checkedKey);
      final due = last == null ||
          t.millisecondsSinceEpoch - last >= checkEvery.inMilliseconds ||
          t.millisecondsSinceEpoch < last;
      var gotFresh = false;
      if (due) {
        final fresh = await fetchRow(key);
        if (fresh != null) {
          gotFresh = true;
          release = fresh.$2;
          await p.setInt(_checkedKey, t.millisecondsSinceEpoch);
          if (release == null) {
            await p.remove(_rowKey);
          } else {
            await p.setString(_rowKey, jsonEncode(release.toMap()));
          }
        }
      }
      if (gotFresh || release != null) {
        await _saveMinBuild(p, release?.minBuild ?? 0);
      }
      final level = decide(
        current: currentBuild,
        release: release,
        isWeb: kIsWeb,
        skippedBuild: p.getInt(_skippedKey),
      );
      return (level, release);
    } catch (e) {
      if (kDebugMode) ErrorLog.note('UPDATE CHECK', e);
      return (UpdateLevel.none, null);
    }
  }

  Future<void> skip(int build) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(_skippedKey, build);
    } catch (e, st) {
      ErrorLog.note('UPDATE CHECK', e, st);
    }
  }

  @visibleForTesting
  Future<(bool, ReleaseInfo?)?> fetchRow(String platform) async {
    final SupabaseClient client;
    try {
      client = Supabase.instance.client;
    } catch (_) {
      return null;
    }
    try {
      final row = await client
          .from('app_release')
          .select('latest, latest_build, min_build, url, notes_uk, notes_en')
          .eq('platform', platform)
          .maybeSingle()
          .timeout(timeout);
      return (true, ReleaseInfo.fromMap(row));
    } catch (e) {
      if (kDebugMode) ErrorLog.note('UPDATE FETCH', e);
      return null;
    }
  }

  ReleaseInfo? _cached(SharedPreferences p) {
    final raw = p.getString(_rowKey);
    if (raw == null) return null;
    try {
      return ReleaseInfo.fromMap(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveMinBuild(SharedPreferences p, int minBuild) async {
    await p.setInt(_minBuildKey, minBuild);
    syncBlocked.value = currentBuild < minBuild;
  }

  @visibleForTesting
  void resetForTest() => syncBlocked.value = false;
}
