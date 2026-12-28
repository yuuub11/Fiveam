import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';

/// The old best-streak rule, day by day with DateTime (the oracle).
int _bestStreakSlow(
  Set<String> done,
  List<int> activeDays,
  DateTime today, {
  Set<String> covered = const {},
}) {
  final days = done.map(DateTime.parse).toList()..sort();
  if (days.isEmpty) return 0;
  final end = DateTime.utc(today.year, today.month, today.day);
  var best = 0, run = 0;
  for (var d = DateTime.utc(days.first.year, days.first.month, days.first.day);
      !d.isAfter(end);
      d = d.add(const Duration(days: 1))) {
    if (!activeDays.contains(d.weekday)) continue;
    final key = LogicalDateHelper.formatKey(d);
    if (done.contains(key)) {
      run++;
      if (run > best) best = run;
    } else if (d != end && !covered.contains(key)) {
      run = 0;
    }
  }
  return best;
}

void main() {
  test('day numbers and weekdays match DateTime for 1999..2101', () {
    for (var d = DateTime.utc(1999, 1, 1);
        d.isBefore(DateTime.utc(2101, 1, 1));
        d = d.add(const Duration(days: 1))) {
      final n = HabitsStorageService.dayNumber(d.year, d.month, d.day);
      expect(n, d.millisecondsSinceEpoch ~/ 86400000);
      expect(HabitsStorageService.weekdayOfDayNumber(n), d.weekday);
      expect(HabitsStorageService.dayNumberOfKey(LogicalDateHelper.formatKey(d)),
          n);
    }
  });

  test('bad keys give no day number', () {
    for (final k in [
      '',
      '2026-1-01',
      '2026-13-01',
      '2026-02-30',
      '2025-02-29',
      '20a6-01-01',
      '2026/01/01',
    ]) {
      expect(HabitsStorageService.dayNumberOfKey(k), isNull, reason: k);
    }
    expect(HabitsStorageService.dayNumberOfKey('2024-02-29'), isNotNull);
  });

  test('best streak equals the day-by-day rule on random histories', () {
    final rnd = Random(7);
    final today = DateTime(2026, 11, 17);
    for (var round = 0; round < 200; round++) {
      final done = <String>{};
      final covered = <String>{};
      final start = DateTime(2025, 1, 1);
      for (var i = 0; i < 700; i++) {
        final key = LogicalDateHelper.formatKey(
            DateTime(start.year, start.month, start.day + i));
        final r = rnd.nextDouble();
        if (r < 0.7) {
          done.add(key);
        } else if (r < 0.8) {
          covered.add(key);
        }
      }
      final active = [
        for (var w = 1; w <= 7; w++)
          if (rnd.nextDouble() < 0.8 || w == 1) w,
      ];
      expect(
        HabitsStorageService.streaksOf(done, active, today, paused: {
          for (final k in covered) HabitsStorageService.dayNumberOfKey(k)!,
        }).best,
        _bestStreakSlow(done, active, today, covered: covered),
      );
    }
  });
}
