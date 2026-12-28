import 'dart:ui';

import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/main.dart';
import 'package:daily_tracker_app/presentation/screens/daily_tasks_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FrameWork {
  int builds = 0;
  int paints = 0;
}

Future<FrameWork> count(Future<void> Function() act) async {
  final work = FrameWork();
  debugOnRebuildDirtyWidget = (_, _) => work.builds++;
  debugOnProfilePaint = (_) => work.paints++;
  try {
    await act();
  } finally {
    debugOnRebuildDirtyWidget = null;
    debugOnProfilePaint = null;
  }
  return work;
}

Future<void> pumpFor(WidgetTester t, int ms) async {
  for (var i = 0; i < ms ~/ 16; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> openPlan(WidgetTester t, Size size) async {
  LogicalDateHelper.clock = () => DateTime(2026, 12, 7, 12);
  SharedPreferences.setMockInitialValues({SettingsService.cleanSlateKey: true});
  SettingsService().forgetCache();
  await t.runAsync(() => SettingsService().getSettings());
  await HabitsStorageService().init();
  await TasksStorageService().init();
  await UiPrefsService().init();
  for (var i = 0; i < 12; i++) {
    final hour = '${8 + i}'.padLeft(2, '0');
    await TasksStorageService().applyRemoteSlot(ScheduleSlotItem(
      id: 'work_$i',
      logicalDate: '2026-12-07',
      startTime: '$hour:00',
      endTime: '$hour:45',
      title: 'Пункт $i',
      category: '',
      iconCodePoint: 0,
      colorHex: '#4C7EFF',
    ));
  }
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(const DailyTrackerApp());
  await pumpFor(t, 1600);
}

void main() {
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  testWidgets('hover redraws the row, not the page', (t) async {
    await openPlan(t, const Size(1280, 800));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(5, 5));
    await mouse.moveTo(t.getCenter(find.text('Пункт 1')));
    await pumpFor(t, 400);
    final work = await count(() async {
      for (final row in ['Пункт 2', 'Пункт 3', 'Пункт 4']) {
        await mouse.moveTo(t.getCenter(find.text(row)));
        await pumpFor(t, 400);
      }
    });
    debugPrint('[work] hover: ${work.paints} paints, ${work.builds} builds');
    expect(work.paints, lessThan(400));
    await mouse.removePointer();
    await pumpFor(t, 400);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('the add window slides without redrawing its content',
      (t) async {
    await openPlan(t, const Size(390, 844));
    (t.state(find.byType(DailyTasksScreen)) as DfCreatesItems).openCreate();
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    final slide = await count(() => pumpFor(t, 320));
    debugPrint('[work] slide: ${slide.paints} paints, ${slide.builds} builds');
    expect(slide.paints, lessThan(2000));
    expect(t.testTextInput.isVisible, isFalse);
    await pumpFor(t, 640);
    expect(t.testTextInput.isVisible, isTrue);
    final keyboard = await count(() async {
      for (var h = 20.0; h <= 300; h += 20) {
        t.view.viewInsets = FakeViewPadding(bottom: h);
        await t.pump(const Duration(milliseconds: 16));
      }
    });
    debugPrint(
        '[work] keyboard: ${keyboard.paints} paints, ${keyboard.builds} builds');
    expect(keyboard.paints, lessThan(2000));
    expect(keyboard.builds, lessThan(2000));
    expect(t.takeException(), isNull);
    t.view.viewInsets = FakeViewPadding.zero;
    await t.pumpWidget(const SizedBox());
    await pumpFor(t, 1000);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a slow first frame does not make the window jump', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDfSheet<void>(
            context,
            builder: (_) =>
                const DfSheetBody(children: [SizedBox(height: 400)]),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    for (var again = 0; again < 2; again++) {
      await t.tap(find.text('open'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 120));
      final sheet = find.byType(DfSheetBody);
      final after = 844 - t.getTopLeft(sheet).dy;
      debugPrint('[work] after a 120 ms frame: ${after.round()} px');
      expect(after, lessThan(t.getSize(sheet).height * 0.35));
      await pumpFor(t, 640);
      expect(t.getBottomLeft(sheet).dy, 844);
      Navigator.of(t.element(sheet)).pop();
      await pumpFor(t, 640);
      expect(sheet, findsNothing);
    }
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a sheet dragged to the bottom and back still works', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDfSheet<void>(
            context,
            builder: (_) =>
                const DfSheetBody(children: [SizedBox(height: 400)]),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pump();
    await pumpFor(t, 640);
    final sheet = find.byType(DfSheetBody);
    final drag = await t.startGesture(t.getTopLeft(sheet) + const Offset(195, 12));
    await drag.moveBy(const Offset(0, 40));
    await drag.moveBy(const Offset(0, 900));
    await pumpFor(t, 64);
    await drag.moveBy(const Offset(0, -930));
    await pumpFor(t, 64);
    await drag.up();
    await pumpFor(t, 640);
    expect(t.takeException(), isNull);
    expect(t.getBottomLeft(sheet).dy, closeTo(844, 1));
    await t.drag(sheet, const Offset(0, 420));
    await pumpFor(t, 800);
    expect(sheet, findsNothing);
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a hovered tab can become the chosen one', (t) async {
    var hover = true;
    late StateSetter set;
    await t.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (_, s) {
        set = s;
        return DfPressable(
            hover: hover, onTap: () {}, child: const Text('tab'));
      }),
    ));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(find.text('tab')));
    await t.pump();
    set(() => hover = false);
    await t.pump();
    set(() => hover = true);
    await t.pump();
    expect(t.takeException(), isNull);
    await mouse.removePointer();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a field that the user chose keeps the keyboard', (t) async {
    final first = TextEditingController(), second = TextEditingController();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDfSheet<void>(
            context,
            builder: (_) => DfSheetBody(children: [
              DfField(controller: first, autofocus: true),
              DfField(controller: second),
            ]),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pump();
    await pumpFor(t, 200);
    await t.showKeyboard(find.byType(TextField).last);
    await pumpFor(t, 800);
    t.testTextInput.enterText('typed');
    await t.pump();
    expect((first.text, second.text), ('', 'typed'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
