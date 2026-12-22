import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/alarm_service.dart';
import '../../data/services/android_widget_service.dart';
import '../../data/services/cloud_kv_service.dart';
import '../../data/services/app_icon_service.dart';
import '../../data/services/done_feedback.dart';
import '../../data/services/habits_storage_service.dart';
import '../../data/services/tasks_storage_service.dart';
import '../../data/services/kpi_schedule_service.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/ui_prefs_service.dart';
import 'app_confirm_dialog.dart';
import 'app_toast.dart';
import 'category_picker.dart';
import 'cupertino_wheel_time_picker.dart';
import 'df_ui.dart';
import 'study_os_svg_icons.dart';
import '../../core/utils/time_format.dart';

/// Collapsed section: a one-line header with the current value; tap opens it.
class PrefFold extends StatelessWidget {
  final String title;
  final String? summary;
  final bool open;
  final VoidCallback onToggle;
  final Widget? child;
  final WidgetBuilder? builder;

  const PrefFold({
    super.key,
    required this.title,
    this.summary,
    required this.open,
    required this.onToggle,
    this.child,
    this.builder,
  }) : assert(child != null || builder != null);

  @override
  Widget build(BuildContext context) {
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: open,
            child: DfPressable(
              onTap: onToggle,
              scale: 0.99,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                constraints: const BoxConstraints(minHeight: 52),
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                child: Row(
                  children: [
                    // Expanded, not Flexible: a long title gets an ellipsis,
                    // and the summary stays at the right edge.
                    Expanded(
                      flex: 3,
                      child: Text(
                        title,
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
                    if (summary == null) const Spacer(),
                    if (summary != null)
                      Expanded(
                        flex: 2,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 8, right: 6),
                          child: Text(
                            summary!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 16,
                              color: AppTheme.text2,
                            ),
                          ),
                        ),
                      ),
                    AnimatedRotation(
                      turns: open ? 0.5 : 0,
                      duration: AppMotion.of(context, AppMotion.base),
                      curve: AppMotion.easeOut,
                      child: StudyOsSvgIcons.icon(
                        StudyOsSvgIcons.chevronDownSvg,
                        color: AppTheme.text3,
                        size: 19,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ClipRect(
            child: AnimatedSize(
              duration: AppMotion.of(context, AppMotion.slow),
              curve: AppMotion.easeOut,
              alignment: Alignment.topCenter,
              child: open
                  ? Container(
                      margin: const EdgeInsets.only(top: 2, bottom: 12),
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                      decoration: BoxDecoration(
                        color: AppTheme.surface,
                        borderRadius: BorderRadius.circular(AppTheme.rCard),
                        border: Border.all(color: AppTheme.line),
                      ),
                      child: builder != null ? builder!(context) : child!,
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ),
        ],
    );
  }
}

/// Small caption above a control inside a fold.
Widget _cap(String text) => Padding(
  padding: const EdgeInsets.fromLTRB(2, 10, 2, 6),
  child: Text(
    text,
    style: TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      color: AppTheme.text2,
    ),
  ),
);

String _tabName(int i) => switch (i) {
  0 => AppStrings.navPlan,
  1 => AppStrings.navKpi,
  2 => AppStrings.navHabits,
  3 => AppStrings.navDeepWork,
  _ => AppStrings.navAnalytics,
};

String _cardName(String id) => switch (id) {
  'hero' => tr('Підсумок', 'Summary'),
  'metrics' => tr('Показники', 'Metrics'),
  'plan' => tr('План', 'Plan'),
  'weekdays' => tr('Дні тижня', 'Weekdays'),
  'heatmap' => tr('Теплова карта', 'Heatmap'),
  'months' => tr('Порівняння місяців', 'Months compared'),
  _ => tr('Звички', 'Habits'),
};

Color _accentColor(String id) {
  for (final a in AppTheme.accents) {
    if (a.id == id) return AppTheme.isDark ? a.accent : a.light;
  }
  return AppTheme.primaryAccent;
}

const _emojis = [
  '📚', '💼', '🏃', '💪', '🧘', '🍎', '💧', '😴', //
  '🎯', '💻', '🎨', '🎵', '🏠', '🛒', '💰', '✈️', //
  '❤️', '👥', '📞', '📝', '🔬', '🌱', '⭐', '🔥', //
];

/// Extra personal options under the theme picker. Every group is folded.
class PersonalizationPanel extends StatefulWidget {
  const PersonalizationPanel({super.key});

  @override
  State<PersonalizationPanel> createState() => _PersonalizationPanelState();
}

class _PersonalizationPanelState extends State<PersonalizationPanel> {
  String? _open;
  int? _accentTab;
  List<String> _categories = const [];
  Timer? _kpiNameTimer;
  late final TextEditingController _kpiName = TextEditingController(
    text: UiPrefsService().kpiTabName,
  );
  final TextEditingController _newCategory = TextEditingController();

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get _phone =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  @override
  void dispose() {
    // A name typed just before closing is still saved.
    if (_kpiNameTimer?.isActive ?? false) {
      _kpiNameTimer!.cancel();
      unawaited(ui.setKpiTabName(_kpiName.text));
    }
    _kpiName.dispose();
    _newCategory.dispose();
    super.dispose();
  }

  Future<void> _loadCategories() async {
    final list = await ItemCategories.load();
    if (mounted) setState(() => _categories = list);
  }

  void _toggle(String id) => setState(() => _open = _open == id ? null : id);

  /// Which add form the "Add forms" section shows: plan | calendar | voice.
  String _form = 'plan';
  bool _editForm = false;

  UiPrefsService get ui => UiPrefsService();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ui,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _section(tr('Основні', 'General')),
          PrefFold(
            title: tr('Як відмічати виконане', 'How to mark done'),
            summary: switch (ui.preset) {
              'tap' => tr('Натискання', 'Tap'),
              'custom' => tr('Свій вибір', 'Custom'),
              _ => tr('Свайп', 'Swipe'),
            },
            open: _open == 'done',
            onToggle: () => _toggle('done'),
            builder: (_) => _doneSection(),
          ),
          PrefFold(
            title: tr('Вигляд', 'Look'),
            summary: ui.planView == 'hours'
                ? tr('Сітка годин', 'Hour grid')
                : tr('Список', 'List'),
            open: _open == 'look',
            onToggle: () => _toggle('look'),
            builder: (_) => _lookSection(),
          ),
          PrefFold(
            title: tr('Анімації', 'Animations'),
            summary: _animLabel(ui.animations),
            open: _open == 'anim',
            onToggle: () => _toggle('anim'),
            builder: (_) => Padding(
              padding: const EdgeInsets.only(top: 4),
              child: DfSegmented<String>(
                value: ui.animations,
                onChanged: ui.setAnimations,
                items: [
                  for (final v in const ['full', 'reduced', 'off'])
                    DfSeg(v, _animLabel(v)),
                ],
              ),
            ),
          ),
          PrefFold(
            title: tr('Звук і вібрація', 'Sound and vibration'),
            summary: _soundLabel(ui.doneSound),
            open: _open == 'feedback',
            onToggle: () => _toggle('feedback'),
            builder: (_) => _feedbackSection(),
          ),
          // Android: launcher icon; Windows: window and taskbar icon.
          PrefFold(
            title: tr('Вкладки', 'Tabs'),
            summary: tr(
              '${ui.visibleTabs.length} з 5',
              '${ui.visibleTabs.length} of 5',
            ),
            open: _open == 'tabs',
            onToggle: () => _toggle('tabs'),
            builder: (_) => _tabsSection(),
          ),
          PrefFold(
            title: tr('Дата і тиждень', 'Date and week'),
            summary: ui.weekStartsSunday
                ? tr('З неділі', 'From Sunday')
                : tr('З понеділка', 'From Monday'),
            open: _open == 'date',
            onToggle: () => _toggle('date'),
            builder: (_) => _dateSection(),
          ),
          if (_android ||
              (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows))
            PrefFold(
              title: tr('Іконка додатка', 'App icon'),
              summary: switch (ui.appIcon) {
                'light' => tr('Світла', 'Light'),
                'accent' => tr('Синя', 'Blue'),
                _ => tr('Темна', 'Dark'),
              },
              open: _open == 'icon',
              onToggle: () => _toggle('icon'),
              builder: (_) => _iconSection(),
            ),
          PrefFold(
            title: tr('Кольори', 'Colours'),
            summary: ui.itemColors
                ? tr('Увімкнено', 'On')
                : tr('Вимкнено', 'Off'),
            open: _open == 'colours',
            onToggle: () => _toggle('colours'),
            builder: (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _switchRow(
                  tr(
                    'Кольори звичок і пунктів плану',
                    'Colours of habits and plan items',
                  ),
                  ui.itemColors,
                  ui.setItemColors,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 6, 2, 0),
                  child: Text(
                    tr(
                      'Новий пункт отримує колір, якого ще немає. Вимкнено: усе в кольорі теми. Календар завжди кольоровий.',
                      'A new item gets a colour that is not used yet. Off: everything in the theme colour. The calendar is always in colour.',
                    ),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: AppTheme.text3,
                    ),
                  ),
                ),
              ],
            ),
          ),
          _section(tr('План дня', 'Day plan')),
          PrefFold(
            title: tr('Цілі в плані', 'Goals in the plan'),
            summary: [
              if (ui.showWeeklyGoal) tr('тиждень', 'week'),
              if (ui.showMonthlyGoal) tr('місяць', 'month'),
            ].join(' · ').ifEmpty(tr('Сховані', 'Hidden')),
            open: _open == 'goals',
            onToggle: () => _toggle('goals'),
            builder: (_) => Column(
              children: [
                _switchRow(
                  tr('Ціль на тиждень', 'Weekly goal'),
                  ui.showWeeklyGoal,
                  ui.setShowWeeklyGoal,
                ),
                _switchRow(
                  tr('Ціль на місяць', 'Monthly goal'),
                  ui.showMonthlyGoal,
                  ui.setShowMonthlyGoal,
                ),
              ],
            ),
          ),
          PrefFold(
            title: tr('План і задачі', 'Plan and tasks'),
            summary: tr(
              '${ui.defaultDuration} хв · ціль ${ui.dayGoalPercent}%',
              '${ui.defaultDuration} min · goal ${ui.dayGoalPercent}%',
            ),
            open: _open == 'plan',
            onToggle: () => _toggle('plan'),
            builder: (_) => _planSection(),
          ),
          PrefFold(
            title: tr('Категорії', 'Categories'),
            summary: '${_categories.length}',
            open: _open == 'cats',
            onToggle: () {
              _toggle('cats');
              _loadCategories();
            },
            builder: (_) => _categoriesSection(),
          ),
          PrefFold(
            title: tr('Форми додавання', 'Add forms'),
            summary: _formsSummary(),
            open: _open == 'forms',
            onToggle: () => _toggle('forms'),
            builder: (_) => _formsSection(),
          ),
          PrefFold(
            title: tr('Календар у плані дня', 'Calendar in the day plan'),
            summary: ui.calendarInPlan
                ? tr('Показувати', 'Shown')
                : tr('Сховано', 'Hidden'),
            open: _open == 'calplan',
            onToggle: () => _toggle('calplan'),
            builder: (_) => DfGroup(
              children: [
                DfRow(
                  onTap: () => ui.setCalendarInPlan(!ui.calendarInPlan),
                  body: DfRowText(
                    title: tr(
                      'Події календаря в плані',
                      'Calendar events in the plan',
                    ),
                    subtitle: tr(
                      'Події з Google або календаря телефону під розкладом дня',
                      'Google or phone calendar events under the day schedule',
                    ),
                  ),
                  trailing: DfSwitch(
                    value: ui.calendarInPlan,
                    onChanged: ui.setCalendarInPlan,
                  ),
                ),
                if (ui.calendarInPlan)
                  DfRow(
                    onTap: () =>
                        ui.setCalendarAllDayInPlan(!ui.calendarAllDayInPlan),
                    body: DfRowText(
                      title: tr('Події на весь день', 'All-day events'),
                    ),
                    trailing: DfSwitch(
                      value: ui.calendarAllDayInPlan,
                      onChanged: ui.setCalendarAllDayInPlan,
                    ),
                  ),
              ],
            ),
          ),
          _section(tr('КПІ', 'KPI')),
          PrefFold(
            title: tr('Посилання на пари', 'Class links'),
            summary: _linksShort(ui.lessonLinks),
            open: _open == 'links',
            onToggle: () => _toggle('links'),
            builder: (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _cap(
                  tr(
                    'Де показувати посилання Zoom / Meet',
                    'Where to show Zoom / Meet links',
                  ),
                ),
                DfGroup(
                  children: [
                    for (final v in UiPrefsService.lessonLinkModes)
                      DfRow(
                        onTap: () async {
                          await ui.setLessonLinks(v);
                          await AndroidWidgetService().updateScheduleWidget();
                        },
                        leading: DfRadio(selected: ui.lessonLinks == v),
                        body: DfRowText(
                          title: _linksTitle(v),
                          subtitle: _linksWhere(v),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          PrefFold(
            title: tr('Вигляд пар', 'Class view'),
            summary: _classViewShort(ui),
            open: _open == 'kpi_view',
            onToggle: () => _toggle('kpi_view'),
            builder: (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DfGroup(
                  children: [
                    DfRow(
                      onTap: () async {
                        await ui.setShowRoom(!ui.showRoom);
                        await AndroidWidgetService().updateScheduleWidget();
                      },
                      body: DfRowText(title: tr('Кабінет', 'Room')),
                      trailing: DfSwitch(
                        value: ui.showRoom,
                        onChanged: (v) async {
                          await ui.setShowRoom(v);
                          await AndroidWidgetService().updateScheduleWidget();
                        },
                      ),
                    ),
                    DfRow(
                      onTap: () async {
                        await ui.setShowTeacher(!ui.showTeacher);
                        await AndroidWidgetService().updateScheduleWidget();
                      },
                      body: DfRowText(
                        title: tr('ПІБ викладача', 'Teacher name'),
                      ),
                      trailing: DfSwitch(
                        value: ui.showTeacher,
                        onChanged: (v) async {
                          await ui.setShowTeacher(v);
                          await AndroidWidgetService().updateScheduleWidget();
                        },
                      ),
                    ),
                  ],
                ),
                // Only when the fold is open: it loads the schedule.
                if (ui.showTeacher && _open == 'kpi_view') _teachersList(ui),
              ],
            ),
          ),
          _section(tr('Звички', 'Habits')),
          PrefFold(
            title: tr('Звички', 'Habits'),
            summary: !ui.showStreaks
                ? tr('Без серій', 'No streaks')
                : ui.streakMin == 0
                ? tr('Серії', 'Streaks')
                : tr(
                    'Серії від ${ui.streakMin} дн.',
                    'Streaks from ${ui.streakMin} d',
                  ),
            open: _open == 'habits',
            onToggle: () => _toggle('habits'),
            builder: (_) => _habitsSection(),
          ),
          _section(tr('Аналітика', 'Analytics')),
          PrefFold(
            title: tr('Аналітика', 'Analytics'),
            summary: tr(
              '${ui.visibleCards.length} карток',
              '${ui.visibleCards.length} cards',
            ),
            open: _open == 'cards',
            onToggle: () => _toggle('cards'),
            builder: (_) => _cardsSection(),
          ),
          _section(tr('Дані', 'Data')),
          PrefFold(
            title: tr('Експорт та імпорт', 'Export and import'),
            open: _open == 'io',
            onToggle: () => _toggle('io'),
            builder: (_) => _ioSection(),
          ),
        ],
      ),
    );
  }

  static String _fieldLabel(String field) => switch (field) {
    'end' => tr('Час завершення', 'End time'),
    'repeat' => tr('Повторення', 'Repeat'),
    'category' => tr('Категорія', 'Category'),
    'description' => tr('Опис', 'Description'),
    'allday' => tr('Весь день', 'All-day'),
    'guests' => tr('Гості та Google Meet', 'Guests and Google Meet'),
    'location' => tr('Місце', 'Location'),
    'reminders' => tr('Сповіщення', 'Notifications'),
    'color' => tr('Колір', 'Colour'),
    'duration' => tr('Тривалість', 'Duration'),
    'deadline' => tr('Дедлайн', 'Deadline'),
    _ => field,
  };

  String _formsSummary() {
    var off = 0;
    for (final e in UiPrefsService.formFields.entries) {
      off += e.value.where((f) => !ui.fieldOn(e.key, f)).length;
    }
    return off == 0
        ? tr('Усі поля', 'All fields')
        : tr('Сховано: $off', 'Hidden: $off');
  }

  /// Which fields the add forms show. Title and time are always there.
  Widget _formsSection() {
    // Plan and calendar have an add form and an edit form.
    final key = _form != 'voice' && _editForm ? '${_form}_edit' : _form;
    final fields = UiPrefsService.formFields[key] ?? const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 10),
          child: DfSegmented<String>(
            value: _form,
            onChanged: (v) => setState(() => _form = v),
            items: [
              DfSeg('plan', tr('План дня', 'Day plan')),
              DfSeg('calendar', tr('Календар', 'Calendar')),
              DfSeg('voice', tr('Голос', 'Voice')),
            ],
          ),
        ),
        if (_form != 'voice')
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: DfSegmented<bool>.small(
              value: _editForm,
              onChanged: (v) => setState(() => _editForm = v),
              items: [
                DfSeg(false, tr('Додавання', 'Adding')),
                DfSeg(true, tr('Редагування', 'Editing')),
              ],
            ),
          ),
        DfGroup(
          children: [
            for (final f in fields)
              DfRow(
                onTap: () => ui.setFieldOn(key, f, !ui.fieldOn(key, f)),
                body: DfRowText(title: _fieldLabel(f)),
                trailing: DfSwitch(
                  value: ui.fieldOn(key, f),
                  onChanged: (v) => ui.setFieldOn(key, f, v),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
          child: Text(
            tr(
              'Назва й час є завжди. Поля для додавання й редагування налаштовуються окремо.',
              'Title and time are always there. Adding and editing have separate field settings.',
            ),
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: AppTheme.text3,
            ),
          ),
        ),
      ],
    );
  }

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 20, 0, 4),
    child: DfLabel(text),
  );

  String _linksTitle(String v) => v == 'off'
      ? tr('Не показувати', 'Do not show')
      : v.startsWith('lecture')
      ? tr('Лише лекції та власні пари', 'Lectures and own classes only')
      : tr('Усі пари', 'All classes');

  String _linksWhere(String v) => v == 'off'
      ? tr(
          'Ні в застосунку, ні на віджеті',
          'Neither in the app nor on the widget',
        )
      : v.endsWith('_app')
      ? tr('Лише в застосунку', 'In the app only')
      : tr('У застосунку й на віджеті', 'In the app and on the widget');

  String _linksShort(String v) => switch (v) {
    'all_app' => tr('Усі · застосунок', 'All · app'),
    'lecture_everywhere' => tr('Лекції · всюди', 'Lectures · everywhere'),
    'lecture_app' => tr('Лекції · застосунок', 'Lectures · app'),
    'off' => tr('Вимкнено', 'Off'),
    _ => tr('Усі · всюди', 'All · everywhere'),
  };

  String _animLabel(String v) => switch (v) {
    'reduced' => tr('Швидкі', 'Fast'),
    'off' => tr('Вимкнені', 'Off'),
    _ => tr('Повні', 'Full'),
  };

  // ------------------------------------------------------------- sections

  String _soundLabel(String v) => switch (v) {
    'click' => tr('Клік', 'Click'),
    'bell' => tr('Дзвіночок', 'Bell'),
    _ => tr('Без звуку', 'No sound'),
  };

  Widget _lookSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _cap(tr('Розклад дня', 'Day plan')),
      DfSegmented<String>(
        value: ui.planView,
        onChanged: ui.setPlanView,
        items: [
          DfSeg('list', tr('Список', 'List')),
          DfSeg('hours', tr('Сітка годин', 'Hour grid')),
        ],
      ),
      _cap(tr('Колір крапок звичок', 'Habit dot colour')),
      DfSegmented<String>(
        value: ui.gridColor,
        onChanged: ui.setGridColor,
        items: [
          DfSeg('habit', tr('Колір звички', 'Habit colour')),
          DfSeg('accent', tr('Акцент', 'Accent')),
        ],
      ),
    ],
  );

  Widget _feedbackSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _cap(tr('Звук виконання', 'Done sound')),
      DfSegmented<String>(
        value: ui.doneSound,
        onChanged: (v) async {
          await ui.setDoneSound(v);
          await DoneFeedback.done(); // let the user hear it
        },
        items: [
          for (final v in const ['off', 'click', 'bell'])
            DfSeg(v, _soundLabel(v)),
        ],
      ),
      if (_phone) ...[
        _cap(tr('Вібрація при свайпі', 'Vibration on swipe')),
        DfSegmented<String>(
          value: ui.swipeHaptic,
          onChanged: (v) async {
            await ui.setSwipeHaptic(v);
            await DoneFeedback.swipe();
          },
          items: [
            DfSeg('off', tr('Вимк.', 'Off')),
            DfSeg('light', tr('Слабка', 'Light')),
            DfSeg('strong', tr('Сильна', 'Strong')),
          ],
        ),
      ],
    ],
  );

  Widget _iconSection() {
    const icons = [
      ('dark', 'Темна', 'Dark'),
      ('light', 'Світла', 'Light'),
      ('accent', 'Синя', 'Blue'),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final i in icons)
            DfPressable(
              onTap: () async {
                if (ui.appIcon == i.$1) return;
                // Save the choice only when the system took the icon: a
                // failed change must not show a selected icon that is not there.
                final ok = await AppIconService().apply(i.$1);
                if (ok) await ui.setAppIcon(i.$1);
                if (!mounted) return;
                if (ok) {
                  AppToast.showSuccess(
                    context,
                    _android
                        ? tr(
                            'Іконку змінено. Лаунчер оновить її за кілька секунд. Якщо ярлик зник з головного екрана, додайте його знову.',
                            'Icon changed. The launcher updates it in a few seconds. If the shortcut left the home screen, add it again.',
                          )
                        : tr('Іконку вікна змінено.', 'Window icon changed.'),
                  );
                } else {
                  AppToast.showError(
                    context,
                    tr(
                      'Не вдалося змінити іконку',
                      'Could not change the icon',
                    ),
                  );
                }
              },
              child: Column(
                children: [
                  AnimatedContainer(
                    duration: AppMotion.of(context, AppMotion.fast),
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: ui.appIcon == i.$1
                            ? AppTheme.primaryAccent
                            : Colors.transparent,
                        width: 2,
                      ),
                    ),
                    child: Image.asset(
                      'assets/icons/app_icon_${i.$1}.png',
                      width: 56,
                      height: 56,
                      cacheWidth: (56 * MediaQuery.devicePixelRatioOf(context))
                          .round(),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tr(i.$2, i.$3),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ui.appIcon == i.$1
                          ? AppTheme.text
                          : AppTheme.text2,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _switchRow(String title, bool value, ValueChanged<bool> onChanged) =>
      DfPressable(
        onTap: () => onChanged(!value),
        scale: 0.99,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(fontSize: 16, color: AppTheme.text),
                ),
              ),
              DfSwitch(value: value, onChanged: onChanged),
            ],
          ),
        ),
      );

  Widget _doneSection() {
    const sections = [
      (CompleteSection.habits, 'Звички', 'Habits'),
      (CompleteSection.plan, 'План на день', 'Daily plan'),
      (CompleteSection.tasks, 'Задачі', 'Tasks'),
      (CompleteSection.kpiTasks, 'Задачі КПІ', 'KPI tasks'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        DfSegmented<String>(
          value: ui.preset,
          onChanged: ui.setPreset,
          items: [
            DfSeg('swipe', tr('Свайп', 'Swipe')),
            DfSeg('tap', tr('Натискання', 'Tap')),
            DfSeg('custom', tr('Свій вибір', 'Custom')),
          ],
        ),
        AnimatedSize(
          duration: AppMotion.of(context, AppMotion.slow),
          curve: AppMotion.easeOut,
          alignment: Alignment.topCenter,
          child: ui.preset != 'custom'
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    children: [
                      for (final sec in sections)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  tr(sec.$2, sec.$3),
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: AppTheme.text,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 170,
                                child: DfSegmented<CompleteMode>.small(
                                  value: ui.customMode(sec.$1),
                                  onChanged: (m) => ui.setCustomMode(sec.$1, m),
                                  items: [
                                    DfSeg(
                                      CompleteMode.swipe,
                                      tr('Свайп', 'Swipe'),
                                    ),
                                    DfSeg(
                                      CompleteMode.tap,
                                      tr('Натиск', 'Tap'),
                                    ),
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
      ],
    );
  }

  /// List that is reordered by drag: long press on the row, or drag the
  /// handle at once (mouse).
  Widget _reorderable({
    required int count,
    required Key Function(int i) keyOf,
    required Widget Function(int i) row,
    required void Function(int from, int to) onMove,
  }) {
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      padding: EdgeInsets.zero,
      itemCount: count,
      onReorderItem: (from, to) {
        if (to != from) onMove(from, to);
      },
      proxyDecorator: (child, _, _) => Material(
        color: Colors.transparent,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppTheme.surface2,
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 12,
              ),
            ],
          ),
          child: child,
        ),
      ),
      itemBuilder: (_, i) => ReorderableDelayedDragStartListener(
        key: keyOf(i),
        index: i,
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: i,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 8, 8, 8),
                  child: StudyOsSvgIcons.icon(
                    StudyOsSvgIcons.dragHandleSvg,
                    size: 16,
                    color: AppTheme.text3,
                  ),
                ),
              ),
            ),
            Expanded(child: row(i)),
          ],
        ),
      ),
    );
  }

  Widget _eye(bool shown, VoidCallback? onTap) => DfIconButton(
    svg: shown ? StudyOsSvgIcons.eyeSvg : StudyOsSvgIcons.eyeOffSvg,
    small: true,
    tooltip: shown ? tr('Сховати', 'Hide') : tr('Показати', 'Show'),
    color: shown ? AppTheme.text2 : AppTheme.text3,
    onTap: onTap,
  );

  Widget _tabsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tabsList(),
        _cap(tr('Назва вкладки КПІ', 'Name of the KPI tab')),
        TextField(
          controller: _kpiName,
          maxLength: 14,
          textCapitalization: TextCapitalization.characters,
          onChanged: (v) {
            // Saved when typing pauses: each save rebuilds the app shell.
            _kpiNameTimer?.cancel();
            _kpiNameTimer = Timer(
              const Duration(milliseconds: 400),
              () => ui.setKpiTabName(v),
            );
          },
          style: TextStyle(color: AppTheme.text, fontSize: 15),
          decoration: InputDecoration(
            hintText: tr('КПІ', 'KPI'),
            counterText: '',
            isDense: true,
          ),
        ),
        _cap(tr('Підписи внизу', 'Labels at the bottom')),
        DfSegmented<String>(
          value: ui.navLabels,
          onChanged: ui.setNavLabels,
          items: [
            DfSeg('full', tr('Повні назви', 'Full names')),
            DfSeg('icons', tr('Тільки іконки', 'Icons only')),
          ],
        ),
      ],
    );
  }

  Widget _tabsList() {
    final order = ui.tabOrder;
    return _reorderable(
      count: order.length,
      keyOf: (i) => ValueKey('tab_${order[i]}'),
      onMove: (from, to) {
        final list = [...order];
        list.insert(to, list.removeAt(from));
        ui.setTabOrder(list);
      },
      row: (i) {
        final tab = order[i];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _tabName(tab),
                    style: TextStyle(
                      fontSize: 14,
                      color: ui.hiddenTabs.contains(tab)
                          ? AppTheme.text3
                          : AppTheme.text,
                    ),
                  ),
                ),
                DfPressable(
                  tooltip: tr('Колір вкладки', 'Tab color'),
                  onTap: () => setState(
                    () => _accentTab = _accentTab == tab ? null : tab,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ui.tabAccent(tab) == null
                            ? null
                            : _accentColor(ui.tabAccent(tab)!),
                        border: Border.all(
                          color: ui.tabAccent(tab) == null
                              ? AppTheme.lineStrong
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
                _eye(
                  !ui.hiddenTabs.contains(tab),
                  tab == 0
                      ? null
                      : () =>
                            ui.setTabHidden(tab, !ui.hiddenTabs.contains(tab)),
                ),
              ],
            ),
            AnimatedSize(
              duration: AppMotion.of(context, AppMotion.base),
              curve: AppMotion.easeOut,
              alignment: Alignment.topCenter,
              child: _accentTab == tab
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(0, 2, 4, 8),
                      child: _accentRow(tab),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        );
      },
    );
  }

  Widget _accentRow(int tab) {
    final current = ui.tabAccent(tab);
    final ids = [null, ...AppTheme.accents.map((a) => a.id)];
    return LayoutBuilder(
      builder: (context, box) {
        final size = ((box.maxWidth - 6.0 * (ids.length - 1)) / ids.length)
            .clamp(18.0, 28.0);
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final id in ids)
              DfPressable(
                tooltip: id == null
                    ? tr('Як у темі', 'Like the theme')
                    // An id from an older version may be gone: no crash.
                    : AppTheme.accents
                          .firstWhere(
                            (a) => a.id == id,
                            orElse: () => AppTheme.accents.first,
                          )
                          .localizedName,
                onTap: () {
                  ui.setTabAccent(tab, id);
                  setState(() => _accentTab = null);
                },
                child: Container(
                  width: size,
                  height: size,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: current == id
                          ? AppTheme.text2
                          : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: id == null ? AppTheme.surface3 : _accentColor(id),
                    ),
                    child: id == null
                        ? Center(
                            child: StudyOsSvgIcons.icon(
                              StudyOsSvgIcons.closeSvg,
                              size: size * 0.45,
                              color: AppTheme.text3,
                            ),
                          )
                        : null,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _dateSection() {
    final now = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _cap(tr('Початок тижня', 'Week starts')),
        DfSegmented<bool>(
          value: ui.weekStartsSunday,
          onChanged: ui.setWeekStartsSunday,
          items: [
            DfSeg(false, tr('Понеділок', 'Monday')),
            DfSeg(true, tr('Неділя', 'Sunday')),
          ],
        ),
        _cap(tr('Формат дати', 'Date format')),
        DfSegmented<bool>(
          value: ui.numericDates,
          onChanged: ui.setNumericDates,
          items: [
            DfSeg(false, formatShortDate(now, numeric: false)),
            DfSeg(true, formatShortDate(now, numeric: true)),
          ],
        ),
      ],
    );
  }

  Widget _planSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _cap(tr('Тривалість', 'Length')),
        DfSegmented<int>(
          value: ui.defaultDuration,
          onChanged: ui.setDefaultDuration,
          items: [
            for (final m in const [15, 30, 45, 60, 90])
              DfSeg(m, switch (m) {
                60 => tr('1 год', '1 h'),
                90 => tr('1,5 год', '1.5 h'),
                _ => tr('$m хв', '$m m'),
              }),
          ],
        ),
        _cap(tr('Сортування', 'Order')),
        DfSegmented<String>(
          value: ui.taskSort,
          onChanged: ui.setTaskSort,
          items: [
            DfSeg('deadline', tr('Дедлайн', 'Deadline')),
            DfSeg('priority', tr('Пріоритет', 'Priority')),
            DfSeg('created', tr('Додавання', 'Added')),
            DfSeg('manual', tr('Вручну', 'Manual')),
          ],
        ),
        _cap(tr('Ціль дня', 'Day goal')),
        DfSegmented<int>(
          value: ui.dayGoalPercent,
          onChanged: ui.setDayGoalPercent,
          items: [
            for (final v in const [60, 70, 80, 90, 100]) DfSeg(v, '$v%'),
          ],
        ),
      ],
    );
  }

  /// Categories are shared by plan items, tasks and habits.
  Future<void> _addCategory() async {
    final v = _newCategory.text.trim();
    if (v.isEmpty) return;
    if (v.length > 40) {
      AppToast.showError(
        context,
        tr('Назва до 40 символів', 'Name up to 40 characters'),
      );
      return;
    }
    final list = await ItemCategories.load();
    if (list.any((c) => c.toLowerCase() == v.toLowerCase())) {
      if (mounted) {
        AppToast.showError(
          context,
          tr('Така категорія вже є', 'This category exists'),
        );
      }
      return;
    }
    list.add(v);
    await ItemCategories.save(list);
    if (!mounted) return;
    _newCategory.clear();
    await _loadCategories();
  }

  Future<void> _deleteCategory(String c) async {
    // One tap removed it at once before.
    final sure = await AppConfirmDialog.show(
      context,
      title: tr('Видалити категорію «$c»?', 'Delete the category "$c"?'),
      message: tr(
        'Задачі й пункти плану з нею залишаться, але без цієї категорії в списку вибору.',
        'Tasks and plan items with it stay, but it is no longer in the list to pick from.',
      ),
      confirmLabel: tr('Видалити', 'Delete'),
    );
    if (!sure || !mounted) return;
    final list = await ItemCategories.load()
      ..remove(c);
    await ItemCategories.save(list);
    await ItemCategories.setIcon(c, null);
    await _loadCategories();
  }

  Widget _categoriesSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 2),
        if (_categories.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 4, 2, 6),
            child: Text(
              tr(
                'Немає категорій. Вони діють у плані, задачах і звичках.',
                'No categories. They work in plan, tasks and habits.',
              ),
              style: TextStyle(fontSize: 12.5, color: AppTheme.text3),
            ),
          ),
        for (final c in _categories)
          DfPressable(
            onTap: () => _pickEmoji(c),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: Text(
                      ItemCategories.icons[c] ?? '·',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 17, color: AppTheme.text3),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      c,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, color: AppTheme.text),
                    ),
                  ),
                  DfIconButton(
                    svg: StudyOsSvgIcons.trashSvg,
                    small: true,
                    tooltip: tr('Видалити категорію', 'Delete category'),
                    onTap: () => _deleteCategory(c),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _newCategory,
                maxLength: 40,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => _addCategory(),
                style: TextStyle(color: AppTheme.text, fontSize: 14),
                decoration: InputDecoration(
                  isDense: true,
                  counterText: '',
                  hintText: tr('Нова категорія', 'New category'),
                ),
              ),
            ),
            const SizedBox(width: 8),
            DfIconButton(
              svg: StudyOsSvgIcons.plusSvg,
              tooltip: tr('Додати категорію', 'Add category'),
              onTap: _addCategory,
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _pickEmoji(String category) async {
    final picked = await showDfSheet<String>(
      context,
      builder: (ctx) => DfSheetBody(
        title: category,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final e in _emojis)
                DfPressable(
                  onTap: () => Navigator.pop(ctx, e),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: ItemCategories.icons[category] == e
                          ? AppTheme.accentSoft
                          : AppTheme.field,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(e, style: const TextStyle(fontSize: 21)),
                  ),
                ),
            ],
          ),
          DfButton(
            label: tr('Без значка', 'No icon'),
            kind: DfButtonKind.secondary,
            expand: true,
            onTap: () => Navigator.pop(ctx, ''),
          ),
        ],
      ),
    );
    if (picked == null) return;
    await ItemCategories.setIcon(category, picked);
    if (mounted) setState(() {});
  }

  String _classViewShort(UiPrefsService ui) {
    final parts = [
      if (ui.showRoom) tr('кабінет', 'room'),
      if (ui.showTeacher) tr('ПІБ', 'teacher'),
    ];
    if (parts.isEmpty) return tr('Лише назва', 'Name only');
    final hidden = ui.showTeacher ? ui.hiddenTeachers.length : 0;
    return [
      parts.join(', '),
      if (hidden > 0) tr('приховано $hidden', '$hidden hidden'),
    ].join(' · ');
  }

  /// The group's schedule (all subjects), loaded once for the teacher list.
  Future<Map<String, Map<String, Set<String>>>>? _teachersFuture;

  /// The group the teacher list was loaded for: a new group loads it again.
  String? _teachersGroup;

  /// Every teacher of the group's schedule, by subject. A switched-off
  /// teacher's name is not shown in the schedule; the pairs stay.
  Widget _teachersList(UiPrefsService ui) {
    final group = SettingsService().cachedSettings.groupId;
    if (group != _teachersGroup) {
      _teachersGroup = group;
      _teachersFuture = null;
    }
    _teachersFuture ??= KpiScheduleService()
        .fetchSchedule(includeHidden: true)
        .then(KpiScheduleService.teachersBySubject);
    return FutureBuilder<Map<String, Map<String, Set<String>>>>(
      future: _teachersFuture,
      builder: (context, snap) {
        final bySubject = snap.data ?? const {};
        if (snap.connectionState != ConnectionState.done) {
          return _cap(tr('Завантаження викладачів…', 'Loading teachers…'));
        }
        // A failed load is not "no group": offer to try again.
        if (snap.hasError) {
          return DfPressable(
            onTap: () => setState(() => _teachersFuture = null),
            child: _cap(
              tr(
                'Не вдалося завантажити викладачів. Натисніть, щоб спробувати ще раз.',
                'Could not load the teachers. Tap to try again.',
              ),
            ),
          );
        }
        if (bySubject.isEmpty) {
          return _cap(
            tr(
              'Оберіть групу КПІ в налаштуваннях, щоб побачити викладачів.',
              'Choose a KPI group in Settings to see the teachers.',
            ),
          );
        }
        final subjects = bySubject.keys.toList()..sort();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _cap(
              tr(
                'Чиї ПІБ показувати в розкладі',
                'Whose names to show in the schedule',
              ),
            ),
            for (final subj in subjects) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
                child: Text(
                  subj,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.text2,
                  ),
                ),
              ),
              DfGroup(
                children: [
                  for (final who in (bySubject[subj]!.keys.toList()..sort()))
                    DfRow(
                      key: ValueKey('teacher_${subj}_$who'),
                      onTap: () => _setTeacher(ui, who, !ui.teacherShown(who)),
                      body: DfRowText(
                        title: who,
                        titleSize: 14,
                        titleLines: 2,
                        subtitle: (bySubject[subj]![who]!.toList()..sort())
                            .join(', '),
                      ),
                      trailing: DfSwitch(
                        value: ui.teacherShown(who),
                        onChanged: (v) => _setTeacher(ui, who, v),
                      ),
                    ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }

  Future<void> _setTeacher(UiPrefsService ui, String who, bool shown) async {
    await ui.setTeacherShown(who, shown);
    await AndroidWidgetService().updateScheduleWidget();
  }

  Widget _habitsSection() {
    const levels = [(3, '1–6'), (12, '7–29'), (45, '30–99'), (128, '100+')];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _switchRow(
          tr('Колір звичок при свайпі', 'Habit colour in swipe mode'),
          ui.habitTint,
          ui.setHabitTint,
        ),
        _switchRow(tr('Серії', 'Streaks'), ui.showStreaks, ui.setShowStreaks),
        AnimatedSize(
          duration: AppMotion.of(context, AppMotion.base),
          curve: AppMotion.easeOut,
          alignment: Alignment.topCenter,
          child: !ui.showStreaks
              ? const SizedBox(width: double.infinity)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 6),
                    // Streak levels: the chip color grows with the streak.
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        for (final l in levels)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              DfStreak(
                                days: l.$1,
                                force: true,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                l.$2,
                                style: dfNum(
                                  size: 12,
                                  weight: FontWeight.w400,
                                  color: AppTheme.text3,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                    _cap(tr('Показувати від', 'Show from')),
                    DfSegmented<int>(
                      value: ui.streakMin,
                      onChanged: ui.setStreakMin,
                      items: [
                        for (final d in const [0, 1, 3, 7])
                          DfSeg(
                            d,
                            d == 0
                                ? tr('Завжди', 'Always')
                                : tr('$d дн', '$d d'),
                          ),
                      ],
                    ),
                  ],
                ),
        ),
        _cap(tr('Набори звичок', 'Habit sets')),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            // One source of packs: the service (ids cannot drift apart).
            for (final p in HabitsStorageService.presetPacks)
              DfChip(
                label: tr(p.uk, p.en),
                leading: StudyOsSvgIcons.icon(
                  StudyOsSvgIcons.plusSvg,
                  size: 13,
                  color: AppTheme.text2,
                ),
                onTap: () => _addPack(p.id, tr(p.uk, p.en)),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _addPack(String id, String name) async {
    final service = HabitsStorageService();
    // Active habits only: an archived preset habit comes back (the upsert
    // unarchives it), as in Habits → Presets.
    final existing = service.activeHabits
        .map((h) => h.title.trim().toLowerCase())
        .toSet();
    var added = 0;
    for (final h in HabitsStorageService.getPresetPack(id)) {
      if (existing.contains(h.title.trim().toLowerCase())) continue;
      await service.upsertHabitWithDeduplication(h);
      added++;
    }
    if (!mounted) return;
    AppToast.showSuccess(
      context,
      added == 0
          ? tr('Ці звички вже є', 'These habits already exist')
          : tr(
              '«$name»: додано $added ${ukPlural(added, 'звичку', 'звички', 'звичок')}',
              '"$name": added $added ${enPlural(added, 'habit', 'habits')}'),
    );
  }

  Widget _cardsSection() {
    final order = ui.analyticsOrder;
    return _reorderable(
      count: order.length,
      keyOf: (i) => ValueKey('card_${order[i]}'),
      onMove: (from, to) {
        final list = [...order];
        list.insert(to, list.removeAt(from));
        ui.setAnalyticsOrder(list);
      },
      row: (i) => Row(
        children: [
          Expanded(
            child: Text(
              _cardName(order[i]),
              style: TextStyle(
                fontSize: 14,
                color: ui.analyticsHidden.contains(order[i])
                    ? AppTheme.text3
                    : AppTheme.text,
              ),
            ),
          ),
          _eye(
            !ui.analyticsHidden.contains(order[i]),
            () => ui.setAnalyticsHidden(
              order[i],
              !ui.analyticsHidden.contains(order[i]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _ioSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: DfButton(
                small: true,
                kind: DfButtonKind.secondary,
                svg: StudyOsSvgIcons.copySvg,
                label: tr('Копіювати', 'Copy'),
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: ui.exportJson()));
                  if (mounted) {
                    AppToast.showSuccess(context, tr('Скопійовано', 'Copied'));
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DfButton(
                small: true,
                kind: DfButtonKind.secondary,
                svg: StudyOsSvgIcons.pasteSvg,
                label: tr('Вставити', 'Paste'),
                onTap: _import,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _import() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    // It replaces tabs, quiet hours, notifications and the look at once.
    final sure = await AppConfirmDialog.show(
      context,
      title: tr('Замінити налаштування?', 'Replace settings?'),
      message: tr(
        'Вкладки, тихі години, сповіщення й вигляд зміняться на ті, що в буфері.',
        'Tabs, quiet hours, notifications and the look change to the ones in the clipboard.',
      ),
      confirmLabel: tr('Замінити', 'Replace'),
    );
    if (!sure || !mounted) return;
    final n = await ui.importJson(data?.text ?? '');
    if (!mounted) return;
    if (n < 0) {
      AppToast.showError(
        context,
        tr(
          'У буфері немає налаштувань Fiveam',
          'No Fiveam settings in the clipboard',
        ),
      );
      return;
    }
    if (AlarmService.isReady) {
      await AlarmService().scheduleGoalReminders();
      // Notification switches and quiet hours may have changed: planned
      // reminders must follow them.
      TasksStorageService().resyncAlarms();
      HabitsStorageService().resyncReminders();
    }
    if (!mounted) return;
    AppToast.showSuccess(context, tr('Застосовано: $n', 'Applied: $n'));
  }
}

/// Quiet hours and sound/vibration per notification kind.
class NotifyExtrasPanel extends StatefulWidget {
  const NotifyExtrasPanel({super.key});

  @override
  State<NotifyExtrasPanel> createState() => _NotifyExtrasPanelState();
}

class _NotifyExtrasPanelState extends State<NotifyExtrasPanel> {
  UiPrefsService get ui => UiPrefsService();

  Future<void> _pick(bool from) async {
    final cur = from ? ui.quietFrom : ui.quietTo;
    final t = await CupertinoWheelTimePicker.show(
      context,
      initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60),
      title: from ? tr('Тиша з', 'Quiet from') : tr('Тиша до', 'Quiet until'),
    );
    if (t == null) return;
    final m = t.hour * 60 + t.minute;
    await (from ? ui.setQuiet(from: m) : ui.setQuiet(to: m));
    _resyncReminders();
  }

  /// Reminders skipped or planned under the old quiet hours follow the new
  /// ones at once (scheduling checks quiet hours).
  void _resyncReminders() {
    TasksStorageService().resyncAlarms();
    HabitsStorageService().resyncReminders();
  }

  @override
  Widget build(BuildContext context) {
    const kinds = [
      (NotifyKind.plan, 'План на день', 'Daily plan'),
      (NotifyKind.habits, 'Звички', 'Habits'),
      (NotifyKind.kpiDeadlines, 'Дедлайни КПІ', 'KPI deadlines'),
      (NotifyKind.weeklyGoal, 'Ціль на тиждень', 'Weekly goal'),
      (NotifyKind.monthlyGoal, 'Ціль на місяць', 'Monthly goal'),
    ];
    Widget head(String t) => SizedBox(
      width: 76,
      child: Text(
        t,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppTheme.text2,
        ),
      ),
    );
    Widget cell(String label, bool value, VoidCallback onTap) => SizedBox(
      width: 76,
      child: Center(
        child: Semantics(
          label: label,
          child: DfCheckbox(value: value, size: 22, onTap: onTap),
        ),
      ),
    );
    Widget time(String label, int minutes, bool from) => Expanded(
      child: DfPressable(
        onTap: () => _pick(from),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            color: AppTheme.surface2,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(fontSize: 13, color: AppTheme.text2),
              ),
              const SizedBox(height: 2),
              Text(hhmmFromMinutes(minutes), style: dfNum(size: 24)),
            ],
          ),
        ),
      ),
    );
    return ListenableBuilder(
      listenable: ui,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DfLabel(tr('Звук і вібрація', 'Sound and vibration')),
          const SizedBox(height: 8),
          DfCard(
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 4),
            child: Column(
              children: [
                Row(
                  children: [
                    const Spacer(),
                    head(tr('Звук', 'Sound')),
                    head(tr('Вібрація', 'Vibration')),
                  ],
                ),
                for (final k in kinds)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr(k.$2, k.$3),
                          style: TextStyle(
                            fontSize: 16,
                            color: ui.notifies(k.$1)
                                ? AppTheme.text
                                : AppTheme.text3,
                          ),
                        ),
                      ),
                      cell(
                        '${tr(k.$2, k.$3)}, ${tr('звук', 'sound')}',
                        ui.sound(k.$1),
                        () => ui.setSound(k.$1, !ui.sound(k.$1)),
                      ),
                      cell(
                        '${tr(k.$2, k.$3)}, ${tr('вібрація', 'vibration')}',
                        ui.vibrate(k.$1),
                        () => ui.setVibrate(k.$1, !ui.vibrate(k.$1)),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          DfLabel(tr('Тихі години', 'Quiet hours')),
          const SizedBox(height: 8),
          DfCard(
            child: Column(
              children: [
                DfRow(
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                  onTap: () async {
                    await ui.setQuiet(on: !ui.quietOn);
                    _resyncReminders();
                  },
                  body: DfRowText(
                    title: tr('Тиша', 'Quiet'),
                    subtitle: tr(
                      'Сповіщення не показуються',
                      'No notifications are shown',
                    ),
                  ),
                  trailing: DfSwitch(
                    value: ui.quietOn,
                    onChanged: (v) async {
                      await ui.setQuiet(on: v);
                      _resyncReminders();
                    },
                  ),
                ),
                AnimatedSize(
                  duration: AppMotion.of(context, AppMotion.base),
                  curve: AppMotion.easeOut,
                  alignment: Alignment.topCenter,
                  child: !ui.quietOn
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                          child: Row(
                            children: [
                              time(tr('З', 'From'), ui.quietFrom, true),
                              const SizedBox(width: 8),
                              time(tr('До', 'Until'), ui.quietTo, false),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// Settings → Sync: keep app settings the same on all devices.
class SettingsSyncRow extends StatefulWidget {
  const SettingsSyncRow({super.key});

  @override
  State<SettingsSyncRow> createState() => _SettingsSyncRowState();
}

class _SettingsSyncRowState extends State<SettingsSyncRow> {
  bool _on = true;

  @override
  void initState() {
    super.initState();
    CloudKvService().enabled.then((v) {
      if (mounted) setState(() => _on = v);
    });
  }

  Future<void> _set(bool v) async {
    setState(() => _on = v);
    await CloudKvService().setEnabled(v);
  }

  @override
  Widget build(BuildContext context) {
    return DfRow(
      onTap: () => _set(!_on),
      body: DfRowText(
        title: tr('Налаштування', 'Settings'),
        subtitle: tr(
          'Однакові на телефоні й комп\'ютері',
          'The same on phone and computer',
        ),
      ),
      trailing: DfSwitch(value: _on, onChanged: _set),
    );
  }
}
