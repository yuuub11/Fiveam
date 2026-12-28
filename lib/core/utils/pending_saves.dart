import 'dart:async';

import 'package:flutter/foundation.dart';
import 'error_log.dart';

class PendingSaves {
  PendingSaves._();

  static final Set<Future<void> Function()> _jobs = {};

  static void add(Future<void> Function() job) => _jobs.add(job);

  static void remove(Future<void> Function() job) => _jobs.remove(job);

  static Future<void> flushAll({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (_jobs.isEmpty) return;
    final runs = [
      for (final job in _jobs.toList())
        Future.sync(job).catchError((Object e) {
          ErrorLog.note('PENDING SAVE', e);
        }),
    ];
    try {
      await Future.wait(runs).timeout(timeout);
    } on TimeoutException {
      debugPrint('[PENDING SAVE] timeout');
    }
  }
}
