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

/// Settings → Archived habits: restore or delete them, or clear all habits.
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
              await HabitsStorageService().archiveHabit(h.id, false);
              if (context.mounted) {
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
              if (!confirmed) return;
              await HabitsStorageService().deleteHabitPermanently(h.id);
              if (context.mounted) {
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

/// Asks, then deletes every habit for real (cloud delete markers,
/// reminders off) and clears the habit store.
Future<void> confirmClearAllHabits(BuildContext context) async {
  final confirmed = await showAppDialog<bool>(
    barrierColor: AppTheme.scrim,
    animationStyle: AppTheme.dialogAnimation,
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppTheme.elev,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          StudyOsSvgIcons.icon(StudyOsSvgIcons.trashSvg,
              color: AppTheme.danger, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              tr('Очистити всі звички?', 'Reset all habits?'),
              style: TextStyle(
                  color: AppTheme.text,
                  fontSize: 16,
                  fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      content: Text(
        tr(
          'Це повністю видалить усі звички та статистику. Ви зможете почати все абсолютно по-новому.',
          'This will clear all habits and stats so you can start completely fresh.',
        ),
        style: TextStyle(color: AppTheme.text2, fontSize: 13),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(AppStrings.cancel,
              style: TextStyle(color: AppTheme.text2)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.danger,
            foregroundColor: AppTheme.dangerFg,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10)),
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('Очистити все', 'Clear all')),
        ),
      ],
    ),
  );

  if (confirmed == true && context.mounted) {
    // Each habit is deleted for real first (cloud delete marker, its
    // reminder off): a local wipe only came back at the next sync and
    // kept ringing.
    final store = HabitsStorageService();
    try {
      for (final h in [...store.allHabits]) {
        await store.deleteHabitPermanently(h.id);
      }
      await store.clearAllHabitsData();
    } catch (e) {
      // Some habits may be gone already: say so, the list shows the rest.
      debugPrint('[CLEAR HABITS] $e');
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
