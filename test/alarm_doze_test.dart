import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:ui' show CallbackHandle;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a reminder is planned to ring in Doze, without an exact alarm',
      () async {
    const channel = MethodChannel(
        'dev.fluttercommunity.plus/android_alarm_manager', JSONMethodCodec());
    MethodCall? sent;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (c) async {
      sent = c;
      return true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    AndroidAlarmManager.setTestOverrides(
        getCallbackHandle: (_) => CallbackHandle.fromRawHandle(1));

    final at = DateTime(2099, 1, 1, 7);
    expect(await planAndroidAlarm(at, 5), isTrue);
    expect((sent!.arguments as List).take(7), [
      5,
      false,
      true,
      false,
      true,
      at.millisecondsSinceEpoch,
      true,
    ]);
  });
}
