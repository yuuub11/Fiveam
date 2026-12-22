import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Voice fixes from the 4 Dec 2026 audit.
void main() {
  // Monday 9 Nov 2026, 12:00.
  setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 11, 9, 12));
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  GeminiParsedItem one(String t) {
    final items = FastUkrainianVoiceParser.parse(t);
    expect(items, hasLength(1), reason: t);
    return items.single;
  }

  test('"пів на восьму" and "пів восьмої" are 7:30 in the evening', () {
    for (final t in ['о пів на восьму зустріч', 'о пів восьмої зустріч']) {
      final i = one(t);
      expect(i.scheduledTime, DateTime(2026, 11, 9, 19, 30), reason: t);
      expect(i.title, 'Зустріч', reason: t);
    }
    expect(one('пів на дев\'яту ранку пробіжка').scheduledTime,
        DateTime(2026, 11, 9, 8, 30));
  });

  test('"на час" and "у першу чергу" are not 13:00', () {
    expect(one('на час піду в зал').scheduledTime, isNull);
    final i = one('у першу чергу здати звіт');
    expect(i.scheduledTime, isNull);
    expect(i.title.toLowerCase(), contains('першу чергу'));
  });

  test('"2 пари шкарпеток" is not class 2', () {
    final i = one('купити 2 пари шкарпеток');
    expect(i.pairNumber, isNull);
    expect(i.title, contains('пари'));
    expect(one('на 2 пару лаба').pairNumber, 2);
  });

  test('"завтрак" is not "завтра"', () {
    expect(one('завтрак о 9').logicalDate, '2026-11-09');
    expect(one('завтра купити хліб').logicalDate, '2026-11-10');
  });

  test('"в понеділок" on Monday: today, next week once its time passed', () {
    expect(one('в понеділок купити хліб').logicalDate, '2026-11-09');
    expect(one('в понеділок о 15:00 нарада').logicalDate, '2026-11-09');
    expect(one('в понеділок о 9 ранку нарада').logicalDate, '2026-11-16');
  });

  test('offline: a task past 7 days keeps its date', () {
    final items =
        GeminiVoiceService.parseOfflineUkrainian('через 10 днів купити хліб');
    expect(items.single.deadline, DateTime(2026, 11, 19, 23, 59));
  });

  test('AI items get the local item about the same thing, not by index', () {
    final ai = [
      GeminiParsedItem(type: 'task', title: 'Купити хліб', logicalDate: ''),
      GeminiParsedItem(type: 'task', title: 'Зустріч з другом', logicalDate: ''),
    ];
    final local = [
      GeminiParsedItem(type: 'task', title: 'Зустріч з другом', logicalDate: ''),
      GeminiParsedItem(type: 'task', title: 'Купити хліб', logicalDate: ''),
    ];
    final m = GeminiVoiceService.matchLocalItems(ai, local);
    expect(m[0]!.title, 'Купити хліб');
    expect(m[1]!.title, 'Зустріч з другом');
    expect(
        GeminiVoiceService.matchLocalItems(
            [GeminiParsedItem(type: 'task', title: 'Прибрати', logicalDate: '')],
            local).single,
        isNull);
  });

  test('numbers sent as text do not lose the AI answer', () {
    final i = GeminiParsedItem.fromJson({
      'type': 'scheduled_event',
      'title': 'Пара',
      'duration_minutes': '45',
      'pair_number': '2',
      'week_number': 1.0,
      'times_per_week': 'x',
    });
    expect(i.durationMinutes, 45);
    expect(i.pairNumber, 2);
    expect(i.weekNumber, 1);
    expect(i.timesPerWeek, isNull);
  });

  test('AI errors get a short reason', () {
    expect(GeminiVoiceService.aiErrorText(Exception('API_KEY_INVALID')),
        contains('ключ'));
    expect(GeminiVoiceService.aiErrorText(Exception('SocketException: x')),
        contains('мережі'));
  });
}
