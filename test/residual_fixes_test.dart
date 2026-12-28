import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/device_calendar_gateway.dart';
import 'package:daily_tracker_app/data/services/external_calendar_service.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/google_calendar_service.dart';
import 'package:daily_tracker_app/data/services/google_token_manager.dart';
import 'package:daily_tracker_app/data/services/phone_calendar_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/domain/models/google_calendar_event_item.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Phone calendar that keeps the drafts it gets.
class _Gateway extends DeviceCalendarGateway {
  final created = <DeviceEventDraft>[];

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
      ];
  @override
  Future<String?> createCalendar(String name,
          {String? colorHex, String? accountName}) async =>
      null;
  @override
  Future<List<DeviceEventInfo>?> events(
          List<String> calendarIds, DateTime from, DateTime to) async =>
      const [];
  @override
  Future<String?> createEvent(DeviceEventDraft draft) async {
    created.add(draft);
    return 'e${created.length}';
  }

  @override
  Future<DeviceUpdateResult> updateEvent(
          String eventId, DeviceEventDraft draft) async =>
      DeviceUpdateResult.gone;
  @override
  Future<bool> deleteEvent(String eventId) async => true;
}

ScheduleSlotItem _slot({String? description, String? location}) =>
    ScheduleSlotItem(
      id: 'slot_1',
      logicalDate: '2026-10-21',
      startTime: '10:00',
      endTime: '11:00',
      title: 'Lab',
      category: 'Study',
      iconCodePoint: 0xe58b,
      colorHex: '#4F6BFF',
      isDone: false,
      alarmEnabled: false,
      description: description,
      location: location,
    );

Future<void> _target(String target, {String? token}) async {
  final s = SettingsService();
  await s.saveSettings(s.cachedSettings.copyWith(
    calendarSyncTarget: target,
    googleCalendarSync: true,
    googleCalendarConnected: token != null,
    googleCalendarEmail: token != null ? 'user@gmail.com' : null,
    googleCalendarAccessToken: token,
  ));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => DateTime(2026, 10, 21, 12);
  });

  tearDown(() async {
    LogicalDateHelper.clock = DateTime.now;
    PhoneCalendarService.supportedForTest = false;
    ExternalCalendarService.httpForTest = null;
    ExternalCalendarService.tokenForTest = null;
    GoogleTokenManager().forgetGood();
    await SettingsService().saveSettings(SettingsService()
        .cachedSettings
        .copyWith(calendarSyncTarget: 'none', googleCalendarSync: false));
  });

  test('full reset drops the Google token cached in memory', () async {
    GoogleTokenManager().markGood('tok', const Duration(minutes: 30));
    expect(GoogleTokenManager().hasGoodToken, isTrue);
    await AppDataService().resetAllDataToPristine();
    expect(GoogleTokenManager().hasGoodToken, isFalse);
  });

  test('phone mode: a plan item keeps its description and place', () async {
    final phone = _Gateway();
    DeviceCalendarGateway.instance = phone;
    PhoneCalendarService.supportedForTest = true;
    await _target('device');

    await GoogleCalendarService().createOrUpdateSlotEvent(
        slot: _slot(description: '  Bring laptop ', location: ' Room 7 '));
    final d = phone.created.single;
    expect(d.location, 'Room 7');
    expect(d.description!.split('\n').first, 'Bring laptop');
    expect(d.description, contains('Fiveam Calendar Sync'));

    await GoogleCalendarService().createOrUpdateSlotEvent(
        slot: _slot(), restore: true);
    expect(phone.created.last.location, isNull);
    expect(phone.created.last.description, isNot(contains('Bring laptop')));
  });

  test('model answers are made safe: duration, date and type', () {
    final item = GeminiParsedItem.fromJson({
      'type': 'reminder',
      'title': 'Call',
      'duration_minutes': -10,
      'logical_date': 'tomorrow',
    });
    expect(item.type, 'task');
    expect(item.durationMinutes, 30);
    expect(item.logicalDate, '2026-10-21');

    final big = GeminiParsedItem.fromJson({
      'type': 'scheduled_event',
      'title': 'Trip',
      'duration_minutes': 5000,
      'logical_date': '2026-02-30',
    });
    expect(big.type, 'scheduled_event');
    expect(big.durationMinutes, 1440);
    expect(big.logicalDate, '2026-10-21', reason: 'no 30 February');

    final ok = GeminiParsedItem.fromJson({
      'type': 'kpi_lesson',
      'title': 'Lab',
      'duration_minutes': 45.0,
      'logical_date': '2026-10-23',
    });
    expect(ok.type, 'kpi_task');
    expect(ok.durationMinutes, 45);
    expect(ok.logicalDate, '2026-10-23');
  });

  group('Google calendar: a 401 runs once more with a fresh token', () {
    late List<String> auth;

    setUp(() async {
      auth = [];
      await _target('google', token: 'old');
      ExternalCalendarService.tokenForTest =
          (fresh) async => fresh ? 'new' : 'old';
      ExternalCalendarService.httpForTest = MockClient((r) async {
        if (r.method == 'GET') {
          return http.Response(jsonEncode({'items': []}), 200);
        }
        auth.add(r.headers['Authorization'] ?? '');
        if (r.headers['Authorization'] != 'Bearer new') {
          return http.Response('{}', 401);
        }
        return r.method == 'DELETE'
            ? http.Response('', 204)
            : http.Response(jsonEncode({'id': 'ev1'}), 200);
      });
    });

    test('save', () async {
      final err = await ExternalCalendarService().save(
          title: 'Meet',
          start: DateTime(2026, 10, 21, 15),
          end: DateTime(2026, 10, 21, 16));
      expect(err, isNull);
      expect(auth, ['Bearer old', 'Bearer new']);
      // The month reload runs in the background: let it end on the fake
      // client, not on the network after this test.
      await pumpEventQueue(times: 200);
    });

    test('delete', () async {
      final err = await ExternalCalendarService().delete(
          GoogleCalendarEventItem(
              id: 'ev1',
              summary: 'Meet',
              calendarId: 'primary',
              start: DateTime(2026, 10, 21, 15)));
      expect(err, isNull);
      expect(auth, ['Bearer old', 'Bearer new']);
      // The month reload runs in the background: let it end on the fake
      // client, not on the network after this test.
      await pumpEventQueue(times: 200);
    });
  });
}
