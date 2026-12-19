import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/calendar_outbox.dart';
import 'package:daily_tracker_app/data/services/google_calendar_rest.dart';
import 'package:daily_tracker_app/data/services/google_token_manager.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = TasksStorageService();
  var online = false;
  final calls = <String>[];

  ScheduleSlotItem slot(String id) => ScheduleSlotItem(
        id: id,
        logicalDate: '2026-12-18',
        startTime: '12:00',
        endTime: '13:00',
        title: 'Item $id',
        category: '',
        iconCodePoint: 0,
        colorHex: '#4F6BFF',
      );

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    LogicalDateHelper.clock = () => DateTime(2026, 12, 18, 10);
    online = false;
    calls.clear();
    GoogleCalendarRest.useClientForTest(
      MockClient((r) async {
        if (!online) throw http.ClientException('offline');
        calls.add(r.method);
        return http.Response(jsonEncode({'id': 'evabc1'}), 200);
      }),
      token: (_) async => 'tok',
    );
    await SettingsService().getSettings();
    await SettingsService().saveSettings(SettingsService()
        .cachedSettings
        .copyWith(
          calendarSyncTarget: 'google',
          googleCalendarSync: true,
          googleCalendarConnected: true,
          googleCalendarEmail: 'a@b.c',
          googleCalendarAccessToken: 'tok',
        ));
    GoogleTokenManager().markGood('tok', const Duration(hours: 1));
    await store.clearAll();
  });

  tearDown(() async {
    await store.clearAll();
    await SettingsService().saveSettings(SettingsService()
        .cachedSettings
        .copyWith(calendarSyncTarget: 'none', googleCalendarSync: false));
    GoogleCalendarRest.resetForTest();
    GoogleTokenManager().forgetGood();
    LogicalDateHelper.clock = DateTime.now;
    RecordStore.useInMemorySqliteForTest(false);
  });

  /// A restart: the queue is read from storage again.
  Future<void> restart() async {
    await store.outboxForTest.saved;
    await store.reloadFromStorage();
  }

  test('an item made offline reaches the calendar after a restart', () async {
    await store.addScheduleSlot(slot('s1'));
    await settle();
    await restart();
    expect(store.outboxForTest.writes, ['s1']);

    online = true;
    await store.flushCalendarOutbox(force: true);
    expect(calls, ['POST']);
    expect(store.slotById('s1')!.calendarEventId, 'evabc1');
    expect(store.outboxForTest.writes, isEmpty);
  });

  test('an event deleted offline is deleted after a restart', () async {
    await store.applyRemoteSlot(slot('s1').copyWith(calendarEventId: 'evabc1'));
    await store.deleteScheduleSlot('s1');
    await settle();
    await restart();
    expect(store.outboxForTest.deletes.keys, ['evabc1']);

    online = true;
    await store.flushCalendarOutbox(force: true);
    expect(calls, ['DELETE']);
    expect(store.outboxForTest.deletes, isEmpty);
  });

  test('an undo of an offline delete keeps the event', () async {
    final s = slot('s1').copyWith(calendarEventId: 'evabc1');
    await store.applyRemoteSlot(s);
    await store.deleteScheduleSlot('s1');
    await settle();
    await store.addScheduleSlot(s);
    await settle();
    expect(store.outboxForTest.deletes, isEmpty);

    online = true;
    await store.flushCalendarOutbox(force: true);
    expect(calls, ['PATCH']);
  });

  test('a flush offline stops after three failures', () async {
    for (var i = 0; i < 6; i++) {
      store.outboxForTest
          .addDelete('evabc$i', slotId: 's$i', day: '2026-12-18');
    }
    await store.flushCalendarOutbox(force: true);
    expect(store.outboxForTest.deletes.length, 6);
  });

  test('old and broken entries are dropped on load', () async {
    final now = DateTime(2026, 12, 18);
    int ago(int d) => now.subtract(Duration(days: d)).millisecondsSinceEpoch;
    await RecordStore.writeText(
      CalendarOutbox.key,
      jsonEncode({
        'writes': {'new': ago(1), 'old': ago(31), 'bad': 'x'},
        'deletes': {
          'ev1': {'slot': 's', 'day': 'd', 'at': ago(2)},
          'ev2': {'slot': 's', 'at': ago(2)},
          'ev3': 5,
        },
      }),
    );
    final box = CalendarOutbox();
    await box.load(now: now);
    expect(box.writes, ['new']);
    expect(box.deletes.keys, ['ev1']);
  });
}
