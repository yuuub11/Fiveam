import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/gemini_voice_service.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/voice_rules.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

GeminiParsedItem _item(String type,
        {DateTime? at, DateTime? deadline, String day = '2026-11-23', String title = 'Х'}) =>
    GeminiParsedItem(
        type: type, title: title, scheduledTime: at, deadline: deadline, logicalDate: day);

KpiLesson _lesson(String name, String? who, String type) => KpiLesson(
    id: '$name$who$type', name: name, type: type, time: '08:30:00',
    endTime: '10:05:00', lecturer: who, dates: const [], week: 1, day: 'Пн');

void main() {
  final now = DateTime(2026, 11, 23, 12, 0); // Monday, logical day 23rd
  setUp(() => LogicalDateHelper.clock = () => now);
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  group('repeat intent', () {
    for (final t in [
      'кожен день пити воду', 'щодня зарядка', 'по буднях біг',
      '3 рази на тиждень зал', 'every day walk',
      'додай звичку медитувати',
    ]) {
      test(t, () => expect(VoiceRules.hasRepeatIntent(t), isTrue));
    }
    for (final t in ['завтра о 15:00 зал', 'купити хліб', 'до пʼятниці лаба']) {
      test('no: $t', () => expect(VoiceRules.hasRepeatIntent(t), isFalse));
    }
  });

  test('habit schedule', () {
    expect(VoiceRules.habitSchedule('по буднях').timesPerWeek, 5);
    expect(VoiceRules.habitSchedule('по буднях').days, [1, 2, 3, 4, 5]);
    expect(VoiceRules.habitSchedule('3 рази на тиждень').timesPerWeek, 3);
    expect(VoiceRules.habitSchedule('кожен день').timesPerWeek, 7);
  });

  test('single "every day" item becomes a habit', () {
    final r = VoiceRules.normalize(_item('task', title: 'Пити воду'),
        transcript: 'кожен день пити воду', now: now);
    expect(r.type, 'habit');
  });

  test('timed item takes the day of its time', () {
    final r = VoiceRules.normalize(
        _item('scheduled_event', at: DateTime(2026, 11, 24, 15)),
        transcript: 'завтра о 15:00 зал', now: now);
    expect(r.logicalDate, '2026-11-24');
  });

  test('passed time without a date moves to tomorrow', () {
    final r = VoiceRules.normalize(
        _item('scheduled_event', at: DateTime(2026, 11, 23, 9)),
        transcript: 'о 9 зустріч', now: now);
    expect(r.scheduledTime, DateTime(2026, 11, 24, 9));
    expect(r.logicalDate, '2026-11-24');
  });

  test('passed time with "сьогодні" stays today', () {
    final r = VoiceRules.normalize(
        _item('scheduled_event', at: DateTime(2026, 11, 23, 9)),
        transcript: 'сьогодні о 9 зустріч', now: now);
    expect(r.logicalDate, '2026-11-23');
  });

  test('deadline task: end of that day, listed from today', () {
    final r = VoiceRules.normalize(
        _item('task', deadline: DateTime(2026, 11, 27), day: '2026-11-27'),
        transcript: 'до пʼятниці звіт', now: now);
    expect(r.deadline, DateTime(2026, 11, 27, 23, 59));
    expect(r.logicalDate, '2026-11-23');
  });

  test('task with a past date goes to today; tomorrow stays', () {
    expect(
        VoiceRules.normalize(_item('task', day: '2026-11-20'),
                transcript: 'купити хліб', now: now)
            .logicalDate,
        '2026-11-23');
    expect(
        VoiceRules.normalize(_item('task', day: '2026-11-24'),
                transcript: 'завтра купити хліб', now: now)
            .logicalDate,
        '2026-11-24');
  });

  test('rules text lists the coming days', () {
    final t = VoiceRules.promptRules(now: now);
    expect(t, contains('2026-11-24 (вівторок, завтра)'));
  });

  test('teachers by subject: all subjects, subgroup names split', () {
    final m = KpiScheduleService.teachersBySubject([
      _lesson('Інформатика', 'Іваненко', 'Лек'),
      _lesson('Інформатика', 'Петренко / Коваль', 'Лаб'),
      _lesson('Фізика', 'Сидоренко', 'Лек'),
      _lesson('Фізика', null, 'Прак'),
    ]);
    expect(m.keys.toSet(), {'Інформатика', 'Фізика'});
    expect(m['Інформатика']!.keys.toSet(), {'Іваненко', 'Петренко', 'Коваль'});
    expect(m['Інформатика']!['Коваль'], {'Лаб'});
    expect(KpiScheduleService.splitLecturers(' A /  / B '), ['A', 'B']);
  });

  test('Cyrillic "та" splits items: only the repeating one is a habit', () {
    final r = VoiceRules.normalize(_item('task', title: 'Прочитати книгу'),
        transcript: 'пити воду щодня та прочитати книгу', now: now);
    expect(r.type, 'task');
  });
}
