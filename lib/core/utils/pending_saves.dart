import 'dart:async';

import 'package:flutter/foundation.dart';
import 'error_log.dart';

/// Saves that wait in a short timer (a debounce). When the app goes away
/// (the Windows window closes, Android moves the app to the background) the
/// timers would never fire, so [flushAll] runs them at once.
class PendingSaves {
  PendingSaves._();

  static final Set<Future<void> Function()> _jobs = {};

  /// Adds a job that runs its waiting save now (nothing when none waits).
  static void add(Future<void> Function() job) => _jobs.add(job);

  static void remove(Future<void> Function() job) => _jobs.remove(job);

  /// Runs every job; returns after [timeout] at most, so a slow network
  /// cannot keep a closing window open.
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
