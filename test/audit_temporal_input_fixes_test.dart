import 'package:daily_tracker_app/core/utils/logical_date_helper.dart';
import 'package:daily_tracker_app/core/utils/time_format.dart';
import 'package:daily_tracker_app/core/utils/zoom_scope_helper.dart';
import 'package:daily_tracker_app/data/services/alarm_service.dart';
import 'package:daily_tracker_app/data/services/deep_work_service.dart';
import 'package:daily_tracker_app/data/services/feedback_service.dart';
import 'package:daily_tracker_app/data/services/habits_storage_service.dart'
    show StoredHabit;
import 'package:daily_tracker_app/data/services/kpi_site_page.dart';
import 'package:daily_tracker_app/data/services/obsidian_sync_service.dart';
import 'package:daily_tracker_app/data/services/tasks_storage_service.dart'
    show ScheduleSlotItem;
import 'package:daily_tracker_app/data/services/update_service.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AlarmService goal rescheduling & logical-day deadline body', () {
    test('rescheduleGoalAlarm advances weekly goal across Sunday', () async {
      SharedPreferences.setMockInitialValues({
        'alarm_repeat_890002': 'weekly_goal',
        'alarm_at_890002':
            DateTime(2026, 6, 14, 7, 30).millisecondsSinceEpoch,
      });
      final prefs = await SharedPreferences.getInstance();
      DateTime? plannedAt;
      int? plannedId;
      final next = await rescheduleGoalAlarm(
        prefs,
        890002,
        now: DateTime(2026, 6, 14, 7, 30),
        plan: (at, id) async {
          plannedAt = at;
          plannedId = id;
          return true;
        },
      );
      expect(next, DateTime(2026, 6, 21, 7, 30));
      expect(plannedAt, DateTime(2026, 6, 21, 7, 30));
      expect(plannedId, 890002);
      expect(
        prefs.getInt('alarm_at_890002'),
        DateTime(2026, 6, 21, 7, 30).millisecondsSinceEpoch,
      );
    });

    test('rescheduleGoalAlarm advances monthly goal across month-end', () async {
      SharedPreferences.setMockInitialValues({
        'alarm_repeat_890001': 'monthly_goal',
        'alarm_at_890001': DateTime(2026, 12, 1, 7, 30).millisecondsSinceEpoch,
      });
      final prefs = await SharedPreferences.getInstance();
      DateTime? plannedAt;
      final next = await rescheduleGoalAlarm(
        prefs,
        890001,
        now: DateTime(2026, 12, 1, 7, 30),
        plan: (at, id) async {
          plannedAt = at;
          return true;
        },
      );
      expect(next, DateTime(2027, 1, 1, 7, 30));
      expect(plannedAt, DateTime(2027, 1, 1, 7, 30));
      expect(
        prefs.getInt('alarm_at_890001'),
        DateTime(2027, 1, 1, 7, 30).millisecondsSinceEpoch,
      );
    });

    test('deadlineReminderBody and deadlineIsNear use logical day at 02:00', () {
      final prevHour = LogicalDateHelper.dayStartHour;
      final prevMinute = LogicalDateHelper.dayStartMinute;
      LogicalDateHelper.dayStartHour = 5;
      LogicalDateHelper.dayStartMinute = 0;
      addTearDown(() {
        LogicalDateHelper.dayStartHour = prevHour;
        LogicalDateHelper.dayStartMinute = prevMinute;
      });

      final at2am = DateTime(2026, 6, 15, 2, 0);
      expect(
        deadlineReminderBody(DateTime(2026, 6, 15), at2am, 'en'),
        'Due tomorrow',
      );
      expect(
        deadlineReminderBody(DateTime(2026, 6, 14), at2am, 'en'),
        'Due today',
      );
      expect(
        AlarmService.deadlineIsNear(DateTime(2026, 6, 16, 12, 0), at2am),
        isFalse,
      );
      expect(
        AlarmService.deadlineIsNear(DateTime(2026, 6, 15, 12, 0), at2am),
        isTrue,
      );
    });
  });

  group('DeepWorkService monotonic clock & wall-clock jump guard', () {
    test('steadyMs returns non-null monotonic milliseconds', () async {
      final svc = DeepWorkService();
      final t1 = await svc.steadyMs();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final t2 = await svc.steadyMs();
      expect(t1, isNotNull);
      expect(t2, isNotNull);
      expect(t2!, greaterThanOrEqualTo(t1!));
    });

    test('getActiveSessionState shifts end forward on wall-clock jump', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = DeepWorkService();
      final start = DateTime.now();
      await svc.startLockOverlay(
        timeStr: '50 min',
        durationMinutes: 50,
        endEpochMs: start.add(const Duration(minutes: 50)).millisecondsSinceEpoch,
      );
      final steady0 = await svc.steadyMs();
      final jumpedWall = start.add(const Duration(hours: 2));
      final state = await svc.getActiveSessionState(
        now: jumpedWall,
        steadyNowMs: steady0! + 1000,
      );
      expect(state.endEpochMs, isNotNull);
      final remainingSeconds =
          DateTime.fromMillisecondsSinceEpoch(state.endEpochMs!)
              .difference(jumpedWall)
              .inSeconds;
      expect(remainingSeconds, greaterThan(45 * 60));
    });
  });

  group('KpiExam.fromMap UTC normalization', () {
    test('normalizes UTC ISO timestamp to local date and time', () {
      const raw = '2026-06-15T22:00:00Z';
      final expectedLocal = DateTime.parse(raw).toLocal();
      final exam = KpiExam.fromMap({
        'subject': 'Physics',
        'date': raw,
      });
      expect(exam.date.isUtc, isFalse);
      expect(
        exam.date,
        DateTime(expectedLocal.year, expectedLocal.month, expectedLocal.day),
      );
      expect(exam.time, hhmm(expectedLocal.hour, expectedLocal.minute));
    });
  });

  group('KpiSitePage resilient RSC parsing', () {
    test('skips corrupt RSC chunk and handles duplicate keys', () {
      const html =
          '<script>self.__next_f.push([1, broken json)</script>'
          r'<script>self.__next_f.push([1,"{\"currentTime\":\"not-an-object\",\"other\":1}"])</script>'
          r'<script>self.__next_f.push([1,"{\"currentTime\":{\"currentWeek\":2,\"currentDay\":3}}"])</script>';
      final time = KpiSitePage.currentTime(html);
      expect(time, isNotNull);
      expect(time!['currentWeek'], 2);
      expect(time['currentDay'], 3);
    });
  });

  group('normalizeHhmm', () {
    test('rejects invalid non-colon and multi-colon strings', () {
      expect(normalizeHhmm('10am'), '00:00');
      expect(normalizeHhmm('invalid'), '00:00');
      expect(normalizeHhmm('10:30:00:00'), '00:00');
      expect(normalizeHhmm('10am', empty: ''), '');
      expect(normalizeHhmm('09:15'), '09:15');
      expect(normalizeHhmm('09:15:30'), '09:15');
    });
  });

  group('parseSafeLessonLink', () {
    test('accepts safe schemes and bare domains, rejects unsafe input', () {
      expect(
        parseSafeLessonLink('zoommtg://zoom.us/join?confno=123')?.scheme,
        'zoommtg',
      );
      expect(
        parseSafeLessonLink('zoomus://zoom.us/join?confno=123')?.scheme,
        'zoomus',
      );
      expect(
        parseSafeLessonLink('HTTPS://us04web.zoom.us/j/123')?.toString(),
        'https://us04web.zoom.us/j/123',
      );
      expect(
        parseSafeLessonLink('us04web.zoom.us/j/123')?.toString(),
        'https://us04web.zoom.us/j/123',
      );
      expect(parseSafeLessonLink('javascript:alert(1)'), isNull);
      expect(parseSafeLessonLink('JAVASCRIPT:alert(1)'), isNull);
      expect(parseSafeLessonLink('file:///etc/passwd'), isNull);
      expect(parseSafeLessonLink('data:text/html,<h1>x</h1>'), isNull);
      expect(parseSafeLessonLink('https://'), isNull);
      expect(parseSafeLessonLink('https://zoom.us/j/1\r\n2'), isNull);
      expect(parseSafeLessonLink('   '), isNull);
    });
  });

  group('ObsidianSyncService report, flattening, mergeJournal & path guard', () {
    test('renders KPI lessons and active subject tasks and flattens newlines', () {
      final svc = ObsidianSyncService();
      final day = DateTime(2026, 6, 15);
      final md = svc.generateDailyReportMarkdown(
        date: day,
        dayStartHour: 5,
        lessons: [
          KpiLesson(
            id: 'l1',
            name: 'Mechanics\nPart 1',
            type: 'Лек',
            time: '08:30:00',
            endTime: '10:05:00',
            location: '1-204',
            dates: const [],
            week: 1,
            day: 'Пн',
          ),
        ],
        tasks: [
          SubjectTask(
            id: 'st1',
            subjectName: 'Physics',
            title: 'Lab 3\r\nReport',
            dueDate: DateTime(2026, 6, 18),
            status: SubjectTaskStatus.inProgress,
            createdAt: day,
          ),
          SubjectTask(
            id: 'st2',
            subjectName: 'Physics',
            title: 'Done Lab',
            dueDate: DateTime(2026, 6, 12),
            status: SubjectTaskStatus.completed,
            createdAt: day,
          ),
        ],
        habits: [
          StoredHabit(
            id: 'h1',
            title: 'Read\n20 pages',
            category: 'Study',
            iconCodePoint: 0xe865,
            colorHex: '#6E9EFF',
          ),
        ],
        habitLogs: const [],
        deepWorkSessions: [
          DeepWorkSession(
            id: 'dw1',
            taskGoal: 'Solve\n## 📝 Fake heading',
            durationMinutes: 45,
            completedMinutes: 45,
            startedAt: DateTime(2026, 6, 15, 10, 0),
            endedAt: DateTime(2026, 6, 15, 10, 45),
            isCompleted: true,
          ),
        ],
        dailySlots: [
          ScheduleSlotItem(
            id: 's1',
            startTime: '09:00',
            endTime: '10:00',
            title: 'Slot\nLine2',
            category: 'Study',
            iconCodePoint: 0xe865,
            colorHex: '#6E9EFF',
            logicalDate: '2026-06-15',
          ),
        ],
        dailyTasks: [
          TaskItem(
            id: 't1',
            title: 'Task\r\n## 📝 Injected',
            logicalDate: '2026-06-15',
            updatedAt: day,
          ),
        ],
      );

      expect(md, contains('08:30–10:05 **Mechanics Part 1** (Лек, 1-204)'));
      expect(md, contains('**Lab 3 Report** (Physics · 2026-06-18)'));
      expect(md, isNot(contains('Done Lab')));
      expect(md, contains('Read 20 pages'));
      expect(md, contains('Solve ## 📝 Fake heading'));
      expect(md, contains('**Slot Line2**'));
      expect(md, contains('**Task ## 📝 Injected**'));
      expect(RegExp('^## 📝', multiLine: true).allMatches(md), hasLength(1));
    });

    test('mergeJournal splits at the LAST journal heading', () {
      const old = '---\nday_start_boundary: "05:00"\n---\n'
          '- [ ] Task\n## 📝 Fake task line\n'
          '## 📝 Daily Journal\nReal user notes\n';
      const report = '---\nday_start_boundary: "05:00"\n---\n'
          '- [x] Updated task\n'
          '## 📝 Daily Journal\nTemplate\n';
      final merged = ObsidianSyncService.mergeJournal(old, report);
      expect(merged, isNotNull);
      expect(merged, contains('- [x] Updated task'));
      expect(merged, contains('Real user notes'));
      expect(merged, isNot(contains('Fake task line')));
    });

    test('exportReport rejects traversal, relative, and control-char paths',
        () async {
      final svc = ObsidianSyncService();
      final day = DateTime(2026, 6, 15);
      for (final bad in [
        'relative/vault',
        r'C:\vault\..\escape',
        '/tmp/../etc',
        '/tmp/bad\x00path',
      ]) {
        expect(ObsidianSyncService.isSafeVaultPath(bad), isFalse);
        final res = await svc.exportReport(
          customVaultPath: bad,
          markdownContent: '# test',
          date: day,
        );
        expect(res.target, ReportTarget.failed);
      }
    });
  });

  group('FeedbackService surrogate-safe truncation & build number defaults', () {
    test('truncates long emoji body without splitting UTF-16 surrogate pair', () {
      final prev = FeedbackService.windowsLimitForTest;
      FeedbackService.windowsLimitForTest = true;
      addTearDown(() => FeedbackService.windowsLimitForTest = prev);

      final emojis = List.filled(400, '😀').join();
      final uri = FeedbackService.mailUri(
        kind: 'suggestion',
        text: 'a$emojis',
        platform: 'Windows 11',
      );
      expect(uri.scheme, 'mailto');
      expect(uri.toString().length, lessThanOrEqualTo(FeedbackService.windowsMaxUrl));
      final decodedBody = uri.queryParameters['body'] ?? '';
      for (var i = 0; i < decodedBody.length; i++) {
        final cu = decodedBody.codeUnitAt(i);
        if (cu >= 0xD800 && cu <= 0xDBFF) {
          expect(i + 1, lessThan(decodedBody.length));
          final low = decodedBody.codeUnitAt(i + 1);
          expect(low, inInclusiveRange(0xDC00, 0xDFFF));
        }
      }
    });

    test('build number defaults are positive and aligned', () {
      expect(UpdateService.currentBuild, greaterThanOrEqualTo(1));
      expect(
        FeedbackService.appVersion,
        contains('build ${UpdateService.currentBuild}'),
      );
    });
  });
}
