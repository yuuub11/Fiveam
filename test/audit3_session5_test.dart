import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/data/services/app_data_service.dart';
import 'package:daily_tracker_app/data/services/cloud_auth_service.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/google_scopes.dart';
import 'package:daily_tracker_app/data/services/voice_recordings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AI answer limits', () {
    test('a very long title is cut', () {
      final item = GeminiParsedItem.fromJson({
        'type': 'task',
        'title': 'x' * 10000,
        'description': 'y' * 10000,
      });
      expect(item.title.length, 200);
      expect(item.description!.length, 2000);
    });

    test('a time with an offset reads in the local zone', () {
      final item = GeminiParsedItem.fromJson({
        'type': 'task',
        'title': 't',
        'scheduled_time': '2026-11-20T10:00:00Z',
      });
      expect(item.scheduledTime!.isUtc, isFalse);
      expect(item.scheduledTime,
          DateTime.utc(2026, 11, 20, 10).toLocal());
    });
  });

  test('a backup over the size limit is refused before it is read', () async {
    final ok = await AppDataService().restoreFullBackupJson(
        ' ' * (AppDataService.maxBackupChars + 1));
    expect(ok, isFalse);
  });

  test('the calendar scopes are narrow; the old one stays for refresh', () {
    expect(GoogleScopes.calendar,
        isNot(contains('https://www.googleapis.com/auth/calendar')));
    expect(GoogleScopes.calendar, contains(GoogleScopes.events));
    expect(GoogleScopes.legacyCalendar.single,
        'https://www.googleapis.com/auth/calendar');
  });

  test('the loopback path is random', () {
    final a = CloudAuthService.loopbackNonce();
    final b = CloudAuthService.loopbackNonce();
    expect(a.length, 32);
    expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(a), isTrue);
    expect(a, isNot(b));
  });

  test('old voice recordings are deleted, new ones and other files stay',
      () async {
    final dir = await Directory.systemTemp.createTemp('voice_test');
    addTearDown(() => dir.delete(recursive: true));
    final old = File('${dir.path}/${VoiceRecordings.prefix}1.m4a')
      ..writeAsStringSync('a');
    old.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 3)));
    final fresh = File('${dir.path}/${VoiceRecordings.prefix}2.m4a')
      ..writeAsStringSync('b');
    final other = File('${dir.path}/notes.txt')..writeAsStringSync('c');
    other.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 3)));

    final n = await VoiceRecordings.cleanOld(dir: dir);
    expect(n, 1);
    expect(old.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    expect(other.existsSync(), isTrue);
  });
}
