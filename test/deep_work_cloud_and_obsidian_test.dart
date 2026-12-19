import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/obsidian_sync_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ObsidianSyncService filters Deep Work sessions by logical day (05:00)',
      () {
    final prevDay = LogicalDateHelper.dayStartHour;
    LogicalDateHelper.dayStartHour = 5;
    addTearDown(() => LogicalDateHelper.dayStartHour = prevDay);

    final svc = ObsidianSyncService();
    final targetDate = DateTime(2026, 12, 11);
    final md = svc.generateDailyReportMarkdown(
      date: targetDate,
      dayStartHour: 5,
      habits: const [],
      habitLogs: const [],
      deepWorkSessions: [
        // 04:30 on Dec 11 -> logical day Dec 10 (excluded)
        DeepWorkSession(
          id: 'early',
          startedAt: DateTime(2026, 12, 11, 4, 0),
          endedAt: DateTime(2026, 12, 11, 4, 30),
          durationMinutes: 30,
          completedMinutes: 30,
          isCompleted: true,
          taskGoal: 'Yesterday night',
        ),
        // 06:00 on Dec 11 -> logical day Dec 11 (included)
        DeepWorkSession(
          id: 'morning',
          startedAt: DateTime(2026, 12, 11, 5, 30),
          endedAt: DateTime(2026, 12, 11, 6, 0),
          durationMinutes: 30,
          completedMinutes: 30,
          isCompleted: true,
          taskGoal: 'Morning focus',
        ),
        // 02:00 on Dec 12 -> logical day Dec 11 (included)
        DeepWorkSession(
          id: 'late',
          startedAt: DateTime(2026, 12, 12, 1, 15),
          endedAt: DateTime(2026, 12, 12, 2, 0),
          durationMinutes: 45,
          completedMinutes: 45,
          isCompleted: true,
          taskGoal: 'Late focus',
        ),
      ],
    );

    expect(md, contains('Morning focus'));
    expect(md, contains('Late focus'));
    expect(md, isNot(contains('Yesterday night')));
    expect(md, contains(': 2'));
    expect(md, contains(': 75 '));
  });
}
