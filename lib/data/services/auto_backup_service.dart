import 'dart:io';

import 'package:flutter/foundation.dart';
import '../../core/utils/time_format.dart';

import '../../core/utils/error_log.dart';
import 'app_data_service.dart';
import 'local_copies.dart';
import 'habits_storage_service.dart';
import 'tasks_storage_service.dart';

/// One automatic backup file.
@immutable
class AutoBackup {
  const AutoBackup(this.file, this.madeAt);
  final File file;

  /// When it was made (UTC, from the file name).
  final DateTime madeAt;
}

/// Weekly automatic backups in the app's private folder (no tokens or keys),
/// the newest [keep] files. After a damaged database the app restores the
/// newest one. Not on the web.
class AutoBackupService {
  static final AutoBackupService _instance = AutoBackupService._();
  factory AutoBackupService() => _instance;
  AutoBackupService._();

  /// How many backup files stay (about a month of weekly backups).
  static const keep = 4;

  /// How often a backup is made.
  static const every = Duration(days: 7);

  static const _prefix = LocalCopies.backupPrefix;
  static const _suffix = '.json';

  /// True where automatic backups are made (not on the web).
  static bool get supported => LocalCopies.supported;

  /// "2026-12-08T13-05-00": a file name part without ":" (not allowed on
  /// Windows) that sorts by time.
  @visibleForTesting
  static String stampOf(DateTime t) {
    final u = t.toUtc();
    return '${u.year.toString().padLeft(4, '0')}-${pad2(u.month)}-${pad2(u.day)}'
        'T${pad2(u.hour)}-${pad2(u.minute)}-${pad2(u.second)}';
  }

  @visibleForTesting
  static DateTime? timeOfName(String name) {
    if (!name.startsWith(_prefix) || !name.endsWith(_suffix)) return null;
    final s = name.substring(_prefix.length, name.length - _suffix.length);
    if (s.length != 19 || s[10] != 'T') return null;
    return DateTime.tryParse(
        '${s.substring(0, 10)}T${s.substring(11).replaceAll('-', ':')}Z');
  }

  /// The backups, newest first.
  Future<List<AutoBackup>> list() async {
    final d = await LocalCopies.dir();
    if (d == null || !await d.exists()) return const [];
    final out = <AutoBackup>[];
    await for (final e in d.list()) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      final t = timeOfName(name);
      if (t != null) out.add(AutoBackup(e, t));
    }
    out.sort((a, b) => b.madeAt.compareTo(a.madeAt));
    return out;
  }

  /// Makes a backup when the newest is [every] old or there is none. Not after
  /// a failed read: an empty backup would push out a good one. Never throws.
  Future<bool> maybeBackup({DateTime? now}) async {
    if (!supported) return false;
    try {
      final t = now ?? DateTime.now();
      final newest = (await list()).firstOrNull;
      // A clock set back counts as due: the backup must not stop for good.
      if (newest != null &&
          !t.isBefore(newest.madeAt) &&
          t.difference(newest.madeAt) < every) {
        final d = await LocalCopies.dir();
        if (d != null) await _deleteStrayTmpFiles(d);
        return false;
      }
      return await backupNow(now: t) != null;
    } catch (e, st) {
      ErrorLog.record(e, st);
      return false;
    }
  }

  /// Writes a backup now (then keeps the newest [keep]). Null when the
  /// stores failed to read or there is no folder.
  Future<File?> backupNow({DateTime? now}) async {
    if (TasksStorageService().loadFailed ||
        HabitsStorageService().loadFailed) {
      return null;
    }
    final d = await LocalCopies.dir();
    if (d == null) return null;
    final json = await AppDataService().exportFullBackupJson();
    final path =
        '${d.path}${Platform.pathSeparator}$_prefix${stampOf(now ?? DateTime.now())}$_suffix';
    // Written to a temporary name first: a crash mid-write leaves no half
    // file with a backup name.
    final tmp = File('$path.tmp');
    final File file;
    try {
      await tmp.writeAsString(json, flush: true);
      file = await tmp.rename(path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
    await _prune();
    return file;
  }

  Future<void> _prune() async {
    final all = await list();
    for (final b in all.skip(keep)) {
      try {
        await b.file.delete();
      } catch (_) {}
    }
    final d = await LocalCopies.dir();
    if (d != null) await _deleteStrayTmpFiles(d);
  }

  Future<void> _deleteStrayTmpFiles(Directory d) async {
    try {
      await for (final e in d.list()) {
        if (e is File && e.path.endsWith('$_suffix.tmp')) {
          try {
            await e.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Restores [b] (AppDataService: a failed restore puts the data from
  /// before it back). Returns true on success.
  Future<bool> restore(AutoBackup b) async {
    try {
      return await AppDataService()
          .restoreFullBackupJson(await b.file.readAsString(), restampAndPush: false);
    } catch (e, st) {
      ErrorLog.record(e, st);
      return false;
    }
  }

  /// Restores the newest backup that restores; returns its time, or null
  /// when there is none (or none restores).
  Future<DateTime?> restoreNewest() async {
    for (final b in await list()) {
      if (await restore(b)) return b.madeAt;
    }
    return null;
  }
}
