import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/device_calendar_gateway.dart';
import 'package:daily_tracker_app/data/services/google_calendar_rest.dart';
import 'package:daily_tracker_app/data/services/google_calendar_service.dart';
import 'package:daily_tracker_app/data/services/google_token_manager.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/phone_calendar_service.dart';
import 'package:daily_tracker_app/data/services/phone_event_ids.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeGateway extends DeviceCalendarGateway {
  final stored = <String, DeviceEventDraft>{};
  final created = <DeviceEventDraft>[];
  final updated = <String>[];
  final deleted = <String>[];
  bool failUpdates = false;
  int _next = 100;

  @override
  Future<bool> hasAccess() async => true;
  @override
  Future<bool> requestAccess() async => true;
  @override
  Future<List<DeviceCalendarInfo>?> calendars() async => const [
        DeviceCalendarInfo(
            id: '1',
            name: 'My calendar',
            accountType: 'com.samsung.android.calendar',
            isDefault: true),
        DeviceCalendarInfo(
            id: '2',
            name: 'user@gmail.com',
            accountName: 'user@gmail.com',
            accountType: 'com.google'),
      ];
  @override
  Future<String?> createCalendar(String name,
          {String? colorHex, String? accountName}) async =>
      'cal';
  @override
  Future<List<DeviceEventInfo>?> events(
          List<String> calendarIds, DateTime from, DateTime to) async =>
      [
        for (final e in stored.entries)
          DeviceEventInfo(
              id: e.key,
              calendarId: e.value.calendarId,
              title: e.value.title,
              description: e.value.description,
              start: e.value.start,
              end: e.value.end),
      ];
  @override
  Future<String?> createEvent(DeviceEventDraft draft) async {
    final id = '${_next++}';
    stored[id] = draft;
    created.add(draft);
    return id;
  }

  @override
  Future<DeviceUpdateResult> updateEvent(
      String eventId, DeviceEventDraft draft) async {
    if (failUpdates) return DeviceUpdateResult.failed;
    if (!stored.containsKey(eventId)) return DeviceUpdateResult.gone;
    stored[eventId] = draft;
    updated.add(eventId);
    return DeviceUpdateResult.updated;
  }

  @override
  Future<bool> deleteEvent(String eventId) async {
    deleted.add(eventId);
    stored.remove(eventId);
    return true;
  }
}

ScheduleSlotItem _slot({
  String id = 'slot_1',
  String title = 'Lab',
  String? calendarEventId,
  String? location,
  List<String> guests = const [],
  String? colorId,
  bool addMeet = false,
  String start = '10:00',
  String end = '11:00',
}) =>
    ScheduleSlotItem(
      id: id,
      logicalDate: '2026-10-21',
      startTime: start,
      endTime: end,
      title: title,
      category: 'Study',
      iconCodePoint: 0xe58b,
      colorHex: '#4F6BFF',
      isDone: false,
      alarmEnabled: true,
      calendarEventId: calendarEventId,
      location: location,
      guests: guests,
      colorId: colorId,
      addMeet: addMeet,
    );

StoredHabit _habit() => StoredHabit(
      id: 'h1',
      title: 'Run',
      category: 'Health',
      colorHex: '#4F6BFF',
      iconCodePoint: 0xe58b,
    );

Future<void> _target(String target, {bool connected = false}) async {
  final s = SettingsService();
  await s.saveSettings(s.cachedSettings.copyWith(
    calendarSyncTarget: target,
    googleCalendarSync: true,
    googleCalendarConnected: connected,
    googleCalendarEmail: connected ? 'user@gmail.com' : null,
    googleCalendarAccessToken: connected ? 'tok' : null,
  ));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeGateway phone;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SettingsService().forgetCache();
    PhoneEventIds.shared.forgetForTest();
    phone = FakeGateway();
    DeviceCalendarGateway.instance = phone;
    PhoneCalendarService.supportedForTest = true;
    LogicalDateHelper.clock = () => DateTime(2026, 10, 21, 12);
  });

  tearDown(() async {
    PhoneCalendarService.supportedForTest = false;
    GoogleCalendarRest.resetForTest();
    GoogleTokenManager().forgetGood();
    LogicalDateHelper.clock = DateTime.now;
    await SettingsService().saveSettings(SettingsService()
        .cachedSettings
        .copyWith(calendarSyncTarget: 'none', googleCalendarSync: false));
  });

  group('Google REST writes', () {
    test('PATCH sends empty location, guests and colour, so Google clears them',
        () async {
      final requests = <http.Request>[];
      GoogleCalendarRest.useClientForTest(
          MockClient((r) async {
            requests.add(r);
            return http.Response(jsonEncode({'id': 'abcde1'}), 200);
          }),
          token: (_) async => 'tok');
      final id = await GoogleCalendarRest().upsert(
        token: 'tok',
        fixedId: 'fixed1',
        knownId: 'abcde1',
        payload: GoogleCalendarService.slotPayload(_slot(), 10),
      );
      expect(id, 'abcde1');
      expect(requests.single.method, 'PATCH');
      expect(requests.single.url.queryParameters['conferenceDataVersion'], '1');
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['location'], '');
      expect(body['attendees'], isEmpty);
      expect(body.containsKey('colorId'), isTrue);
      expect(body['colorId'], isNull);
      expect(body['status'], 'confirmed');
    });

    test('a new event goes with its fixed id and without null fields',
        () async {
      final requests = <http.Request>[];
      GoogleCalendarRest.useClientForTest(MockClient((r) async {
        requests.add(r);
        return http.Response(jsonEncode({'id': 'fixed1'}), 200);
      }));
      final id = await GoogleCalendarRest().upsert(
        token: 'tok',
        fixedId: 'fixed1',
        payload: GoogleCalendarService.slotPayload(_slot(), 10),
        createOnly: GoogleCalendarService.slotCreateOnly(_slot(addMeet: true)),
      );
      expect(id, 'fixed1');
      final r = requests.single;
      expect(r.method, 'POST');
      expect(r.url.queryParameters['conferenceDataVersion'], '1');
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      expect(body['id'], 'fixed1');
      expect(body.containsKey('colorId'), isFalse);
      expect(body['conferenceData'], isNotNull);
    });

    test('409 updates the event made before, with conferenceDataVersion=1',
        () async {
      final requests = <http.Request>[];
      GoogleCalendarRest.useClientForTest(MockClient((r) async {
        requests.add(r);
        return r.method == 'POST'
            ? http.Response('{}', 409)
            : http.Response(jsonEncode({'id': 'fixed1'}), 200);
      }));
      final id = await GoogleCalendarRest().upsert(
        token: 'tok',
        fixedId: 'fixed1',
        payload: {'summary': 'x'},
        createOnly: GoogleCalendarService.slotCreateOnly(_slot(addMeet: true)),
      );
      expect(id, 'fixed1');
      expect(requests.map((r) => r.method), ['POST', 'PATCH']);
      final patch = requests.last;
      expect(patch.url.path, endsWith('/events/fixed1'));
      expect(patch.url.queryParameters['conferenceDataVersion'], '1');
      expect((jsonDecode(patch.body) as Map)['conferenceData'], isNotNull);
    });

    test('a deleted known event (404) is made again with the fixed id',
        () async {
      final methods = <String>[];
      GoogleCalendarRest.useClientForTest(MockClient((r) async {
        methods.add(r.method);
        return r.method == 'PATCH'
            ? http.Response('{}', 404)
            : http.Response(jsonEncode({'id': 'fixed1'}), 200);
      }));
      final id = await GoogleCalendarRest().upsert(
          token: 'tok',
          fixedId: 'fixed1',
          knownId: 'old1',
          payload: {'summary': 'x'});
      expect(id, 'fixed1');
      expect(methods, ['PATCH', 'POST']);
    });

    test('a 401 runs once more with a fresh token', () async {
      final auth = <String?>[];
      GoogleCalendarRest.useClientForTest(
          MockClient((r) async {
            auth.add(r.headers['Authorization']);
            return r.headers['Authorization'] == 'Bearer new'
                ? http.Response(jsonEncode({'id': 'fixed1'}), 200)
                : http.Response('{}', 401);
          }),
          token: (force) async => force ? 'new' : 'old');
      final id = await GoogleCalendarRest().upsert(
          token: 'old', fixedId: 'fixed1', payload: {'summary': 'x'});
      expect(id, 'fixed1');
      expect(auth, ['Bearer old', 'Bearer new']);
    });

    test('phone event ids are not Google ids', () {
      expect(GoogleCalendarRest.isGoogleEventId('12345'), isFalse);
      expect(GoogleCalendarRest.isGoogleEventId(' '), isFalse);
      expect(GoogleCalendarRest.isGoogleEventId(null), isFalse);
      expect(GoogleCalendarRest.isGoogleEventId('abc123'), isTrue);
    });
  });

  group('Plan items in Google mode', () {
    test('a failed REST write makes no phone copy', () async {
      await _target('google', connected: true);
      GoogleTokenManager().markGood('tok', const Duration(minutes: 10));
      GoogleCalendarRest.useClientForTest(
          MockClient((r) async => http.Response('{}', 500)),
          token: (_) async => 'tok');
      final id =
          await GoogleCalendarService().createOrUpdateSlotEvent(slot: _slot());
      expect(id, isNull);
      expect(phone.created, isEmpty);
    });

    test('a REST write deletes the phone copy made without a token', () async {
      await _target('google', connected: true);
      GoogleTokenManager().markGood('tok', const Duration(minutes: 10));
      GoogleCalendarRest.useClientForTest(
          MockClient(
              (r) async => http.Response(jsonEncode({'id': 'fixed1'}), 200)),
          token: (_) async => 'tok');
      await PhoneEventIds.shared.put(_slot().id, '42', _slot().logicalDate);
      final id = await GoogleCalendarService()
          .createOrUpdateSlotEvent(slot: _slot(calendarEventId: '42'));
      expect(id, 'fixed1');
      expect(phone.deleted, ['42']);
    });

    test('without a token an item already on Google gets no phone copy',
        () async {
      await _target('google');
      final id = await GoogleCalendarService()
          .createOrUpdateSlotEvent(slot: _slot(calendarEventId: 'abc123'));
      expect(id, isNull);
      expect(phone.created, isEmpty);
    });
  });

  group('Phone calendar writes', () {
    test('an event the user deleted is made again', () async {
      final draft = DeviceEventDraft(
          calendarId: '1',
          title: 'x',
          start: DateTime(2026, 1, 1, 9),
          end: DateTime(2026, 1, 1, 10));
      final first = await phone.saveEvent(draft);
      expect(await phone.saveEvent(draft, eventId: first), first);
      expect(phone.created, hasLength(1));
      phone.stored.clear();
      final again = await phone.saveEvent(draft, eventId: first);
      expect(again, isNot(first));
      expect(phone.created, hasLength(2));
    });

    test('a failed update makes no second event', () async {
      final draft = DeviceEventDraft(
          calendarId: '1',
          title: 'x',
          start: DateTime(2026, 1, 1, 9),
          end: DateTime(2026, 1, 1, 10));
      final first = await phone.saveEvent(draft);
      phone.failUpdates = true;
      expect(await phone.saveEvent(draft, eventId: first), isNull);
      expect(phone.created, hasLength(1));
    });

    test('a deleted exam event is made again and its new id is kept',
        () async {
      await _target('device');
      final exam = KpiExam(
          id: 'e1', subject: 'Math', date: DateTime(2026, 12, 20), time: '9:30');
      final first = await GoogleCalendarService().syncExamEvent(exam: exam);
      expect(first, isNotNull);
      expect(phone.created.single.start, DateTime(2026, 12, 20, 9, 30));
      phone.stored.clear();
      final second = await GoogleCalendarService().syncExamEvent(exam: exam);
      expect(second, isNot(first));
      final third = await GoogleCalendarService().syncExamEvent(exam: exam);
      expect(third, second);
      expect(phone.created, hasLength(2));
    });

    test('in Google mode exams go to Google, not to the phone', () async {
      final exam = KpiExam(
          id: 'e1', subject: 'Math', date: DateTime(2026, 12, 20), time: '9:30');
      await _target('device');
      await GoogleCalendarService().syncAllExams(exams: [exam]);
      final onPhone = phone.stored.keys.single;

      await _target('google', connected: true);
      GoogleTokenManager().markGood('tok', const Duration(minutes: 5));
      final sent = <String>[];
      GoogleCalendarRest.useClientForTest(MockClient((r) async {
        sent.add(r.method);
        return http.Response(
            r.method == 'GET' ? '{"items":[]}' : '{"id":"abcdef"}', 200);
      }));
      expect(await GoogleCalendarService().syncAllExams(exams: [exam]), 1);
      expect(sent, ['GET', 'POST']);
      expect(phone.deleted, [onPhone]);
      expect(phone.created, hasLength(1));
    });

    test('a habit before 05:00 lands on the next calendar day', () async {
      await _target('device');
      final day = DateTime(2026, 10, 21);
      final id = await GoogleCalendarService()
          .createHabitEvent(habit: _habit(), date: day, time: '01:30');
      expect(id, isNotNull);
      expect(phone.created.single.start, DateTime(2026, 10, 22, 1, 30));
      expect(phone.created.single.end, DateTime(2026, 10, 22, 2));
      final again = await GoogleCalendarService()
          .createHabitEvent(habit: _habit(), date: day, time: '01:30');
      expect(again, id);
      expect(phone.created, hasLength(1));
    });

    test('habit times keep the day after 05:00', () {
      final day = DateTime(2026, 10, 21);
      expect(GoogleCalendarService.habitTimes(day, 9, 0).$1,
          DateTime(2026, 10, 21, 9));
      expect(GoogleCalendarService.habitTimes(day, 4, 59).$1,
          DateTime(2026, 10, 22, 4, 59));
    });

    test('a plan item in phone mode is updated, not added twice', () async {
      await _target('device');
      final first =
          await GoogleCalendarService().createOrUpdateSlotEvent(slot: _slot());
      final second = await GoogleCalendarService()
          .createOrUpdateSlotEvent(slot: _slot(calendarEventId: first));
      expect(second, first);
      expect(phone.created, hasLength(1));
      expect(phone.created.single.calendarId, '1');
      expect(phone.created.single.reminders, [10, 0]);
    });

    test('deleting a phone event goes to the phone calendar', () async {
      await _target('device');
      final id =
          await GoogleCalendarService().createOrUpdateSlotEvent(slot: _slot());
      expect(
          await GoogleCalendarService().deleteSlotEvent(
              calendarEventId: id,
              slotId: _slot().id,
              day: _slot().logicalDate),
          isTrue);
      expect(phone.deleted, [id]);
    });

    test('the number of another phone never touches an event here', () async {
      await _target('device');
      final google = GoogleCalendarService();
      final other = _slot(id: 'other', title: 'Other');
      final here = await google.createOrUpdateSlotEvent(slot: other);
      final foreign = _slot(id: 'foreign', calendarEventId: here);
      final made = await google.createOrUpdateSlotEvent(slot: foreign);
      expect(made, isNot(here));
      expect(phone.updated, isEmpty);
      expect(
          await google.createOrUpdateSlotEvent(
              slot: _slot(id: 'foreign', calendarEventId: '9999')),
          made);
      expect(phone.created, hasLength(2));

      await google.deleteSlotEvent(
          calendarEventId: here, slotId: 'third', day: other.logicalDate);
      expect(phone.deleted, isEmpty);
    });

    test('after a new install the event is found again by its look', () async {
      await _target('device');
      final google = GoogleCalendarService();
      final id = await google.createOrUpdateSlotEvent(slot: _slot());
      await PhoneEventIds.shared.clear();
      expect(
          await google.createOrUpdateSlotEvent(
              slot: _slot(calendarEventId: id)),
          id);
      expect(phone.created, hasLength(1));

      await PhoneEventIds.shared.clear();
      phone.stored['7'] = DeviceEventDraft(
          calendarId: '1',
          title: _slot().title,
          start: phone.stored[id]!.start,
          end: phone.stored[id]!.end);
      await google.createOrUpdateSlotEvent(slot: _slot(calendarEventId: '7'));
      expect(phone.updated, isNot(contains('7')));
    });
  });

  group('Sign-in', () {
    test('a sign-in without a refresh token keeps the one of the same account',
        () {
      expect(
          GoogleCalendarService.refreshTokenAfterSignIn(
              oldEmail: 'A@gmail.com',
              oldRefreshToken: 'r1',
              email: 'a@gmail.com',
              newRefreshToken: null),
          'r1');
      expect(
          GoogleCalendarService.refreshTokenAfterSignIn(
              oldEmail: 'a@gmail.com',
              oldRefreshToken: 'r1',
              email: 'b@gmail.com',
              newRefreshToken: ''),
          isNull);
      expect(
          GoogleCalendarService.refreshTokenAfterSignIn(
              oldEmail: 'a@gmail.com',
              oldRefreshToken: 'r1',
              email: 'a@gmail.com',
              newRefreshToken: 'r2'),
          'r2');
    });

    test('connecting again keeps the saved refresh token', () async {
      final s = SettingsService();
      await s.saveSettings(s.cachedSettings.copyWith(
          googleCalendarEmail: 'user@gmail.com',
          googleCalendarRefreshToken: 'r1'));
      await GoogleCalendarService()
          .connectGoogleCalendar(email: 'user@gmail.com', accessToken: 't2');
      expect(s.cachedSettings.googleCalendarRefreshToken, 'r1');
      await GoogleCalendarService().disconnectGoogleCalendar();
      expect(s.cachedSettings.googleCalendarRefreshToken, isNull);
    });
  });
}
