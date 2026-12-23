import 'dart:convert';

import 'package:daily_tracker_app/data/services/external_calendar_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/presentation/screens/settings/sync_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings → Sync → Calendars.
void main() {
  final svc = ExternalCalendarService();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().getSettings();
    await SettingsService().saveSettings(
      SettingsService().cachedSettings.copyWith(
        calendarSyncTarget: 'google',
        googleCalendarSync: true,
        googleCalendarConnected: true,
        googleCalendarEmail: 'a@b.c',
        googleCalendarAccessToken: 't',
      ),
    );
    svc.reset();
    ExternalCalendarService.tokenForTest = (_) async => 't';
    ExternalCalendarService.httpForTest = MockClient((r) async {
      if (!r.url.path.contains('calendarList')) {
        return http.Response('{"items":[]}', 200);
      }
      return http.Response(
          jsonEncode({
            'items': [
              {'id': 'work', 'summary': 'Work', 'accessRole': 'owner', 'selected': true},
            ],
          }),
          200);
    });
  });
  tearDown(() {
    ExternalCalendarService.tokenForTest = null;
    ExternalCalendarService.httpForTest = null;
    svc.reset();
  });

  testWidgets('a tap hides a calendar at once, another shows it', (t) async {
    t.view.physicalSize = const Size(412, 1600) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final vault = TextEditingController();
    addTearDown(vault.dispose);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SyncWindow(
            vaultController: vault,
            onFieldEdited: () {},
            onConnectGoogle: ({bool chooseAccount = false}) async {},
            onDisconnectGoogle: () async {},
            onSyncGoogle: () async {},
            beforeReplace: () {},
            afterReplace: () async {},
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Календарі'));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
    expect(svc.isHidden('work'), isFalse);
    await t.tap(find.text('Work'));
    await t.pump();
    expect(svc.isHidden('work'), isTrue);
    await t.tap(find.text('Work'));
    await t.pump();
    expect(svc.isHidden('work'), isFalse);
    await t.pump(const Duration(seconds: 2));
    expect(t.takeException(), isNull);
  });
}
