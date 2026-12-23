import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/external_calendar_service.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_tracker_app/data/services/android_widget_service.dart';
import 'package:daily_tracker_app/data/services/feedback_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/presentation/widgets/category_picker.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

ScheduleSlotItem _slot(String id, {String title = 'Пара', String start = '10:00'}) =>
    ScheduleSlotItem(
      id: id,
      logicalDate: '2026-11-18',
      startTime: start,
      endTime: '11:00',
      title: title,
      category: '',
      iconCodePoint: 0,
      colorHex: '#4F6BFF',
    );

KpiLesson _lesson(String id, String type, int week, String day,
        {String? url}) =>
    KpiLesson(
      id: id,
      name: 'Subject $id',
      type: type,
      time: '08:30:00',
      endTime: '10:05:00',
      lecturer: 'Іваненко Іван Іванович',
      location: '7-412',
      dates: const [],
      week: week,
      day: day,
      zoomUrl: url,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Fresh install defaults', () {
    tearDown(() => SettingsService.systemLanguage = () => 'uk');

    test('system theme and the device language', () {
      SettingsService.systemLanguage = () => 'en';
      final s = SettingsService.freshSettings();
      expect(s.colorPaletteId, 'auto');
      expect(s.language, 'en');
      expect(s.notificationLanguage, 'ui');
      expect(s.resolvedNotificationLanguage, 'en');
      expect(s.voiceOutputLanguage, 'ui');
      expect(s.resolvedVoiceOutputLanguage, 'en');
      expect(s.alarmLeadMinutes, 0, reason: 'remind at the event time');
      expect(s.dayStartHour, 5);
      expect(s.dayStartMinute, 0);
    });

    test('Ukrainian device gets Ukrainian', () {
      SettingsService.systemLanguage = () => 'uk';
      expect(SettingsService.freshSettings().language, 'uk');
    });
  });

  group('Feedback mail', () {
    test('subject, body, version and platform are encoded', () {
      final uri = FeedbackService.mailUri(
          kind: 'bug', text: '  Не працює & вхід  ', platform: 'android 14');
      expect(uri.scheme, 'mailto');
      expect(uri.path, FeedbackService.email);
      final raw = uri.toString();
      expect(raw.contains('+'), isFalse, reason: 'spaces must be %20');
      final body = Uri.decodeComponent(raw.split('&body=').last);
      expect(body.startsWith('Не працює & вхід'), isTrue);
      expect(body.contains(FeedbackService.appVersion), isTrue);
      expect(body.contains('android 14'), isTrue);
      expect(Uri.decodeComponent(raw), contains('bug report'));
    });

    tearDown(() => FeedbackService.windowsLimitForTest = null);

    test('on Windows the link fits the 2000-character limit', () {
      FeedbackService.windowsLimitForTest = true;
      final uri = FeedbackService.mailUri(
          kind: 'idea', text: 'ї' * 2000, platform: 'x');
      expect(uri.toString().length,
          lessThanOrEqualTo(FeedbackService.windowsMaxUrl));
    });

    test('long text is cut to the limit', () {
      FeedbackService.windowsLimitForTest = false;
      final uri = FeedbackService.mailUri(
          kind: 'idea', text: 'a' * 5000, platform: 'x');
      final body = Uri.decodeComponent(uri.toString().split('&body=').last);
      expect(body.split('\n').first.length, FeedbackService.maxLength);
    });
  });

  group('Class link visibility', () {
    final ui = UiPrefsService();
    tearDown(() => ui.lessonLinks = 'all_everywhere');

    test('all, everywhere', () {
      ui.lessonLinks = 'all_everywhere';
      expect(ui.lessonLinkVisible('l1', 'Прак', inWidget: true), isTrue);
    });

    test('app only hides links on the widget', () {
      ui.lessonLinks = 'all_app';
      expect(ui.lessonLinkVisible('l1', 'Лек', inWidget: true), isFalse);
      expect(ui.lessonLinkVisible('l1', 'Прак'), isTrue);
    });

    test('lectures and own classes only', () {
      ui.lessonLinks = 'lecture_everywhere';
      expect(ui.lessonLinkVisible('l1', 'Лек', inWidget: true), isTrue);
      expect(ui.lessonLinkVisible('custom_1_w1', 'Прак', inWidget: true),
          isTrue);
      expect(ui.lessonLinkVisible('l2', 'Лаб'), isFalse);
      ui.lessonLinks = 'lecture_app';
      expect(ui.lessonLinkVisible('l1', 'Лек', inWidget: true), isFalse);
      expect(ui.lessonLinkVisible('l1', 'Лек'), isTrue);
    });
  });

  group('Widget data', () {
    test('week number flips every other week', () {
      final today = DateTime(2026, 11, 18); // Wednesday
      expect(AndroidWidgetService.weekNumberFor(today, today, 1), 1);
      expect(
          AndroidWidgetService.weekNumberFor(DateTime(2026, 11, 22), today, 1),
          1); // same week (Sunday)
      expect(
          AndroidWidgetService.weekNumberFor(DateTime(2026, 11, 23), today, 1),
          2); // next Monday
      expect(
          AndroidWidgetService.weekNumberFor(DateTime(2026, 11, 30), today, 2),
          2);
    });

    test('items of a day: only that day and week, link per setting', () {
      UiPrefsService().lessonLinks = 'lecture_everywhere';
      final lessons = [
        _lesson('a', 'Лек', 1, 'Ср', url: 'https://zoom.us/j/1'),
        _lesson('b', 'Прак', 1, 'Ср', url: 'https://zoom.us/j/2'),
        _lesson('c', 'Лек', 2, 'Ср'),
        _lesson('d', 'Лек', 1, 'Чт'),
      ];
      final items = AndroidWidgetService.kpiItemsFor(
          lessons, DateTime(2026, 11, 18), 1);
      expect(items.map((i) => i['title']), ['Subject a', 'Subject b']);
      expect(items[0]['url'], 'https://zoom.us/j/1');
      expect(items[1]['url'], '', reason: 'practice link is hidden');
      expect(items[0]['teacher'], 'Іваненко Іван Іванович');
      expect(items[0]['room'], '7-412');
      expect(items[0]['start'], '08:30');
      UiPrefsService().lessonLinks = 'all_everywhere';
    });

    test('a pair with dates is shown only on those dates', () {
      final dated = KpiLesson(
        id: 'x',
        name: 'Dated',
        type: 'Лек',
        time: '08:30:00',
        endTime: '10:05:00',
        dates: const ['2026-11-18'],
        week: 1,
        day: 'Ср',
      );
      expect(
          AndroidWidgetService.kpiItemsFor([dated], DateTime(2026, 11, 18), 1)
              .map((i) => i['title']),
          ['Dated']);
      expect(
          AndroidWidgetService.kpiItemsFor([dated], DateTime(2026, 12, 2), 1),
          isEmpty);
    });

    test('Sunday has no classes', () {
      final items = AndroidWidgetService.kpiItemsFor(
          [_lesson('a', 'Лек', 1, 'Нд')], DateTime(2026, 11, 22), 1);
      expect(items, isEmpty);
    });
  });

  group('Plan has no duplicates', () {
    test('the same item twice keeps one copy', () async {
      final s = TasksStorageService();
      await s.init();
      for (final x in s.allSlots.toList()) {
        await s.deleteScheduleSlot(x.id);
      }
      await s.addScheduleSlot(_slot('a'));
      await s.addScheduleSlot(_slot('b'));
      final day = s.allSlots.where((x) => x.logicalDate == '2026-11-18');
      expect(day.length, 1);
      expect(day.single.id, 'b');
    });

    test('an edit onto an existing item merges them', () async {
      final s = TasksStorageService();
      await s.init();
      for (final x in s.allSlots.toList()) {
        await s.deleteScheduleSlot(x.id);
      }
      await s.addScheduleSlot(_slot('a', title: 'Спорт'));
      await s.addScheduleSlot(_slot('b', title: 'Читання'));
      await s.updateScheduleSlot(_slot('b', title: 'спорт'));
      final day = s.allSlots.where((x) => x.logicalDate == '2026-11-18');
      expect(day.map((x) => x.id), ['b']);
    });

    test('re-adding the same id replaces it', () async {
      final s = TasksStorageService();
      await s.init();
      for (final x in s.allSlots.toList()) {
        await s.deleteScheduleSlot(x.id);
      }
      await s.addScheduleSlot(_slot('a', start: '09:00'));
      await s.addScheduleSlot(_slot('a', start: '12:00'));
      final day = s.allSlots.where((x) => x.logicalDate == '2026-11-18');
      expect(day.length, 1);
      expect(day.single.startTime, '12:00');
    });

    test('the same item from another device: both keep the smaller id',
        () async {
      final s = TasksStorageService();
      await s.init();
      for (final x in s.allSlots.toList()) {
        await s.deleteScheduleSlot(x.id);
      }
      await s.addScheduleSlot(_slot('b'));
      await s.applyRemoteSlot(_slot('a'));
      var day = s.allSlots.where((x) => x.logicalDate == '2026-11-18');
      expect(day.map((x) => x.id), ['a']);
      await s.applyRemoteSlot(_slot('c'));
      day = s.allSlots.where((x) => x.logicalDate == '2026-11-18');
      expect(day.map((x) => x.id), ['a']);
    });
  });

  group('More release polish', () {
    test('Windows 11 is named by its build number', () {
      expect(
          FeedbackService.windowsName(
              '"Windows 10 Home" 10.0 (Build 26300)'),
          'Windows 11 Home (build 26300)');
      expect(
          FeedbackService.windowsName('"Windows 10 Pro" 10.0 (Build 19045)'),
          'Windows 10 Pro (build 19045)');
    });

    test('the email link has the subject, version and system', () {
      final raw = FeedbackService.contactUri(platform: 'Windows 11 Home')
          .toString();
      final text = Uri.decodeComponent(raw);
      expect(text, contains('subject=Fiveam: report'));
      expect(text, contains(FeedbackService.appVersion));
      expect(text, contains('Windows 11 Home'));
    });

    test('class links can be switched off everywhere', () {
      final ui = UiPrefsService()..lessonLinks = 'off';
      expect(ui.lessonLinkVisible('l1', 'Лек'), isFalse);
      expect(ui.lessonLinkVisible('custom_1', 'Прак', inWidget: true),
          isFalse);
      ui.lessonLinks = 'all_everywhere';
    });

    test('form fields can be hidden and shown again', () async {
      final ui = UiPrefsService();
      await ui.init();
      expect(ui.fieldOn('plan', 'description'), isTrue);
      // Off at first: guests and location in plan and calendar forms.
      expect(ui.fieldOn('plan', 'guests'), isFalse);
      expect(ui.fieldOn('plan', 'location'), isFalse);
      expect(ui.fieldOn('calendar', 'guests'), isFalse);
      expect(ui.fieldOn('plan_edit', 'location'), isFalse);
      expect(ui.fieldOn('calendar', 'end'), isTrue);
      await ui.setFieldOn('plan', 'description', false);
      expect(ui.fieldOn('plan', 'description'), isFalse);
      expect(ui.fieldOn('voice', 'description'), isTrue,
          reason: 'each form has its own switches');
      await ui.setFieldOn('plan', 'description', true);
      expect(ui.fieldOn('plan', 'description'), isTrue);
      // Unknown fields are ignored.
      await ui.setFieldOn('plan', 'nope', false);
      expect(ui.fieldOn('plan', 'nope'), isTrue);
    });

    // Audit 2026-12-04: off by default (the user's choice); the window
    // stays 23:00-07:00 for when the user turns them on.
    test('quiet hours are off by default, window 23:00-07:00', () async {
      final ui = UiPrefsService();
      await ui.init();
      expect(ui.quietOn, isFalse);
      expect(ui.quietFrom, 23 * 60);
      expect(ui.quietTo, 7 * 60);
    });

    test('habit presets: every pack works, no duplicates, own category',
        () {
      final titles = <String>{};
      for (final pack in HabitsStorageService.presetPacks) {
        final habits = HabitsStorageService.getPresetPack(pack.id);
        expect(habits, isNotEmpty, reason: pack.id);
        final ids = habits.map((h) => h.id).toSet();
        expect(ids.length, habits.length, reason: 'unique ids in ${pack.id}');
        for (final h in habits) {
          expect(h.category, isEmpty, reason: 'presets add no category');
          expect(h.routine, isEmpty);
          expect(titles.add('${pack.id}/${h.title}'), isTrue);
        }
      }
      final morning = HabitsStorageService.getPresetPack('morning_energy')
          .map((h) => h.title);
      expect(morning, contains('План головних цілей дня'));
      final mind = HabitsStorageService.getPresetPack('mindfulness_discipline')
          .map((h) => h.title);
      expect(mind, contains('Медитація'));
      final study =
          HabitsStorageService.getPresetPack('kpi_student').map((h) => h.title);
      expect(study.any((t) => t.contains('МКР')), isFalse);
    });

    test('a preset pack adds into a list that already has habits', () async {
      final s = HabitsStorageService();
      await s.init();
      await s.upsertHabitWithDeduplication(
          HabitsStorageService.getPresetPack('health_sport').first);
      final before = s.activeHabits.length;
      for (final h in HabitsStorageService.getPresetPack('health_sport')) {
        await s.upsertHabitWithDeduplication(h);
      }
      for (final h in HabitsStorageService.getPresetPack('developer_it')) {
        await s.upsertHabitWithDeduplication(h);
      }
      expect(s.activeHabits.length, before + 3 + 4);
    });
  });

  group('Round 3', () {
    test('a rating goes into the subject and the body', () {
      final raw = Uri.decodeComponent(FeedbackService.mailUri(
              kind: 'rating', text: 'Good', rating: 9, platform: 'x')
          .toString());
      expect(raw, contains('subject=Fiveam: rating 9/10'));
      expect(raw, contains('Rating: 9/10'));
      expect(raw, contains('Good'));
      final noText = Uri.decodeComponent(
          FeedbackService.mailUri(kind: 'rating', text: '', rating: 12)
              .toString());
      expect(noText, contains('rating 10/10'), reason: 'clamped to 10');
    });

    test('the rating question comes once, after days and starts', () async {
      final t0 = DateTime(2026, 11, 1, 10);
      for (var i = 0; i < 6; i++) {
        expect(await RatingPrompt.recordLaunchAndCheck(now: t0), isFalse,
            reason: 'not enough days yet');
      }
      final later = t0.add(const Duration(days: 4));
      expect(await RatingPrompt.recordLaunchAndCheck(now: later), isTrue);
      // Not shown yet (the app closed before it): it comes next start.
      expect(await RatingPrompt.recordLaunchAndCheck(now: later), isTrue);
      await RatingPrompt.markAsked();
      expect(await RatingPrompt.recordLaunchAndCheck(now: later), isFalse,
          reason: 'only once');
    });

    test('a Zoom link for one day and any class type', () {
      final links = {
        KpiScheduleService.buildLessonKey(
            week: 1, day: 'Ср', type: 'ALL', name: 'Фізика'): 'https://z/1',
      };
      String? find(String day, String type) => KpiScheduleService.resolveZoomLink(
          links, week: 1, day: day, type: type, name: 'Фізика');
      expect(find('Ср', 'Лек'), 'https://z/1');
      expect(find('Ср', 'Прак'), 'https://z/1');
      expect(find('Чт', 'Лек'), isNull, reason: 'another day');
    });

    test('teacher and room can be hidden on the widget', () {
      final ui = UiPrefsService()
        ..showTeacher = false
        ..showRoom = false;
      final items = AndroidWidgetService.kpiItemsFor(
          [_lesson('a', 'Лек', 1, 'Ср')], DateTime(2026, 11, 18), 1);
      expect(items.single['teacher'], '');
      expect(items.single['room'], '');
      ui
        ..showTeacher = true
        ..showRoom = true;
    });

    test('plan item extras survive a save and a sync', () {
      final s = ScheduleSlotItem(
        id: 'x',
        logicalDate: '2026-11-20',
        startTime: '10:00',
        endTime: '11:00',
        title: 'Зустріч',
        category: '',
        iconCodePoint: 0,
        colorHex: '#4F6BFF',
        location: 'Корпус 7',
        guests: const ['a@example.com'],
        addMeet: true,
        colorId: '7',
      );
      final back = ScheduleSlotItem.fromMap(s.toMap());
      expect(back.location, 'Корпус 7');
      expect(back.guests, ['a@example.com']);
      expect(back.addMeet, isTrue);
      expect(back.colorId, '7');
      // Old data without the fields still reads.
      final old = ScheduleSlotItem.fromMap({
        'id': 'y',
        'logicalDate': '2026-11-20',
        'startTime': '10:00',
        'endTime': '11:00',
        'title': 'Old',
      });
      expect(old.guests, isEmpty);
      expect(old.addMeet, isFalse);
    });

    test('categories that presets added are removed once', () async {
      SharedPreferences.setMockInitialValues({
        'item_categories_v1': ['Здоровʼя', 'Моя', 'Study'],
      });
      expect(await ItemCategories.removePresetLeftovers(), isTrue);
      expect(await ItemCategories.load(), ['Моя']);
      await ItemCategories.save(['Моя', 'Study']);
      expect(await ItemCategories.removePresetLeftovers(), isFalse,
          reason: 'only once: a category the user adds later stays');
      expect(await ItemCategories.load(), ['Моя', 'Study']);
    });
  });

  group('Round 4', () {
    test('a new colour is one that is not used yet', () {
      const palette = [Color(0xFF000001), Color(0xFF000002), Color(0xFF000003)];
      for (var i = 0; i < 20; i++) {
        final c = UiPrefsService.pickFreeColor(
            palette, const [Color(0xFF000001), Color(0xFF000003)]);
        expect(c, const Color(0xFF000002));
      }
      // All taken: still a palette colour.
      expect(palette, contains(UiPrefsService.pickFreeColor(palette, palette)));
    });

    test('colours are on on a fresh install', () async {
      final ui = UiPrefsService();
      await ui.init();
      expect(ui.itemColors, isTrue);
      expect(ui.showTeacher, isTrue);
      expect(ui.showRoom, isTrue);
      expect(ui.calendarInPlan, isTrue);
    });

    test('calendar events can be ticked in the plan', () async {
      final svc = ExternalCalendarService();
      await svc.loadDone();
      final day = LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate());
      expect(svc.isDone(day, 'ev1'), isFalse);
      await svc.toggleDone(day, 'ev1');
      expect(svc.isDone(day, 'ev1'), isTrue);
      await svc.toggleDone(day, 'ev1');
      expect(svc.isDone(day, 'ev1'), isFalse);
    });

    test('the manual task order is saved', () async {
      final s = TasksStorageService();
      await s.init();
      await s.setTaskOrder(['b', 'a', 'c']);
      expect(s.taskOrder, ['b', 'a', 'c']);
      final p = await SharedPreferences.getInstance();
      expect(p.getStringList('app_task_manual_order_v1'), ['b', 'a', 'c']);
    });
  });
}
