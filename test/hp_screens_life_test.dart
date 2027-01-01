import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/presentation/screens/deep_work_screen.dart';
import 'package:daily_tracker_app/presentation/screens/habit_detail_screen.dart';
import 'package:daily_tracker_app/presentation/screens/habits_screen.dart';
import 'package:daily_tracker_app/presentation/screens/settings/barriers_window.dart';
import 'package:daily_tracker_app/presentation/screens/statistics_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await UiPrefsService().init();
    await SettingsService().getSettings();
    await HabitsStorageService().init();
    await TasksStorageService().init();
    LogicalDateHelper.clock = () => DateTime(2026, 12, 10, 12);
  });

  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  testWidgets('HabitDotGrid maps done, covered, idle and future cells accurately',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: HabitDotGrid(
          doneKeys: {'2026-12-10'},
          coveredKeys: {'2026-12-09'},
          color: Colors.blue,
          weeks: 2,
        ),
      ),
    ));

    final painters = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<HabitDotBlockPainter>()
        .toList();
    expect(painters, isNotEmpty);

    final allCells = [for (final p in painters) ...p.cells];
    expect(allCells.where((c) => c == HabitDotBlockPainter.done), hasLength(1));
    expect(
        allCells.where((c) => c == HabitDotBlockPainter.covered), hasLength(1));
    expect(allCells.where((c) => c == HabitDotBlockPainter.future),
        isNotEmpty);
  });

  testWidgets('HabitDetailScreen caches stats across month switches',
      (tester) async {
    final habit = StoredHabit(
      id: 'hp_detail_1',
      title: 'Read 20m',
      category: 'Study',
      colorHex: '#4C7EFF',
      iconCodePoint: 0,
      repeatType: 'Daily',
      frequency: 7,
    );
    await HabitsStorageService().upsertHabitWithDeduplication(habit);
    await HabitsStorageService().toggleHabitCompletion(
      habit.id,
      timestamp: DateTime(2026, 12, 10, 10),
    );

    await tester.pumpWidget(MaterialApp(
      home: HabitDetailScreen(
        habit: habit,
        onEdit: (_) async {},
        onDelete: (_) async => false,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Read 20m'), findsOneWidget);
    await tester.tap(find.byTooltip('Попередній місяць'));
    await tester.pumpAndSettle();
    expect(find.text('Read 20m'), findsOneWidget);
  });

  testWidgets('StatisticsScreen uses year-scoped hero key and renders charts',
      (tester) async {
    final habit = StoredHabit(
      id: 'hp_stat_1',
      title: 'Workout',
      category: 'Health',
      colorHex: '#34D399',
      iconCodePoint: 0,
      createdAt: DateTime(2026, 12, 10),
    );
    await HabitsStorageService().upsertHabitWithDeduplication(habit);

    await tester.pumpWidget(const MaterialApp(home: StatisticsScreen()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('hero_2026_12_all')), findsOneWidget);

    await tester.tap(find.byTooltip('Обрати місяць'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('лис').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hero_2026_11_all')), findsOneWidget);
  });

  testWidgets('an archived habit stays in its past months', (tester) async {
    LogicalDateHelper.clock = () => DateTime(2026, 11, 10, 12);
    final store = HabitsStorageService();
    await store.upsertHabitWithDeduplication(StoredHabit(
      id: 'old',
      title: 'Old habit',
      category: '',
      colorHex: '#34D399',
      iconCodePoint: 0,
      createdAt: DateTime(2026, 11, 2),
    ));
    await store.toggleHabitCompletion('old');
    await store.archiveHabit('old', true);
    LogicalDateHelper.clock = () => DateTime(2026, 12, 20, 12);

    await tester.pumpWidget(const MaterialApp(home: StatisticsScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Old habit'), findsNothing);
    await tester.tap(find.byTooltip('Обрати місяць'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('лис').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Old habit'), findsWidgets);
    expect(find.text('найдовша 1 дн'), findsOneWidget);
  });

  testWidgets('HabitsScreen renders Today, Week and Overall views cleanly',
      (tester) async {
    final habit = StoredHabit(
      id: 'hp_hab_1',
      title: 'Hydrate',
      category: 'Health',
      colorHex: '#8B5CF6',
      iconCodePoint: 0,
      createdAt: DateTime(2026, 12, 10),
    );
    await HabitsStorageService().upsertHabitWithDeduplication(habit);

    await tester.pumpWidget(const MaterialApp(home: HabitsScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Hydrate'), findsOneWidget);

    await tester.tap(find.text('Тиждень'));
    await tester.pumpAndSettle();
    expect(find.text('Hydrate'), findsOneWidget);

    await tester.tap(find.text('Загалом'));
    await tester.pumpAndSettle();
    expect(find.byType(HabitDotGrid), findsWidgets);
  });

  testWidgets('DeepWorkScreen and BarriersWindow mount cleanly', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: DeepWorkScreen()));
    await tester.pump();
    expect(find.byKey(const ValueKey('deep_work_ring')), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: BarriersWindow())),
    ));
    await tester.pump();
    expect(find.byType(BarriersWindow), findsOneWidget);
  });
}
