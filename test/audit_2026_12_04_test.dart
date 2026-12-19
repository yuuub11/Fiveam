// Fixes of the audit of 2026-12-04, section 1 (data loss).
import 'package:daily_tracker_app/core/utils/server_clock.dart';
import 'package:daily_tracker_app/core/utils/stable_hash.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/corrupt_copy.dart';
import 'package:daily_tracker_app/data/services/secret_store.dart';
import 'package:daily_tracker_app/data/services/item_categories.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('keepCorruptCopy', () {
    test('keeps every different copy, numbered, once each', () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      await keepCorruptCopy(p, 'k', 'one');
      await keepCorruptCopy(p, 'k', 'one'); // the same text again
      await keepCorruptCopy(p, 'k', 'two');
      expect(p.getString('k_backup'), 'one');
      expect(p.getString('k_backup_2'), 'two');
      expect(p.getString('k_backup_3'), isNull);
    });

    test('when full, keeps the first copy and drops the oldest numbered',
        () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      for (final v in ['a', 'b', 'c', 'd']) {
        await keepCorruptCopy(p, 'k', v, maxCopies: 3);
      }
      expect(p.getString('k_backup'), 'a');
      expect(p.getString('k_backup_2'), 'c');
      expect(p.getString('k_backup_3'), 'd');
    });

    test('an empty value is not stored', () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      await keepCorruptCopy(p, 'k', '');
      expect(p.getString('k_backup'), isNull);
    });
  });

  test('broken settings text keeps the key-store secrets on the next save',
      () async {
    FlutterSecureStorage.setMockInitialValues({
      'fiveam_secret_gemini_api_key': 'fake',
      'fiveam_secret_google_calendar_refresh_token': 'refresh_kept',
    });
    SharedPreferences.setMockInitialValues({
      SettingsService.settingsKey: '{not json',
    });
    SettingsService().forgetCache();
    final s = await SettingsService().getSettings();
    expect(s.geminiApiKey, 'fake');
    expect(s.googleCalendarRefreshToken, 'refresh_kept');

    // Any later save must not delete them.
    await SettingsService().saveSettings(s.copyWith(language: 'en'));
    final stored = await SecretStore.readAll();
    expect(stored?['gemini_api_key'], 'fake');
    expect(stored?['google_calendar_refresh_token'], 'refresh_kept');

    final p = await SharedPreferences.getInstance();
    expect(p.getString('${SettingsService.settingsKey}_unreadable_backup'),
        '{not json');
    SettingsService().forgetCache();
  });

  test('preset clean-up keeps a preset-named category that is in use',
      () async {
    SharedPreferences.setMockInitialValues({
      'item_categories_v1': ['Health', 'Study', 'Моя'],
    });
    expect(await ItemCategories.removePresetLeftovers(inUse: {'Health'}),
        isTrue);
    expect(await ItemCategories.load(), ['Health', 'Моя']);
  });

  group('ServerClock (item 8: device clocks differ)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      ServerClock.resetForTest();
    });

    test('a PC clock 2 h fast is corrected to the server time', () async {
      // Device says 12:00:00 when the server says 10:00:00.
      final sent = DateTime.utc(2026, 12, 5, 12, 0, 0);
      final got = sent.add(const Duration(milliseconds: 400));
      final server = DateTime.utc(2026, 12, 5, 10, 0, 0, 200);
      expect(
          await ServerClock.observe(
              serverTime: server, sentAt: sent, receivedAt: got),
          isTrue);
      expect(ServerClock.offset, const Duration(hours: -2));
      final diff = ServerClock.now()
          .difference(DateTime.now().subtract(const Duration(hours: 2)));
      expect(diff.inSeconds.abs(), lessThanOrEqualTo(1));

      // An edit stamped by the fast PC now loses to a later phone edit.
      final pcEdit = ServerClock.now();
      final phoneEditLater = pcEdit.add(const Duration(minutes: 5));
      expect(phoneEditLater.isAfter(pcEdit), isTrue);
    });

    test('the offset is saved and read back', () async {
      final sent = DateTime.utc(2026, 12, 5, 12);
      await ServerClock.observe(
          serverTime: sent.add(const Duration(minutes: 30)),
          sentAt: sent,
          receivedAt: sent);
      ServerClock.resetForTest();
      await ServerClock.load();
      expect(ServerClock.offset, const Duration(minutes: 30));
    });

    test('slow answers, tiny changes and absurd offsets are ignored',
        () async {
      final sent = DateTime.utc(2026, 12, 5, 12);
      // Round trip longer than 5 s.
      expect(
          await ServerClock.observe(
              serverTime: sent.add(const Duration(hours: 1)),
              sentAt: sent,
              receivedAt: sent.add(const Duration(seconds: 6))),
          isFalse);
      // Under a second: network noise.
      expect(
          await ServerClock.observe(
              serverTime: sent.add(const Duration(milliseconds: 600)),
              sentAt: sent,
              receivedAt: sent),
          isFalse);
      // More than 2 days: a bad answer.
      expect(
          await ServerClock.observe(
              serverTime: sent.add(const Duration(days: 3)),
              sentAt: sent,
              receivedAt: sent),
          isFalse);
      expect(ServerClock.offset, Duration.zero);
    });
  });

  group('alarm ids (section 4: collisions)', () {
    test('every kind has its own wide range, below the 32-bit limit', () {
      const maxInt32 = 2147483647;
      for (final id in ['a', 'slot_1', 'Лаба 3', 'x' * 40]) {
        final slot = slotAlarmId(id);
        expect(slot, inInclusiveRange(10000000, 1009999999));
        final plan = TasksStorageService.kpiReminderId(id);
        expect(plan, inInclusiveRange(1100000000, 1399999999));
        final kpi = SubjectTasksService.deadlineReminderId(id);
        expect(kpi, inInclusiveRange(1400000000, 1699999999));
        final habit = AlarmService.habitAlarmId(stableHash32(id));
        expect(habit, inInclusiveRange(1700000000, 1999999999));
        expect(habit, lessThanOrEqualTo(maxInt32));
      }
    });

    test('300 plan items get 300 different alarm ids', () {
      final ids = {for (var i = 0; i < 300; i++) slotAlarmId('slot_$i')};
      expect(ids.length, 300);
    });

    test('a stored id of the old narrow range is replaced', () {
      final s = ScheduleSlotItem.fromMap({
        'id': 'slot_x',
        'logicalDate': '2026-12-05',
        'startTime': '10:00',
        'endTime': '11:00',
        'title': 'T',
        'alarmId': 1234,
      });
      expect(s.alarmId, slotAlarmId('slot_x'));
    });
  });

  test('quiet hours are off by default', () async {
    SharedPreferences.setMockInitialValues({});
    await UiPrefsService().init();
    expect(UiPrefsService().quietOn, isFalse);
    expect(UiPrefsService().isQuiet(DateTime(2026, 12, 4, 23, 30)), isFalse);
  });
}
