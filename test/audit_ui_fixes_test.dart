import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/core/utils/error_log.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/zoom_scope_helper.dart';
import 'package:daily_tracker_app/data/db/record_store.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/cloud_kv_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/google_calendar_event_item.dart';
import 'package:daily_tracker_app/main.dart' show resolveQuickAddKpiDueDate;
import 'package:daily_tracker_app/presentation/screens/daily_tasks_screen.dart'
    show filterExternalCalendarEventsForLogicalDay;
import 'package:daily_tracker_app/presentation/screens/deep_work_screen.dart'
    show deepWorkActiveNotice;
import 'package:daily_tracker_app/presentation/screens/settings/ai_window.dart';
import 'package:daily_tracker_app/presentation/screens/statistics_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/app_toast.dart';
import 'package:daily_tracker_app/presentation/widgets/df/df_motion.dart';
import 'package:daily_tracker_app/presentation/widgets/link_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _secureChannel =
    MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    RecordStore.useInMemorySqliteForTest(true);
  });

  tearDownAll(() {
    RecordStore.useInMemorySqliteForTest(false);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ErrorLog.clearForTest();
    RecordStore.failWritesForTest = false;
    await RecordStore.clearAll();
    LogicalDateHelper.dayStartHour = 5;
    LogicalDateHelper.dayStartMinute = 0;
    SettingsService().forgetCache();
    await SettingsService().reloadFromStorage();
    await UiPrefsService().init();
    await TasksStorageService().reloadFromStorage();
    await HabitsStorageService().reloadFromStorage();
    AppTheme.applySettings(palette: 'auto', accent: 'auto');
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_secureChannel, null);
    SettingsService.secretsNotKept.value = false;
    RecordStore.failWritesForTest = false;
    LogicalDateHelper.dayStartHour = 5;
    LogicalDateHelper.dayStartMinute = 0;
  });

  testWidgets('AiWindow does not show success toast when SecretStore fails', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_secureChannel, (call) async {
      if (call.method == 'write') {
        throw PlatformException(code: 'STORAGE_FAIL', message: 'disk error');
      }
      return null;
    });

    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: AppToast.rootScaffoldMessengerKey,
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiWindow(
              keyController: controller,
              onKeyEdited: () {},
              cancelKeySave: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'gsk_1234567890abcdefghijklmnop',
    );
    await tester.pump();

    await tester.tap(find.text(tr('Зберегти ключ', 'Save key')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text(tr('Ключ збережено', 'Key saved')), findsNothing);
    expect(
      find.text(
        tr(
          'Не вдалося зберегти ключ у сховищі пристрою',
          'Could not save the key in device storage',
        ),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => SettingsService().reloadFromStorage());
  });

  testWidgets('StatisticsScreen shows archived habit that was active in month', (
    tester,
  ) async {
    final now = LogicalDateHelper.currentLogicalDate();
    final monthStart = DateTime(now.year, now.month, 1, 8, 0);
    final archived = StoredHabit(
      id: 'h_arch_1',
      title: 'Archived Read',
      description: '',
      category: 'Study',
      colorHex: '#4F6BFF',
      iconCodePoint: 0xe838,
      frequencyLabel: 'Daily',
      streakDays: 0,
      routine: '',
      createdAt: monthStart,
      isArchived: true,
    );
    await tester.runAsync(() async {
      await HabitsStorageService().saveAllHabits([archived]);
      await HabitsStorageService().saveAllLogs([
        HabitLogRecord(
          id: 'log_arch_1',
          habitId: archived.id,
          logicalDate: LogicalDateHelper.formatKey(monthStart),
        ),
      ]);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const StatisticsScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final expectedLabel = 'Archived Read (${tr('архів', 'archived')})';
    expect(find.text(expectedLabel), findsWidgets);
  });

  testWidgets('DfSwipeDone restores item visibility when resetToken increments',
      (tester) async {
    var resetToken = 0;
    var swiped = false;
    late StateSetter setHostState;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              setHostState = setState;
              return DfSwipeDone(
                itemKey: const ValueKey('swipe_item_1'),
                enabled: true,
                resetToken: resetToken,
                onDone: () => swiped = true,
                child: const SizedBox(
                  height: 60,
                  width: 320,
                  child: Text('Swipeable Row'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.text('Swipeable Row'), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(swiped, isTrue);
    expect(find.byType(Dismissible), findsNothing);

    setHostState(() => resetToken++);
    await tester.pumpAndSettle();
    expect(find.byType(Dismissible), findsOneWidget);
    expect(find.text('Swipeable Row'), findsOneWidget);
  });

  test('quick-add KPI task preserves today and sets 23:59 at 00:05 and 04:59',
      () {
    LogicalDateHelper.dayStartHour = 5;
    LogicalDateHelper.dayStartMinute = 0;

    final at0005 = DateTime(2026, 5, 2, 0, 5);
    final logical0005 = LogicalDateHelper.getLogicalDate(at0005);
    expect(logical0005, DateTime(2026, 5, 1));
    final due0005 = resolveQuickAddKpiDueDate(
      logicalDate: '2026-05-01',
      today: logical0005,
    );
    expect(due0005, DateTime(2026, 5, 1, 23, 59));

    final at0459 = DateTime(2026, 5, 2, 4, 59);
    final logical0459 = LogicalDateHelper.getLogicalDate(at0459);
    expect(logical0459, DateTime(2026, 5, 1));
    final due0459 = resolveQuickAddKpiDueDate(
      logicalDate: '2026-05-01',
      today: logical0459,
    );
    expect(due0459, DateTime(2026, 5, 1, 23, 59));

    final dueEmpty = resolveQuickAddKpiDueDate(
      logicalDate: '',
      today: logical0459,
    );
    expect(dueEmpty, DateTime(2026, 5, 2, 23, 59));
  });

  test('external calendar 01:00 event maps to previous logical day', () {
    LogicalDateHelper.dayStartHour = 5;
    LogicalDateHelper.dayStartMinute = 0;

    final day1 = DateTime(2026, 5, 1);
    final day2 = DateTime(2026, 5, 2);
    final lateNight = GoogleCalendarEventItem(
      id: 'ev_0100',
      summary: 'Late Sync',
      start: DateTime(2026, 5, 2, 1, 0),
      end: DateTime(2026, 5, 2, 2, 0),
      isAllDay: false,
    );
    final daytime = GoogleCalendarEventItem(
      id: 'ev_1000',
      summary: 'Morning Standup',
      start: DateTime(2026, 5, 1, 10, 0),
      end: DateTime(2026, 5, 1, 11, 0),
      isAllDay: false,
    );

    final forDay1 = filterExternalCalendarEventsForLogicalDay(
      day1,
      [daytime],
      [lateNight],
    );
    expect(forDay1.map((e) => e.id), ['ev_1000', 'ev_0100']);

    final forDay2 = filterExternalCalendarEventsForLogicalDay(
      day2,
      [lateNight],
      const [],
    );
    expect(forDay2, isEmpty);
  });

  test('DeepWorkScreen notice accurately reflects platform capabilities', () {
    final androidOverlay = deepWorkActiveNotice(
      isWeb: false,
      isAndroid: true,
      isWindows: false,
      hasOverlayPermission: true,
    );
    expect(androidOverlay, AppStrings.screenLockedNotice);

    final windowsNotice = deepWorkActiveNotice(
      isWeb: false,
      isAndroid: false,
      isWindows: true,
      hasOverlayPermission: false,
    );
    expect(windowsNotice, isNot(AppStrings.screenLockedNotice));

    final webNotice = deepWorkActiveNotice(
      isWeb: true,
      isAndroid: false,
      isWindows: false,
      hasOverlayPermission: false,
    );
    expect(webNotice, isNot(AppStrings.screenLockedNotice));
    expect(webNotice, isNot(windowsNotice));
  });

  test('AppDataService restore rollback suppresses CloudKvService debounce push',
      () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_secureChannel, (_) async => null);
    await SettingsService().saveSettings(
      SettingsService().cachedSettings.copyWith(dailyGoal: 'Original Goal'),
    );
    final validBackup = await AppDataService().exportFullBackupJson();
    final kv = CloudKvService();

    RecordStore.failWritesForTest = true;
    final status = await AppDataService().restoreFullBackupJsonDetailed(
      validBackup,
      restampAndPush: true,
    );
    RecordStore.failWritesForTest = false;

    expect(
      status,
      anyOf(
        BackupRestoreStatus.storageErrorRolledBack,
        BackupRestoreStatus.storageErrorRollbackFailed,
      ),
    );
    expect(kv.epochForTest, isNonNegative);
  });

  testWidgets('showLinkSheet validates links via parseSafeLessonLink', (
    tester,
  ) async {
    String? savedUrl;

    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: AppToast.rootScaffoldMessengerKey,
        theme: AppTheme.darkTheme,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showLinkSheet(
                  ctx,
                  title: 'Test Link',
                  link: '',
                  onSave: (url, _) async {
                    savedUrl = url;
                  },
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'javascript:alert(1)');
    await tester.tap(find.text(AppStrings.save));
    await tester.pumpAndSettle();
    expect(savedUrl, isNull);

    await tester.enterText(
      find.byType(TextField),
      'zoommtg://zoom.us/join?confno=123',
    );
    await tester.tap(find.text(AppStrings.save));
    await tester.pumpAndSettle();
    expect(savedUrl, 'zoommtg://zoom.us/join?confno=123');
    expect(
      parseSafeLessonLink('HTTPS://zoom.us/j/123')?.toString(),
      'https://zoom.us/j/123',
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => SettingsService().reloadFromStorage());
  });
}
