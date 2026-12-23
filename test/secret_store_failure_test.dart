import 'package:daily_tracker_app/data/services/secret_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => m.setMockMethodCallHandler(channel, null));

  test('no plugin: nothing is stored, so a reset is done', () async {
    expect(await SecretStore.clear(), isTrue);
  });

  test('a locked key store is reported', () async {
    m.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'locked'));
    expect(await SecretStore.clear(), isFalse);
    expect(await SecretStore.readAll(), isNull);
    expect(await SecretStore.write({'gemini_api_key': 'x'}), isFalse);
    expect(await SecretStore.deviceId(() => 'd1'), isNull);
  });
}
