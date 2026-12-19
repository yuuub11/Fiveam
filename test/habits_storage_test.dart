import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('HabitsStorageService Tests', () {
    test('saveAllHabits, archiveHabit and deleteHabitPermanently work correctly', () async {
      final service = HabitsStorageService();

      final initialList = [
        StoredHabit(
          id: 'h_1',
          title: 'Лабораторні КПІ',
          category: 'Study',
          colorHex: '#4F6BFF',
          iconCodePoint: 1234,
          isArchived: false,
        ),
        StoredHabit(
          id: 'h_2',
          title: 'Ранкова зарядка',
          category: 'Health',
          colorHex: '#00E676',
          iconCodePoint: 5678,
          isArchived: false,
        ),
      ];

      await service.saveAllHabits(initialList);
      final loaded = service.allHabits;
      expect(loaded.length, equals(2));
      expect(loaded[0].title, equals('Лабораторні КПІ'));

      // Test active vs archived
      var active = service.activeHabits;
      var archived = await service.getArchivedHabits();
      expect(active.length, equals(2));
      expect(archived.length, equals(0));

      // Archive h_1
      await service.archiveHabit('h_1', true);
      active = service.activeHabits;
      archived = await service.getArchivedHabits();
      expect(active.length, equals(1));
      expect(archived.length, equals(1));
      expect(archived.first.id, equals('h_1'));

      // Unarchive h_1
      await service.archiveHabit('h_1', false);
      active = service.activeHabits;
      archived = await service.getArchivedHabits();
      expect(active.length, equals(2));
      expect(archived.length, equals(0));

      // Delete h_2
      await service.deleteHabitPermanently('h_2');
      final afterDelete = service.allHabits;
      expect(afterDelete.length, equals(1));
      expect(afterDelete.first.id, equals('h_1'));
    });

    test('getPresetPack returns valid presets for all 7 habit packs without hardcoded groupCode', () {
      for (final packId in [
        'kpi_student',
        'health_sport',
        'developer_it',
        'morning_energy',
        'evening_sleep',
        'mindfulness_discipline',
        'languages_growth',
      ]) {
        final pack = HabitsStorageService.getPresetPack(packId);
        expect(pack.isNotEmpty, isTrue, reason: 'Pack $packId should not be empty');
        expect(pack.any((h) => h.title.contains('МА-62')), isFalse);
      }
    });
  });

  group('GeminiVoiceService Fallback Tests', () {
    test('parseOfflineUkrainian adds nothing for empty or meaningless input', () {
      // Strict mode: no task is made from silence or a lone word.
      expect(GeminiVoiceService.parseOfflineUkrainian(''), isEmpty);
      expect(GeminiVoiceService.parseOfflineUkrainian('математика'), isEmpty);

      final task = GeminiVoiceService.parseOfflineUkrainian('треба вивчити математику');
      expect(task.isNotEmpty, isTrue);

      final habitWord = GeminiVoiceService.parseOfflineUkrainian('звичка пити воду');
      expect(habitWord.isNotEmpty, isTrue);
      expect(habitWord.first.type, equals('habit'));
    });
  });
}
