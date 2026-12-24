import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:daily_tracker_app/data/services/parsed_voice_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  GeminiParsedItem one(String text, [DateTime? now, String lang = 'uk']) {
    LogicalDateHelper.clock = () => now ?? DateTime(2026, 12, 24, 12);
    final items =
        FastUkrainianVoiceParser.parse(text, targetLanguage: lang);
    expect(items, hasLength(1), reason: text);
    return items.single;
  }

  group('a time from now lands on its own day', () {
    for (final (text, now, day, at) in [
      ('через 20 годин подзвонити', DateTime(2026, 12, 24, 12), '2026-12-25',
          DateTime(2026, 12, 25, 8)),
      ('через 6 годин таксі', DateTime(2026, 12, 24, 23, 30), '2026-12-25',
          DateTime(2026, 12, 25, 5, 30)),
      ('через 2 години таксі', DateTime(2026, 12, 24, 23, 30), '2026-12-24',
          DateTime(2026, 12, 25, 1, 30)),
      ('через 4 години таксі', DateTime(2026, 12, 24, 2), '2026-12-24',
          DateTime(2026, 12, 24, 6)),
      ('через 6 годин таксі', DateTime(2026, 12, 31, 23, 30), '2027-01-01',
          DateTime(2027, 1, 1, 5, 30)),
      ('taxi in 6 hours', DateTime(2026, 12, 24, 23, 30), '2026-12-25',
          DateTime(2026, 12, 25, 5, 30)),
      ('через 20 хвилин чай', DateTime(2026, 12, 24, 12), '2026-12-24',
          DateTime(2026, 12, 24, 12, 20)),
    ]) {
      test('$text at $now', () {
        final i = one(text, now);
        expect(i.scheduledTime, at);
        expect(i.logicalDate, day);
      });
    }
  });

  group('numeric dates', () {
    test('with a time', () {
      for (final text in [
        'зустріч 15.01 о 10',
        'зустріч 15.01.2027 о 10',
        'зустріч 15.01.27 о 10:00',
        'зустріч 15.01.2027 року о 10',
        '15.01 о 10 зустріч',
        'зустріч 15 січня 2027 о 10',
      ]) {
        final i = one(text);
        expect(i.logicalDate, '2027-01-15', reason: text);
        expect(i.scheduledTime, DateTime(2027, 1, 15, 10), reason: text);
        expect(i.title, 'Зустріч', reason: text);
      }
      final en = one('dentist on 15.01 at 10', null, 'en');
      expect(en.logicalDate, '2027-01-15');
      expect(en.title, 'Dentist');
    });

    test('without a time, and as a deadline', () {
      final i = one('15.01 здати звіт');
      expect(i.logicalDate, '2027-01-15');
      expect(i.scheduledTime, isNull);
      expect(i.title, 'Здати звіт');
      for (final text in ['здати звіт до 15.01', 'здати звіт до 15.01.2027']) {
        final d = one(text);
        expect(d.deadline, DateTime(2027, 1, 15, 23, 59), reason: text);
        expect(d.title, 'Здати звіт', reason: text);
      }
    });

    test('a year is kept', () {
      expect(one('зустріч 15.01.2028 о 10').logicalDate, '2028-01-15');
      expect(one('конкурс 25.12 о 9').logicalDate, '2026-12-25');
    });

    test('a clock with a dot stays a clock', () {
      for (final (text, h, m) in [
        ('зустріч о 15.01', 15, 1),
        ('зустріч в 10.10', 10, 10),
        ('зустріч о 15.30', 15, 30),
        ('зустріч 15.30', 15, 30),
        ('зустріч з 10.10 до 12.12', 10, 10),
        ('зустріч 10.10-12.12', 10, 10),
        ('зустріч 8.05 ранку', 8, 5),
      ]) {
        final i = one(text);
        expect(i.logicalDate, '2026-12-24', reason: text);
        expect((i.scheduledTime?.hour, i.scheduledTime?.minute), (h, m),
            reason: text);
      }
    });

    test('no such day, versions and amounts are not dates', () {
      for (final text in [
        'оновити до версії 2.10',
        'пробігти 5.10 км',
        'заплатити 15.05 грн',
        'зустріч 31.02 о 10',
        'розвʼязати задачу 5.12',
        'прочитати розділ 2.10',
        'встановити Python 3.12',
      ]) {
        expect(one(text).logicalDate, '2026-12-24', reason: text);
      }
    });
  });

  test('two dates in one phrase give two items', () {
    LogicalDateHelper.clock = () => DateTime(2026, 12, 24, 12);
    final items = FastUkrainianVoiceParser.parse(
        'здати звіт до 15.01 і купити квитки 20.01',
        targetLanguage: 'uk');
    expect(items, hasLength(2));
    expect(items[0].deadline, DateTime(2027, 1, 15, 23, 59));
    expect(items[1].logicalDate, '2027-01-20');
  });
}
