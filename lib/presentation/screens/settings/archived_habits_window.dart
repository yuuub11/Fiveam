import 'dart:async';
import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../widgets/habit_look.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/localization/date_names.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/habits_storage_service.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/study_os_svg_icons.dart';
import '../../../core/utils/error_log.dart';

class ArchivedHabitsWindow extends StatelessWidget {
  const ArchivedHabitsWindow({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: HabitsStorageService(),
      builder: (context, _) {
        final archived = HabitsStorageService().archivedHabits;
        if (archived.isEmpty) {
          return DfEmpty(
            svg: StudyOsSvgIcons.archiveBoxSvg,
            title: tr('Архів порожній', 'The archive is empty'),
            text: tr(
              'Звичку можна сховати сюди з її меню, історія збережеться.',
              'Hide a habit here from its menu, its history stays.',
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr(
                'Статистика архівних звичок лишається в аналітиці за минулі дні.',
                'Archived habits stay in the analytics of past days.',
              ),
              style:
                  TextStyle(fontSize: 14, height: 1.45, color: AppTheme.text2),
            ),
            const SizedBox(height: 12),
            for (final h in archived) ...[
              _card(context, h),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 10),
            DfButton(
              expand: true,
              kind: DfButtonKind.danger,
              svg: StudyOsSvgIcons.trashSvg,
              label: tr('Очистити всі звички', 'Clear all habits'),
              onTap: () => confirmClearAllHabits(context),
            ),
          ],
        );
      },
    );
  }

  Widget _card(BuildContext context, StoredHabit h) {
    final tone = AppTheme.habitTone(h.accentColor);
    final since = DateTime.tryParse(h.archivedOn ?? '');
    return DfCard(
      color: Color.alphaBlend(tone.withValues(alpha: 0.18), AppTheme.surface),
      borderColor:
          Color.alphaBlend(tone.withValues(alpha: 0.35), AppTheme.surface),
      padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
      child: Row(
        children: [
          Expanded(
            child: DfRowText(
              title: h.title,
              titleLines: 2,
              subtitle: since == null
                  ? null
                  : tr(
                      'В архіві з ${since.day} ${DateNames.ukMonthsGen[since.month - 1]}',
                      'Archived ${DateNames.enMonths[since.month - 1]} ${since.day}',
                    ),
            ),
          ),
          const SizedBox(width: 8),
          DfButton(
            small: true,
            kind: DfButtonKind.secondary,
            svg: StudyOsSvgIcons.unarchiveSvg,
            label: tr('Повернути', 'Restore'),
            onTap: () async {
              final saved = await _saved(context,
                  () => HabitsStorageService().archiveHabit(h.id, false));
              if (saved && context.mounted) {
                AppToast.showSuccess(
                  context,
                  tr('Звичку «${h.title}» повернуто до активних!',
                      'Habit "${h.title}" restored!'),
                );
              }
            },
          ),
          DfIconButton(
            svg: StudyOsSvgIcons.trashSvg,
            small: true,
            color: AppTheme.text2,
            tooltip: tr('Видалити назавжди', 'Delete permanently'),
            onTap: () async {
              final confirmed = await AppConfirmDialog.show(
                context,
                title: tr('Ви точно хочете видалити?',
                    'Are you sure you want to delete?'),
                message: h.title,
              );
              if (!confirmed || !context.mounted) return;
              final saved = await _saved(context,
                  () => HabitsStorageService().deleteHabitPermanently(h.id));
              if (saved && context.mounted) {
                AppToast.showInfo(
                  context,
                  tr('Звичку «${h.title}» видалено назавжди',
                      'Habit "${h.title}" deleted permanently'),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}

Future<bool> _saved(BuildContext context, Future<void> Function() save) async {
  try {
    await save();
    return true;
  } catch (e) {
    ErrorLog.note('ARCHIVED HABITS SAVE', e);
    if (context.mounted) {
      AppToast.showError(context,
          tr('Не вдалося зберегти зміну', 'Could not save the change'));
    }
    return false;
  }
}

Future<void> confirmClearAllHabits(BuildContext context) async {
  final confirmed = await showAppDialog<bool>(
    barrierColor: AppTheme.scrim,
    animationStyle: AppMotion.styleOf(context, AppTheme.dialogAnimation),
    context: context,
    builder: (ctx) => DfDialog(
      title: tr('Очистити всі звички?', 'Reset all habits?'),
      actions: [
        DfButton(
          label: AppStrings.cancel,
          kind: DfButtonKind.secondary,
          onTap: () => Navigator.pop(ctx, false),
        ),
        DfButton(
          label: tr('Очистити все', 'Clear all'),
          kind: DfButtonKind.danger,
          onTap: () => Navigator.pop(ctx, true),
        ),
      ],
      children: [
        DfText(
          tr(
            'Це повністю видалить усі звички та статистику. Ви зможете почати все абсолютно по-новому.',
            'This will clear all habits and stats so you can start completely fresh.',
          ),
        ),
      ],
    ),
  );

  if (confirmed == true && context.mounted) {
    final store = HabitsStorageService();
    try {
      for (final h in [...store.allHabits]) {
        await store.deleteHabitPermanently(h.id);
      }
      await store.clearAllHabitsData();
    } catch (e) {
      ErrorLog.note('CLEAR HABITS', e);
      if (!context.mounted) return;
      AppToast.showError(
          context,
          tr('Не всі звички вдалося видалити. Спробуйте ще раз.',
              'Not all habits could be deleted. Try again.'));
      return;
    }
    if (!context.mounted) return;
    AppToast.showSuccess(
      context,
      tr('Усі звички очищено. Все по-новому!',
          'All habits cleared. Fresh start!'),
    );
  }
}
