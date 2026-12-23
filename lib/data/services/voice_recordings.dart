import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/utils/error_log.dart';

/// Voice recordings live in the temp folder only while they are sent. The
/// voice sheet deletes each one, but a crash or a killed app leaves it
/// there: the app start removes those left behind.
class VoiceRecordings {
  VoiceRecordings._();

  static const prefix = 'gemini_rec_';

  /// Deletes recordings older than [age] in the temp folder (a recording
  /// in progress is younger). Returns how many were deleted.
  static Future<int> cleanOld({
    Duration age = const Duration(hours: 1),
    Directory? dir,
    DateTime? now,
  }) async {
    if (kIsWeb) return 0;
    var n = 0;
    try {
      final d = dir ?? await getTemporaryDirectory();
      if (!await d.exists()) return 0;
      final limit = (now ?? DateTime.now()).subtract(age);
      await for (final e in d.list(followLinks: false)) {
        if (e is! File) continue;
        final name = e.uri.pathSegments.isEmpty ? '' : e.uri.pathSegments.last;
        if (!name.startsWith(prefix)) continue;
        try {
          if ((await e.lastModified()).isBefore(limit)) {
            await e.delete();
            n++;
          }
        } catch (_) {}
      }
    } catch (e) {
      ErrorLog.note('VOICE CLEANUP', e);
    }
    return n;
  }
}
