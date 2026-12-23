import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/presentation/widgets/cupertino_wheel_time_picker.dart';
import 'package:daily_tracker_app/presentation/widgets/date_picker_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<List<Object?>> open(
      WidgetTester t, Future<Object?> Function(BuildContext) show) async {
    final got = <Object?>[];
    await t.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme,
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () async => got.add(await show(c)),
          child: const Text('open'),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    return got;
  }

  Future<DateTime?> date(BuildContext c) => pickDateSheet(
        c,
        initialDate: DateTime(2026, 12, 23, 23, 59),
        firstDate: DateTime(2026, 12, 1),
        lastDate: DateTime(2027, 1, 31),
      );

  testWidgets('date sheet returns the tapped day', (t) async {
    final got = await open(t, date);
    await t.tap(find.text('28'));
    await t.pump();
    await t.tap(find.text('Готово'));
    await t.pumpAndSettle();
    expect(got, [DateTime(2026, 12, 28)]);
  });

  testWidgets('date sheet without a tap returns the day without a time',
      (t) async {
    final got = await open(t, date);
    await t.tap(find.text('Готово'));
    await t.pumpAndSettle();
    expect(got, [DateTime(2026, 12, 23)]);
  });

  testWidgets('date sheet closed without a choice returns null', (t) async {
    final got = await open(t, date);
    await t.tap(find.text('28'));
    await t.tap(find.byTooltip('Закрити'));
    await t.pumpAndSettle();
    expect(got, [null]);
  });

  testWidgets('time sheet returns the wheel time, or null on close',
      (t) async {
    Future<TimeOfDay?> time(BuildContext c) => CupertinoWheelTimePicker.show(c,
        initialTime: const TimeOfDay(hour: 9, minute: 30));
    var got = await open(t, time);
    await t.tap(find.text('Готово'));
    await t.pumpAndSettle();
    expect(got, [const TimeOfDay(hour: 9, minute: 30)]);
    got = await open(t, time);
    await t.tap(find.byTooltip('Закрити'));
    await t.pumpAndSettle();
    expect(got, [null]);
  });
}
