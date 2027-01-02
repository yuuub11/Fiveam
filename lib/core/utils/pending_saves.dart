import 'dart:async';

import 'package:flutter/foundation.dart';
import 'error_log.dart';

class PendingSaves {
  PendingSaves._();

  static final Set<Future<void> Function()> _jobs = {};

  static void add(Future<void> Function() job) => _jobs.add(job);

  static void remove(Future<void> Function() job) => _jobs.remove(job);

  static Future<void>? _running;
  static Future<void>? _queued;

  static Future<void> flushAll({
    Duration timeout = const Duration(seconds: 3),
  }) {
    final current = _running;
    if (current == null) {
      final run = _flushOnce(timeout: timeout);
      _running = run;
      return run.whenComplete(() {
        if (identical(_running, run)) _running = null;
      });
    }
    final queued = _queued;
    if (queued != null) return queued;
    late final Future<void> next;
    next = current.then((_) {
      if (identical(_queued, next)) _queued = null;
      final run = _flushOnce(timeout: timeout);
      _running = run;
      return run.whenComplete(() {
        if (identical(_running, run)) _running = null;
      });
    });
    _queued = next;
    return next;
  }

  static Future<void> _flushOnce({required Duration timeout}) async {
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
