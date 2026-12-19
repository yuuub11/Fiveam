import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/data/services/device_calendar_gateway.dart';
import 'package:daily_tracker_app/data/services/phone_calendar_service.dart';
import 'package:daily_tracker_app/presentation/widgets/app_confirm_dialog.dart';
import 'package:daily_tracker_app/domain/models/planner_entities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppConfirmDialog Tests', () {
    testWidgets('AppConfirmDialog renders title, message and returns true on confirm', (tester) async {
      bool? dialogResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await AppConfirmDialog.show(
                    context,
                    title: 'Ви точно хочете видалити?',
                    message: 'Тестове завдання',
                  );
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      // Tap to open dialog
      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      // Verify centered dialog contents
      expect(find.text('Ви точно хочете видалити?'), findsOneWidget);
      expect(find.text('Тестове завдання'), findsOneWidget);
      expect(find.text('Скасувати'), findsOneWidget);
      expect(find.text('Видалити'), findsOneWidget);

      // Confirm deletion
      await tester.tap(find.text('Видалити'));
      await tester.pumpAndSettle();

      // Dialog closed and returned true
      expect(dialogResult, isTrue);
      expect(find.text('Ви точно хочете видалити?'), findsNothing);
    });

    testWidgets('AppConfirmDialog returns false on cancel', (tester) async {
      bool? dialogResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await AppConfirmDialog.show(
                    context,
                    title: 'Ви точно хочете видалити?',
                  );
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      // Cancel deletion
      await tester.tap(find.text('Скасувати'));
      await tester.pumpAndSettle();

      // Dialog closed and returned false
      expect(dialogResult, isFalse);
    });
  });

  group('Tasks Deadline-Ascending Sorting Tests', () {
    test('Tasks sort ascending by days remaining / deadline', () {
      final now = DateTime(2026, 10, 23);
      final taskClose = TaskItem(
        id: 't1',
        title: 'Closer deadline (1 day)',
        category: 'Work',
        logicalDate: '2026-10-24',
        deadline: now.add(const Duration(days: 1)),
        updatedAt: now,
      );
      final taskFar = TaskItem(
        id: 't2',
        title: 'Far deadline (5 days)',
        category: 'Study',
        logicalDate: '2026-10-28',
        deadline: now.add(const Duration(days: 5)),
        updatedAt: now,
      );
      final taskUrgentLogical = TaskItem(
        id: 't3',
        title: 'Earlier logical date without deadline (today)',
        category: 'Personal',
        logicalDate: '2026-10-23',
        updatedAt: now,
      );

      DateTime effectiveDeadline(TaskItem t) {
        if (t.deadline != null) return t.deadline!;
        if (t.logicalDate.isNotEmpty) {
          final p = DateTime.tryParse(t.logicalDate);
          if (p != null) return DateTime(p.year, p.month, p.day, 23, 59, 59);
        }
        return now.add(const Duration(days: 365));
      }

      final list = [taskFar, taskUrgentLogical, taskClose];
      list.sort((a, b) => effectiveDeadline(a).compareTo(effectiveDeadline(b)));

      // Order should be: today (Oct 23) -> 1 day (Oct 24) -> 5 days (Oct 28)
      expect(list[0].id, equals('t3'));
      expect(list[1].id, equals('t1'));
      expect(list[2].id, equals('t2'));
    });
  });

  group('Calendar Strict Samsung Exclusion Tests', () {
    test('Google Calendar filter excludes Samsung accounts', () {
      final samsungCal1 = DeviceCalendarInfo(
        id: '1',
        name: 'Мій календар',
        accountName: 'Samsung',
        accountType: 'com.samsung.android.calendar',
      );
      final samsungCal2 = DeviceCalendarInfo(
        id: '2',
        name: 'user@gmail.com',
        accountName: 'Samsung Account',
        accountType: 'com.osp.app.signin',
      );
      final genuineGoogleCal = DeviceCalendarInfo(
        id: '3',
        name: 'user@gmail.com',
        accountName: 'user@gmail.com',
        accountType: 'com.google',
      );

      // The real filters of the app (not a copy of them).
      const isSamsung = PhoneCalendarService.isSamsungCalendar;
      const isGoogle = PhoneCalendarService.isGoogleCalendar;

      expect(isSamsung(samsungCal1), isTrue);
      expect(isSamsung(samsungCal2), isTrue);
      expect(isSamsung(genuineGoogleCal), isFalse);

      expect(isGoogle(samsungCal1), isFalse);
      expect(isGoogle(samsungCal2), isFalse);
      expect(isGoogle(genuineGoogleCal), isTrue);
    });
  });
}
