import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_tracker_app/data/services/subject_tasks_service.dart';
import 'package:daily_tracker_app/data/services/sync_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

SubjectTask _task(String id, {DateTime? updatedAt, String title = 'Лаба'}) =>
    SubjectTask(
      id: id,
      subjectName: 'Фізика',
      title: title,
      dueDate: DateTime(2026, 12, 1),
      createdAt: DateTime(2026, 11, 1),
      updatedAt: updatedAt,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SyncService().resetTombstonesForTest();
    await SubjectTasksService().init();
  });

  test('updatedAt is stored; old data falls back to createdAt', () {
    final t = _task('a', updatedAt: DateTime(2026, 11, 20));
    expect(SubjectTask.fromMap(t.toMap()).updatedAt, DateTime(2026, 11, 20));
    final legacy = t.toMap()..remove('updated_at');
    expect(SubjectTask.fromMap(legacy).updatedAt, DateTime(2026, 11, 1));
  });

  test('a local change stamps updatedAt', () async {
    final before = DateTime.now();
    await SubjectTasksService().addTask(_task('b'));
    final saved = SubjectTasksService().allTasks.single;
    expect(saved.updatedAt.isBefore(before), isFalse);
  });

  test('the newer copy wins when a task comes from another device', () async {
    final svc = SubjectTasksService();
    await svc.applyRemoteTask(_task('c', updatedAt: DateTime(2026, 11, 10)));
    expect(
        await svc.applyRemoteTask(
            _task('c', updatedAt: DateTime(2026, 11, 5), title: 'Old')),
        isFalse);
    expect(svc.allTasks.single.title, 'Лаба');
    expect(
        await svc.applyRemoteTask(
            _task('c', updatedAt: DateTime(2026, 11, 12), title: 'New')),
        isTrue);
    expect(svc.allTasks.single.title, 'New');
  });

  test('a delete leaves a marker and a remote delete removes the task',
      () async {
    final svc = SubjectTasksService();
    await svc.addTask(_task('d'));
    await svc.deleteTask('d');
    await pumpEventQueue(); // the marker is written in the background
    expect(svc.allTasks, isEmpty);
    expect(SyncService().isDeletedForTest('subject', 'd'), isTrue);

    await svc.applyRemoteTask(_task('e', updatedAt: DateTime(2026, 11, 3)));
    await svc.applyRemoteDelete('e');
    expect(svc.allTasks, isEmpty);
  });
}
