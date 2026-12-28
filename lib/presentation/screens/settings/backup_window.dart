import 'package:file_picker/file_picker.dart';
import 'dart:async';
import 'dart:convert';
import '../../../data/services/cloud_auth_service.dart';
import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/app_data_service.dart';
import '../../../data/services/auto_backup_service.dart';
import '../../../data/services/habits_storage_service.dart';
import '../../../data/services/sync_service.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/study_os_svg_icons.dart';
import '../../../core/utils/time_format.dart';
import 'settings_window_card.dart';
import 'archived_habits_window.dart' show confirmClearAllHabits;
import '../../../core/utils/error_log.dart';

/// Settings → Backup and data: save or restore a backup file, templates,
/// the full reset.
class BackupWindow extends StatefulWidget {
  /// False when the page header already shows the section title.
  final bool showTitle;

  /// Before a restore or reset replaces the data: drop a field save that
  /// is still waiting (it would write the old values over the new ones).
  final VoidCallback beforeReplace;

  /// After the data was replaced: the Settings screen reads it again.
  final Future<void> Function() afterReplace;

  const BackupWindow({
    super.key,
    this.showTitle = true,
    required this.beforeReplace,
    required this.afterReplace,
  });

  @override
  State<BackupWindow> createState() => _BackupWindowState();
}

class _BackupWindowState extends State<BackupWindow> {
  /// This user has a copy made when another account signed in here.
  bool _hasAccountCopy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_checkAccountCopy());
  }

  Future<void> _checkAccountCopy() async {
    final has = await SyncService().ownBackupId() != null;
    if (mounted && has != _hasAccountCopy) {
      setState(() => _hasAccountCopy = has);
    }
  }

  Future<void> _restoreAccountCopy() async {
    final sure = await AppConfirmDialog.show(
      context,
      title: tr('Повернути дані?', 'Bring the data back?'),
      message: tr(
          'Коли на цьому пристрої змінився акаунт, додаток зберіг копію ваших даних. Записи, яких тут немає, буде додано. Новіші записи не зміняться.',
          'When the account changed on this device, the app kept a copy of your data. Records missing here will be added. Newer records stay as they are.'),
      confirmLabel: tr('Повернути', 'Bring back'),
    );
    if (!sure || !mounted) return;
    final n = await SyncService().mergeOwnBackup();
    await _checkAccountCopy();
    if (!mounted) return;
    n == null
        ? AppToast.showError(context,
            tr('Не вдалося прочитати копію.', 'Could not read the copy.'))
        : AppToast.showSuccess(
            context, tr('Повернуто записів: $n', 'Records brought back: $n'));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SettingsWindowCard(
          showTitle: widget.showTitle,
          title: AppStrings.windowBackup,
          svg: StudyOsSvgIcons.downloadTraySvg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _tile(StudyOsSvgIcons.downloadTraySvg, tr('Зберегти', 'Save'),
                      tr('Файл на пристрій', 'A file on the device'),
                      () => _once(_saveBackupFile),
                      accent: true),
                  const SizedBox(width: 8),
                  _tile(StudyOsSvgIcons.uploadTraySvg,
                      tr('Відновити', 'Restore'),
                      tr('З файлу або буфера', 'From a file or clipboard'),
                      _showRestoreBackupDialog),
                ],
              ).equalHeight,
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _tile(StudyOsSvgIcons.copySvg, tr('Скопіювати', 'Copy'),
                      tr('Копія в буфер обміну', 'To the clipboard'),
                      _copyBackup),
                  const SizedBox(width: 8),
                  _tile(StudyOsSvgIcons.layersSvg, tr('Шаблони', 'Templates'),
                      tr('Готові набори звичок', 'Ready habit sets'),
                      _showImportPresetsModal),
                ],
              ).equalHeight,
              if (AutoBackupService.supported || _hasAccountCopy) ...[
                const SizedBox(height: 22),
                DfLabel(tr('Копії на пристрої', 'Copies on this device')),
                const SizedBox(height: 8),
                DfGroup(
                  children: [
                    if (AutoBackupService.supported)
                      _action(
                        StudyOsSvgIcons.clockHourSvg,
                        tr('Автоматичні копії', 'Automatic backups'),
                        tr('Раз на тиждень', 'Once a week'),
                        () => _once(_showAutoBackups),
                      ),
                    if (_hasAccountCopy)
                      _action(
                        StudyOsSvgIcons.syncArrowsSvg,
                        tr('Дані до зміни акаунта',
                            'Data from before the account change'),
                        null,
                        _restoreAccountCopy,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 22),
              DfLabel(tr('Небезпечна зона', 'Danger zone')),
              const SizedBox(height: 8),
              StreamBuilder(
                stream: CloudAuthService().changes,
                builder: (context, _) => DfGroup(
                  children: [
                    if (CloudAuthService().isSignedIn)
                      _action(
                        StudyOsSvgIcons.trashSvg,
                        tr('Видалити дані з хмари', 'Delete cloud data'),
                        tr('На пристроях усе лишиться',
                            'Everything stays on your devices'),
                        _wiping ? null : _deleteCloudData,
                        danger: true,
                      ),
                    if (CloudAuthService().isSignedIn)
                      _action(
                        StudyOsSvgIcons.trashSvg,
                        tr('Видалити акаунт і хмарні дані',
                            'Delete account and cloud data'),
                        null,
                        _wiping ? null : _deleteAccount,
                        danger: true,
                      ),
                    _action(
                      StudyOsSvgIcons.closeSvg,
                      tr('Очистити всі звички', 'Clear all habits'),
                      null,
                      () => confirmClearAllHabits(this.context),
                      danger: true,
                    ),
                    _action(
                      StudyOsSvgIcons.alertTriangleSvg,
                      tr('Повне скидання додатку', 'Factory reset'),
                      null,
                      () => _once(_confirmFactoryResetAllData),
                      danger: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  bool _wiping = false;

  Future<void> _deleteAccount() async {
    final sure = await AppConfirmDialog.show(
      context,
      title: tr('Видалити акаунт?', 'Delete account?'),
      message: tr(
          'Буде видалено акаунт синхронізації та всі ваші дані в хмарі. На цьому пристрої план і звички залишаться, Google Календар лишиться підключеним. Скасувати не можна.',
          'Your sync account and all your cloud data will be deleted. The plan and habits on this device stay, and Google Calendar stays connected. This cannot be undone.'),
      confirmLabel: tr('Видалити', 'Delete'),
    );
    if (!sure || !mounted) return;
    setState(() => _wiping = true);
    final error = await CloudAuthService().deleteAccount();
    if (!mounted) return;
    setState(() => _wiping = false);
    error == null
        ? AppToast.showSuccess(
            context, tr('Акаунт видалено', 'Account deleted'))
        : AppToast.showError(context, error);
  }

  Future<void> _deleteCloudData() async {
    final sure = await AppConfirmDialog.show(
      context,
      title: tr('Видалити дані з хмари?', 'Delete cloud data?'),
      message: tr(
        'План, звички й задачі зникнуть із сервера назавжди. На ваших пристроях усе лишиться. Синхронізація вимкнеться, доки ви не ввійдете знову.',
        'Your plan, habits and tasks will be removed from the server for good. Everything stays on your devices. Sync turns off until you sign in again.',
      ),
      confirmLabel: tr('Видалити', 'Delete'),
    );
    if (!sure || !mounted) return;
    setState(() => _wiping = true);
    final err = await CloudAuthService().deleteCloudData();
    if (!mounted) return;
    setState(() => _wiping = false);
    if (err != null) {
      AppToast.showError(context, err);
    } else {
      AppToast.showSuccess(
          context, tr('Дані з хмари видалено', 'Cloud data deleted'));
    }
  }

  Future<void> _copyBackup() async {
    // Other apps can read the clipboard: say so first.
    final sure = await AppConfirmDialog.show(
      context,
      title: tr('Скопіювати копію в буфер?',
          'Copy the backup to the clipboard?'),
      message: tr(
        'У копії всі ваші задачі, звички й нотатки. Інші застосунки можуть прочитати буфер обміну. Файл копії безпечніший.',
        'The backup holds all your tasks, habits and notes. Other apps can read the clipboard. A backup file is safer.',
      ),
      confirmLabel: tr('Скопіювати', 'Copy'),
    );
    if (!sure) return;
    final jsonStr = await AppDataService().exportFullBackupJson();
    await Clipboard.setData(ClipboardData(text: jsonStr));
    if (mounted) {
      AppToast.showSuccess(
        context,
        tr('Повну резервну копію скопійовано в буфер!',
            'Full JSON backup copied to clipboard!'),
      );
    }
  }

  Widget _tile(String svg, String title, String sub, VoidCallback onTap,
          {bool accent = false}) =>
      Expanded(
        child: DfPressable(
          onTap: onTap,
          child: DfCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StudyOsSvgIcons.icon(svg,
                    size: 24,
                    color: accent ? AppTheme.primaryAccent : AppTheme.text),
                const SizedBox(height: 14),
                Text(title,
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.text)),
                const SizedBox(height: 3),
                Text(sub,
                    style: TextStyle(
                        fontSize: 14, height: 1.35, color: AppTheme.text2)),
              ],
            ),
          ),
        ),
      );

  Widget _action(String svg, String title, String? sub, VoidCallback? onTap,
      {bool danger = false}) {
    final c = danger ? AppTheme.danger : AppTheme.text;
    return DfRow(
      onTap: onTap,
      leading: StudyOsSvgIcons.icon(svg,
          size: 21, color: danger ? AppTheme.danger : AppTheme.text2),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w500, color: c)),
          if (sub != null)
            Text(sub, style: TextStyle(fontSize: 14, color: AppTheme.text2)),
        ],
      ),
    );
  }

  bool _busy = false;

  /// One job at a time: a second tap while it runs does nothing.
  Future<void> _once(Future<void> Function() job) async {
    if (_busy) return;
    _busy = true;
    try {
      await job();
    } finally {
      _busy = false;
    }
  }

  /// The automatic weekly backups on this device (AutoBackupService), each
  /// with a Restore button.
  Future<void> _showAutoBackups() async {
    final backups = await AutoBackupService().list();
    if (!mounted) return;
    final pick = await showAppDialog<AutoBackup>(
      context: context,
      builder: (ctx) => DfDialog(
        title: tr('Автоматичні копії', 'Automatic backups'),
        actions: [
          DfButton(
            label: tr('Закрити', 'Close'),
            kind: DfButtonKind.secondary,
            onTap: () => Navigator.pop(ctx),
          ),
        ],
        children: [
          DfText(
            tr(
              'Раз на тиждень додаток сам зберігає копію даних на цьому пристрої. Лишаються ${AutoBackupService.keep} останні.',
              'Once a week the app saves a copy of your data on this device. The last ${AutoBackupService.keep} are kept.',
            ),
          ),
          if (backups.isEmpty)
            DfText(tr('Копій ще немає.', 'No backups yet.'))
          else
            DfGroup(
              color: AppTheme.surface,
              children: [
                for (final b in backups)
                  DfRow(
                    onTap: () => Navigator.pop(ctx, b),
                    body: DfRowText(
                      title: _backupLabel(b.madeAt),
                      titleSize: 15,
                      titleWeight: FontWeight.w500,
                    ),
                    trailing: DfLink(
                      tr('Відновити', 'Restore'),
                      onTap: () => Navigator.pop(ctx, b),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
    if (pick == null || !mounted) return;
    final sure = await AppConfirmDialog.show(
      context,
      title: tr('Замінити всі дані копією?', 'Replace all data with the backup?'),
      message: tr(
          'Поточні звички, план, задачі й налаштування на цьому пристрої буде замінено копією від ${_backupLabel(pick.madeAt)}.',
          'Current habits, plan, tasks and settings on this device will be replaced with the backup of ${_backupLabel(pick.madeAt)}.'),
      confirmLabel: tr('Відновити', 'Restore'),
    );
    if (!sure || !mounted) return;
    widget.beforeReplace();
    final ok = await AutoBackupService().restore(pick);
    if (ok) await widget.afterReplace();
    if (!mounted) return;
    ok
        ? AppToast.showSuccess(context, tr('Усі дані відновлено.', 'All data restored.'))
        : AppToast.showError(context,
            tr('Не вдалося відновити цю копію.', 'Could not restore this backup.'));
  }

  /// "2026-12-08 13:05" in local time.
  static String _backupLabel(DateTime utc) {
    final t = utc.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  /// Saves the full backup as a .json file where the user chooses.
  Future<void> _saveBackupFile() async {
    try {
      final json = await AppDataService().exportFullBackupJson();
      final d = DateTime.now();
      final uri = await FilePicker.saveFile(
        fileName:
            'fiveam-backup-${d.year}-${pad2(d.month)}-${pad2(d.day)}_${pad2(d.hour)}${pad2(d.minute)}.json',
        bytes: Uint8List.fromList(utf8.encode(json)),
        mimeType: 'application/json',
        dialogTitle: tr('Зберегти резервну копію', 'Save backup'),
      );
      if (uri == null || !mounted) return;
      AppToast.showSuccess(
          context, tr('Резервну копію збережено', 'Backup saved'));
    } catch (e) {
      ErrorLog.note('BACKUP SAVE', e);
      if (mounted) {
        AppToast.showError(
            context, tr('Не вдалося зберегти файл', 'Could not save the file'));
      }
    }
  }

  void _showRestoreBackupDialog() {
    final controller = TextEditingController();
    // A second tap while the restore runs must not start another one.
    var restoring = false;

    showAppDialog(
      barrierColor: AppTheme.scrim,
      animationStyle: AppTheme.dialogAnimation,
      context: context,
      builder: (ctx) => DfDialog(
        title: tr('Відновлення даних', 'Restore Data'),
        actions: [
          DfButton(
            label: AppStrings.cancel,
            kind: DfButtonKind.secondary,
            onTap: () => Navigator.pop(ctx),
          ),
          DfButton(
            label: tr('Відновити', 'Restore'),
            onTap: () async {
              final text = controller.text.trim();
              if (text.isEmpty || restoring) return;
              // Set before the question: a second tap must not open a
              // second dialog and run the restore twice.
              restoring = true;
              // The current data is replaced: ask first.
              final sure = await AppConfirmDialog.show(
                ctx,
                title: tr('Замінити всі дані копією?',
                    'Replace all data with the backup?'),
                message: tr(
                    'Поточні звички, план, задачі й налаштування на цьому пристрої буде замінено даними з копії. Якщо ви увійшли в акаунт, новіші записи з хмари повернуться після синхронізації.',
                    'Current habits, plan, tasks and settings on this device will be replaced with the backup. If you are signed in, newer records come back from the cloud after a sync.'),
                confirmLabel: tr('Відновити', 'Restore'),
              );
              if (!sure || !ctx.mounted) {
                restoring = false;
                return;
              }
              widget.beforeReplace();
              final bool ok;
              try {
                ok = await AppDataService().restoreFullBackupJson(text);
              } finally {
                restoring = false;
              }
              if (ok) {
                // Fields must show the restored values, or the next save
                // writes the old ones back over them.
                await widget.afterReplace();
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  AppToast.showSuccess(
                    context,
                    tr('Усі дані відновлено.', 'All data restored.'),
                  );
                }
              } else {
                if (mounted) {
                  AppToast.showError(
                    context,
                    tr('Помилка формату JSON бекапу!',
                        'Invalid JSON backup format!'),
                  );
                }
              }
            },
          ),
        ],
        children: [
          DfText(
            tr(
              'Виберіть файл копії або вставте її текст.',
              'Choose a backup file or paste its text.',
            ),
          ),
          DfField(
            controller: controller,
            hint: tr('Текст копії', 'Backup text'),
            minLines: 3,
            maxLines: 6,
            paste: true,
          ),
          DfButton(
            expand: true,
            kind: DfButtonKind.secondary,
            svg: StudyOsSvgIcons.downloadTraySvg,
            label: tr('Вибрати файл копії', 'Choose backup file'),
            onTap: () async {
              // A backup file saved with "Save backup file".
              try {
                final f = await FilePicker.pickFile(
                  type: FileType.custom,
                  allowedExtensions: const ['json', 'txt'],
                );
                if (f == null) return;
                // A broken file is refused (a damaged text would be
                // restored as damaged data).
                // Check byte size before reading into memory (UTF-8 Cyrillic can be 2 bytes/char).
                final int? fileLen = await f.length();
                final maxBytes = AppDataService.maxBackupChars * 2;
                if (fileLen != null && fileLen > maxBytes) {
                  if (mounted) {
                    AppToast.showError(
                      context,
                      tr(
                        'Файл завеликий для резервної копії',
                        'The file is too large for a backup',
                      ),
                    );
                  }
                  return;
                }
                final bytes = await f.readAsBytes();
                if (bytes.length > maxBytes) {
                  if (mounted) {
                    AppToast.showError(
                      context,
                      tr(
                        'Файл завеликий для резервної копії',
                        'The file is too large for a backup',
                      ),
                    );
                  }
                  return;
                }
                final text = utf8.decode(bytes);
                if (text.length > AppDataService.maxBackupChars) {
                  if (mounted) {
                    AppToast.showError(
                      context,
                      tr(
                        'Файл завеликий для резервної копії',
                        'The file is too large for a backup',
                      ),
                    );
                  }
                  return;
                }
                // The dialog may be closed while the picker was open.
                if (!ctx.mounted) return;
                controller.text = text;
              } catch (e) {
                if (mounted) {
                  AppToast.showError(
                    context,
                    tr('Не вдалося відкрити файл', 'Could not open the file'),
                  );
                }
              }
            },
          ),
        ],
      ),
    ).whenComplete(() => disposeAfterClose([controller]));
  }

  Future<void> _confirmFactoryResetAllData() async {
    final confirmed = await showAppDialog<bool>(
      barrierColor: AppTheme.scrim,
      animationStyle: AppTheme.dialogAnimation,
      context: context,
      builder: (ctx) => DfDialog(
        title: tr('Повне обнулення додатку?', 'Full Application Reset?'),
        actions: [
          DfButton(
            label: AppStrings.cancel,
            kind: DfButtonKind.secondary,
            onTap: () => Navigator.pop(ctx, false),
          ),
          DfButton(
            label: tr('Обнулити все', 'Reset all'),
            kind: DfButtonKind.danger,
            onTap: () => Navigator.pop(ctx, true),
          ),
        ],
        children: [
          DfText(
            CloudAuthService().isSignedIn
                ? tr(
                    'Це повністю видалить усі налаштування, цілі, групи, розклад, задачі, звички, збережені токени й автоматичні копії. Хмарний акаунт і всі його дані теж буде видалено. У Google Календарі зникнуть пункти плану з сьогодні й далі; минулі залишаться. Цю дію не можна скасувати.',
                    'This will completely clear all settings, goals, groups, schedules, tasks, habits, tokens, and automatic backups. The cloud account and all its data will be deleted too. In Google Calendar, plan items from today on are removed; past ones stay. This cannot be undone.',
                  )
                : tr(
                    'Це повністю видалить усі налаштування, цілі, групи, розклад, задачі, звички, збережені токени й автоматичні копії. У Google Календарі зникнуть пункти плану з сьогодні й далі; минулі залишаться. Додаток повернеться до стану нового встановлення.',
                    'This will completely clear all custom settings, goals, groups, schedules, tasks, habits, tokens, and automatic backups. In Google Calendar, plan items from today on are removed; past ones stay. The app returns to a new install state.',
                  ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      AppToast.show(context, tr('Обнуляємо…', 'Resetting…'));
      // Cloud first: otherwise sync brings the old data back after the
      // local reset. If the cloud delete fails, nothing is reset.
      final auth = CloudAuthService();
      if (auth.isSignedIn) {
        final error = await auth.deleteAccount();
        if (error != null) {
          if (mounted) AppToast.showError(context, error);
          return;
        }
      }
      widget.beforeReplace();
      // The reset also stops a running focus session.
      final done = await AppDataService().resetAllDataToPristine();
      // Fields, zoom links, custom lessons and group lists are cleared too.
      await widget.afterReplace();
      if (!mounted) return;
      if (done) {
        AppToast.showSuccess(
          context,
          tr('Додаток повністю обнулено!', 'Application completely reset!'),
        );
      } else {
        // Usually the system key store refused: sign-in tokens or API keys
        // may still be on this device.
        AppToast.showError(
          context,
          tr('Скидання не завершено: ключі, токени або копії могли лишитися на пристрої. Спробуйте ще раз.',
              'The reset did not finish: keys, tokens or backups may still be on the device. Try again.'),
        );
      }
    }
  }

  Future<void> _importPackFromSettings(
      BuildContext ctx, String packId, String packTitle) async {
    Navigator.pop(ctx);
    // As Personalization → habit sets: a habit of the same title that is
    // active stays; an archived one comes back (the upsert unarchives it).
    final store = HabitsStorageService();
    final pack = HabitsStorageService.getPresetPack(packId);
    final active =
        store.activeHabits.map((h) => h.title.trim().toLowerCase()).toSet();
    try {
      for (final p in pack) {
        if (active.contains(p.title.trim().toLowerCase())) continue;
        await store.upsertHabitWithDeduplication(p);
      }
    } catch (e, st) {
      ErrorLog.note('HABIT PACK', e, st);
      if (mounted) {
        AppToast.showError(
            context,
            tr('Не всі звички додано. Спробуйте ще раз.',
                'Not all habits were added. Try again.'));
      }
      return;
    }
    if (mounted) {
      AppToast.showSuccess(
        context,
        tr('Шаблон «$packTitle» імпортовано!',
            'Template "$packTitle" imported!'),
      );
    }
  }

  void _showImportPresetsModal() {
    final presets = [
      (
        'kpi_student',
        tr('Навчання та Фокус', 'Study & Academic Focus'),
        tr('Лабораторні та практика, Deep Work конспект, підготовка до дедлайнів',
            'Labs & practice, Deep Work notes, exam/deadline prep'),
      ),
      (
        'health_sport',
        tr('Здоров\'я та Спорт', 'Health & Fitness'),
        tr('Ранкова розминка, водний баланс 2L, силове тренування, 10 000 кроків',
            'Morning mobility, 2L hydration, strength workout, 10k steps'),
      ),
      (
        'developer_it',
        tr('Програмування та IT', 'Developer & IT'),
        tr('Алгоритми / LeetCode, щоденний Git-коміт, технічна документація',
            'Algorithms / LeetCode, daily Git commit, technical docs'),
      ),
      (
        'morning_energy',
        tr('Ранковий ритуал та Енергія', 'Morning Routine & Energy'),
        tr('Підйом без соцмереж, склянка води, контрастний душ, план дня',
            'Phone-free wakeup, glass of water, cold shower, daily plan'),
      ),
      (
        'evening_sleep',
        tr('Вечірнє відновлення та Сон', 'Evening Wind-down & Sleep'),
        tr('Цифровий детокс за 1 год до сну, підготовка речей, 8 годин сну',
            'Digital detox 1h before bed, next-day prep, 8h sleep'),
      ),
      (
        'mindfulness_discipline',
        tr('Ментальний баланс та Дисципліна', 'Mindfulness & Discipline'),
        tr('Дихальна практика, фокусування без відволікань, підсумок дня',
            'Breathing exercise, distraction-free focus, daily reflection'),
      ),
      (
        'languages_growth',
        tr('Англійська та Саморозвиток', 'Languages & Self-Growth'),
        tr('Англійська 20 хв, повторення лексики, читання нон-фікшн',
            '20m English practice, vocabulary review, non-fiction reading'),
      ),
    ];

    showDfSheet<void>(
      context,
      builder: (ctx) => DfSheetBody(
        title: tr('Шаблони звичок', 'Habit templates'),
        showClose: true,
        children: [
          DfGroup(
            color: AppTheme.surface,
            children: [
              for (final p in presets)
                DfRow(
                  onTap: () =>
                      _once(() => _importPackFromSettings(ctx, p.$1, p.$2)),
                  body: DfRowText(title: p.$2, subtitle: p.$3, titleSize: 15),
                  trailing: StudyOsSvgIcons.icon(
                    StudyOsSvgIcons.plusSvg,
                    size: 20,
                    color: AppTheme.primaryAccent,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

extension on Widget {
  /// Tiles of one row are equally tall.
  Widget get equalHeight => IntrinsicHeight(child: this);
}
