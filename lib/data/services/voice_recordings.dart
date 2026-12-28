import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/utils/error_log.dart';

class VoiceRecordings {
  VoiceRecordings._();

  static const prefix = 'gemini_rec_';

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
        } catch (e, st) {
          ErrorLog.note('VOICE CLEANUP', e, st);
        }
      }
    } catch (e) {
      ErrorLog.note('VOICE CLEANUP', e);
    }
    return n;
  }
}
