import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/device_calendar_gateway.dart';
import 'package:daily_tracker_app/data/services/google_calendar_rest.dart';
import 'package:daily_tracker_app/data/services/google_token_manager.dart';
import 'package:daily_tracker_app/data/services/phone_calendar_service.dart';
import 'package:daily_tracker_app/data/services/phone_event_ids.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'calendar_stage4_test.dart' show FakeGateway;

class FakeGoogle {
  final events = <String, Map<String, dynamic>>{};
  bool online = true;
  int requests = 0;

  List<String> get shown => [
        for (final e in events.values)
          if (e['status'] != 'cancelled') '${e['summary']}',
      ]..sort();

  void userDeletes(String title) => events.values
      .firstWhere((e) => e['summary'] == title)['status'] = 'cancelled';

  http.Response _json(Object o, [int code = 200]) => http.Response(
      jsonEncode(o), code,
      headers: {'content-type': 'application/json; charset=utf-8'});

  Future<http.Response> handle(http.Request r) async {
    if (!online) throw http.ClientException('offline');
    requests++;
    final last = r.url.pathSegments.last;
    final id = last == 'events' ? null : last;
    switch (r.method) {
      case 'POST':
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        if (events.containsKey(body['id'])) return _json({}, 409);
        return _json(events['${body['id']}'] = {...body, 'status': 'confirmed'});
      case 'PATCH':
        final e = events[id];
        if (e == null) return _json({}, 404);
        e.addAll(jsonDecode(r.body) as Map<String, dynamic>);
        return _json(e);
      case 'DELETE':
        final e = events[id];
        if (e == null) return _json({}, 404);
        if (e['status'] == 'cancelled') return _json({}, 410);
        e['status'] = 'cancelled';
        return http.Response('', 204);
    }
    return _json({'items': []});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = TasksStorageService();
  late FakeGoogle google;
  late FakeGateway phone;

  ScheduleSlotItem slot(String id, {String? title, String start = '12:00'}) =>
      ScheduleSlotItem(
        id: id,
        logicalDate: '2026-12-18',
        startTime: start,
        endTime: '13:00',
        title: title ?? 'Plan $id',
        category: '',
        iconCodePoint: 0,
        colorHex: '#4F6BFF',
      );

  TaskItem task(String id, {DateTime? deadline}) => TaskItem(
        id: id,
        title: 'Task $id',
        logicalDate: '2026-12-18',
        deadline: deadline,
        updatedAt: DateTime(2026, 12, 18, 9),
      );

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  Future<void> target(String t) async {
    final google = t == 'google';
    await SettingsService().saveSettings(SettingsService()
        .cachedSettings
        .copyWith(
          calendarSyncTarget: t,
          googleCalendarSync: t != 'none',
          googleCalendarConnected: google,
          googleCalendarEmail: 'a@b.c',
          googleCalendarAccessToken: 'tok',
        ));
    if (google) GoogleTokenManager().markGood('tok', const Duration(hours: 1));
  }

  Future<void> restart() async {
    await store.outboxForTest.saved;
    await store.reloadFromStorage();
  }

  Future<Map> taskIds() async => jsonDecode((await SharedPreferences
          .getInstance())
      .getString('task_calendar_event_ids_v1') ??
      '{}') as Map;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    RecordStore.useInMemorySqliteForTest(true);
    PhoneEventIds.shared.forgetForTest();
    LogicalDateHelper.clock = () => DateTime(2026, 12, 18, 10);
    google = FakeGoogle();
    GoogleCalendarRest.useClientForTest(MockClient(google.handle),
        token: (_) async => 'tok');
    GoogleCalendarRest.backoffScale = 0;
    DeviceCalendarGateway.instance = phone = FakeGateway();
    await SettingsService().getSettings();
    await target('google');
    await store.clearAll();
  });

  tearDown(() async {
    await settle();
    await store.clearAll();
    await target('none');
    PhoneCalendarService.supportedForTest = false;
    GoogleCalendarRest.resetForTest();
    GoogleCalendarRest.backoffScale = 1;
    GoogleTokenManager().forgetGood();
    LogicalDateHelper.clock = DateTime.now;
    RecordStore.useInMemorySqliteForTest(false);
  });

  group('tasks stay out of the calendar', () {
    for (final t in ['google', 'device']) {
      test('$t: a sync sends the plan item, not the tasks', () async {
        PhoneCalendarService.supportedForTest = t == 'device';
        await target(t);
        await store.addTask(task('a'));
        await store.addTask(task('b', deadline: DateTime(2026, 12, 19, 18)));
        await store.addScheduleSlot(slot('1'));
        await settle();
        expect(await store.syncPlanWithDeviceCalendar(), 1);
        final titles = t == 'google'
            ? google.shown
            : [for (final e in phone.stored.values) e.title];
        expect(titles, ['Plan 1']);
      });
    }

    test('google: old task events go by their saved ids, others stay',
        () async {
      google.events.addAll({
        'evtaska': {'summary': 'Task a', 'status': 'confirmed'},
        'evtaskb': {'summary': 'Task b', 'status': 'confirmed'},
        'mine': {'summary': 'Task a', 'status': 'confirmed'},
      });
      await (await SharedPreferences.getInstance()).setString(
          'task_calendar_event_ids_v1',
          jsonEncode({'a': 'evtaska', 'gone': 'evtaskb'}));
      google.online = false;
      await store.flushCalendarOutbox(force: true);
      expect(await taskIds(), hasLength(2));
      google.online = true;
      await store.flushCalendarOutbox(force: true);
      expect(google.shown, ['Task a']);
      expect(google.events['mine']!['status'], 'confirmed');
      expect(await taskIds(), isEmpty);
      final n = google.requests;
      await store.flushCalendarOutbox(force: true);
      expect(google.requests, n);
    });

    test('phone: only the events the app made for tasks go', () async {
      PhoneCalendarService.supportedForTest = true;
      await target('device');
      DeviceEventDraft draft(String title, [String? note]) => DeviceEventDraft(
          calendarId: '1',
          title: title,
          description: note,
          start: DateTime(2026, 12, 18, 10),
          end: DateTime(2026, 12, 18, 11));
      final made = await phone.createEvent(draft('Task a', 'Fiveam Calendar Sync'));
      await PhoneEventIds.shared.put('temp_task_slot_a', made!, '2026-12-18');
      final older =
          await phone.createEvent(draft('Task b', 'Fiveam Calendar Sync'));
      final foreign = await phone.createEvent(draft('Dentist'));
      await (await SharedPreferences.getInstance()).setString(
          'task_calendar_event_ids_v1',
          jsonEncode({'a': made, 'b': older, 'c': foreign}));
      await store.flushCalendarOutbox(force: true);
      expect([for (final e in phone.stored.values) e.title], ['Dentist']);
      expect(await taskIds(), isEmpty);
    });
  });

  group('the list of event numbers moved to a new phone', () {
    setUp(() async {
      PhoneCalendarService.supportedForTest = true;
      await target('device');
      PhoneEventIds.phoneId = () async => 'old';
    });
    tearDown(() => PhoneEventIds.phoneId = () async => null);

    test('a task clean-up does not touch an event of the user', () async {
      final dentist = await phone.createEvent(DeviceEventDraft(
          calendarId: '1',
          title: 'Dentist',
          start: DateTime(2026, 12, 18, 10),
          end: DateTime(2026, 12, 18, 11)));
      await PhoneEventIds.shared
          .put('temp_task_slot_a', dentist!, '2026-12-18');
      await (await SharedPreferences.getInstance()).setString(
          'task_calendar_event_ids_v1', jsonEncode({'a': dentist}));
      for (final id in ['old', 'new']) {
        PhoneEventIds.phoneId = () async => id;
        PhoneEventIds.shared.forgetForTest();
        await store.flushCalendarOutbox(force: true);
        expect(phone.deleted, isEmpty);
      }
    });

    test('plan items get into the new calendar', () async {
      await store.addScheduleSlot(slot('1'));
      await settle();
      phone.stored.clear();
      PhoneEventIds.phoneId = () async => 'new';
      PhoneEventIds.shared.forgetForTest();
      await store.syncPlanWithDeviceCalendar();
      expect([for (final e in phone.stored.values) e.title], ['Plan 1']);
    });
  });

  group('an event the user deleted', () {
    for (final t in ['google', 'device']) {
      late List<String> Function() titles;
      late void Function() userDeletes;

      Future<void> planOne() async {
        PhoneCalendarService.supportedForTest = t == 'device';
        await target(t);
        titles = () => t == 'google'
            ? google.shown
            : [for (final e in phone.stored.values) e.title];
        userDeletes = () =>
            t == 'google' ? google.userDeletes('Plan 1') : phone.stored.clear();
        await store.addScheduleSlot(slot('1'));
        await settle();
        expect(titles(), ['Plan 1']);
      }

      test('$t: does not come back on sync or after a restart', () async {
        await planOne();
        userDeletes();
        await store.syncPlanWithDeviceCalendar();
        expect(titles(), isEmpty);
        await restart();
        await store.syncPlanWithDeviceCalendar();
        await store.flushCalendarOutbox(force: true);
        await settle();
        expect(titles(), isEmpty);
        expect(store.slotById('1'), isNotNull);
      });

      test('$t: a new name or "done" does not bring it back, a new time does',
          () async {
        await planOne();
        userDeletes();
        await store
            .updateScheduleSlot(store.slotById('1')!.copyWith(title: 'New'));
        await settle();
        await store
            .updateScheduleSlot(store.slotById('1')!.copyWith(isDone: true));
        await settle();
        expect(titles(), isEmpty);
        await store.updateScheduleSlot(
            store.slotById('1')!.copyWith(startTime: '12:30'));
        await settle();
        expect(titles(), ['New']);
        await store.syncPlanWithDeviceCalendar();
        expect(titles(), ['New']);
      });

      test('$t: undo of a delete in the app returns the event', () async {
        await planOne();
        final s = store.slotById('1')!;
        await store.deleteScheduleSlot('1');
        await settle();
        expect(titles(), isEmpty);
        await store.addScheduleSlot(s);
        await settle();
        expect(titles(), ['Plan 1']);
      });
    }

    test('google: the other device does not bring it back', () async {
      await store.addScheduleSlot(slot('1'));
      await settle();
      google.userDeletes('Plan 1');
      final s = store.slotById('1')!;
      await store.clearAll();
      await store.applyRemoteSlot(s);
      await store.syncPlanWithDeviceCalendar();
      expect(google.shown, isEmpty);
      await store.clearAll();
      await store.applyRemoteSlot(slot('1'));
      await store.syncPlanWithDeviceCalendar();
      expect(google.shown, isEmpty);
    });

    test('google: a new time set offline returns the event after a restart',
        () async {
      await store.addScheduleSlot(slot('1'));
      await settle();
      google.userDeletes('Plan 1');
      await store.syncPlanWithDeviceCalendar();
      google.online = false;
      await store.updateScheduleSlot(
          store.slotById('1')!.copyWith(startTime: '12:30'));
      await settle();
      await restart();
      google.online = true;
      await store.flushCalendarOutbox(force: true);
      await settle();
      expect(google.shown, ['Plan 1']);
    });

    test('google: a sync ends the queued write and its right to restore',
        () async {
      await store.addScheduleSlot(slot('1'));
      await settle();
      google.userDeletes('Plan 1');
      google.online = false;
      await store.updateScheduleSlot(
          store.slotById('1')!.copyWith(startTime: '12:30'));
      await settle();
      google.online = true;
      await store.syncPlanWithDeviceCalendar();
      expect(google.shown, ['Plan 1']);
      google.userDeletes('Plan 1');
      await store.flushCalendarOutbox(force: true);
      await settle();
      expect(google.shown, isEmpty);
    });

    test('the app reminds of the item itself', () async {
      await store.addScheduleSlot(slot('1'));
      await settle();
      expect(store.calendarReminds('1'), isTrue);
      google.userDeletes('Plan 1');
      await store.syncPlanWithDeviceCalendar();
      expect(store.calendarReminds('1'), isFalse);
    });
  });
}
