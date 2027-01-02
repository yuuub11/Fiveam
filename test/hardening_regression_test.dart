import 'dart:async';
import 'dart:convert';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/pending_saves.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/google_calendar_rest.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/domain/models/schedule_slot.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    LogicalDateHelper.clock = DateTime.now;
    SettingsService().forgetCache();
    await SettingsService().reloadFromStorage();
  });

  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    GoogleCalendarRest.resetForTest();
  });

  test('concurrent AlarmService reservations stay serialized at 450 cap',
      () async {
    final p = await SharedPreferences.getInstance();
    final alarms = AlarmService();
    final results = await Future.wait([
      for (var id = 460; id > 0; id--)
        alarms.reserveAlarmPlaceSerializedForTest(p, id, id * 1000),
    ]);
    expect(results.every((r) => r.kept), isTrue);
    final remaining = [
      for (final k in p.getKeys())
        if (k.startsWith('alarm_at_'))
          int.parse(k.substring('alarm_at_'.length)),
    ]..sort();
    expect(remaining, [for (var id = 1; id <= maxPlannedAlarms; id++) id]);
    expect(
      (await alarms.reserveAlarmPlaceSerializedForTest(p, 9999, 9999000)).kept,
      isFalse,
    );
  });

  test('KPI exam parser converts UTC timestamps to local and rejects bad dates',
      () {
    final kpi = KpiScheduleService();
    final exams = kpi.parseExamsJson([
      {
        'id': 'e1',
        'subject': 'Physics',
        'date': '2026-06-15T07:00:00Z',
      },
      {
        'id': 'e_bad',
        'subject': 'Broken',
        'date': '2026-02-30T10:00:00Z',
      },
    ]);
    expect(exams, hasLength(1));
    expect(exams.single.date.isUtc, isFalse);
    expect(
      exams.single.date,
      DateTime.parse('2026-06-15T07:00:00Z').toLocal(),
    );
  });

  test('GoogleCalendarRest uses configured non-primary calendarId', () async {
    await SettingsService().saveSettings(UserSettings(
      googleCalendarId: 'work@group.calendar.google.com',
    ));
    Uri? seenUri;
    GoogleCalendarRest.useClientForTest(
      MockClient((req) async {
        seenUri = req.url;
        return http.Response(jsonEncode({'id': 'ev1'}), 200);
      }),
      token: (_) async => 'tok',
    );
    await GoogleCalendarRest().upsert(
      token: 'tok',
      fixedId: 'fiveam123',
      payload: {'summary': 'Test'},
    );
    expect(
      seenUri.toString(),
      contains('/calendars/work%40group.calendar.google.com/events'),
    );
  });

  test('TaskItem.fromMap and ScheduleSlotItem.fromMap reject invalid logicalDate',
      () {
    for (final bad in const [
      'not-a-date',
      '2026-02-30',
      '20260230',
      '2026-06-15T10:00:00Z',
    ]) {
      expect(
        () => TaskItem.fromMap({
          'id': 'x',
          'title': 'X',
          'logical_date': bad,
        }),
        throwsFormatException,
      );
      expect(
        () => ScheduleSlotItem.fromMap({
          'id': 's',
          'title': 'S',
          'logicalDate': bad,
        }),
        throwsFormatException,
      );
    }
  });

  test('PendingSaves.flushAll serializes overlaps and flushes jobs added mid-run',
      () async {
    var active = 0;
    var maxActive = 0;
    var callsA = 0;
    var callsB = 0;
    final gate = Completer<void>();

    Future<void> jobA() async {
      active++;
      if (active > maxActive) maxActive = active;
      callsA++;
      if (callsA == 1) await gate.future;
      active--;
    }

    Future<void> jobB() async {
      callsB++;
    }

    PendingSaves.add(jobA);
    addTearDown(() {
      PendingSaves.remove(jobA);
      PendingSaves.remove(jobB);
    });

    final f1 = PendingSaves.flushAll();
    PendingSaves.add(jobB);
    final f2 = PendingSaves.flushAll();
    final f3 = PendingSaves.flushAll();
    gate.complete();
    await Future.wait([f1, f2, f3]);
    expect(maxActive, 1);
    expect(callsA, 2);
    expect(callsB, 1);
  });

  test('transcribeAudio requires AiConsent before sending audio', () async {
    final svc = GeminiVoiceService(apiKey: 'AIza-test-key');
    await expectLater(
      svc.transcribeAudio(Uint8List.fromList([1, 2, 3])),
      throwsStateError,
    );
  });
}
