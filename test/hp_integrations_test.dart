import 'dart:convert';

import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/external_calendar_service.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/obsidian_sync_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    GeminiVoiceService.httpForTest = null;
    KpiScheduleService.httpForTest = null;
    ExternalCalendarService.httpForTest = null;
    ExternalCalendarService.tokenForTest = null;
  });

  test('HP-PERF-001: Groq chat uses shared _http client (httpForTest)', () async {
    SharedPreferences.setMockInitialValues({...AiConsent.allForTest});
    var calls = 0;
    GeminiVoiceService.httpForTest = MockClient((request) async {
      calls++;
      expect(request.url.toString(), GeminiVoiceService.groqChatEndpoint);
      return http.Response.bytes(
        utf8.encode(jsonEncode({
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {
                'content': jsonEncode({
                  'items': [
                    {
                      'type': 'task',
                      'title': 'Купити молоко',
                      'logical_date': '2026-12-10',
                    },
                  ],
                }),
              },
            },
          ],
        })),
        200,
      );
    });

    final svc = GeminiVoiceService(apiKey: 'gsk_test_key');
    final items = await svc.parseSpeechToSchedule('купити молоко');
    expect(calls, 1);
    expect(items, hasLength(1));
    expect(items.first.title, 'Купити молоко');
  });

  test('HP-RUN-001: fetchCurrentWeekNumber(forceRefresh: true) bypasses backoff',
      () async {
    var calls = 0;
    KpiScheduleService.httpForTest = MockClient((request) async {
      calls++;
      if (calls == 1) {
        return http.Response('error', 500);
      }
      return http.Response(jsonEncode({'currentWeek': 2}), 200);
    });

    final kpi = KpiScheduleService();
    kpi.debugSetApiWeek(null, DateTime(2026, 12, 7));

    await kpi.fetchCurrentWeekNumber(forceRefresh: true);
    expect(calls, 1);

    await kpi.fetchCurrentWeekNumber(forceRefresh: false);
    expect(calls, 1);

    final week = await kpi.fetchCurrentWeekNumber(forceRefresh: true);
    expect(calls, 2);
    expect(week, 2);
  });

  test('HP-PERF-002: getZoomLinks and getCustomLessons memoize and stay defensive',
      () async {
    final kpi = KpiScheduleService();
    await kpi.clearAllCustomData();

    await kpi.saveZoomLinkBatch({'Математика': 'https://zoom.us/j/123'});
    final links1 = await kpi.getZoomLinks();
    expect(links1['Математика'], 'https://zoom.us/j/123');

    links1['Математика'] = 'https://evil.example';
    final links2 = await kpi.getZoomLinks();
    expect(links2['Математика'], 'https://zoom.us/j/123');

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      KpiScheduleService.zoomLinksKey,
      jsonEncode({'Фізика': 'https://zoom.us/j/456'}),
    );
    final links3 = await kpi.getZoomLinks();
    expect(links3, {'Фізика': 'https://zoom.us/j/456'});

    await kpi.addCustomLesson(KpiLesson(
      id: 'c1',
      name: 'Фізика',
      type: 'Лек',
      time: '08:30:00',
      endTime: '10:05:00',
      dates: const [],
      week: 1,
      day: 'Пн',
    ));
    final lessons1 = await kpi.getCustomLessons();
    expect(lessons1, hasLength(1));
    expect(lessons1.first.zoomUrl, 'https://zoom.us/j/456');

    lessons1.clear();
    final lessons2 = await kpi.getCustomLessons();
    expect(lessons2, hasLength(1));
  });

  test('HP-PERF-003: fiveamQuietNow and fiveamNotificationDetails accept prefs',
      () async {
    SharedPreferences.setMockInitialValues({
      UiPrefsService.quietOnKey: true,
      UiPrefsService.quietFromKey: 23 * 60,
      UiPrefsService.quietToKey: 7 * 60,
      'alarm_kind_42': 'plan',
      '${UiPrefsService.soundPrefix}plan': false,
      '${UiPrefsService.vibratePrefix}plan': true,
      'notification_vibrate': false,
      'notification_language': 'en',
    });
    final prefs = await SharedPreferences.getInstance();

    expect(await fiveamQuietNow(DateTime(2026, 12, 10, 23, 30), prefs), isTrue);
    expect(await fiveamQuietNow(DateTime(2026, 12, 10, 12, 0), prefs), isFalse);

    final details = await fiveamNotificationDetails(42, prefs: prefs);
    expect(details.android?.channelId, 'fiveam_s0v0');
    expect(details.android?.channelName, 'Reminders: silent');
    expect(details.android?.channelDescription, 'Fiveam reminders');
    expect(details.android?.playSound, isFalse);
    expect(details.android?.enableVibration, isFalse);
  });

  test('a reminder of a past item is not shown after a long power-off', () {
    final at = DateTime(2026, 12, 10, 9);
    bool late(int hours, String? kind) =>
        reminderIsLate(at, at.add(Duration(hours: hours, minutes: 1)), kind);
    expect([late(1, 'plan'), late(2, 'plan')], [false, true]);
    expect([late(1, 'kpiDeadlines'), late(2, 'kpiDeadlines')], [false, true]);
    expect([late(8, 'habits'), late(12, 'habits')], [false, true]);
    expect(late(8, null), isFalse);
  });

  test('HP-PERF-004 & Obsidian: ExternalCalendarService.reset and Obsidian report',
      () {
    final ext = ExternalCalendarService();
    ext.reset();
    expect(ext.issue, CalendarIssue.none);

    final md = ObsidianSyncService().generateDailyReportMarkdown(
      date: DateTime(2026, 12, 10),
      dayStartHour: 5,
      habits: const [],
      habitLogs: const [],
      deepWorkSessions: const [],
    );
    expect(md, contains('day_start_boundary: "05:00"'));
  });
}
