import 'package:daily_tracker_app/core/theme/app_text_scaler.dart';
import 'package:daily_tracker_app/core/utils/pending_saves.dart';
import 'package:daily_tracker_app/data/services/backup_service.dart';
import 'package:daily_tracker_app/presentation/widgets/form_draft.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Like Android 14+: text above 20 px does not grow.
class _Curve extends TextScaler {
  const _Curve();
  @override
  double scale(double s) => s < 20 ? s * 1.5 : s;
  @override
  double get textScaleFactor => 1.5;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('text typed before a kill is back, closing the form removes it',
      () async {
    final a = TextEditingController(text: 'Звіт');
    FormDraft('t', {'title': a}); // killed: never closed
    await PendingSaves.flushAll();

    final b = TextEditingController();
    final second = FormDraft('t', {'title': b});
    await second.ready;
    expect(b.text, 'Звіт');
    second.close();
    // A save after the close must not bring it back.
    await second.ready;
    final p = await SharedPreferences.getInstance();
    expect(p.getKeys().where((k) => k.startsWith(FormDraft.keyPrefix)), isEmpty);
  });

  test('text typed while the draft loads stays', () async {
    SharedPreferences.setMockInitialValues({'form_draft_x': '{"title":"old"}'});
    final c = TextEditingController(text: 'new');
    final d = FormDraft('x', {'title': c});
    await d.ready;
    expect(c.text, 'new');
    d.close();
  });

  test('a draft does not go into a backup file', () {
    expect(BackupService.isBackedUpKey('form_draft_task'), isFalse);
  });

  test('the app text size keeps the system curve', () {
    const s = AppTextScaler(_Curve(), 1.1);
    expect(s.scale(10), closeTo(16.5, .001));
    expect(s.scale(30), closeTo(33, .001));
    expect(s, const AppTextScaler(_Curve(), 1.1));
  });
}
