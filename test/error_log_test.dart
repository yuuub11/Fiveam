import 'package:daily_tracker_app/core/utils/error_log.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/presentation/widgets/feedback_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ErrorLog.clearForTest();
  });

  test('a line has the type and the app code place, not the message', () {
    final st = StackTrace.fromString(
      '#0 foo (package:daily_tracker_app/data/services/sync_service.dart:42:7)',
    );
    final line = ErrorLog.describe(
      StateError('secret task title'),
      st,
      DateTime(2026, 12, 5, 9, 3),
    );
    expect(
      line,
      '2026-12-05 09:03 StateError at lib/data/services/sync_service.dart:42',
    );
    expect(line, isNot(contains('secret')));
  });

  test('the same error is kept once, newest first, at most 20', () {
    for (var i = 0; i < 30; i++) {
      ErrorLog.record(
        Exception('x'),
        StackTrace.fromString(
          '#0 f (package:daily_tracker_app/main.dart:${i % 25}:1)',
        ),
      );
    }
    ErrorLog.record(
      Exception('x'),
      StackTrace.fromString('#0 f (package:daily_tracker_app/main.dart:3:1)'),
    );
    expect(ErrorLog.entries.length, ErrorLog.maxEntries);
    final third = RegExp(r'lib/main\.dart:3( x\d+)?$');
    expect(ErrorLog.entries.first, matches(third));
    expect(
      ErrorLog.entries.where(third.hasMatch).length,
      1,
    );
  });

  test('the log is not in a backup file', () {
    expect(BackupService.isBackedUpKey(ErrorLog.storageKey), isFalse);
    expect(BackupService.isBackedUpKey('error_log_v1'), isFalse);
  });

  test('clear() empties memory and storage', () async {
    ErrorLog.record(
      StateError('x'),
      StackTrace.fromString('#0 f (package:daily_tracker_app/main.dart:1:1)'),
    );
    await pumpEventQueue();
    final p = await SharedPreferences.getInstance();
    expect(p.getString(ErrorLog.storageKey), isNotNull);
    await ErrorLog.clear();
    expect(ErrorLog.entries, isEmpty);
    expect(p.getString(ErrorLog.storageKey), isNull);
    // A later error does not bring the old lines back.
    ErrorLog.record(
      StateError('y'),
      StackTrace.fromString('#0 f (package:daily_tracker_app/main.dart:2:1)'),
    );
    expect(ErrorLog.entries.length, 1);
  });

  test('a full data reset clears the log', () async {
    ErrorLog.record(
      StateError('x'),
      StackTrace.fromString('#0 f (package:daily_tracker_app/main.dart:1:1)'),
    );
    // A key store that works: its failure would be a new line in the log.
    FlutterSecureStorage.setMockInitialValues({});
    await AppDataService().resetAllDataToPristine();
    expect(ErrorLog.entries, isEmpty);
    final p = await SharedPreferences.getInstance();
    expect(p.getString(ErrorLog.storageKey), isNull);
  });

  testWidgets('a bug report copies the diagnostics; clear empties the log',
      (tester) async {
    ErrorLog.record(
        StateError('x'),
        StackTrace.fromString(
            '#0 f (package:daily_tracker_app/main.dart:7:1)'));
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: FeedbackPanel()))));
    await tester.tap(find.text('Помилка'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Скопіювати'));
    await tester.pump(const Duration(seconds: 1));
    expect(copied, contains('StateError at lib/main.dart:7'));
    await tester.tap(find.text('Очистити'));
    await tester.pump(const Duration(seconds: 1));
    expect(ErrorLog.entries, isEmpty);
    expect(find.text('Очистити'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  test('an error recorded while the log loads is kept with the old lines',
      () async {
    SharedPreferences.setMockInitialValues({
      ErrorLog.storageKey:
          '["2026-12-01 10:00 StateError at lib/main.dart:1","2026-12-01 09:00 FormatException at lib/main.dart:2"]',
    });
    ErrorLog.clearForTest();
    final loading = ErrorLog.load();
    // Before the read finishes (startup).
    ErrorLog.record(RangeError('x'),
        StackTrace.fromString('#0 f (package:daily_tracker_app/main.dart:9:1)'));
    await loading;
    await pumpEventQueue();
    expect(ErrorLog.entries.first, endsWith('RangeError at lib/main.dart:9'));
    expect(ErrorLog.entries.length, 3);
    final p = await SharedPreferences.getInstance();
    expect(p.getString(ErrorLog.storageKey), contains('FormatException'));
    expect(p.getString(ErrorLog.storageKey), contains('RangeError'));
  });
}
