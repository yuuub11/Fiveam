import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../core/localization/date_names.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../data/services/ui_prefs_service.dart';
import 'df_ui.dart';

Future<DateTime?> pickDateSheet(
  BuildContext context, {
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
}) {
  var picked = DateUtils.dateOnly(initialDate);
  return showDfSheet<DateTime>(
    context,
    builder: (ctx) => DfSheetBody(
      title: tr('Виберіть дату', 'Select date'),
      showClose: true,
      footer: DfButton(
        expand: true,
        label: tr('Готово', 'Done'),
        onTap: () => Navigator.pop(ctx, picked),
      ),
      children: [
        DfCard(
          child: Material(
            type: MaterialType.transparency,
            child: Localizations.override(
              context: ctx,
              delegates: const [_CalendarTextDelegate()],
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.3,
                child: CalendarDatePicker(
                  initialDate: initialDate,
                  firstDate: firstDate,
                  lastDate: lastDate,
                  currentDate: LogicalDateHelper.currentLogicalDate(),
                  onDateChanged: (d) => picked = d,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _CalendarText extends DefaultMaterialLocalizations {
  const _CalendarText();

  @override
  int get firstDayOfWeekIndex => UiPrefsService().weekStartsSunday ? 0 : 1;

  @override
  List<String> get narrowWeekdays => [
    for (final i in const [6, 0, 1, 2, 3, 4, 5])
      tr(DateNames.ukWeekdays[i], DateNames.enWeekdaysMin[i]),
  ];

  @override
  String formatMonthYear(DateTime date) =>
      '${DateNames.month(date.month)} ${date.year}';
}

class _CalendarTextDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _CalendarTextDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture(const _CalendarText());

  @override
  bool shouldReload(_CalendarTextDelegate old) => false;
}
