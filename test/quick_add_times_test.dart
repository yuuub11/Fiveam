import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Monday.
  setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 12, 21, 12));
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  // Phrase, title, start, end.
  final phrases = <(String, String, DateTime, String?)>[
    ('пятница в 10 встреча', 'Встреча', DateTime(2026, 12, 25, 10), null),
    ('среда в 10 встреча', 'Встреча', DateTime(2026, 12, 23, 10), null),
    ('середа о 10 зустріч', 'Зустріч', DateTime(2026, 12, 23, 10), null),
    ('в три часа ночи разбудить', 'Разбудить', DateTime(2026, 12, 22, 3), null),
    ('в 3 часа ночи разбудить', 'Разбудить', DateTime(2026, 12, 22, 3), null),
    ('в два часа дня обед', 'Обед', DateTime(2026, 12, 21, 14), null),
    ('в половине третьего обед', 'Обед', DateTime(2026, 12, 21, 14, 30), null),
    ('без пятнадцати три встреча', 'Встреча', DateTime(2026, 12, 21, 14, 45), null),
    ('завтра в 3 часа парикмахер', 'Парикмахер', DateTime(2026, 12, 22, 15), null),
    ('через два часа обед', 'Обед', DateTime(2026, 12, 21, 14), null),
    ('в годину ночі потяг', 'Потяг', DateTime(2026, 12, 22, 1), null),
    ('from 2pm to 4pm lecture', 'Lecture', DateTime(2026, 12, 21, 14), '16:00:00'),
    ('from 14:00 to 16:00 lecture', 'Lecture', DateTime(2026, 12, 21, 14), '16:00:00'),
    ('lecture 2-4pm', 'Lecture', DateTime(2026, 12, 21, 14), '16:00:00'),
    ('movie 11-1pm', 'Movie', DateTime(2026, 12, 21, 11), '13:00:00'),
    ('tonight at 9 movie', 'Movie', DateTime(2026, 12, 21, 21), null),
    ('movie at 9:30 tonight', 'Movie', DateTime(2026, 12, 21, 21, 30), null),
    ('the day after tomorrow at 10 dentist', 'Dentist', DateTime(2026, 12, 23, 10), null),
    ('on the 25th at 10 dentist', 'Dentist', DateTime(2026, 12, 25, 10), null),
  ];
  for (final (said, title, start, end) in phrases) {
    test(said, () {
      final items = FastUkrainianVoiceParser.parse(said);
      expect(items, hasLength(1));
      expect(items.single.title, title);
      expect(items.single.scheduledTime, start);
      expect(items.single.endTimeStr, end);
    });
  }

  test('numbers that are not times stay as they are', () {
    for (final said in ['score 2-4 game', 'read from 10 to 20 page']) {
      expect(FastUkrainianVoiceParser.parse(said).single.scheduledTime, isNull);
    }
  });
}
