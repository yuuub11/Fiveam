import 'df_ui.dart';
import '../../core/theme/app_theme.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';

class CupertinoWheelTimePicker extends StatefulWidget {
  final TimeOfDay initialTime;
  final String title;

  const CupertinoWheelTimePicker({
    super.key,
    required this.initialTime,
    required this.title,
  });

  static TimeOfDay snapToNextHour(TimeOfDay time) {
    if (time.minute == 0) return time;
    final nextH = (time.hour + 1) % 24;
    return TimeOfDay(hour: nextH, minute: 0);
  }

  static TimeOfDay addOneHour(TimeOfDay time) {
    final nextH = (time.hour + 1) % 24;
    return TimeOfDay(hour: nextH, minute: time.minute);
  }

  static Future<TimeOfDay?> show(
    BuildContext context, {
    required TimeOfDay initialTime,
    String? title,
  }) async {
    return showDfSheet<TimeOfDay>(
      context,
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
    const is24h = true;

    return DfSheetBody(
      title: widget.title,
      showClose: true,
      footer: DfButton(
        expand: true,
        label: tr('Готово', 'Done'),
        onTap: () => Navigator.of(context).pop(_selectedTime),
      ),
      children: [
        DfCard(
          child: SizedBox(
            height: 200,
            child: CupertinoTheme(
              data: CupertinoThemeData(
                brightness: AppTheme.isDark
                    ? Brightness.dark
                    : Brightness.light,
                textTheme: CupertinoTextThemeData(
                  dateTimePickerTextStyle: TextStyle(
                    fontFamily: AppTheme.uiFontFamily,
                    fontFeatures: AppTheme.tabular,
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
        ),
      ],
    );
  }
}
