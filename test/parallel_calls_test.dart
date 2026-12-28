import 'package:daily_tracker_app/data/services/kpi_schedule_service.dart';
import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => KpiScheduleService.httpForTest = null);

  SubjectTask task(String id) => SubjectTask(
        id: id,
        subjectName: 'Physics',
        title: 'Task $id',
        dueDate: DateTime(2026, 12, 9, 23, 59),
        createdAt: DateTime(2026, 12, 7, 10),
      );

  test('a local edit and a cloud update at once are both kept', () async {
    final tasks = SubjectTasksService();
    await tasks.clearAllTasks();
    await tasks.addTask(task('a'));
    await Future.wait([
      tasks.addTask(task('b')),
      tasks.updateTask(task('a').copyWith(title: 'Edited')),
      tasks.applyRemoteTasks([task('c')]),
    ]);
    await tasks.init();
    expect({for (final t in tasks.allTasks) t.id: t.title},
        {'a': 'Edited', 'b': 'Task b', 'c': 'Task c'});
  });

  test('screens that ask for one schedule at once share the request',
      () async {
    final asked = <String>[];
    KpiScheduleService.httpForTest = MockClient((request) async {
      asked.add(request.url.toString());
      return http.Response('{"scheduleFirstWeek":[],"scheduleSecondWeek":[]}',
          200);
    });
    await Future.wait([
      for (var i = 0; i < 3; i++)
        KpiScheduleService().fetchSchedule(groupId: '99999'),
    ]);
    expect(asked.where((u) => u.contains('99999')), hasLength(1));
  });
}
