import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Wednesday 11 Nov 2026, 12:00.
  setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12));
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('"через 3 дні" moves the date 3 days ahead', () {
    final items = FastUkrainianVoiceParser.parse('здати звіт через 3 дні');
    expect(items, isNotEmpty);
    expect(items.first.logicalDate, '2026-11-14');
  });

  test('"через тиждень" moves a timed event 7 days ahead', () {
    // A plain task past this Sunday is not added (a product rule), so the
    // check uses an event with a time.
    final items =
        FastUkrainianVoiceParser.parse('зустріч з деканом через тиждень о 10:00');
    expect(items, isNotEmpty);
    expect(items.first.logicalDate, '2026-11-18');
  });

  test('"четверту пару" is not Thursday', () {
    final items =
        FastUkrainianVoiceParser.parse('зробити лабу на четверту пару');
    expect(items, isNotEmpty);
    expect(items.first.logicalDate, isNot('2026-11-12'));
  });

  test('"в середині дня" is not Wednesday next week', () {
    final items = FastUkrainianVoiceParser.parse('прибрати в середині дня');
    expect(items, isNotEmpty);
    expect(items.first.logicalDate, '2026-11-11');
  });

  test('"на два дні" is not a clock time', () {
    final items = FastUkrainianVoiceParser.parse('відкласти проєкт на два дні');
    expect(items, isNotEmpty);
    expect(items.first.scheduledTime, isNull);
  });

  test('"з 10 по 20 сторінку" is not a time range', () {
    final items =
        FastUkrainianVoiceParser.parse('прочитати з 10 по 20 сторінку');
    expect(items, isNotEmpty);
    expect(items.first.scheduledTime, isNull);
  });

  test('a date after a comma belongs to the item before it', () {
    final items = FastUkrainianVoiceParser.parse('купити молоко, завтра');
    expect(items.length, 1);
    expect(items.first.logicalDate, '2026-11-12');
  });

  test('"08:00" is the morning, also with "завтра" and in a range', () {
    final a = FastUkrainianVoiceParser.parse('завтра о 08:00 пробіжка');
    expect(a.first.scheduledTime!.hour, 8);
    final b = FastUkrainianVoiceParser.parse('з 08:00 до 10:00 пари');
    expect(b.first.scheduledTime!.hour, 8);
    // A one-digit hour keeps the old rule: "о 7:30" is the evening.
    final c = FastUkrainianVoiceParser.parse('о 7:30 сніданок');
    expect(c.first.scheduledTime!.hour, 19);
  });

  test('"зустріч" stays in the title and alone still makes an item', () {
    final a = FastUkrainianVoiceParser.parse('зустріч о 15:00');
    expect(a, isNotEmpty);
    expect(a.first.title, 'Зустріч');
    final b = FastUkrainianVoiceParser.parse('зустріч в 3 дня з другом');
    expect(b.first.title, 'Зустріч з другом');
    expect(b.first.scheduledTime!.hour, 15);
  });
}
