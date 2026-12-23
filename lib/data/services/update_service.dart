import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/utils/error_log.dart';

/// One row of the server table `app_release` (see
/// server/supabase/migrations_audit2/05_app_release.sql).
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

  /// Null when the row is broken: a bad row must not show a dialog or stop
  /// sync.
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
    // Only a web link: the button must not open a file path or an app
    // scheme someone typed by mistake.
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

/// What the app should tell the user about updates.
enum UpdateLevel {
  /// Nothing to show.
  none,

  /// A newer version exists; the user may update later.
  optional,

  /// This build is below `min_build`: it must update before it syncs again.
  required,
}

/// Checks for a newer release and keeps the "must update" state. At most one
/// small read a day; without network only a "must update" seen before blocks.
class UpdateService {
  static final UpdateService _instance = UpdateService._();
  factory UpdateService() => _instance;
  UpdateService._();

  /// This build's number. `flutter build --build-number N` sets it; runs
  /// without it (tests, `flutter run`) count as build 1.
  static const int currentBuild =
      int.fromEnvironment('FLUTTER_BUILD_NUMBER', defaultValue: 1);

  /// How often the server is asked.
  static const Duration checkEvery = Duration(hours: 24);

  /// Longest wait for the server: the check runs in the background, but a
  /// hung request must not keep a future alive for minutes.
  static const Duration timeout = Duration(seconds: 10);

  // `sync_` keys are left out of backups (BackupService.isBackedUpKey):
  // this state belongs to one installed build, not to the user's data.
  static const _rowKey = 'sync_app_release_row_v1';
  static const _checkedKey = 'sync_app_release_checked_ms_v1';
  static const _minBuildKey = 'sync_app_release_min_build_v1';
  static const _skippedKey = 'sync_app_release_skipped_build_v1';

  /// True while this build is below the server's `min_build`. SyncService
  /// and CloudKvService send and fetch nothing then: an old build must not
  /// write data in a format that newer builds changed.
  final ValueNotifier<bool> syncBlocked = ValueNotifier(false);

  /// The decision for [release]: below `min_build` required (cannot be
  /// skipped); none when up to date, without a link (not web) or put off with
  /// "Later".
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

  /// The `app_release.platform` of this device, or null where there is no
  /// release (macOS, Linux, iOS).
  static String? platformKey() {
    if (kIsWeb) return 'web';
    try {
      if (Platform.isAndroid) return 'android';
      if (Platform.isWindows) return windowsKey(Platform.version);
    } catch (_) {}
    return null;
  }

  /// The Dart VM version ends with the target, for example
  /// `... on "windows_arm64"`. Everything that is not arm64 is x64 (x86
  /// Windows has no Flutter build).
  @visibleForTesting
  static String windowsKey(String dartVersion) =>
      dartVersion.contains('windows_arm64') ? 'windows-arm64' : 'windows-x64';

  /// Restores the saved "must update" state at start, before sync starts.
  /// Local read only.
  Future<void> loadBlock() async {
    try {
      final p = await SharedPreferences.getInstance();
      syncBlocked.value = currentBuild < (p.getInt(_minBuildKey) ?? 0);
    } catch (_) {
      syncBlocked.value = false;
    }
  }

  /// Asks the server at most once per [checkEvery]. Never throws. [platform]:
  /// for tests.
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
          // A clock set back must not stop the checks for good.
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

  /// "Later" on an optional update: not asked again until a newer build.
  Future<void> skip(int build) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(_skippedKey, build);
    } catch (_) {}
  }

  /// The server row of [platform]. Returns null when the server could not
  /// be asked (no config, no network, error): the cache is then kept.
  /// Returns `(true, null)` when the server has no valid row.
  @visibleForTesting
  Future<(bool, ReleaseInfo?)?> fetchRow(String platform) async {
    final SupabaseClient client;
    try {
      client = Supabase.instance.client;
    } catch (_) {
      return null; // Supabase not configured in this build.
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
      // An older server without the table, or no network.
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
