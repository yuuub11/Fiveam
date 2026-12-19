import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SRE & Performance Optimization Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('HabitsStorageService keeps every habit day, however old', () async {
      final habitsService = HabitsStorageService();
      await habitsService.init();

      final now = DateTime.now();
      final freshLogDate = LogicalDateHelper.formatKey(now);
      // Create a stale log from 400 days ago (older than 365 days)
      final staleDate = now.subtract(const Duration(days: 400));
      final staleLogDate = LogicalDateHelper.formatKey(staleDate);

      final freshLog = HabitLogRecord(
        id: 'fresh_log',
        habitId: 'habit_1',
        logicalDate: freshLogDate,
      );

      final staleLog = HabitLogRecord(
        id: 'stale_log',
        habitId: 'habit_1',
        logicalDate: staleLogDate,
      );

      // Create a batch with more than 500 items including the stale log
      final logs = <HabitLogRecord>[freshLog, staleLog];
      for (int i = 0; i < 505; i++) {
        final recentDay = now.subtract(Duration(days: i % 100));
        logs.add(HabitLogRecord(
          id: 'log_$i',
          habitId: 'habit_1',
          logicalDate: LogicalDateHelper.formatKey(recentDay),
        ));
      }

      await habitsService.saveAllLogs(logs);

      // The user's decision (6 Dec 2026): no history is lost, old days stay.
      expect(habitsService.completedDateKeysView('habit_1'),
          containsAll([staleLogDate, freshLogDate]));
    });

    test('SyncService provides safe rate limiting and isolated configuration', () {
      final sync = SyncService();
      expect(sync.isConfigured, isFalse);
      expect(sync.checkSyncRateLimitSeconds(), 0);
    });

    test('Android ProGuard rules file exists and includes Flutter + plugin protections', () {
      final rulesFile = File('android/app/proguard-rules.pro');
      expect(rulesFile.existsSync(), isTrue);

      final content = rulesFile.readAsStringSync();
      expect(content.contains('io.flutter'), isTrue);
      expect(content.contains('flutterlocalnotifications'), isTrue);
      expect(content.contains('androidalarmmanager'), isTrue);
      // device_calendar left the app in stage 4: no rule for it any more.
      expect(content.contains('builttoroam'), isFalse);
      expect(content.contains('com.google.android.gms'), isTrue);
    });
  });
}
