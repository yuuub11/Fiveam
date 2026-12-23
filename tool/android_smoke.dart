// Entry point of the emulator test (tool/ci/android_smoke.py): the real app
// plus test data. Never a release target.
import 'dart:async';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/android_widget_service.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/main.dart' as app;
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

  final store = TasksStorageService();
  await store.init();
  final today = LogicalDateHelper.currentLogicalDate();
  ScheduleSlotItem slot(String id, String title, DateTime day) =>
      ScheduleSlotItem(
        id: id,
        logicalDate: LogicalDateHelper.formatKey(day),
        startTime: '05:10',
        endTime: '05:40',
        title: title,
        category: 'Smoke',
        iconCodePoint: 0xe5f9,
        colorHex: '#4F6BFF',
        alarmEnabled: false,
        alarmId: 0,
      );
  await store.addScheduleSlots([
    slot('smoke_today', 'Smoke today', today),
    slot('smoke_next', 'Smoke tomorrow', LogicalDateHelper.addDays(today, 1)),
  ]);
  await AndroidWidgetService().updateScheduleWidget();

  final now = DateTime.now();
  await AlarmService().scheduleAlarm(
      alarmId: 990001,
      title: 'Smoke alarm closed',
      body: 'App closed',
      scheduledTime: now.add(const Duration(minutes: 90)));
  await AlarmService().scheduleAlarm(
      alarmId: 990002,
      title: 'Smoke alarm reboot',
      body: 'After a reboot',
      scheduledTime: now.add(const Duration(hours: 6)));

  final locked = await DeepWorkService()
      .startLockOverlay(timeStr: '4', durationMinutes: 4);
  debugPrint('SMOKE ready lock=$locked');
}
