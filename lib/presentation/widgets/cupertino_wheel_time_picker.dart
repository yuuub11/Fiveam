import 'df_ui.dart';
import '../../core/theme/app_theme.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';

/// A time picker with iOS-style wheels: cancel, title and confirm in the top
/// bar.
class CupertinoWheelTimePicker extends StatefulWidget {
  final TimeOfDay initialTime;
  final String title;

  const CupertinoWheelTimePicker({
    super.key,
    required this.initialTime,
    required this.title,
  });

  /// Snaps a time to the next top-of-hour.
  /// E.g., 02:41 -> 03:00; 02:00 -> 02:00.
  static TimeOfDay snapToNextHour(TimeOfDay time) {
    if (time.minute == 0) return time;
    final nextH = (time.hour + 1) % 24;
    return TimeOfDay(hour: nextH, minute: 0);
  }

  /// Adds 1 hour to a given time.
  /// E.g., 03:15 -> 04:15.
  static TimeOfDay addOneHour(TimeOfDay time) {
    final nextH = (time.hour + 1) % 24;
    return TimeOfDay(hour: nextH, minute: time.minute);
  }

  /// Displays the Cupertino Wheel Time Picker in a modal bottom sheet.
  static Future<TimeOfDay?> show(
    BuildContext context, {
    required TimeOfDay initialTime,
    String? title,
  }) async {
    return await showAppSheet<TimeOfDay>(
      barrierColor: AppTheme.scrim,
      sheetAnimationStyle: AppTheme.sheetAnimation,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => CupertinoWheelTimePicker(
        initialTime: initialTime,
        title: title ?? tr('Виберіть час', 'Select Time'),
      ),
    );
  }

  @override
  State<CupertinoWheelTimePicker> createState() =>
      _CupertinoWheelTimePickerState();
}

class _CupertinoWheelTimePickerState extends State<CupertinoWheelTimePicker> {
  late TimeOfDay _selectedTime;
  late DateTime _initialDateTime;

  @override
  void initState() {
    super.initState();
    _selectedTime = widget.initialTime;
    // A fixed day with no clock change: on a DST day 02:30 may not exist.
    _initialDateTime = DateTime(
      2000,
      1,
      1,
      widget.initialTime.hour,
      widget.initialTime.minute,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Always 24-hour time, no AM/PM.
    const is24h = true;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.elev,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Top Drag Handle
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 8, bottom: 4),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTheme.lineStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // Top Header: [✕]   Title   [✓]
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Cancel (✕) circular button
                  Tooltip(
                    message: tr('Скасувати', 'Cancel'),
                    child: Material(
                      color: AppTheme.surface3,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => Navigator.of(context).pop(null),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Icon(
                            Icons.close,
                            color: AppTheme.text,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Title
                  Expanded(
                    child: Text(
                      widget.title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppTheme.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),

                  // Confirm (✓) circular orange button matching screenshot
                  Tooltip(
                    message: tr('Готово', 'Done'),
                    child: Material(
                      color: AppTheme.warning,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => Navigator.of(context).pop(_selectedTime),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child:
                              // Readable on the orange in every theme.
                              Icon(
                                Icons.check,
                                color: AppTheme.warning.computeLuminance() > 0.5
                                    ? const Color(0xFF15181C)
                                    : Colors.white,
                                size: 22,
                              ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 6),

            // Cupertino Time Picker Wheels
            SizedBox(
              height: 216,
              child: CupertinoTheme(
                data: CupertinoThemeData(
                  brightness: AppTheme.isDark
                      ? Brightness.dark
                      : Brightness.light,
                  textTheme: CupertinoTextThemeData(
                    pickerTextStyle: TextStyle(
                      color: AppTheme.text,
                      fontSize: 23,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.time,
                  use24hFormat: is24h,
                  initialDateTime: _initialDateTime,
                  onDateTimeChanged: (DateTime newDt) {
                    setState(() {
                      _selectedTime = TimeOfDay(
                        hour: newDt.hour,
                        minute: newDt.minute,
                      );
                    });
                  },
                ),
              ),
            ),

            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}
