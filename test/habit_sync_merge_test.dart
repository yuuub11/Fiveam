import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  StoredHabit habit(String color, DateTime? at) => StoredHabit(
        id: 'hm1',
        title: 'Merge test',
        category: 'Health',
        colorHex: color,
        iconCodePoint: 0,
        updatedAt: at,
      );

  test('an older habit copy from the cloud does not undo a local edit',
      () async {
    final s = HabitsStorageService();
    await s.init();
    final t0 = DateTime(2026, 11, 17, 12);
    await s.applyRemoteHabit(habit('#111111', t0.add(const Duration(minutes: 5))));
    await s.applyRemoteHabit(habit('#222222', t0)); // stale
    expect(s.allHabits.firstWhere((h) => h.id == 'hm1').colorHex, '#111111');
    await s.applyRemoteHabit(habit('#333333', t0.add(const Duration(minutes: 9))));
    expect(s.allHabits.firstWhere((h) => h.id == 'hm1').colorHex, '#333333');
  });

  test('saving habits keeps the stamp of unchanged ones', () async {
    final s = HabitsStorageService();
    await s.init();
    final t0 = DateTime(2026, 11, 17, 12);
    await s.applyRemoteHabit(habit('#444444', t0.add(const Duration(hours: 1))));
    final stamp = s.allHabits.firstWhere((h) => h.id == 'hm1').updatedAt;
    // A screen saves the list with a copy that has no stamp and no change.
    await s.saveAllHabits(
        [for (final h in s.allHabits) h.id == 'hm1' ? habit('#444444', null) : h]);
    expect(s.allHabits.firstWhere((h) => h.id == 'hm1').updatedAt, stamp);
  });
}
