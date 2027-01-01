import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../core/localization/date_names.dart';
import '../../core/utils/error_log.dart';
import '../../core/utils/zoom_scope_helper.dart';
import '../../data/services/kpi_schedule_service.dart';
import '../../domain/models/planner_entities.dart';
import 'app_toast.dart';
import 'df_ui.dart';

void showExtraClassSheet(BuildContext context,
    {Future<void> Function()? onSaved}) {
  final nameCtrl = TextEditingController();
  final nameShakeKey = GlobalKey<DfShakeState>();
  final teacherCtrl = TextEditingController();
  final roomCtrl = TextEditingController();
  final zoomCtrl = TextEditingController();
  String lessonType = 'Практика';
  String lessonTime = '10:25 - 12:00';
  String lessonDay = 'Пн';
  int weekScope = 0;
  var saving = false;
  final ts = DateTime.now().millisecondsSinceEpoch;

  showDfSheet<void>(
    context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) => DfSheetBody(
        title: tr('Додаткова пара', 'Extra class'),
        showClose: true,
        children: [
          DfShake(
            key: nameShakeKey,
            controller: nameCtrl,
            hint: tr('Додайте назву', 'Add a name'),
            child: DfField(
              controller: nameCtrl,
              label: tr('Предмет', 'Subject'),
              hint: tr('Матаналіз', 'Calculus'),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: DfDropdown<String>(
                  label: tr('День тижня', 'Day of week'),
                  value: lessonDay,
                  items: [
                    for (var i = 0; i < 6; i++)
                      (
                        DateNames.ukWeekdays[i],
                        tr(
                          DateNames.ukWeekdaysLong[i],
                          DateNames.enWeekdaysLong[i],
                        ),
                      ),
                  ],
                  onChanged: (v) => setModalState(() => lessonDay = v),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DfDropdown<int>(
                  label: tr('Періодичність', 'Frequency'),
                  value: weekScope,
                  items: [
                    (0, tr('Щотижня', 'Every week')),
                    (1, tr('1-й тиждень', 'Week 1')),
                    (2, tr('2-й тиждень', 'Week 2')),
                  ],
                  onChanged: (v) => setModalState(() => weekScope = v),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: DfDropdown<String>(
                  label: tr('Тип заняття', 'Class type'),
                  value: lessonType,
                  items: [
                    ('Практика', tr('Практика', 'Practice')),
                    ('Лекція', tr('Лекція', 'Lecture')),
                    ('Лабораторна', tr('Лабораторна', 'Lab')),
                    ('Консультація', tr('Консультація', 'Consultation')),
                    ('Факультатив', tr('Факультатив', 'Elective')),
                  ],
                  onChanged: (v) => setModalState(() => lessonType = v),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DfDropdown<String>(
                  label: tr('Час пари', 'Class time'),
                  value: lessonTime,
                  items: [
                    for (final t in [
                      '08:30 - 10:05',
                      '10:25 - 12:00',
                      '12:20 - 13:55',
                      '14:15 - 15:50',
                      '16:10 - 17:45',
                      '18:05 - 19:40',
                      '19:50 - 21:25',
                    ])
                      (t, t.split(' - ').first),
                  ],
                  onChanged: (v) => setModalState(() => lessonTime = v),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: DfField(
                  controller: teacherCtrl,
                  label: tr('Викладач', 'Lecturer'),
                  hint: tr('Необовʼязково', 'Optional'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DfField(
                  controller: roomCtrl,
                  label: tr('Аудиторія', 'Room'),
                  hint: tr('або онлайн', 'or online'),
                ),
              ),
            ],
          ),
          DfField(
            controller: zoomCtrl,
            label: tr('Посилання Zoom або Meet', 'Zoom or Meet link'),
            hint: 'https://zoom.us/j/…',
            paste: true,
          ),
          DfButton(
            expand: true,
            label: AppStrings.save,
            onTap: () async {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) {
                nameShakeKey.currentState?.shake();
                return;
              }
              if (saving) return;
              final rawZoom = zoomCtrl.text.trim();
              String? safeZoom;
              if (rawZoom.isNotEmpty) {
                final uri = parseSafeLessonLink(rawZoom);
                if (uri == null) {
                  AppToast.showError(
                    ctx,
                    tr(
                      'Некоректне посилання (потрібно https:// або zoommtg://)',
                      'Invalid link (use https:// or zoommtg://)',
                    ),
                  );
                  return;
                }
                safeZoom = uri.toString();
              }
              saving = true;
              try {
                final times = lessonTime.split(' - ');
                final startTime = times[0];
                final endTime = times.length > 1 ? times[1] : '12:00';
                final weeksToAdd = weekScope == 0 ? [1, 2] : [weekScope];

                for (final w in weeksToAdd) {
                  await KpiScheduleService().addCustomLesson(
                    KpiLesson(
                      id: 'custom_${ts}_w$w',
                      name: name,
                      lecturer: teacherCtrl.text.trim().isEmpty
                          ? null
                          : teacherCtrl.text.trim(),
                      type: lessonType,
                      time: startTime,
                      endTime: endTime,
                      day: lessonDay,
                      week: w,
                      location: roomCtrl.text.trim().isEmpty
                          ? null
                          : roomCtrl.text.trim(),
                      zoomUrl: safeZoom,
                      dates: const [],
                    ),
                  );
                }

                await onSaved?.call();
              } catch (e) {
                ErrorLog.note('EXTRA CLASS SAVE', e);
                if (ctx.mounted) {
                  AppToast.showError(
                    ctx,
                    tr('Не вдалося зберегти пару', 'Could not save the class'),
                  );
                }
                return;
              } finally {
                saving = false;
              }
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) {
                AppToast.showSuccess(
                  context,
                  tr(
                    'Додаткове заняття збережено в розкладі!',
                    'Extra class added to schedule!',
                  ),
                );
              }
            },
          ),
        ],
      ),
    ),
  ).whenComplete(() => disposeAfterClose([nameCtrl, teacherCtrl, roomCtrl, zoomCtrl]));
}
