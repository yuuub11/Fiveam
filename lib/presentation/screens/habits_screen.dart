import 'dart:async';
import '../../data/services/ui_prefs_service.dart';
import 'habit_detail_screen.dart';
import '../widgets/df_ui.dart';
import '../widgets/category_picker.dart';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/localization/app_strings.dart';
import '../../data/services/habits_storage_service.dart';
import '../../data/services/google_calendar_service.dart';
import '../../data/services/settings_service.dart';
import '../../core/utils/logical_date_helper.dart';
import '../widgets/app_toast.dart';
import '../widgets/study_os_svg_icons.dart';
import '../widgets/app_confirm_dialog.dart';
import '../../core/utils/color_hex.dart';
import '../../core/localization/date_names.dart';
import '../../core/utils/time_format.dart';
import '../widgets/habit_look.dart';
import 'settings/archived_habits_window.dart' show confirmClearAllHabits;

class HabitsScreen extends StatefulWidget {
  final VoidCallback? onOpenVoice;
  final VoidCallback? onOpenSettings;

  const HabitsScreen({
    super.key,
    this.onOpenVoice,
    this.onOpenSettings,
  });

  @override
  State<HabitsScreen> createState() => _HabitsScreenState();
}

class _HabitsScreenState extends State<HabitsScreen>
    with SingleTickerProviderStateMixin, DfShownOnly<HabitsScreen>
    implements DfCreatesItems {
  /// Habits swiped to done; they leave the list before storage catches up.
  final Set<String> _swipedIds = {};

  int _activeTabIndex = 0; // 0: Тиждень (Week), 1: Загалом (Overall)

  late List<StoredHabit> _habitsData;

  final Set<String> _completingHabitIds = {};
  bool _isReorderMode = false;
  bool _showCompletedHabits = true;

  late final AnimationController _switchController;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    UiPrefsService().addListener(_onStorageChanged);
    _switchController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 210),
      value: 1.0,
    );
    final curved =
        _switchController.drive(CurveTween(curve: Curves.easeOutCubic));
    _fadeAnimation = Tween<double>(begin: 0.82, end: 1.0).animate(curved);
    _slideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.015), end: Offset.zero)
            .animate(curved);

    _initHabitsData();
    _loadPersistedHabits();
    HabitsStorageService().addListener(_onStorageChanged);
    SettingsService().addListener(_onStorageChanged);
  }

  void _triggerSwitchAnimation() {
    if (mounted) {
      _switchController.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    UiPrefsService().removeListener(_onStorageChanged);
    HabitsStorageService().removeListener(_onStorageChanged);
    SettingsService().removeListener(_onStorageChanged);
    _switchController.dispose();
    super.dispose();
  }

  static List<StoredHabit> _deduplicateDisplayHabits(
      List<StoredHabit> items) {
    final seen = <String>{};
    final out = <StoredHabit>[];
    for (final item in items) {
      if (seen.add(item.id)) {
        out.add(item);
      }
    }
    return out;
  }

  // Hidden tab: the cards are made again when the tab is shown.
  void _onStorageChanged() => whenShown(_reloadHabits);

  void _reloadHabits() {
    if (!mounted) return;
    final active = HabitsStorageService().startedHabits;
    setState(() {
      _habitsData = _deduplicateDisplayHabits(
        List.of(active),
      );
      final ids = _habitsData.map((h) => h.id).toSet();
      _gridCache.removeWhere((id, _) => !ids.contains(id));
    });
  }

  Future<void> _loadPersistedHabits() async {
    await HabitsStorageService().init();
    final stored = HabitsStorageService().startedHabits;
    if (stored.isNotEmpty) {
      if (mounted) {
        setState(() {
          _habitsData = _deduplicateDisplayHabits(
            List.of(stored),
          );
        });
      }
    } else {
      if (mounted) {
        setState(() {
          _habitsData = [];
        });
      }
    }
  }

  Future<void> _savePersistedHabits() async {
    try {
      _habitsData = _deduplicateDisplayHabits(_habitsData);
      final archived = await HabitsStorageService().getArchivedHabits();
      // The screen holds the stored habits themselves: every field (active
      // days, dates, the change stamp) is saved as it is.
      final active = List<StoredHabit>.of(_habitsData);
      final activeIds = active.map((h) => h.id).toSet();
      final filteredArchived =
          archived.where((a) => !activeIds.contains(a.id)).toList();
      // Habits that start on a later day are not on this screen yet; they
      // must stay (the save replaces the whole list).
      final startedIds =
          HabitsStorageService().startedHabits.map((h) => h.id).toSet();
      final notStarted = HabitsStorageService()
          .activeHabits
          .where((h) => !startedIds.contains(h.id) && !activeIds.contains(h.id))
          .toList();
      await HabitsStorageService()
          .saveAllHabits([...active, ...notStarted, ...filteredArchived]);
    } catch (e) {
      debugPrint('[HABITS SAVE ERROR] $e');
    }
  }

  Future<void> _archiveHabit(StoredHabit habit) async {
    await HabitsStorageService().archiveHabit(habit.id, true);
    if (mounted) {
      setState(() {
        _habitsData.removeWhere((x) => x.id == habit.id);
      });
      AppToast.show(
        context,
        tr('Звичку «${habit.title}» перенесено в архів',
            'Habit "${habit.title}" archived'),
        action: SnackBarAction(
          label: AppStrings.cancel,
          textColor: AppTheme.success,
          onPressed: () async {
            await HabitsStorageService().archiveHabit(habit.id, false);
            if (mounted && !_habitsData.any((x) => x.id == habit.id)) {
              setState(() {
                _habitsData.insert(0, habit.copyWith(isArchived: false));
                _habitsData = _deduplicateDisplayHabits(_habitsData);
              });
            }
          },
        ),
      );
    }
  }

  void _initHabitsData() {
    // User requested: Clean slate from zero (no demo habits)
    _habitsData = [];
  }

  Future<void> _toggleHabitById(String id) async {
    // The store notifies after saving and _onStorageChanged rebuilds the
    // list, so no second setState here (it doubled the rebuild per tap).
    await HabitsStorageService().toggleHabitCompletion(id);
  }

  Future<void> _toggleHabitWithAnimation(String id) async {
    final i = _habitsData.indexWhere((h) => h.id == id);
    if (i == -1) return; // removed by a sync reload meanwhile
    // A second tap during the 260 ms animation must not toggle again.
    if (_completingHabitIds.contains(id)) return;
    final habit = _habitsData[i];
    if (!habit.isCompletedToday) {
      setState(() => _completingHabitIds.add(id));
      await Future.delayed(const Duration(milliseconds: 260));
      // Toggle even if the screen closed meanwhile: the tap must not be lost.
      if (mounted) {
        setState(() {
          _completingHabitIds.remove(id);
        });
      } else {
        _completingHabitIds.remove(id);
      }
      await _toggleHabitById(id);
    } else {
      // Un-tick: the same guard while the save runs, so a fast second tap
      // does not tick it again.
      _completingHabitIds.add(id);
      try {
        await _toggleHabitById(id);
      } finally {
        _completingHabitIds.remove(id);
      }
    }
  }

  Future<void> _toggleWeekDay(int habitIndex, int dayIndex) async {
    if (habitIndex < 0 || habitIndex >= _habitsData.length) return;
    final h = _habitsData[habitIndex];
    await HabitsStorageService()
        .toggleHabitCompletionForWeekdayIndex(h.id, dayIndex);
    final active = HabitsStorageService().startedHabits;
    if (mounted) {
      setState(() {
        _habitsData = _deduplicateDisplayHabits(
          List.of(active),
        );
      });
    }
  }

  Future<void> _openEditHabit(StoredHabit habit) async {
    final updated = await Navigator.push<StoredHabit>(
      context,
      MaterialPageRoute(
        builder: (_) => UpdateHabitScreen(habit: habit),
      ),
    );
    if (updated != null && mounted) {
      final merged = _mergeEdit(habit, updated);
      setState(() {
        final idx = _habitsData.indexWhere((x) => x.id == merged.id);
        if (idx != -1) {
          _habitsData[idx] = merged;
        }
      });
      await _savePersistedHabits();
    }
  }

  /// The fields the user changed ([before] -> [after]) on top of the
  /// stored habit as it is now: a sync that changed other fields while the
  /// form was open is not overwritten by the form's old copy.
  static StoredHabit _mergeEdit(StoredHabit before, StoredHabit after) {
    final latest = HabitsStorageService()
        .allHabits
        .where((h) => h.id == after.id)
        .firstOrNull;
    if (latest == null) return after;
    final b = before.toMap();
    final a = after.toMap();
    final m = latest.toMap();
    for (final k in a.keys) {
      if (k == 'updatedAt') continue;
      if ('${a[k]}' != '${b[k]}') m[k] = a[k];
    }
    return StoredHabit.fromMap(m);
  }

  /// Called by the shell "+" button.
  @override
  void openCreate() => _createNewHabit();

  Future<void> _createNewHabit() async {
    final newHabit = StoredHabit(
      id: 'h_${DateTime.now().millisecondsSinceEpoch}',
      title: '',
      description: '',
      category: '', // no category until the user picks one
      frequencyLabel: tr('5 р / тижд', '5x / wk'),
      streakDays: 0,
      // Colours on: a colour no other habit has yet.
      colorHex: colorToHex(UiPrefsService().itemColors
          ? UiPrefsService.pickFreeColor(
              AppTheme.habitPalette, _habitsData.map((x) => x.accentColor))
          : AppTheme.primaryAccent),
      iconCodePoint: Icons.circle_outlined.codePoint,
      completedWeekDays: const [],
      isCompletedToday: false,
      repeatEnabled: true,
      repeatType: 'Weekly',
      frequency: 5,
      reminderEnabled: false,
      routine: '',
    );

    final result = await Navigator.push<StoredHabit>(
      context,
      MaterialPageRoute(
        builder: (_) => UpdateHabitScreen(habit: newHabit, isNew: true),
      ),
    );

    if (result != null && result.title.trim().isNotEmpty) {
      final stored = result;
      await HabitsStorageService().upsertHabitWithDeduplication(stored);
      if (mounted) {
        AppToast.showSuccess(
          context,
          tr('Звичку «${result.title}» збережено!',
              'Habit "${result.title}" saved!'),
        );
      }
    }
  }

  Future<void> _importPresetPack(String packId) async {
    final presets = HabitsStorageService.getPresetPack(packId);
    if (presets.isEmpty) return;
    final svc = HabitsStorageService();
    var added = 0;
    for (final p in presets) {
      final before = svc.findDuplicate(p.title);
      if (before != null && !before.isArchived) continue;
      await svc.upsertHabitWithDeduplication(p);
      added++;
    }
    if (!mounted) return;
    AppToast.showSuccess(
      context,
      added == 0
          ? tr('Ці звички вже є у списку',
              'These habits are already on the list')
          : tr('Додано звичок: $added', 'Habits added: $added'),
    );
  }

  Future<void> _importFromJson(String rawJson) async {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is List) {
        // Parse everything first: a bad item fails the import before
        // anything changes.
        final parsed = [
          for (final item in decoded)
            if (item is Map) StoredHabit.fromMap(Map<String, dynamic>.from(item)),
        ];
        // Saved as stored habits, so days, targets and start dates are kept,
        // and duplicates are checked against archived habits too.
        final svc = HabitsStorageService();
        int added = 0;
        for (final stored in parsed) {
          final before = svc.findDuplicate(stored.title);
          if (before != null && !before.isArchived) continue;
          await svc.upsertHabitWithDeduplication(stored);
          added++;
        }
        if (mounted) {
          AppToast.showSuccess(
            context,
            tr(
                'Імпортовано $added ${ukPlural(added, 'звичку', 'звички', 'звичок')}',
                'Imported $added ${enPlural(added, 'habit', 'habits')}'),
          );
        }
      } else {
        throw Exception(tr('JSON має бути масивом об\'єктів',
            'JSON must be an array of objects'));
      }
    } catch (e) {
      if (mounted) {
        debugPrint('[HABITS IMPORT] $e');
        AppToast.showError(
            context,
            tr('Файл не прочитано: це не список звичок у JSON',
                'The file was not read: it is not a JSON habit list'));
      }
    }
  }

  void _showArchivedHabitsModal() {
    showAppSheet(
      barrierColor: AppTheme.scrim,
      sheetAnimationStyle: AppTheme.sheetAnimation,
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.elev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            // Synchronous list: a new Future on every rebuild showed an
            // empty list for one frame after each restore or delete.
            return ListenableBuilder(
              listenable: HabitsStorageService(),
              builder: (fCtx, _) {
                final archived = HabitsStorageService().archivedHabits;
                return Container(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
                  ),
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppTheme.surface2,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              StudyOsSvgIcons.icon(
                                StudyOsSvgIcons.archiveBoxSvg,
                                color: AppTheme.primaryAccent,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                tr('Архів звичок', 'Habits Archive'),
                                style: TextStyle(
                                  color: AppTheme.text,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: StudyOsSvgIcons.icon(
                              StudyOsSvgIcons.closeSvg,
                              color: AppTheme.text2,
                              size: 18,
                            ),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tr(
                          'Приховані звички зберігаються тут. Ви можете їх відновити або назавжди очистити.',
                          'Hidden habits are stored here. You can restore or permanently clear them.',
                        ),
                        style: TextStyle(color: AppTheme.text2, fontSize: 12),
                      ),
                      const SizedBox(height: 14),
                      if (archived.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: Text(
                              tr('Архів порожній', 'Archive is empty'),
                              style: TextStyle(
                                  color: AppTheme.text3, fontSize: 13),
                            ),
                          ),
                        )
                      else
                        Flexible(
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: archived.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final h = archived[idx];
                              return Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppTheme.surface,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: AppTheme.surface2),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            h.title,
                                            style: TextStyle(
                                              color: AppTheme.text,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            '${h.category} • ${AppStrings.streakLabel}: ${h.streakDays}',
                                            style: TextStyle(
                                              color: AppTheme.text2,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      icon: StudyOsSvgIcons.icon(
                                        StudyOsSvgIcons.unarchiveSvg,
                                        color: AppTheme.success,
                                        size: 18,
                                      ),
                                      tooltip: tr('Відновити', 'Restore'),
                                      onPressed: () async {
                                        await HabitsStorageService()
                                            .archiveHabit(h.id, false);
                                        if (modalCtx.mounted) setModalState(() {});
                                        if (mounted) unawaited(_loadPersistedHabits());
                                      },
                                    ),
                                    IconButton(
                                      icon: StudyOsSvgIcons.icon(
                                        StudyOsSvgIcons.trashSvg,
                                        color: AppTheme.danger,
                                        size: 18,
                                      ),
                                      tooltip: tr('Видалити назавжди',
                                          'Delete permanently'),
                                      onPressed: () async {
                                        final confirmed =
                                            await AppConfirmDialog.show(
                                          ctx,
                                          title: tr('Ви точно хочете видалити?',
                                              'Are you sure you want to delete?'),
                                          message: h.title,
                                        );
                                        if (confirmed != true) return;
                                        await HabitsStorageService()
                                            .deleteHabitPermanently(h.id);
                                        if (modalCtx.mounted) setModalState(() {});
                                        if (mounted) unawaited(_loadPersistedHabits());
                                      },
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.danger,
                            side:
                                BorderSide(color: AppTheme.danger, width: 1.2),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () {
                            Navigator.pop(ctx);
                            // The shared dialog: deletes for real (cloud
                            // markers, reminders off), not only here.
                            confirmClearAllHabits(context);
                          },
                          icon: StudyOsSvgIcons.icon(
                            StudyOsSvgIcons.trashSvg,
                            color: AppTheme.danger,
                            size: 16,
                          ),
                          label: Text(
                            tr('Очистити всі звички (почати з чистого аркуша)',
                                'Clear all habits (start from scratch)'),
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _showImportHabitsDialog() {
    // Made once per sheet, not in the builder: the builder runs again (for
    // example when the keyboard opens) and a new controller would drop the
    // typed text.
    final jsonTextController = TextEditingController();
    int importTab = 0;
    showAppSheet(
      barrierColor: AppTheme.scrim,
      sheetAnimationStyle: AppTheme.sheetAnimation,
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.elev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.viewInsetsOf(ctx).bottom + 20,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppTheme.line,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        tr('Імпорт звичок', 'Import Habits'),
                        style: TextStyle(
                            color: AppTheme.text,
                            fontSize: 18,
                            fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(AppTheme.ctlInset),
                        decoration: BoxDecoration(
                          color: AppTheme.field,
                          borderRadius: BorderRadius.circular(AppTheme.rCtl),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: () => setModalState(() => importTab = 0),
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  decoration: BoxDecoration(
                                    color: importTab == 0
                                        ? AppTheme.surface3
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(AppTheme.rCtlInner),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    tr('Готові шаблони', 'Preset Templates'),
                                    style: TextStyle(
                                      color: importTab == 0
                                          ? AppTheme.text
                                          : AppTheme.text2,
                                      fontSize: 12,
                                      fontWeight: importTab == 0
                                          ? FontWeight.w600
                                          : FontWeight.normal,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: GestureDetector(
                                onTap: () => setModalState(() => importTab = 1),
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  decoration: BoxDecoration(
                                    color: importTab == 1
                                        ? AppTheme.surface3
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(AppTheme.rCtlInner),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    tr('Власний JSON', 'Custom JSON'),
                                    style: TextStyle(
                                      color: importTab == 1
                                          ? AppTheme.text
                                          : AppTheme.text2,
                                      fontSize: 12,
                                      fontWeight: importTab == 1
                                          ? FontWeight.w600
                                          : FontWeight.normal,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (importTab == 0) ...[
                        for (final pack
                            in HabitsStorageService.presetPacks) ...[
                          _buildPresetItem(
                            title: pack.title,
                            subtitle: pack.summary,
                            onImport: () async {
                              Navigator.pop(ctx);
                              await _importPresetPack(pack.id);
                            },
                          ),
                          const SizedBox(height: 10),
                        ],
                      ] else ...[
                        Text(
                          tr('Вставте JSON-масив звичок або резервну копію:',
                              'Paste JSON array of habits or backup:'),
                          style: TextStyle(
                              color: AppTheme.text2, fontSize: 12),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: jsonTextController,
                          style: TextStyle(
                              color: AppTheme.text,
                              fontSize: 12,
                              fontFamily: AppTheme.monoFontFamily),
                          maxLines: 5,
                          decoration: InputDecoration(
                            hintText:
                                '[{"title": "Read book", "category": "Self-care", ...}]',
                            hintStyle: TextStyle(
                                color: AppTheme.text3, fontSize: 12),
                            filled: true,
                            fillColor: AppTheme.field,
                            border: OutlineInputBorder(
                                borderRadius:
                                    BorderRadius.circular(AppTheme.rCtl)),
                          ),
                        ),
                        const SizedBox(height: 14),
                        DfButton(
                          expand: true,
                          kind: DfButtonKind.primary,
                          label: tr('Імпортувати дані', 'Import Data'),
                          onTap: () async {
                            final raw = jsonTextController.text.trim();
                            if (raw.isEmpty) return;
                            Navigator.pop(ctx);
                            await _importFromJson(raw);
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(() => disposeAfterClose([jsonTextController]));
  }

  Widget _buildPresetItem({
    required String title,
    required String subtitle,
    required VoidCallback onImport,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        color: AppTheme.text,
                        fontWeight: FontWeight.w600,
                        fontSize: 14)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style:
                        TextStyle(color: AppTheme.text2, fontSize: 12)),
              ],
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.surface3,
              foregroundColor: AppTheme.primaryAccent,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: onImport,
            child: Text(AppStrings.add,
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    trackShown();
    final completedCount = _habitsData.where((h) => h.isCompletedToday).length;
    final totalCount = _habitsData.length;
    final percentInt =
        totalCount > 0 ? ((completedCount / totalCount) * 100).round() : 0;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      floatingActionButton: null,
      body: DfPage(
        children: [
          _buildHeader(completedCount, totalCount, percentInt),
          _buildSegmentedSwitcher(),
          FadeTransition(
            opacity: _fadeAnimation,
            child: SlideTransition(
              position: _slideAnimation,
              child: _activeTabIndex == 0
                  ? _buildTodayView()
                  : _activeTabIndex == 1
                      ? _buildWeeklyMatrixView()
                      : DfReplayRebuild(child: _buildOverallView()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(int completedCount, int totalCount, int percentInt) {
    final desk = dfIsDesktop(context);
    return DfHeader(
      title: AppStrings.habitsTitle,
      titleTrailing: totalCount == 0
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                tr('$completedCount з $totalCount',
                    '$completedCount of $totalCount'),
                style: TextStyle(
                  fontSize: 14,
                  color: AppTheme.text2,
                  fontFeatures: AppTheme.tabular,
                ),
              ),
            ),
      actions: [
        if (totalCount > 0) ...[
          DfRing(
              size: 42,
              value: completedCount / totalCount,
              label: '$percentInt%'),
          const SizedBox(width: 4),
        ],
        // On a phone the ready sets are in Settings → Backup.
        if (desk)
          DfIconButton(
          svg: StudyOsSvgIcons.downloadTraySvg,
          tooltip: tr('Імпорт шаблонів', 'Import templates'),
          onTap: _showImportHabitsDialog,
        ),
        DfIconButton(
          svg: StudyOsSvgIcons.archiveBoxSvg,
          tooltip: tr('Архів звичок', 'Habits archive'),
          onTap: _showArchivedHabitsModal,
        ),
        if (desk) ...[
          if (widget.onOpenVoice != null)
            DfIconButton(
              svg: StudyOsSvgIcons.micSvg,
              tooltip: tr('Швидке додавання', 'Quick add'),
              onTap: widget.onOpenVoice,
            ),
          const SizedBox(width: 6),
          DfButton(
            label: tr('Додати', 'Add'),
            svg: StudyOsSvgIcons.plusSvg,
            small: true,
            onTap: _createNewHabit,
          ),
        ] else if (widget.onOpenSettings != null)
          DfIconButton(
            svg: StudyOsSvgIcons.settingsGearSvg,
            tooltip: tr('Налаштування', 'Settings'),
            onTap: widget.onOpenSettings,
          ),
      ],
    );
  }

  Widget _buildSegmentedSwitcher() {
    return DfTabs<int>(
      fill: true,
      value: _activeTabIndex,
      onChanged: (idx) {
        if (_activeTabIndex == idx) return;
        setState(() => _activeTabIndex = idx);
        _triggerSwitchAnimation();
      },
      items: [
        DfSeg(0, tr('Сьогодні', 'Today')),
        DfSeg(1, tr('Тиждень', 'Week')),
        DfSeg(2, tr('Загалом', 'Overall')),
      ],
    );
  }

  /// Label row shared by the Today and Week views: count + reorder toggle.
  Widget _buildListLabel(String text, int count, {required bool canReorder}) {
    return DfLabel(
      _isReorderMode ? tr('Порядок звичок', 'Habit order') : text,
      count: count,
      trailing: _isReorderMode
          ? DfLink(
              AppStrings.done,
              svg: StudyOsSvgIcons.checkSvg,
              onTap: () {
                setState(() => _isReorderMode = false);
                _savePersistedHabits();
                _triggerSwitchAnimation();
              },
            )
          : canReorder
              ? DfLink(
                  tr('Порядок', 'Reorder'),
                  onTap: () {
                    setState(() => _isReorderMode = true);
                    _triggerSwitchAnimation();
                  },
                )
              : null,
    );
  }

  // TODAY VIEW: Active habits on top; completed habits collapsed/hidden at the bottom
  Widget _buildTodayView() {
    if (_habitsData.isEmpty) {
      return _buildEmptyHabitsPlaceholder();
    }

    final activeHabits = _habitsData
        .where((h) => !h.isCompletedToday && !_swipedIds.contains(h.id))
        .toList();
    final completedHabits =
        _habitsData.where((h) => h.isCompletedToday).toList();

    // Each habit is its own card (not one joined block).
    Widget group(List<StoredHabit> list, bool completed) => AnimatedSize(
          duration: AppMotion.of(context, AppMotion.slow),
          curve: AppMotion.easeOut,
          alignment: Alignment.topCenter,
          child: DfAnimatedColumn<StoredHabit>(
            items: list,
            idOf: (h) => h.id,
            separate: true,
            wrapInCard: false,
            itemBuilder: (_, h) =>
                completed ? _buildHabitCard(h) : _swipeToDone(h),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildListLabel(tr('Залишилось', 'Remaining'), activeHabits.length,
            canReorder: activeHabits.length > 1),
        const SizedBox(height: 8),
        if (_isReorderMode && activeHabits.isNotEmpty)
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: activeHabits.length,
            buildDefaultDragHandles: false,
            proxyDecorator: (child, _, _) => Material(
              color: Colors.transparent,
              child: child,
            ),
            onReorderItem: (oldIndex, newIndex) {
              setState(() {
                final moved = activeHabits.removeAt(oldIndex);
                activeHabits.insert(newIndex, moved);
                _habitsData = [...activeHabits, ...completedHabits];
              });
              _savePersistedHabits();
            },
            itemBuilder: (context, idx) {
              final h = activeHabits[idx];
              return Padding(
                key: ValueKey('reorder_card_${h.id}'),
                padding: EdgeInsets.only(top: idx > 0 ? 8 : 0),
                child: _buildHabitCard(h,
                    isReorderMode: true, reorderIndex: idx),
              );
            },
          )
        else
          // Always mounted, also when empty: the last habit collapses
          // smoothly instead of the block vanishing.
          group(activeHabits, false),
        AnimatedSize(
          duration: AppMotion.of(context, AppMotion.slow),
          curve: AppMotion.easeOut,
          alignment: Alignment.topCenter,
          child: completedHabits.isEmpty || _isReorderMode
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: DfFold(
                    title: tr('Виконано', 'Done'),
                    count: completedHabits.length,
                    open: _showCompletedHabits,
                    onToggle: () => setState(
                        () => _showCompletedHabits = !_showCompletedHabits),
                    child: group(completedHabits, true),
                  ),
                ),
        ),
      ],
    );
  }

  /// The last drawn year grid of each habit: one tap does not rebuild the
  /// 370 dots of every card.
  final Map<String, (String, Widget)> _gridCache = {};

  Widget _dotGrid(StoredHabit h, HabitsStorageService storage) {
    final ui = UiPrefsService();
    final sig = [
      storage.daysVersionOf(h.id),
      h.repeatType,
      h.frequency,
      _hc(h).toARGB32(),
      ui.gridColor,
      ui.weekStartsSunday,
      AppTheme.primaryAccent.toARGB32(),
      AppTheme.surface3.toARGB32(),
      AppTheme.line.toARGB32(),
      AppTheme.text3.toARGB32(),
      AppStrings.isEn,
      LogicalDateHelper.formatKey(LogicalDateHelper.currentLogicalDate()),
    ].join('|');
    final cached = _gridCache[h.id];
    if (cached != null && cached.$1 == sig) return cached.$2;
    final grid = HabitDotGrid(
      // Days a met plan covers are faint, not done (today too: it is not
      // ticked).
      doneKeys: storage.completedDateKeysView(h.id),
      coveredKeys: storage.coveredDateKeysView(h.id),
      color: _hc(h),
    );
    _gridCache[h.id] = (sig, grid);
    return grid;
  }

  Color _hc(StoredHabit h) => UiPrefsService().itemColors
      ? AppTheme.habitTone(h.accentColor)
      : AppTheme.primaryAccent;

  Widget _swipeToDone(StoredHabit h) {
    if (!UiPrefsService().swipes(CompleteSection.habits)) {
      return _buildHabitCard(h, isReorderMode: false);
    }
    // DfSwipeDone keeps the row invisible while the list collapses it, so
    // the card does not flash back after the swipe.
    return DfSwipeDone(
      itemKey: ValueKey('swipe_${h.id}'),
      enabled: !h.isCompletedToday,
      color: _hc(h),
      onDone: () => _completeBySwipe(h),
      child: _buildHabitCard(h),
    );
  }

  Widget _buildEmptyHabitsPlaceholder() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfEmpty(
          svg: StudyOsSvgIcons.habitsSvg,
          title: tr('Звичок ще не створено', 'No habits created yet'),
          text: tr('Створіть першу звичку або імпортуйте готові шаблони',
              'Create your first habit or import ready templates'),
        ),
        const SizedBox(height: 10),
        DfButton(
          label: tr('Додати звичку', 'Add habit'),
          svg: StudyOsSvgIcons.plusSvg,
          onTap: _createNewHabit,
        ),
        const SizedBox(height: 8),
        DfButton(
          label: tr('Готові набори', 'Ready sets'),
          kind: DfButtonKind.secondary,
          onTap: _showImportHabitsDialog,
        ),
      ],
    );
  }

  Widget _buildHabitCard(StoredHabit h,
      {bool isReorderMode = false,
      int? reorderIndex}) {
    final done = h.isCompletedToday || _completingHabitIds.contains(h.id);
    final ui = UiPrefsService();
    // Personalization → Habits: the card in the habit's colour, or a plain
    // card with a coloured mark.
    final toned = ui.habitTint && ui.itemColors;
    final look = AppTheme.habitCard(h.accentColor);
    final fg = toned ? look.fg : AppTheme.text;
    final fg2 = toned ? look.fg2 : AppTheme.text2;
    final row = DfRow(
      padding: EdgeInsets.fromLTRB(
          isReorderMode ||
                  (UiPrefsService().swipes(CompleteSection.habits) &&
                      !h.isCompletedToday)
              ? 14
              : 6,
          8,
          6,
          8),
      onTap: isReorderMode ? null : () => _openHabitDetail(h),
      leading: isReorderMode
          ? (reorderIndex != null
              ? ReorderableDragStartListener(
                  index: reorderIndex,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: StudyOsSvgIcons.icon(StudyOsSvgIcons.dragHandleSvg,
                          color: AppTheme.text3, size: 18),
                    ),
                  ),
                )
              : null)
          // Swipe mode: an open habit has no box (it is done by swiping);
          // a done habit keeps its tick so it can be undone.
          : UiPrefsService().swipes(CompleteSection.habits) &&
                  !h.isCompletedToday
              ? null
              : DfCheckbox(
                  value: done,
                  round: true,
                  color: toned ? fg : _hc(h),
                  colorBorder: true,
                  onTap: () => _toggleHabitWithAnimation(h.id),
                ),
      body: AnimatedDefaultTextStyle(
        duration: AppMotion.of(context, AppMotion.base),
        style: TextStyle(
          fontFamily: AppTheme.uiFontFamily,
          fontSize: 16,
          height: 1.3,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.15,
          color: done ? fg2 : fg,
          decoration: done ? TextDecoration.lineThrough : TextDecoration.none,
          decorationColor: fg2,
        ),
        child: Text(h.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DfStreak(days: h.streakDays, onCard: fg2),
          if (!isReorderMode)
            DfIconButton(
              svg: StudyOsSvgIcons.moreHorizontalSvg,
              small: true,
              color: fg2,
              tooltip: tr('Опції звички', 'Habit options'),
              onTap: () => _showHabitOptionsSheet(h),
            )
          else
            const SizedBox(width: 8),
        ],
      ),
    );
    return Opacity(
      key: ValueKey(h.id),
      opacity: done && h.isCompletedToday ? 0.6 : 1,
      child: DfCard(
        color: toned ? look.fill : null,
        borderColor: toned ? look.border : null,
        child: row,
      ),
    );
  }

  // WEEKLY MATRIX VIEW matching media_1791967134562_ae5d4c93.png
  Widget _buildWeeklyMatrixView() {
    if (_habitsData.isEmpty) {
      return _buildEmptyHabitsPlaceholder();
    }

    // Same language rule as tr(): English only when 'en' is chosen.
    final dayLabels =
        AppStrings.isEn ? DateNames.enWeekdaysMin : DateNames.ukWeekdays;
    final today = LogicalDateHelper.currentLogicalDate();
    final todayIdx = (today.weekday - 1).clamp(0, 6);
    // Column order from Personalization (week from Monday or Sunday). The
    // data stays Monday-based: column p shows weekday order[p].
    final order = UiPrefsService().weekOrder;

    final monday = LogicalDateHelper.mondayOf(today);
    final weekKeys = [
      for (var d = 0; d < 7; d++)
        LogicalDateHelper.formatKey(LogicalDateHelper.addDays(monday, d)),
    ];
    Widget cells(int habitIdx, StoredHabit h) {
      // Days this week's plan already covers: semi-transparent, a tap
      // still ticks them for real.
      final covered = HabitsStorageService().coveredDateKeysView(h.id);
      return Row(
          children: List.generate(7, (p) {
            final dIdx = order[p];
            final isFuture = dIdx > todayIdx;
            final isDone = h.completedWeekDays.contains(dIdx);
            final isCovered = !isDone && covered.contains(weekKeys[dIdx]);
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                    left: p == 0 ? 0 : 3, right: p == 6 ? 0 : 3),
                child: DfPressable(
                  scale: 0.9,
                  onTap: () {
                    if (isFuture) {
                      AppToast.show(
                        context,
                        tr('Не можна відмічати звички на майбутні дні',
                            'Cannot mark habits for future days'),
                      );
                      return;
                    }
                    _toggleWeekDay(habitIdx, dIdx);
                  },
                  child: _WeekCell(
                    color: isDone
                        ? _hc(h)
                        : isCovered
                            ? _hc(h).withValues(alpha: 0.35)
                            : isFuture
                                ? null
                                : AppTheme.surface2,
                    border: isDone || isCovered
                        ? null
                        : dIdx == todayIdx
                            ? AppTheme.text2
                            : AppTheme.control,
                    dashed: isFuture,
                  ),
                ),
              ),
            );
          }),
        );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_isReorderMode)
          DfCard(
            child: ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _habitsData.length,
              buildDefaultDragHandles: false,
              proxyDecorator: (child, _, _) => Material(
                color: AppTheme.surface2,
                borderRadius: BorderRadius.circular(12),
                child: child,
              ),
              onReorderItem: (oldIndex, newIndex) {
                setState(() {
                  final moved = _habitsData.removeAt(oldIndex);
                  _habitsData.insert(newIndex, moved);
                });
                _savePersistedHabits();
              },
              itemBuilder: (context, idx) =>
                  _buildReorderHabitCard(_habitsData[idx], idx),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: List.generate(7, (p) {
                    final dIdx = order[p];
                    final isToday = dIdx == todayIdx;
                    return Expanded(
                      child: Text(
                        dayLabels[dIdx].toLowerCase(),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: isToday ? AppTheme.text : AppTheme.text2,
                          fontSize: 13,
                          fontWeight:
                              isToday ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    );
                  }),
                ),
                for (final entry in _habitsData.asMap().entries) ...[
                  const SizedBox(height: 18),
                  Row(
                    key: ValueKey('weekly_${entry.value.id}'),
                    children: [
                      Expanded(
                        child: DfPressable(
                          onTap: () => _openEditHabit(entry.value),
                          onLongPress: () =>
                              _showHabitOptionsSheet(entry.value),
                          scale: 0.99,
                          child: Text(
                            entry.value.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppTheme.text,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  cells(entry.key, entry.value),
                ],
              ],
            ),
          ),
        if (!_isReorderMode) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 18,
            runSpacing: 8,
            children: [
              _legend(tr('пропущено', 'missed'), AppTheme.control,
                  fill: AppTheme.surface2),
              _legend(tr('сьогодні', 'today'), AppTheme.text2,
                  fill: AppTheme.surface2),
              _legend(tr('ще попереду', 'ahead'), AppTheme.control,
                  dashed: true),
            ],
          ),
        ],
      ],
    );
  }

  Widget _legend(String text, Color border,
          {Color? fill, bool dashed = false}) =>
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            child: _WeekCell(
                color: fill, border: border, dashed: dashed, small: true),
          ),
          const SizedBox(width: 7),
          Text(text, style: TextStyle(fontSize: 13, color: AppTheme.text2)),
        ],
      );

  Widget _buildReorderHabitCard(StoredHabit h, int idx) {
    return DfRow(
      key: ValueKey('reorder_${h.id}'),
      leading: ReorderableDragStartListener(
        index: idx,
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: StudyOsSvgIcons.icon(StudyOsSvgIcons.dragHandleSvg,
                color: AppTheme.text3, size: 18),
          ),
        ),
      ),
      body: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(color: _hc(h), shape: BoxShape.circle),
          ),
          Expanded(child: DfRowText(title: h.title, titleLines: 1)),
        ],
      ),
      trailing: DfStreak(days: h.streakDays),
    );
  }

  // OVERALL VIEW: Multi-day dot matrix heatmap per habit matching user screenshot
  /// Longest run of consecutive completed days.
  Future<void> _openHabitDetail(StoredHabit h) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => HabitDetailScreen(
          habit: h,
          onEdit: _openEditHabit,
          onDelete: _deleteHabitConfirmed,
        ),
      ),
    );
    _onStorageChanged();
  }

  Future<bool> _deleteHabitConfirmed(StoredHabit habit) async {
    final confirmed = await AppConfirmDialog.show(
      context,
      title:
          tr('Ви точно хочете видалити?', 'Are you sure you want to delete?'),
      message: habit.title,
    );
    if (confirmed != true || !mounted) return false;
    setState(() => _habitsData.removeWhere((x) => x.id == habit.id));
    // A real delete: removed with its days, in the cloud too (a delete
    // marker, so the next sync does not bring it back), reminder off.
    await HabitsStorageService().deleteHabitPermanently(habit.id);
    return true;
  }

  /// Swipe right on a habit: done for today, it leaves the list at once.
  void _completeBySwipe(StoredHabit h) {
    // Sound and haptic come from DfSwipeDone.
    setState(() {
      _swipedIds.add(h.id);
      final i = _habitsData.indexWhere((x) => x.id == h.id);
      if (i != -1) _habitsData[i] = h.copyWith(isCompletedToday: true);
    });
    _toggleHabitById(h.id).whenComplete(() {
      if (mounted) setState(() => _swipedIds.remove(h.id));
    });
  }

  Widget _buildOverallView() {
    final storage = HabitsStorageService();
    if (_habitsData.isEmpty) {
      return _buildEmptyHabitsPlaceholder();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < _habitsData.length; i++) ...[
          Builder(builder: (_) {
            final h = _habitsData[i];
            final done =
                h.isCompletedToday || _completingHabitIds.contains(h.id);
            return DfEnter(
              key: ValueKey('overall_${h.id}'),
              index: i,
              child: DfPressable(
                scale: 0.99,
                onTap: () => _openHabitDetail(h),
                onLongPress: () => _showHabitOptionsSheet(h),
                child: DfCard(
                  padding: const EdgeInsets.fromLTRB(18, 14, 14, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              h.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w500,
                                letterSpacing: -0.2,
                                color: AppTheme.text,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          DfPressable(
                            scale: 0.9,
                            // The main action of the card: 48 dp to tap.
                            minTouch: 48,
                            tooltip: done
                                ? tr('Зняти позначку', 'Unmark')
                                : tr('Виконано сьогодні', 'Done today'),
                            onTap: () => _toggleHabitWithAnimation(h.id),
                            child: AnimatedContainer(
                              duration: AppMotion.of(context, AppMotion.base),
                              width: 40,
                              height: 40,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: done
                                    ? _hc(h).withValues(alpha: 0.28)
                                    : AppTheme.surface2,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: StudyOsSvgIcons.icon(
                                StudyOsSvgIcons.checkSvg,
                                size: 20,
                                color: done ? _hc(h) : AppTheme.text3,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      RepaintBoundary(child: _dotGrid(h, storage)),
                    ],
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  void _showHabitOptionsSheet(StoredHabit initial) {
    var habit = initial;
    showDfSheet(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          Widget row(String svg, String title, String? sub, VoidCallback onTap,
                  {bool danger = false}) =>
              DfRow(
                onTap: onTap,
                leading:
                    DfIconTile(svg, color: danger ? AppTheme.danger : null),
                body: DfRowText(title: title, subtitle: sub, titleLines: 1),
              );
          final colors = <Color>{
            ...AppTheme.habitPalette,
          }.toList();
          return DfSheetBody(
            title: habit.title,
            // Habits saved before the fix still hold "7 р / день".
            subtitle: '${habit.category} · ${habit.repeatType == 'Daily' ? tr('Щодня', 'Every day') : habit.frequencyLabel}',
            children: [
              if (UiPrefsService().itemColors)
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final c in colors)
                      DfPressable(
                        minTouch: 48,
                        scale: 0.9,
                        onTap: () {
                          final before = habit;
                          setSheetState(() => habit = _mergeEdit(before,
                              before.copyWith(colorHex: colorToHex(c))));
                          setState(() {
                            final i = _habitsData
                                .indexWhere((x) => x.id == habit.id);
                            if (i != -1) _habitsData[i] = habit;
                          });
                          _savePersistedHabits();
                        },
                        child: AnimatedContainer(
                          duration: AppMotion.of(context, AppMotion.fast),
                          width: 34,
                          height: 34,
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color:
                                  habit.accentColor.toARGB32() == c.toARGB32()
                                      ? c
                                      : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: Container(
                            decoration:
                                BoxDecoration(color: c, shape: BoxShape.circle),
                          ),
                        ),
                      ),
                  ],
                ),
              DfGroup(
                color: AppTheme.field,
                children: [
                  row(StudyOsSvgIcons.editPencilSvg,
                      tr('Редагувати звичку', 'Edit habit'), null, () {
                    Navigator.pop(ctx);
                    _openEditHabit(habit);
                  }),
                  row(
                      StudyOsSvgIcons.calendarSvg,
                      tr('Додати в Google Календар', 'Add to Google Calendar'),
                      null, () async {
                    Navigator.pop(ctx);
                    final rawHabits = HabitsStorageService().activeHabits;
                    final stored = rawHabits.firstWhere(
                      (h) => h.id == habit.id,
                      orElse: () => StoredHabit(
                        id: habit.id,
                        title: habit.title,
                        description: habit.description,
                        category: habit.category,
                        colorHex: colorToHex(habit.accentColor),
                        iconCodePoint: habit.icon.codePoint,
                      ),
                    );
                    final eventId = await GoogleCalendarService()
                        .createHabitEvent(habit: stored);
                    if (mounted) {
                      if (eventId != null && eventId.isNotEmpty) {
                        AppToast.showSuccess(
                            context,
                            tr('Звичку додано в Google Календар!',
                                'Habit added to Google Calendar!'));
                      } else {
                        // No id: calendar sync is off or the request failed.
                        AppToast.showError(
                            context,
                            tr('Не вдалося додати в календар. Перевірте підключення в налаштуваннях.',
                                'Could not add to calendar. Check the connection in Settings.'));
                      }
                    }
                  }),
                  row(StudyOsSvgIcons.swapVertSvg,
                      tr('Змінити порядок', 'Reorder'), null, () {
                    Navigator.pop(ctx);
                    setState(() => _isReorderMode = true);
                    _triggerSwitchAnimation();
                  }),
                  row(
                      StudyOsSvgIcons.archiveBoxSvg,
                      tr('Перенести в архів', 'Move to archive'),
                      tr('Прогрес збережеться', 'Progress is kept'), () {
                    Navigator.pop(ctx);
                    _archiveHabit(habit);
                  }),
                  row(StudyOsSvgIcons.trashSvg,
                      tr('Видалити звичку', 'Delete habit'), null, () async {
                    final confirmed = await AppConfirmDialog.show(
                      ctx,
                      title: tr('Ви точно хочете видалити?',
                          'Are you sure you want to delete?'),
                      message: habit.title,
                    );
                    if (confirmed != true) return;
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    if (mounted) {
                      setState(() {
                        _habitsData.removeWhere((x) => x.id == habit.id);
                      });
                    }
                    await HabitsStorageService()
                        .deleteHabitPermanently(habit.id);
                  }, danger: true),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Opens the habit editor for a new habit and saves it (used by the Plan "+" sheet).
Future<void> openNewHabitEditor(BuildContext context) async {
  final newHabit = StoredHabit(
    id: 'h_${DateTime.now().millisecondsSinceEpoch}',
    title: '',
    description: '',
    category: '', // no category until the user picks one
    frequencyLabel: tr('5 р / тижд', '5x / wk'),
    streakDays: 0,
    colorHex: colorToHex(UiPrefsService().itemColors
        ? UiPrefsService.pickFreeColor(
            AppTheme.habitPalette,
            HabitsStorageService().activeHabits.map((s) => s.accentColor))
        : AppTheme.primaryAccent),
    iconCodePoint: Icons.circle_outlined.codePoint,
    completedWeekDays: const [],
    isCompletedToday: false,
    repeatEnabled: true,
    repeatType: 'Weekly',
    frequency: 5,
    reminderEnabled: false,
    routine: '',
  );
  final result = await Navigator.push<StoredHabit>(
    context,
    MaterialPageRoute(
      builder: (_) => UpdateHabitScreen(habit: newHabit, isNew: true),
    ),
  );
  if (result != null && result.title.trim().isNotEmpty) {
    await HabitsStorageService()
        .upsertHabitWithDeduplication(result);
    if (context.mounted) {
      AppToast.showSuccess(context, tr('Звичку створено', 'Habit created'));
    }
  }
}

/// Full screen "Update Habit" configuration matching screenshots
class UpdateHabitScreen extends StatefulWidget {
  final StoredHabit habit;
  final bool isNew;

  const UpdateHabitScreen({
    super.key,
    required this.habit,
    this.isNew = false,
  });

  @override
  State<UpdateHabitScreen> createState() => _UpdateHabitScreenState();
}

class _UpdateHabitScreenState extends State<UpdateHabitScreen> {
  late TextEditingController _titleController;
  final _titleShake = GlobalKey<DfShakeState>();
  late TextEditingController _descController;
  late Color _selectedColor;
  late bool _repeatEnabled;
  late String _repeatType;
  late int _frequency;
  late bool _reminderEnabled;
  late String _reminderTime;
  late String _routine;
  late String _category;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.habit.title);
    _descController = TextEditingController(text: widget.habit.description);
    _selectedColor = widget.habit.accentColor;
    _repeatEnabled = widget.habit.repeatEnabled;
    _repeatType =
        widget.habit.repeatType.isNotEmpty ? widget.habit.repeatType : 'Weekly';
    if (_repeatType == 'Daily') {
      _frequency = 7;
    } else if (_repeatType == 'Weekly') {
      _frequency = widget.habit.frequency.clamp(1, 7);
    } else {
      _frequency = widget.habit.frequency.clamp(1, 31);
    }
    // Reminders are optional and off for a new habit.
    _reminderEnabled = widget.habit.reminderEnabled;
    _reminderTime = widget.habit.reminderTime.isNotEmpty
        ? widget.habit.reminderTime
        : '10:00';
    _routine = widget.habit.routine;
    _category = widget.habit.category;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  void _showColorPickerSheet() {
    showDfSheet(
      context,
      builder: (ctx) => DfColorPickerSheet(
        initial: _selectedColor,
        onPicked: (c) => setState(() => _selectedColor = c),
      ),
    );
  }

  void _showWheelTimePickerSheet() {
    final parts = _reminderTime.split(':');
    int initialHour = parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 10) : 10;
    int initialMinute = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    initialHour = initialHour.clamp(0, 23);
    initialMinute = initialMinute.clamp(0, 59);

    int selectedHour = initialHour;
    int selectedMinute = initialMinute;

    final hourController =
        FixedExtentScrollController(initialItem: initialHour);
    final minuteController =
        FixedExtentScrollController(initialItem: initialMinute);

    showAppSheet(
      barrierColor: AppTheme.scrim,
      context: context,
      sheetAnimationStyle: AppTheme.sheetAnimation,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          // The system gesture bar sits under the sheet: room for it below
          // the pickers.
          final bottomInset = MediaQuery.paddingOf(ctx).bottom;
          return Container(
            height: 280 + bottomInset,
            padding: EdgeInsets.only(bottom: bottomInset),
            decoration: BoxDecoration(
              color: AppTheme.elev,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTheme.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Center highlight pill overlay spanning both columns
                      Container(
                        width: 170,
                        height: 44,
                        decoration: BoxDecoration(
                          color: AppTheme.surface3,
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      // Two wheel scrollviews
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Hours wheel (00..23)
                          SizedBox(
                            width: 65,
                            child: ListWheelScrollView.useDelegate(
                              controller: hourController,
                              itemExtent: 44,
                              perspective: 0.003,
                              diameterRatio: 1.5,
                              physics: const FixedExtentScrollPhysics(),
                              onSelectedItemChanged: (idx) {
                                setSheetState(() => selectedHour = idx);
                                final formatted =
                                    hhmm(idx, selectedMinute);
                                setState(() => _reminderTime = formatted);
                              },
                              childDelegate: ListWheelChildBuilderDelegate(
                                childCount: 24,
                                builder: (context, index) {
                                  final isSelected = index == selectedHour;
                                  final str = pad2(index);
                                  return Center(
                                    child: Text(
                                      str,
                                      style: TextStyle(
                                        color: isSelected
                                            ? AppTheme.text
                                            : AppTheme.text3,
                                        fontSize: isSelected ? 24 : 19,
                                        fontWeight: isSelected
                                            ? FontWeight.w600
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          // Minutes wheel (00..59)
                          SizedBox(
                            width: 65,
                            child: ListWheelScrollView.useDelegate(
                              controller: minuteController,
                              itemExtent: 44,
                              perspective: 0.003,
                              diameterRatio: 1.5,
                              physics: const FixedExtentScrollPhysics(),
                              onSelectedItemChanged: (idx) {
                                setSheetState(() => selectedMinute = idx);
                                final formatted =
                                    hhmm(selectedHour, idx);
                                setState(() => _reminderTime = formatted);
                              },
                              childDelegate: ListWheelChildBuilderDelegate(
                                childCount: 60,
                                builder: (context, index) {
                                  final isSelected = index == selectedMinute;
                                  final str = pad2(index);
                                  return Center(
                                    child: Text(
                                      str,
                                      style: TextStyle(
                                        color: isSelected
                                            ? AppTheme.text
                                            : AppTheme.text3,
                                        fontSize: isSelected ? 24 : 19,
                                        fontWeight: isSelected
                                            ? FontWeight.w600
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          );
        },
      ),
    ).whenComplete(() => disposeAfterClose([hourController, minuteController]));
  }

  void _save() {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _titleShake.currentState?.shake();
      return;
    }

    final freqLabel = _repeatType == 'Daily'
        ? tr('Щодня', 'Every day')
        : _repeatType == 'Monthly'
            ? tr('$_frequency р / міс', '$_frequency/mo')
            : tr('$_frequency р / тижд', '$_frequency/wk');

    // The store plans the reminder after the save: only there the final id is
    // known.

    final updated = widget.habit.copyWith(
      title: title,
      description: _descController.text.trim(),
      colorHex: colorToHex(_selectedColor),
      repeatEnabled: _repeatEnabled,
      repeatType: _repeatType,
      frequency: _frequency,
      frequencyLabel: freqLabel,
      reminderEnabled: _reminderEnabled,
      reminderTime: _reminderTime,
      category: _category,
      routine: _routine,
    );

    Navigator.pop(context, updated);
  }

  @override
  Widget build(BuildContext context) {
    final desk = dfIsDesktop(context);
    final colors = <Color>[
      ...AppTheme.habitPalette,
      if (!AppTheme.habitPalette
          .any((c) => c.toARGB32() == _selectedColor.toARGB32()))
        _selectedColor,
    ];
    final maxFreq = _repeatType == 'Monthly' ? 31 : 7;
    final times = tr(ukPlural(_frequency, 'раз', 'рази', 'разів'),
        enPlural(_frequency, 'time', 'times'));
    final unit = _repeatType == 'Monthly'
        ? tr('$times на місяць', '$times a month')
        : tr('$times на тиждень', '$times a week');

    Widget field(TextEditingController c, String hint, {int lines = 1}) =>
        TextField(
          controller: c,
          maxLines: lines,
          style: TextStyle(color: AppTheme.text, fontSize: 15),
          decoration: InputDecoration(
            hintText: hint,
            filled: true,
            fillColor: AppTheme.surface,
          ),
        );

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                    desk ? 32 : 16, desk ? 22 : 4, desk ? 32 : 16, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DfEnter(
                          child: DfHeader(
                            title: widget.isNew
                                ? tr('Нова звичка', 'New habit')
                                : tr('Редагувати звичку', 'Edit habit'),
                            onBack: () => Navigator.pop(context),
                          ),
                        ),
                        const SizedBox(height: 14),
                        DfEnter(index: 1, child: DfLabel(tr('Назва', 'Name'))),
                        const SizedBox(height: 8),
                        DfEnter(
                          index: 1,
                          child: DfShake(
                            key: _titleShake,
                            controller: _titleController,
                            hint: tr('Додайте назву', 'Add a name'),
                            child: field(
                                _titleController,
                                tr('Наприклад: Читання 20 хв',
                                    'e.g. Reading 20 min')),
                          ),
                        ),
                        const SizedBox(height: 14),
                        DfEnter(
                            index: 1,
                            child: DfLabel(tr('Опис', 'Description'))),
                        const SizedBox(height: 8),
                        DfEnter(
                          index: 1,
                          child: field(
                              _descController, tr('Необовʼязково', 'Optional'),
                              lines: 2),
                        ),
                        const SizedBox(height: 14),
                        // Personalization → Colours: off by default.
                        if (UiPrefsService().itemColors) ...[
                          DfEnter(
                              index: 2, child: DfLabel(tr('Колір', 'Color'))),
                          const SizedBox(height: 8),
                          DfEnter(
                            index: 2,
                            child: DfCard(
                              padding: const EdgeInsets.all(14),
                              child: Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  for (final c in colors)
                                    DfPressable(
                                      minTouch: 48,
                                      scale: 0.9,
                                      onTap: () =>
                                          setState(() => _selectedColor = c),
                                      child: AnimatedContainer(
                                        duration: AppMotion.of(context, AppMotion.fast),
                                        width: 34,
                                        height: 34,
                                        padding: const EdgeInsets.all(3),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: _selectedColor.toARGB32() ==
                                                    c.toARGB32()
                                                ? c
                                                : Colors.transparent,
                                            width: 2,
                                          ),
                                        ),
                                        child: Container(
                                          decoration: BoxDecoration(
                                              color: c, shape: BoxShape.circle),
                                        ),
                                      ),
                                    ),
                                  DfPressable(
                                    minTouch: 48,
                                    scale: 0.9,
                                    tooltip:
                                        tr('Більше кольорів', 'More colors'),
                                    onTap: _showColorPickerSheet,
                                    child: Container(
                                      width: 34,
                                      height: 34,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border:
                                            Border.all(color: AppTheme.line),
                                      ),
                                      child: StudyOsSvgIcons.icon(
                                          StudyOsSvgIcons.plusSvg,
                                          color: AppTheme.text2,
                                          size: 16),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        DfEnter(
                            index: 3,
                            child: DfLabel(tr('Розклад', 'Schedule'))),
                        const SizedBox(height: 8),
                        DfEnter(
                          index: 3,
                          child: DfGroup(
                            children: [
                              DfRow(
                                onTap: () => setState(
                                    () => _repeatEnabled = !_repeatEnabled),
                                body: DfRowText(
                                  title: tr('Повторювати', 'Repeat'),
                                  subtitle: _repeatEnabled
                                      ? (_repeatType == 'Daily'
                                          ? tr('Щодня', 'Every day')
                                          : '$_frequency $unit')
                                      : tr('Без розкладу', 'No schedule'),
                                ),
                                trailing: DfSwitch(
                                  value: _repeatEnabled,
                                  onChanged: (v) =>
                                      setState(() => _repeatEnabled = v),
                                ),
                              ),
                              DfFold(
                                title: '',
                                showHeader: false,
                                open: _repeatEnabled,
                                onToggle: () {},
                                child: Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(14, 12, 14, 14),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      DfSegmented<String>.small(
                                        value: _repeatType,
                                        onChanged: (type) => setState(() {
                                          _repeatType = type;
                                          if (type == 'Daily') {
                                            _frequency = 7;
                                          } else if (type == 'Weekly') {
                                            if (_frequency > 7) _frequency = 7;
                                            if (_frequency < 1) _frequency = 5;
                                          } else {
                                            if (_frequency < 1) {
                                              _frequency = 15;
                                            }
                                            if (_frequency > 31) {
                                              _frequency = 30;
                                            }
                                          }
                                        }),
                                        items: [
                                          DfSeg('Daily', tr('Щодня', 'Daily')),
                                          DfSeg('Weekly',
                                              tr('Щотижня', 'Weekly')),
                                          DfSeg('Monthly',
                                              tr('Щомісяця', 'Monthly')),
                                        ],
                                      ),
                                      if (_repeatType != 'Daily') ...[
                                        const SizedBox(height: 12),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                tr('Частота', 'Frequency'),
                                                style: TextStyle(
                                                    fontSize: 13,
                                                    color: AppTheme.text2),
                                              ),
                                            ),
                                            DfIconButton(
                                              svg: StudyOsSvgIcons.minusSvg,
                                              tooltip: tr('Зменшити', 'Decrease'),
                                              filled: true,
                                              color: AppTheme.text,
                                              onTap: _frequency > 1
                                                  ? () => setState(
                                                      () => _frequency--)
                                                  : null,
                                            ),
                                            SizedBox(
                                              width: 64,
                                              child: Text(
                                                '$_frequency',
                                                textAlign: TextAlign.center,
                                                style: dfNum(size: 16),
                                              ),
                                            ),
                                            DfIconButton(
                                              svg: StudyOsSvgIcons.plusSvg,
                                              tooltip: tr('Збільшити', 'Increase'),
                                              filled: true,
                                              color: AppTheme.text,
                                              onTap: _frequency < maxFreq
                                                  ? () => setState(
                                                      () => _frequency++)
                                                  : null,
                                            ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        DfEnter(index: 4, child: DfLabel(tr('Інше', 'More'))),
                        const SizedBox(height: 8),
                        DfEnter(
                          index: 4,
                          child: DfGroup(
                            children: [
                              // Optional: the time shows only when it is on.
                              DfRow(
                                onTap: () => setState(
                                    () => _reminderEnabled = !_reminderEnabled),
                                leading:
                                    const DfIconTile(StudyOsSvgIcons.bellSvg),
                                body: DfRowText(
                                  title: tr('Нагадування', 'Reminder'),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_reminderEnabled) ...[
                                      DfLink(
                                        _reminderTime,
                                        onTap: _showWheelTimePickerSheet,
                                      ),
                                      const SizedBox(width: 10),
                                    ],
                                    DfSwitch(
                                      value: _reminderEnabled,
                                      onChanged: (v) =>
                                          setState(() => _reminderEnabled = v),
                                    ),
                                  ],
                                ),
                              ),
                              // The same user categories as plan items and
                              // tasks (Settings → Personalization).
                              DfRow(
                                onTap: () async {
                                  final v = await pickItemCategory(
                                      context, _category);
                                  if (v != null && mounted) {
                                    setState(() => _category = v);
                                  }
                                },
                                leading:
                                    const DfIconTile(StudyOsSvgIcons.pinSvg),
                                body: DfRowText(
                                    title: tr('Категорія', 'Category')),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxWidth: 140),
                                      child: Text(
                                        _category.isEmpty
                                            ? tr('Без категорії', 'No category')
                                            : ItemCategories.label(_category),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: 13.5,
                                            color: AppTheme.text3),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    StudyOsSvgIcons.icon(
                                        StudyOsSvgIcons.chevronRightSvg,
                                        color: AppTheme.text3,
                                        size: 16),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, desk ? 24 : 16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: DfButton(
                    expand: true,
                    label: widget.isNew
                        ? tr('Створити звичку', 'Create habit')
                        : tr('Зберегти', 'Save'),
                    onTap: _save,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One day of the week grid: filled, bordered, or dashed (a day ahead).
class _WeekCell extends StatelessWidget {
  final Color? color;
  final Color? border;
  final bool dashed;
  final bool small;
  const _WeekCell({
    this.color,
    this.border,
    this.dashed = false,
    this.small = false,
  });

  @override
  Widget build(BuildContext context) {
    final r = small ? 4.0 : 10.0;
    return CustomPaint(
      foregroundPainter:
          dashed && border != null ? _DashedBorder(border!, r) : null,
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.fast),
        height: small ? 14 : 38,
        decoration: BoxDecoration(
          color: color ?? Colors.transparent,
          borderRadius: BorderRadius.circular(r),
          border: dashed || border == null ? null : Border.all(color: border!),
        ),
      ),
    );
  }
}

/// Flutter has no dashed border.
class _DashedBorder extends CustomPainter {
  final Color color;
  final double radius;
  _DashedBorder(this.color, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.5), Radius.circular(radius)));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = color;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 6) {
        canvas.drawPath(m.extractPath(d, d + 3), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder o) => o.color != color || o.radius != radius;
}
