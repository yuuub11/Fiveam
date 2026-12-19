import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/data/services/ui_prefs_service.dart';

void main() {
  test('hidden teacher names are removed from the pair text only', () async {
    SharedPreferences.setMockInitialValues({});
    final ui = UiPrefsService();
    await ui.init();
    expect(ui.teacherText('Петренко / Коваль'), 'Петренко / Коваль');
    await ui.setTeacherShown('Коваль', false);
    expect(ui.teacherText('Петренко / Коваль'), 'Петренко');
    expect(ui.teacherText('Коваль'), '');
    await ui.setShowTeacher(false);
    expect(ui.teacherText('Петренко'), '');
    await ui.setShowTeacher(true);
    await ui.setTeacherShown('Коваль', true);
    expect(ui.teacherText('Коваль'), 'Коваль');
  });
}
