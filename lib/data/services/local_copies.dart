import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/utils/error_log.dart';

class LocalCopies {
  LocalCopies._();

  static const backupPrefix = 'fiveam-auto-';

  @visibleForTesting
  static Directory? dirForTest;

  static bool get supported => !kIsWeb || dirForTest != null;

  static Future<Directory?> dir() async {
    if (dirForTest != null) return dirForTest;
    if (kIsWeb) return null;
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}backups');
    await d.create(recursive: true);
    return d;
  }

  static Future<bool> deleteAll() async {
    if (!supported) return true;
    if (dirForTest == null &&
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return true;
    }
    var ok = true;
    try {
      final backups = await dir();
      final data = dirForTest ?? await getApplicationSupportDirectory();
      const dbCopies = ['fiveam.db.broken-', 'fiveam.db.pre-v'];
      for (final (folder, prefixes) in [
        (backups!, const [backupPrefix, ...dbCopies]),
        if (data.path != backups.path) (data, dbCopies),
      ]) {
        await for (final e in folder.list()) {
          if (e is! File) continue;
          final name = e.uri.pathSegments.last;
          if (!prefixes.any(name.startsWith)) continue;
          try {
            await e.delete();
          } catch (err, st) {
            ErrorLog.record(err, st);
            ok = false;
          }
        }
      }
    } catch (e, st) {
      ErrorLog.record(e, st);
      ok = false;
    }
    return ok;
  }
}
