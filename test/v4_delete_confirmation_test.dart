import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/data/services/device_calendar_gateway.dart';
import 'package:daily_tracker_app/data/services/phone_calendar_service.dart';
import 'package:daily_tracker_app/presentation/widgets/app_confirm_dialog.dart';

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
