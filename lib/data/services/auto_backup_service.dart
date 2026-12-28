import 'dart:io';

import 'package:flutter/foundation.dart';
import '../../core/utils/time_format.dart';

import '../../core/utils/error_log.dart';
import 'app_data_service.dart';
import 'local_copies.dart';
import 'habits_storage_service.dart';
import 'tasks_storage_service.dart';

@immutable
class AutoBackup {
  const AutoBackup(this.file, this.madeAt);
  final File file;

  final DateTime madeAt;
}

class AutoBackupService {
  static final AutoBackupService _instance = AutoBackupService._();
  factory AutoBackupService() => _instance;
  AutoBackupService._();

  static const keep = 4;

  static const every = Duration(days: 7);

  static const _prefix = LocalCopies.backupPrefix;
  static const _suffix = '.json';

  static bool get supported => LocalCopies.supported;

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

  Future<bool> maybeBackup({DateTime? now}) async {
    if (!supported) return false;
    try {
      final t = now ?? DateTime.now();
      final newest = (await list()).firstOrNull;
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
    final tmp = File('$path.tmp');
    final File file;
    try {
      await tmp.writeAsString(json, flush: true);
      file = await tmp.rename(path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (e, st) {
        ErrorLog.note('AUTO BACKUP FILES', e, st);
      }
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
      } catch (e, st) {
        ErrorLog.note('AUTO BACKUP FILES', e, st);
      }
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
          } catch (e, st) {
            ErrorLog.note('AUTO BACKUP FILES', e, st);
          }
        }
      }
    } catch (e, st) {
      ErrorLog.note('AUTO BACKUP FILES', e, st);
    }
  }

  Future<bool> restore(AutoBackup b) async {
    try {
      return await AppDataService()
          .restoreFullBackupJson(await b.file.readAsString(), restampAndPush: false);
    } catch (e, st) {
      ErrorLog.record(e, st);
      return false;
    }
  }

  Future<DateTime?> restoreNewest() async {
    for (final b in await list()) {
      if (await restore(b)) return b.madeAt;
    }
    return null;
  }
}
