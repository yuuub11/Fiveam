import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_tracker_app/data/services/update_service.dart';
import 'package:daily_tracker_app/presentation/widgets/update_dialog.dart';

const _rowKey = 'sync_app_release_row_v1';
const _checkedKey = 'sync_app_release_checked_ms_v1';
const _minBuildKey = 'sync_app_release_min_build_v1';
const _skippedKey = 'sync_app_release_skipped_build_v1';

ReleaseInfo _rel({
  int latest = 5,
  int min = 0,
  String url = 'https://example.com/Fiveam.apk',
}) =>
    ReleaseInfo(
      latest: '1.$latest.0',
      latestBuild: latest,
      minBuild: min,
      url: url,
    );

void main() {
  // Tests get the build number of pubspec.yaml: it grows with each release.
  final build = UpdateService.currentBuild;
  test('the build number is known', () => expect(build, greaterThan(0)));

  group('decide', () {
    UpdateLevel d(ReleaseInfo? r, {int current = 3, bool web = false, int? skipped}) =>
        UpdateService.decide(
            current: current, release: r, isWeb: web, skippedBuild: skipped);

    test('no row: nothing', () => expect(d(null), UpdateLevel.none));
    test('same or newer build: nothing', () {
      expect(d(_rel(latest: 3)), UpdateLevel.none);
      expect(d(_rel(latest: 3), current: 4), UpdateLevel.none);
    });
    test('older build: optional', () => expect(d(_rel()), UpdateLevel.optional));
    test('below min_build: required', () {
      expect(d(_rel(min: 4)), UpdateLevel.required);
      // min_build equal to this build is allowed.
      expect(d(_rel(min: 3)), UpdateLevel.optional);
    });
    test('required cannot be skipped', () {
      expect(d(_rel(min: 4), skipped: 5), UpdateLevel.required);
    });
    test('"Later" hides that version, not a newer one', () {
      expect(d(_rel(), skipped: 5), UpdateLevel.none);
      expect(d(_rel(latest: 6), skipped: 5), UpdateLevel.optional);
    });
    test('no link: nothing on Android/Windows, a reload on the web', () {
      expect(d(_rel(url: '')), UpdateLevel.none);
      expect(d(_rel(url: ''), web: true), UpdateLevel.optional);
    });
    test('required is shown also without a link', () {
      expect(d(_rel(min: 4, url: '')), UpdateLevel.required);
    });
  });

  group('ReleaseInfo.fromMap', () {
    test('reads a full row', () {
      final r = ReleaseInfo.fromMap({
        'latest': '1.2.0',
        'latest_build': 7,
        'min_build': 2,
        'url': 'https://x.dev/a.apk',
        'notes_uk': 'Нове',
        'notes_en': 'New',
      })!;
      expect(r.latest, '1.2.0');
      expect(r.latestBuild, 7);
      expect(r.minBuild, 2);
      expect(r.url, 'https://x.dev/a.apk');
      expect(r.notesUk, 'Нове');
    });
    test('broken rows are ignored', () {
      expect(ReleaseInfo.fromMap(null), isNull);
      expect(ReleaseInfo.fromMap('x'), isNull);
      expect(ReleaseInfo.fromMap({'latest': '1', 'latest_build': 0}), isNull);
      expect(ReleaseInfo.fromMap({'latest': '', 'latest_build': 2}), isNull);
      expect(
          ReleaseInfo.fromMap(
              {'latest': '1', 'latest_build': 2, 'min_build': 3}),
          isNull);
      expect(ReleaseInfo.fromMap({'latest': '1', 'latest_build': '2'}), isNull);
    });
    test('only https links are kept', () {
      for (final bad in ['http://x.dev/a.apk', 'file:///c:/a.exe', 'javascript:1']) {
        final r = ReleaseInfo.fromMap(
            {'latest': '1', 'latest_build': 2, 'url': bad})!;
        expect(r.url, '', reason: bad);
      }
    });
    test('toMap round trip', () {
      final r = _rel(min: 2);
      final back = ReleaseInfo.fromMap(jsonDecode(jsonEncode(r.toMap())))!;
      expect(back.toMap(), r.toMap());
    });
  });

  test('windowsKey picks the architecture from the Dart version', () {
    expect(UpdateService.windowsKey('3.10.0 (stable) on "windows_arm64"'),
        'windows-arm64');
    expect(UpdateService.windowsKey('3.10.0 (stable) on "windows_x64"'),
        'windows-x64');
  });

  group('check and the sync block', () {
    setUp(() => UpdateService().resetForTest());

    test('no server (tests): the cached row decides', () async {
      SharedPreferences.setMockInitialValues({
        _rowKey: jsonEncode(_rel(latest: build + 4).toMap()),
      });
      final (level, rel) = await UpdateService().check(platform: 'android');
      expect(level, UpdateLevel.optional);
      expect(rel!.latestBuild, build + 4);
      expect(UpdateService().syncBlocked.value, isFalse);
    });

    test('a failed fetch keeps the old check time (asks again later)', () async {
      SharedPreferences.setMockInitialValues({});
      await UpdateService().check(platform: 'android');
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(_checkedKey), isNull);
    });

    test('required blocks sync and the block survives a restart', () async {
      SharedPreferences.setMockInitialValues({
        _rowKey: jsonEncode(_rel(min: build + 1).toMap()),
      });
      final (level, _) = await UpdateService().check(platform: 'android');
      expect(level, UpdateLevel.required);
      expect(UpdateService().syncBlocked.value, isTrue);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(_minBuildKey), build + 1);

      UpdateService().resetForTest();
      await UpdateService().loadBlock(); // next start, offline
      expect(UpdateService().syncBlocked.value, isTrue);
    });

    test('a lower min_build lifts the block', () async {
      SharedPreferences.setMockInitialValues({_minBuildKey: build + 8});
      await UpdateService().loadBlock();
      expect(UpdateService().syncBlocked.value, isTrue);
      final p = await SharedPreferences.getInstance();
      await p.setString(_rowKey, jsonEncode(_rel(min: 0).toMap()));
      await UpdateService().check(platform: 'android');
      expect(UpdateService().syncBlocked.value, isFalse);
    });

    test('skip stores the build', () async {
      SharedPreferences.setMockInitialValues({});
      await UpdateService().skip(5);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(_skippedKey), 5);
    });
  });

  group('dialog', () {
    Future<void> open(WidgetTester t, UpdateLevel level, ReleaseInfo r) async {
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showUpdateDialog(ctx, level, r),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
    }

    testWidgets('optional: "Later" hides this version', (t) async {
      SharedPreferences.setMockInitialValues({});
      await open(t, UpdateLevel.optional, _rel());
      expect(find.text('Вийшла версія 1.5.0'), findsOneWidget);
      expect(find.text('Оновити'), findsOneWidget);
      await t.tap(find.text('Пізніше'));
      await t.pumpAndSettle();
      expect(find.text('Вийшла версія 1.5.0'), findsNothing);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(_skippedKey), 5);
    });

    testWidgets('required: "Later" does not skip it', (t) async {
      SharedPreferences.setMockInitialValues({});
      await open(t, UpdateLevel.required, _rel(min: 2));
      expect(find.text('Потрібне оновлення'), findsOneWidget);
      await t.tap(find.text('Пізніше'));
      await t.pumpAndSettle();
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(_skippedKey), isNull);
    });

    testWidgets('no link: no Update button', (t) async {
      SharedPreferences.setMockInitialValues({});
      await open(t, UpdateLevel.required, _rel(min: 2, url: ''));
      expect(find.text('Оновити'), findsNothing);
      expect(find.text('Пізніше'), findsOneWidget);
    });
  });
}
