import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/presentation/screens/schedule_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wait_for.dart';

KpiLesson _lesson(String id, String time, String end, String name, String type,
        String teacher, int week, String day) =>
    KpiLesson(
      id: 'custom_$id',
      name: name,
      type: type,
      time: time,
      endTime: end,
      dates: const [],
      week: week,
      day: day,
      location: '4-219',
      zoomUrl: id.startsWith('a') ? 'https://zoom.us/j/own' : null,
      lecturer: teacher,
    );

void main() {
  test('teacher names get short, several teachers keep surnames', () {
    const f = KpiScheduleService.shortTeachers;
    expect(f('Іванюк Олена Володимирівна'), 'Іванюк О. В.');
    expect(f('Галецький Олександр Сергійович / Касьян Андрій Валерійович'),
        'Галецький / Касьян');
    expect(f('Петренко О. І.'), 'Петренко О. І.');
    expect(f(''), '');
  });

  group('class cards', () {
    // Real letter widths: the test font is much wider.
    setUpAll(() async {
      final f = FontLoader('Geist');
      for (final w in ['Regular', 'Medium', 'SemiBold']) {
        f.addFont(rootBundle.load('assets/fonts/Geist-$w.ttf'));
      }
      await f.load();
    });

    tearDown(() => LogicalDateHelper.clock = DateTime.now);
    setUp(() async {
      LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
      SharedPreferences.setMockInitialValues({});
      KpiScheduleService.httpForTest = MockClient((r) async => http.Response(
          r.url.path.contains('current') ? '{"currentWeek": 1}' : '[]', 200));
      await SettingsService().getSettings();
      await UiPrefsService().init();
      final day = const ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Пн'][
          LogicalDateHelper.currentLogicalDate().weekday - 1];
      final s = KpiScheduleService();
      for (final l in await s.getCustomLessons()) {
        await s.deleteCustomLesson(l.id);
      }
      for (final w in [1, 2]) {
        await s.addCustomLesson(_lesson('a$w', '00:01', '00:02', 'Хімія', 'Лаб',
            'Іванюк Олена Володимирівна', w, day));
        await s.addCustomLesson(_lesson('b$w', '00:03', '00:04',
            'Технологія конструкційних матеріалів', 'Прак', '', w, day));
      }
    });

    Future<void> open(WidgetTester t) async {
      t.view.physicalSize = const Size(390, 900) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: AppTheme.darkTheme,
        home: ScheduleScreen(onOpenSettings: ([_]) {}, onOpenVoice: () {}),
      ));
      await waitFor(t, () => find.text('Хімія').evaluate().isNotEmpty);
      await t.pump(const Duration(seconds: 1));
    }

    Finder card(String name) => find
        .ancestor(of: find.text(name), matching: find.byType(DfCard))
        .first;

    testWidgets('no spare height, centred Zoom, no grey after the class',
        (t) async {
      await open(t);
      final a = t.getRect(card('Хімія'));
      final b = t.getRect(card('Технологія конструкційних матеріалів'));
      // A short name does not get the height of a long one.
      expect(a.height, lessThan(96));
      for (final (i, r) in [a, b].indexed) {
        expect(t.getCenter(find.text('Zoom').at(i)).dy,
            moreOrLessEquals(r.center.dy, epsilon: 1.5));
      }
      expect(t.widget<Text>(find.text('Хімія')).style!.color, AppTheme.text);
      expect(t.widget<DfTag>(find.widgetWithText(DfTag, 'Практика')).color,
          AppTheme.danger);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('a link for one class is saved and removed', (t) async {
      await open(t);
      Future<void> press(String label) async {
        await t.tap(find.text(label));
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
        await t.pumpAndSettle();
      }

      final s = KpiScheduleService();
      Future<List<String>> links() async => [
            for (final v
                in (await t.runAsync(() => s.getZoomLinks()))!.values)
              if (v.startsWith('http')) v
          ];

      await t.tap(find.text('Хімія'));
      await t.pumpAndSettle();
      expect(find.text('Тільки ця пара'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'https://zoom.us/j/7');
      await press('Зберегти');
      expect(await links(), ['https://zoom.us/j/7']);

      await t.tap(find.text('Хімія'));
      await t.pumpAndSettle();
      await press('Прибрати');
      expect(await links(), isEmpty);
      // The link typed when the class was added is gone too.
      final all = await t.runAsync(() => s.getCustomLessons());
      expect(all!.firstWhere((l) => l.id == 'custom_a1').zoomUrl, isNull);
      await t.pump(const Duration(seconds: 5));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });
  });
}
