import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/voice_rules.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Wednesday 11 Nov 2026, 12:00.
  setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12));
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  (int, int)? timeOf(String text) {
    final items = FastUkrainianVoiceParser.parse(text);
    final t = items.isEmpty ? null : items.first.scheduledTime;
    return t == null ? null : (t.hour, t.minute);
  }

  test('half hours with a digit come before the bare hour', () {
    expect(timeOf('зустріч пів на 8 вечора'), (19, 30));
    expect(timeOf('зустріч пів на 7 ранку'), (6, 30));
    expect(timeOf('подзвонити о пів на восьму'), (19, 30));
  });

  test('quarter past and quarter to', () {
    expect(timeOf("зустріч чверть на дев'яту ранку"), (8, 15));
    expect(timeOf("дзвінок без п'ятнадцяти восьма вечора"), (19, 45));
    expect(timeOf('дзвінок без чверті вісім ранку'), (7, 45));
  });

  test('"вранці", "ввечері", "вночі" set the part of the day', () {
    expect(timeOf('пробіжка вранці о 7'), (7, 0));
    expect(timeOf('кіно ввечері о 7'), (19, 0));
    expect(timeOf('зустріч о 2 вночі'), (2, 0));
  });

  test('"через 3 години" is three hours from now', () {
    expect(timeOf('подзвонити мамі через 3 години'), (15, 0));
    expect(timeOf('подзвонити через годину'), (13, 0));
    expect(timeOf('вимкнути плиту через 20 хвилин'), (12, 20));
    // The phrase does not stay in the title.
    final t = FastUkrainianVoiceParser.parse('подзвонити мамі через 3 години');
    expect(t.first.title.toLowerCase(), isNot(contains('через')));
  });

  test("\"о дев'яту\" is 9 o'clock", () {
    expect(timeOf("прийти о дев'яту ранку"), (9, 0));
  });

  test('"на першу зустріч" is not a clock time', () {
    expect(timeOf('підготуватися на першу зустріч'), isNull);
    expect(timeOf('піти на другу роботу'), isNull);
    // At the end it still is ("прийти на восьму" = 20:00).
    expect(timeOf('прийти на восьму'), (20, 0));
  });

  test('"через два дні" moves the date', () {
    final items = FastUkrainianVoiceParser.parse('здати звіт через два дні');
    expect(items.first.logicalDate, '2026-11-13');
  });

  group('voice rules', () {
    GeminiParsedItem habit({int? perWeek}) => GeminiParsedItem(
      type: 'habit',
      title: 'Прибирання',
      logicalDate: '2026-11-11',
      priority: PriorityLevel.low,
      category: 'General',
      timesPerWeek: perWeek,
    );

    test('"щотижня" is once a week, not every day', () {
      final a = VoiceRules.normalize(habit(), transcript: 'прибирання щотижня');
      expect(a.timesPerWeek, 1);
      // The AI said 7 for it.
      final b = VoiceRules.normalize(
        habit(perWeek: 7),
        transcript: 'щотижня прибирання',
      );
      expect(b.timesPerWeek, 1);
      final c = VoiceRules.normalize(
        habit(),
        transcript: 'прибирання три рази на тиждень',
      );
      expect(c.timesPerWeek, 3);
    });

    test('the AI path keeps a plain task more than 7 days ahead', () {
      final far = GeminiParsedItem(
        type: 'task',
        title: 'Купити хліб',
        logicalDate: '2026-11-25',
        priority: PriorityLevel.low,
        category: 'General',
      );
      final out = GeminiVoiceService.enforceRoutingGuard(
        [far],
        '25 листопада купити хліб',
      );
      expect(out.single.logicalDate, '2026-11-25');
    });

    test('the guard keeps a morning time from the AI', () {
      final ai = GeminiParsedItem(
        type: 'scheduled_event',
        title: 'Пробіжка',
        logicalDate: '2026-11-12',
        scheduledTime: DateTime(2026, 11, 12, 7),
        priority: PriorityLevel.low,
        category: 'Health',
      );
      final local = ai.copyWith(scheduledTime: DateTime(2026, 11, 12, 19));
      final out = GeminiVoiceService.enforceRoutingGuard(
        [ai],
        'пробіжка о 7 вранці',
        localItems: [local],
      );
      expect(out.first.scheduledTime!.hour, 7);
    });
  });
}
