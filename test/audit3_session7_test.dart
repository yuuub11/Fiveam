import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart'
    show deadlineReminderBody, habitReminderBody;
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';

/// WCAG relative luminance.
double _lum(Color c) {
  double g(double v) =>
      v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * g(c.r) + 0.7152 * g(c.g) + 0.0722 * g(c.b);
}

double _contrast(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Ukrainian and English plural forms', () {
    expect(ukPlural(1, 'звичку', 'звички', 'звичок'), 'звичку');
    expect(ukPlural(3, 'звичку', 'звички', 'звичок'), 'звички');
    expect(ukPlural(5, 'звичку', 'звички', 'звичок'), 'звичок');
    expect(ukPlural(11, 'звичку', 'звички', 'звичок'), 'звичок');
    expect(ukPlural(21, 'звичку', 'звички', 'звичок'), 'звичку');
    expect(ukPlural(22, 'звичку', 'звички', 'звичок'), 'звички');
    expect(ukPlural(112, 'звичку', 'звички', 'звичок'), 'звичок');
    expect(ukDaysWord(2), 'дні');
    expect(enPlural(1, 'habit', 'habits'), 'habit');
    expect(enPlural(0, 'habit', 'habits'), 'habits');
  });

  test('deadline reminder texts say the day', () {
    final due = DateTime(2026, 11, 20, 23, 59);
    expect(deadlineReminderBody(due, DateTime(2026, 11, 19, 10), 'uk'),
        'Дедлайн завтра');
    expect(deadlineReminderBody(due, DateTime(2026, 11, 20, 9), 'en'),
        'Due today');
    expect(deadlineReminderBody(due, DateTime(2026, 11, 17, 9), 'en'),
        'Due soon');
    // Across the autumn clock change (a 25-hour day) it is still "tomorrow".
    expect(
        deadlineReminderBody(DateTime(2026, 10, 26, 12),
            DateTime(2026, 10, 25, 10), 'en'),
        'Due tomorrow');
    expect(habitReminderBody('en'), 'Time for this habit');
  });

  test('status colours and control borders have enough contrast', () {
    for (final id in ['light', 'paper', 'graphite', 'midnight']) {
      AppTheme.paletteId = id;
      final card = AppTheme.surface;
      final bg = AppTheme.bg;
      for (final c in [
        AppTheme.success,
        AppTheme.warning,
        AppTheme.danger,
        AppTheme.info,
      ]) {
        expect(_contrast(c, bg), greaterThanOrEqualTo(4.5), reason: id);
      }
      final border = Color.alphaBlend(AppTheme.control, card);
      expect(_contrast(border, card), greaterThanOrEqualTo(3.0), reason: id);
    }
    AppTheme.paletteId = 'graphite';
  });

  testWidgets('Ctrl+3 opens the third tab, Ctrl+1 the first', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await HabitsStorageService().init();
    tester.view.physicalSize = const Size(400 * 3, 860 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const DailyTrackerApp());
    await tester.pump(const Duration(seconds: 1));
    int tab() => tester
        .widget<IndexedStack>(find
            .byWidgetPredicate(
                (w) => w is IndexedStack && w.children.length == 5)
            .first)
        .index!;

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(seconds: 1));
    expect(tab(), 2);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(seconds: 1));
    expect(tab(), 0);
  });
}
