import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/month_stats.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _habitColors = [
  0xFF3FB67F,
  0xFF35AFC6,
  0xFF5B8DEF,
  0xFFD9A441,
  0xFFE5677A,
  0xFFD9805C,
  0xFF7C8794,
  0xFFFFFFFF,
  0xFF000000,
];

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tasks = TasksStorageService();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LogicalDateHelper.clock = () => DateTime(2026, 11, 10, 12);
    await tasks.clearAll();
  });
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  ScheduleSlotItem slot(String id, String day, bool done) => ScheduleSlotItem(
        id: id,
        logicalDate: day,
        startTime: '10:00',
        endTime: '11:00',
        title: id,
        category: '',
        iconCodePoint: 0,
        colorHex: '#4F6BFF',
        isDone: done,
      );

  test('an open item of today does not lower the month until the day ends',
      () async {
    await tasks.applyRemoteSlots([
      slot('past done', '2026-11-09', true),
      slot('today done', '2026-11-10', true),
      slot('today open', '2026-11-10', false),
    ]);
    final today = MonthStats.compute(DateTime(2026, 11));
    expect((today.planTotal, today.planDone), (2, 2));

    LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 4, 59);
    final night = MonthStats.compute(DateTime(2026, 11));
    expect((night.planTotal, night.planDone), (2, 2));

    LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 5);
    final next = MonthStats.compute(DateTime(2026, 11));
    expect((next.planTotal, next.planDone), (3, 2));
  });

  testWidgets('the checkmark is readable on every habit colour',
      (tester) async {
    for (final value in _habitColors) {
      final fill = Color(value);
      await tester.pumpWidget(MaterialApp(
          home: Material(child: DfCheckbox(value: true, color: fill))));
      final check = tester.widget<Checkbox>(find.byType(Checkbox)).checkColor!;
      expect(_contrast(check, fill), greaterThanOrEqualTo(4.5),
          reason: value.toRadixString(16));
      expect(AppTheme.onColor(fill), check);
    }
  });
}
