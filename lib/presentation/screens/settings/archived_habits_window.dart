import 'dart:async';
import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/habits_storage_service.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/study_os_svg_icons.dart';
import '../../../core/utils/color_hex.dart';
import 'settings_window_card.dart';

/// Settings → Archived habits: restore or delete them, or clear all habits.
class ArchivedHabitsWindow extends StatelessWidget {
  /// False when the page header already shows the section title.
  final bool showTitle;
  const ArchivedHabitsWindow({super.key, this.showTitle = true});

  @override
  Widget build(BuildContext context) {
    // The list is in memory (no Future, no spinner) and updates itself when
    // a habit is restored or deleted.
    return ListenableBuilder(
      listenable: HabitsStorageService(),
      builder: (context, _) {
        final archived = HabitsStorageService().archivedHabits;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsWindowCard(
              showTitle: showTitle,
              title: AppStrings.windowArchivedHabits,
              svg: StudyOsSvgIcons.archiveBoxSvg,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(
                      'Звички, перенесені в архів, приховані з головного екрана, але їхній прогрес збережено. Ви можете повернути їх або видалити назавжди.',
                      'Archived habits are hidden from the main screen, but their progress is preserved. You can restore or permanently delete them.',
                    ),
                    style:
                        TextStyle(color: AppTheme.text2, fontSize: 12),
                  ),
                  const SizedBox(height: 16),
                  if (archived.isEmpty) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          vertical: 28, horizontal: 16),
                      decoration: BoxDecoration(
                        color: AppTheme.surface2,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.line),
                      ),
                      child: Column(
                        children: [
                          StudyOsSvgIcons.icon(StudyOsSvgIcons.archiveBoxSvg,
                              size: 32, color: AppTheme.text3),
                          const SizedBox(height: 12),
                          Text(
                            tr('Немає архівованих звичок',
                                'No archived habits'),
                            style: TextStyle(
                                color: AppTheme.text,
                                fontWeight: FontWeight.w600,
                                fontSize: 15),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            tr('Усі звички зараз активні',
                                'All habits are currently active'),
                            style:
                                TextStyle(color: AppTheme.text3, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: archived.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (ctx, idx) {
                        final h = archived[idx];
                        final color = colorFromHex(h.colorHex) ??
                            AppTheme.primaryAccent;

                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.surface2,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppTheme.line),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.18),
                                  shape: BoxShape.circle,
                                ),
                                child: StudyOsSvgIcons.icon(
                                    StudyOsSvgIcons.targetSvg,
                                    color: color,
                                    size: 16),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      h.title,
                                      style: TextStyle(
                                          color: AppTheme.text,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${h.category} • ${AppStrings.streakLabel}: ${h.streakDays}',
                                      style: TextStyle(
                                          color: AppTheme.text2, fontSize: 13),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: StudyOsSvgIcons.icon(
                                    StudyOsSvgIcons.unarchiveSvg,
                                    color: AppTheme.success,
                                    size: 18),
                                tooltip: tr('Розархівувати', 'Restore'),
                                onPressed: () async {
                                  await HabitsStorageService()
                                      .archiveHabit(h.id, false);
                                  if (context.mounted) {
                                    AppToast.showSuccess(
                                      context,
                                      tr('Звичку «${h.title}» повернуто до активних!',
                                          'Habit "${h.title}" restored!'),
                                    );
                                  }
                                },
                              ),
                              IconButton(
                                icon: StudyOsSvgIcons.icon(
                                    StudyOsSvgIcons.trashSvg,
                                    color: AppTheme.danger,
                                    size: 18),
                                tooltip: tr(
                                    'Видалити назавжди', 'Delete permanently'),
                                onPressed: () async {
                                  final confirmed = await AppConfirmDialog.show(
                                    context,
                                    title: tr('Ви точно хочете видалити?',
                                        'Are you sure you want to delete?'),
                                    message: h.title,
                                  );
                                  if (confirmed != true) return;
                                  await HabitsStorageService()
                                      .deleteHabitPermanently(h.id);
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
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            DfButton(
              expand: true,
              kind: DfButtonKind.danger,
              svg: StudyOsSvgIcons.trashSvg,
              label:
                  tr('Очистити всі звички', 'Reset all habits (fresh start)'),
              onTap: () => confirmClearAllHabits(context),
            ),
          ],
        );
      },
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
            foregroundColor: AppTheme.accentFg,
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
