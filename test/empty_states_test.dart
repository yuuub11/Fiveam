import 'dart:async';

import 'package:daily_tracker_app/core/localization/app_strings.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:daily_tracker_app/presentation/screens/habits_screen.dart';
import 'package:daily_tracker_app/presentation/screens/welcome_screen.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:daily_tracker_app/presentation/widgets/extra_class_sheet.dart';
import 'package:daily_tracker_app/presentation/widgets/google_sign_in_button.dart';
import 'package:daily_tracker_app/presentation/widgets/party_face.dart';
import 'package:daily_tracker_app/presentation/widgets/study_os_svg_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget child) => MaterialApp(home: child);

void _phone(WidgetTester t, [Size size = const Size(390, 844)]) {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await UiPrefsService().init();
    WelcomeGate.pending.value = false;
  });

  group('first install', () {
    test('only a clean device gets the welcome', () async {
      var p = await SharedPreferences.getInstance();
      await WelcomeGate.prepare(p);
      expect(WelcomeGate.pending.value, isTrue);
      // Closed before the end: shown again at the next start.
      await p.setBool(SettingsService.cleanSlateKey, true);
      WelcomeGate.pending.value = false;
      await WelcomeGate.prepare(p);
      expect(WelcomeGate.pending.value, isTrue);

      final done = WelcomeGate.finished();
      await WelcomeGate.finish();
      await done;
      await WelcomeGate.prepare(p);
      expect(WelcomeGate.pending.value, isFalse);
    });

    test('an old user does not get it', () async {
      for (final key in [
        SettingsService.cleanSlateKey,
        SettingsService.settingsKey,
      ]) {
        SharedPreferences.setMockInitialValues(
            {key: key == SettingsService.cleanSlateKey ? true : '{}'});
        await WelcomeGate.prepare(await SharedPreferences.getInstance());
        expect(WelcomeGate.pending.value, isFalse, reason: key);
      }
      expect(BackupService.isBackedUpKey(WelcomeGate.pendingKey), isFalse);
    });
  });

  group('welcome steps', () {
    testWidgets('sign-in opens step 2, chosen tabs are hidden', (t) async {
      _phone(t);
      var done = 0;
      await t.pumpWidget(_app(WelcomeScreen(
        onDone: () => done++,
        signIn: () async => null,
      )));
      await t.tap(find.byType(GoogleSignInButton));
      await t.pumpAndSettle();
      await t.tap(find.text(AppStrings.navKpi));
      await t.tap(find.text(AppStrings.navPlan)); // the plan always stays
      await t.pump();
      await t.tap(find.text(tr('Почати', 'Start')));
      await t.pumpAndSettle();
      expect(done, 1);
      expect(UiPrefsService().hiddenTabs, {1});
    });

    testWidgets('untouched tabs from the cloud are kept', (t) async {
      _phone(t);
      await UiPrefsService().setTabHidden(3, true);
      await t.pumpWidget(_app(
          WelcomeScreen(onDone: () {}, signIn: () async => null)));
      await t.tap(find.text(tr('Далі', 'Next')));
      await t.pumpAndSettle();
      await t.tap(find.text(tr('Почати', 'Start')));
      await t.pumpAndSettle();
      expect(UiPrefsService().hiddenTabs, {3});
    });

    testWidgets('error, cancel, and Next while sign-in waits', (t) async {
      _phone(t);
      var answer = Completer<String?>();
      await t.pumpWidget(_app(WelcomeScreen(
          onDone: () {}, signIn: () => answer.future)));
      Future<void> signIn(String? a) async {
        answer = Completer();
        await t.tap(find.byType(GoogleSignInButton));
        await t.pump();
        answer.complete(a);
        await t.pumpAndSettle();
      }

      await signIn('no network');
      expect(find.text('no network'), findsOneWidget);
      await signIn('cancel');
      expect(find.text('no network'), findsNothing);
      expect(find.byType(GoogleSignInButton), findsOneWidget);

      answer = Completer();
      await t.tap(find.byType(GoogleSignInButton));
      await t.pump();
      await t.tap(find.text(tr('Далі', 'Next')));
      await t.pump(const Duration(seconds: 1));
      answer.complete('late error');
      await t.pumpAndSettle();
      expect(find.text(tr('Почати', 'Start')), findsOneWidget);
      expect(find.text('late error'), findsNothing);

      // Back returns to step 1.
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(GoogleSignInButton), findsOneWidget);
    });

    testWidgets('fits a small phone and a large font', (t) async {
      for (final size in const [Size(320, 480), Size(740, 360)]) {
        _phone(t, size);
        await t.pumpWidget(_app(Builder(
          builder: (c) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: WelcomeScreen(
                key: ValueKey(size), onDone: () {}, signIn: () async => null),
          ),
        )));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await t.tap(find.text(tr('Далі', 'Next')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
    });
  });

  testWidgets('empty state has no card; the drawing replaces the icon',
      (t) async {
    await t.pumpWidget(_app(const Material(
      child: Column(children: [
        DfEmpty(svg: StudyOsSvgIcons.planSvg, title: 'a', text: 'b'),
        DfEmpty(art: PartyFace(), title: 'c'),
      ]),
    )));
    await t.pumpAndSettle();
    expect(find.byType(DfCard), findsNothing);
    expect(find.byType(PartyFace), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('day chip: a dot per class, seven at most', (t) async {
    Future<int> dots(int? n) async {
      await t.pumpWidget(_app(Center(
        child: SizedBox(
          width: 46,
          child: DfDayChip(
              top: 'пн', main: '28', selected: false, onTap: () {}, dots: n),
        ),
      )));
      expect(t.takeException(), isNull);
      return find
          .byWidgetPredicate((w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).shape == BoxShape.circle)
          .evaluate()
          .length;
    }

    expect(await dots(null), 0);
    expect(await dots(0), 0);
    expect(await dots(3), 3);
    expect(await dots(12), 7);
  });

  group('habit menu', () {
    Future<void> open(WidgetTester t, {Size size = const Size(390, 844)}) async {
      _phone(t, size);
      await HabitsStorageService().upsertHabitWithDeduplication(StoredHabit(
        id: 'menu_habit',
        title: 'Вода',
        category: '',
        colorHex: '#8F7CF0',
        iconCodePoint: 0,
        description: '',
        frequencyLabel: '',
        streakDays: 0,
      ));
      await t.pumpWidget(_app(const HabitsScreen()));
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.byTooltip(tr('Опції звички', 'Habit options')).first);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
    }

    StoredHabit stored() => HabitsStorageService()
        .allHabits
        .firstWhere((h) => h.id == 'menu_habit');

    testWidgets('colour is saved and the menu stays open', (t) async {
      await open(t);
      final green = find.bySemanticsLabel(tr('Колір 2', 'Colour 2'));
      await t.tap(green);
      await t.pump(const Duration(seconds: 1));
      expect(stored().colorHex.toUpperCase(), contains('3FB67F'));
      expect(find.text(tr('Видалити', 'Delete')), findsOneWidget);
      await t.tapAt(const Offset(5, 5));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.text(tr('Видалити', 'Delete')), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('stays on a short screen', (t) async {
      await open(t, size: const Size(360, 420));
      expect(t.takeException(), isNull);
      final item = t.getRect(find.text(tr('Редагувати', 'Edit')));
      expect(item.top, greaterThanOrEqualTo(0));
      expect(item.right, lessThanOrEqualTo(360));
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('extra class form opens outside settings', (t) async {
    _phone(t);
    await t.pumpWidget(_app(Scaffold(
      body: Builder(
        builder: (c) => TextButton(
            onPressed: () => showExtraClassSheet(c), child: const Text('go')),
      ),
    )));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.text(tr('Додаткова пара', 'Extra class')), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
