// Entry point of the emulator test (tool/ci/android_smoke.py): the real app
// plus test data. Never a release target.
import 'dart:async';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/android_widget_service.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/main.dart' as app;
import 'package:daily_tracker_app/presentation/screens/welcome_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  app.main();
  try {
    await _seed();
  } catch (e, st) {
    debugPrint('SMOKE failed: $e\n$st');
  }
}

Future<void> _seed() async {
  while (!AlarmService.isReady) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool('smoke_seeded') ?? false) {
    debugPrint('SMOKE reopened');
    return;
  }
  await prefs.setBool('smoke_seeded', true);
  await WelcomeGate.finish();

  final store = TasksStorageService();
  await store.init();
  final today = LogicalDateHelper.currentLogicalDate();
  ScheduleSlotItem slot(String id, String title, DateTime day,
          {String start = '05:10', String end = '05:40', int alarm = 0}) =>
      ScheduleSlotItem(
        id: id,
        logicalDate: LogicalDateHelper.formatKey(day),
        startTime: start,
        endTime: end,
        title: title,
        category: 'Smoke',
        iconCodePoint: 0xe5f9,
        colorHex: '#4F6BFF',
        alarmEnabled: alarm != 0,
        alarmId: alarm,
      );
  await store.addScheduleSlots([
    slot('smoke_today', 'Smoke today', today),
    slot('smoke_next', 'Smoke tomorrow', LogicalDateHelper.addDays(today, 1)),
    // Real plan items: the app drops alarms that belong to nothing.
    slot('smoke_closed', 'Smoke alarm closed', today,
        start: '10:00', end: '10:10', alarm: 990001),
    slot('smoke_reboot', 'Smoke alarm reboot', today,
        start: '14:30', end: '14:40', alarm: 990002),
  ]);
  await AndroidWidgetService().updateScheduleWidget();

  final locked = await DeepWorkService()
      .startLockOverlay(timeStr: '7', durationMinutes: 7);
  debugPrint('SMOKE ready lock=$locked');
}
