import 'dart:convert';

import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// TalkBack reads every button, and text is readable on every palette.
void main() {
  tearDown(() {
    LogicalDateHelper.clock = DateTime.now;
    AppTheme.applySettings(palette: 'auto', accent: 'auto');
  });

  Future<void> frames(WidgetTester t, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  for (final palette in ['graphite', 'light', 'paper']) {
    testWidgets('empty app, $palette', (t) async {
      final semantics = t.ensureSemantics();
      LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
      SharedPreferences.setMockInitialValues({
        SettingsService.settingsKey:
            jsonEncode({'language': 'uk', 'color_palette_id': palette}),
      });
      SettingsService().forgetCache();
      await t.runAsync(() => SettingsService().getSettings());
      AppTheme.applySettings(palette: palette, accent: 'auto');
      await HabitsStorageService().init();
      await TasksStorageService().init();
      await UiPrefsService().init();
      t.view.physicalSize = const Size(412, 915) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(const DailyTrackerApp());
      await frames(t);

      final wrong = <String>[];
      for (final tab in ['План', 'КПІ', 'Звички', 'Deep Work', 'Аналітика']) {
        await t.tap(find.text(tab).last);
        await frames(t);
        for (final g in [
          labeledTapTargetGuideline,
          textContrastGuideline,
          // The app's own minimum (app_theme.dart).
          const MinimumTapTargetGuideline(size: Size(44, 44), link: ''),
        ]) {
          final r = await g.evaluate(t);
          if (!r.passed) wrong.add('$tab: ${g.description}\n${r.reason}');
        }
      }
      expect(wrong, isEmpty, reason: wrong.join('\n'));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
      semantics.dispose();
    });
  }
}
