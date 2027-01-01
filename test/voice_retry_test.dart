import 'dart:convert';
import 'dart:io';

import 'package:daily_tracker_app/data/services/ai_consent.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/settings_service.dart';
import 'package:daily_tracker_app/presentation/widgets/voice_command_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;
  late String recording;

  testWidgets('a recording the AI could not take can be sent again',
      (t) async {
    SharedPreferences.setMockInitialValues({...AiConsent.allForTest});
    t.view.physicalSize = const Size(1000, 1200) * 2 ;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);

    await t.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('fiveam_voice_');
      await SettingsService().getSettings();
      await SettingsService().saveSettings(SettingsService()
          .cachedSettings
          .copyWith(geminiApiKey: 'gsk_test'));
    });
    addTearDown(() {
      GeminiVoiceService.httpForTest = null;
      tmp.deleteSync(recursive: true);
    });

    final messenger = t.binding.defaultBinaryMessenger;
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    const recordChannel = MethodChannel('com.llfbandit.record/messages');
    messenger.setMockMethodCallHandler(pathChannel, (c) async => tmp.path);
    messenger.setMockMethodCallHandler(recordChannel, (c) async {
      switch (c.method) {
        case 'create':
          final id = (c.arguments as Map)['recorderId'];
          messenger.setMockStreamHandler(
              EventChannel('com.llfbandit.record/events/$id'),
              MockStreamHandler.inline(onListen: (_, _) {}));
        case 'hasPermission' || 'isEncoderSupported':
          return true;
        case 'start':
          recording = (c.arguments as Map)['path'] as String;
          File(recording).writeAsBytesSync(List.filled(400, 7));
        case 'stop':
          return recording;
        case 'getAmplitude':
          return {'current': -30.0, 'max': -10.0};
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(pathChannel, null);
      messenger.setMockMethodCallHandler(recordChannel, null);
    });

    var online = false;
    var uploads = 0;
    GeminiVoiceService.httpForTest = MockClient((r) async {
      if (!online) throw http.ClientException('offline');
      if (r.url.path.endsWith('transcriptions')) {
        uploads++;
        return http.Response.bytes(
            utf8.encode(jsonEncode({'text': 'Купити хліб завтра'})), 200);
      }
      return http.Response.bytes(
          utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'items': [
                      {'type': 'task', 'title': 'Купити хліб'},
                    ],
                  }),
                },
              },
            ],
          })),
          200);
    });

    Future<void> work() async {
      for (var i = 0; i < 12; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: VoiceCommandSheet(onApplyItems: (_) {})),
    ));
    await work();
    final mic = find.byTooltip('Продиктувати голосом');
    await t.tap(mic);
    await work();
    await t.tap(find.byTooltip('Зупинити запис'));
    await work();

    final again = find.text('Надіслати запис ще раз');
    expect(again, findsOneWidget);
    expect(File(recording).existsSync(), isFalse);

    online = true;
    await t.tap(again);
    await work();
    expect(uploads, 1);
    expect(find.text('Купити хліб завтра'), findsWidgets);
    expect(again, findsNothing);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
