import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/data/services/fast_ukrainian_voice_parser.dart';
import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart';
import 'package:daily_tracker_app/data/services/xp_ledger.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

ScheduleSlotItem _slot(String id, {String? linked}) => ScheduleSlotItem(
      id: id,
      logicalDate: '2026-11-10',
      startTime: '10:00',
      endTime: '11:00',
      title: 'Read $id',
      category: 'Study',
      iconCodePoint: 0xe58b,
      colorHex: '#4F6BFF',
      linkedTaskId: linked,
    );

void main() {
  tearDown(() => LogicalDateHelper.clock = DateTime.now);

  test('ScheduleSlotItem.fromMap reads numbers sent as doubles', () {
    final s = ScheduleSlotItem.fromMap({
      'id': 's1',
      'logicalDate': '2026-11-10',
      'startTime': '10:00',
      'endTime': '11:00',
      'title': 'T',
      'iconCodePoint': 58763.0,
      'alarmId': 12345678.0, // a current (wide) id; old small ids are dropped
    });
    expect(s.iconCodePoint, 58763);
    expect(s.alarmId, 12345678);
  });

  test('XpLedger.fromJson reads numbers sent as doubles', () {
    final l = XpLedger.fromJson({
      'epoch': 3.0,
      'counters': {'a': 10.0, 'b': 0, 'c': -1},
    });
    expect(l.epoch, 3);
    expect(l.counters, {'a': 10});
  });

  test('TaskItem.fromMap takes a number in a text field as text', () {
    final t = TaskItem.fromMap({
      'id': 't1',
      'title': 'T',
      'logical_date': '2026-11-10',
      'description': 42,
      'category': 7,
    });
    expect(t.description, '42');
    expect(t.category, '7');
  });

  group('TasksStorageService', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('clearAll also clears the manual task order', () async {
      final store = TasksStorageService();
      await store.init();
      await store.setTaskOrder(['a', 'b']);
      await store.clearAll();
      expect(store.taskOrder, isEmpty);
      final p = await SharedPreferences.getInstance();
      expect(p.getStringList('app_task_manual_order_v1'), isNull);
    });

    test('deleting a plan item also deletes its linked task', () async {
      final store = TasksStorageService();
      await store.init();
      await store.saveTasks([
        TaskItem(
            id: 'task_l',
            title: 'Other',
            logicalDate: '2026-11-10',
            updatedAt: DateTime(2026)),
      ]);
      await store.saveScheduleSlots([_slot('s1', linked: 'task_l')]);
      await store.deleteScheduleSlot('s1');
      expect(store.allSlots.where((s) => s.id == 's1'), isEmpty);
      expect(store.allTasks.where((t) => t.id == 'task_l'), isEmpty);
    });

    test('a restore (pushToCloud) gives each item a new change time',
        () async {
      final store = TasksStorageService();
      await store.init();
      final old = DateTime(2020);
      await store.saveTasks([
        TaskItem(id: 't', title: 'T', logicalDate: '2026-11-10', updatedAt: old)
      ], pushToCloud: true);
      await store.saveScheduleSlots(
          [_slot('s').copyWith(updatedAt: old)], pushToCloud: true);
      expect(store.allTasks.single.updatedAt.isAfter(old), isTrue);
      expect(store.allSlots.single.updatedAt!.isAfter(old), isTrue);
    });
  });

  group('voice tasks: dates ahead', () {
    test('on Sunday, "tomorrow" is added', () {
      LogicalDateHelper.clock = () => DateTime(2026, 11, 15, 12); // Sunday
      final items = FastUkrainianVoiceParser.parse('завтра купити хліб');
      expect(items, isNotEmpty);
      expect(items.first.logicalDate, '2026-11-16');
    });

    test('a task two weeks ahead is added', () {
      LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12);
      final items = FastUkrainianVoiceParser.parse('здати звіт через 14 днів');
      expect(items.single.logicalDate, '2026-11-25');
    });
  });

  group('voice draft correction (general rule)', () {
    setUp(() => LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12));

    test('a timed repeat of a draft replaces it', () {
      final items = FastUkrainianVoiceParser.parse(
          'подзвонити лікарю, потім подзвонити лікарю о 9:00');
      expect(items.length, 1);
      expect(items.single.scheduledTime, isNotNull);
    });

    test('items that share only the action stay apart', () {
      final items = FastUkrainianVoiceParser.parse(
          'купити молоко о десятій, купити хліб');
      expect(items.length, 2);
    });
  });

  test('voice "day after tomorrow" is two calendar days on a DST night', () {
    // 25 Oct 2026 is the night the clocks go back in Ukraine (a 25 h day).
    LogicalDateHelper.clock = () => DateTime(2026, 10, 24, 12);
    final items = FastUkrainianVoiceParser.parse('післязавтра зустріч о 10:00');
    expect(items, isNotEmpty);
    expect(items.first.logicalDate, '2026-10-26');
  });

  test('a Zoom link for "week 1, all types" resolves only in week 1', () {
    const links = {'w1_Аналіз': 'https://zoom.us/j/1'};
    String? find(int week) => KpiScheduleService.resolveZoomLink(links,
        week: week, day: 'Пн', type: 'Лек', name: 'Аналіз');
    expect(find(1), 'https://zoom.us/j/1');
    expect(find(2), isNull);
  });

  test('voice: "у неділю" goes to Sunday, "на цьому тижні" does not', () {
    LogicalDateHelper.clock = () => DateTime(2026, 11, 11, 12); // Wednesday
    final sunday = FastUkrainianVoiceParser.parse('прибрати в кімнаті у неділю');
    expect(sunday.first.logicalDate, '2026-11-15');
    final week =
        FastUkrainianVoiceParser.parse('зробити звіт на цьому тижні');
    expect(week.first.logicalDate, isNot('2026-11-15'));
  });

  test('plan times sort inside the logical day (01:00 after 23:00)', () {
    final times = ['08:30', '01:00', '23:00', '05:00']
      ..sort(LogicalDateHelper.compareTimes);
    expect(times, ['05:00', '08:30', '23:00', '01:00']);
  });
}
