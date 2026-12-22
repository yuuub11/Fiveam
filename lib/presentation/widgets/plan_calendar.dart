import '../../data/services/settings_service.dart';
import '../../data/services/ui_prefs_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/logical_date_helper.dart';
import '../../data/services/external_calendar_service.dart';
import '../../domain/models/google_calendar_event_item.dart';
import 'app_confirm_dialog.dart';
import 'app_toast.dart';
import 'calendar_target_prompt.dart';
import 'cupertino_wheel_time_picker.dart';
import 'df_ui.dart';
import 'study_os_svg_icons.dart';
import '../../core/utils/time_format.dart';
import '../../core/localization/date_names.dart';

const _enMonths = DateNames.enMonths;
const _ukMonthsGen = DateNames.ukMonthsGen;
const _ukWd = DateNames.ukWeekdays;
const _enWd = DateNames.enWeekdaysMin;

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
String _monthName(int m) => DateNames.month(m);
String _dayLabel(DateTime d) => tr(
  '${d.day} ${_ukMonthsGen[d.month - 1]}',
  '${_enMonths[d.month - 1]} ${d.day}',
);

const _ukWdLong = DateNames.ukWeekdaysLong;
const _enWdLong = DateNames.enWeekdaysLong;

Color _onColor(Color c) =>
    c.computeLuminance() > 0.55 ? const Color(0xFF16181B) : Colors.white;

Color _eventColor(GoogleCalendarEventItem e) =>
    e.colorValue != null ? Color(e.colorValue!) : AppTheme.accent;

/// Month pill next to the "План" title. Opens the full-screen calendar.
class PlanCalendarButton extends StatelessWidget {
  const PlanCalendarButton({super.key});

  @override
  Widget build(BuildContext context) {
    final now = LogicalDateHelper.currentLogicalDate();
    // A narrow phone or a large font keeps the icon only.
    final m = MediaQuery.of(context);
    final word =
        m.size.width >= 380 && m.textScaler.scale(10) <= 11.5 ||
        dfIsDesktop(context);
    return DfPressable(
      onTap: () => openCalendarPopup(context),
      borderRadius: BorderRadius.circular(12),
      tooltip: tr('Календар', 'Calendar'),
      minTouch: 48,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: AppTheme.surface2,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StudyOsSvgIcons.icon(
              StudyOsSvgIcons.calendarSvg,
              size: 16,
              color: AppTheme.text2,
            ),
            if (word) const SizedBox(width: 7),
            if (word) Text(
              _monthName(now.month),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
                color: AppTheme.text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Centered popup with the calendar's fade + soft scale animation.
Future<T?> showDfPopup<T>(BuildContext context, WidgetBuilder builder) =>
    _popup<T>(context, builder);

/// Popup route used by the calendar and the day view: fade + soft scale.
Future<T?> _popup<T>(BuildContext context, WidgetBuilder builder) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: AppTheme.scrim,
    transitionDuration: AppMotion.sheet,
    pageBuilder: (ctx, _, _) =>
        Material(type: MaterialType.transparency, child: builder(ctx)),
    transitionBuilder: (_, anim, _, child) {
      // One curve per route (df_ui routeCurve), not a new one per rebuild.
      final a = routeCurve(anim);
      return FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1).animate(a),
          child: child,
        ),
      );
    },
  );
}

/// Opens the month calendar with the user's Google / phone events.
Future<void> openCalendarPopup(BuildContext context) =>
    _popup(context, (_) => const _CalendarPopup());

class _CalendarPopup extends StatefulWidget {
  const _CalendarPopup();

  @override
  State<_CalendarPopup> createState() => _CalendarPopupState();
}

class _CalendarPopupState extends State<_CalendarPopup> {
  final _svc = ExternalCalendarService();
  DateTime _month = DateTime(
    LogicalDateHelper.currentLogicalDate().year,
    LogicalDateHelper.currentLogicalDate().month,
  );
  int _dir = 1;

  String get _monthKey => '${_month.year}-${_month.month}';

  @override
  void initState() {
    super.initState();
    _svc.addListener(_onChange);
    _svc.ensureMonth(_month, force: true);
  }

  @override
  void dispose() {
    _svc.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  void _shift(int step) {
    setState(() {
      _dir = step.sign;
      _month = DateTime(_month.year, _month.month + step);
    });
    _svc.ensureMonth(_month);
  }

  void _toToday() {
    final now = LogicalDateHelper.currentLogicalDate();
    final m = DateTime(now.year, now.month);
    if (m == _month) return;
    setState(() {
      _dir = m.isBefore(_month) ? -1 : 1;
      _month = m;
    });
    _svc.ensureMonth(_month);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final desk = dfIsDesktop(context);
    // Room around the card: a tap there closes the calendar.
    final pad = desk ? 40.0 : 26.0;
    final vpad = desk ? 40.0 : 44.0;
    final now = LogicalDateHelper.currentLogicalDate();
    final isThisMonth = _month.year == now.year && _month.month == now.month;
    final weekOrder = UiPrefsService().weekOrder;
    final title = _month.year == now.year
        ? _monthName(_month.month)
        : '${_monthName(_month.month)} ${_month.year}';

    return Padding(
      padding: EdgeInsets.fromLTRB(
        pad,
        mq.padding.top + vpad,
        pad,
        mq.padding.bottom + vpad,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980, maxHeight: 820),
          child: Container(
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppTheme.line),
            ),
            clipBehavior: Clip.antiAlias,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 8),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: DfSwitcher(
                              child: Text(
                                title,
                                key: ValueKey(title),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.5,
                                  color: AppTheme.text,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          // Mounted only while loading: a hidden spinner
                          // still asked for a frame on every vsync.
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: _svc.loading
                                ? CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: AppTheme.text3,
                                  )
                                : null,
                          ),
                        ],
                      ),
                    ),
                    if (!isThisMonth) ...[
                      DfLink(tr('Сьогодні', 'Today'), onTap: _toToday),
                      const SizedBox(width: 4),
                    ],
                    DfIconButton(
                      svg: StudyOsSvgIcons.backSvg,
                      small: true,
                      tooltip: tr('Попередній місяць', 'Previous month'),
                      onTap: () => _shift(-1),
                    ),
                    DfIconButton(
                      svg: StudyOsSvgIcons.chevronRightSvg,
                      small: true,
                      tooltip: tr('Наступний місяць', 'Next month'),
                      onTap: () => _shift(1),
                    ),
                    DfIconButton(
                      svg: StudyOsSvgIcons.closeSvg,
                      small: true,
                      tooltip: tr('Закрити', 'Close'),
                      onTap: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (var i = 0; i < 7; i++)
                      Expanded(
                        child: Center(
                          child: Text(
                            tr(
                              _ukWd[weekOrder[i]],
                              _enWd[weekOrder[i]],
                            ),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color:
                                  isThisMonth &&
                                      now.weekday == weekOrder[i] + 1
                                  ? AppTheme.accent
                                  : AppTheme.text3,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragEnd: (d) {
                      final v = d.primaryVelocity ?? 0;
                      if (v.abs() > 200) _shift(v < 0 ? 1 : -1);
                    },
                    child: AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.slide),
                      switchInCurve: AppMotion.easeOut,
                      switchOutCurve: Curves.easeIn,
                      transitionBuilder: (child, anim) {
                        final incoming = child.key == ValueKey(_monthKey);
                        return FadeTransition(
                          opacity: anim,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: Offset(
                                (incoming ? 0.08 : -0.08) * _dir,
                                0,
                              ),
                              end: Offset.zero,
                            ).animate(anim),
                            child: child,
                          ),
                        );
                      },
                      child: KeyedSubtree(
                        key: ValueKey(_monthKey),
                        child: _grid(),
                      ),
                    ),
                  ),
                ),
                _issueBar(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Only the days of the shown month; other cells stay empty.
  Widget _grid() {
    final first = DateTime(_month.year, _month.month, 1);
    final lead = UiPrefsService().weekLead(first);
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final rows = ((lead + days) / 7).ceil();
    final logicalToday = LogicalDateHelper.currentLogicalDate();
    return LayoutBuilder(
      builder: (context, box) {
        const chipH = 16.0, gap = 2.0, head = 26.0;
        // Each row gets maxHeight / rows minus vertical padding (2+2 + 5+3 = 12).
        final cellContentH = (box.maxHeight / rows) - 12.0;
        final fit = ((cellContentH - head) / (chipH + gap))
            .floor()
            .clamp(0, 99);
        final cells = <Widget>[];
        for (var r = 0; r < rows; r++) {
          final row = <Widget>[];
          for (var c = 0; c < 7; c++) {
            final n = r * 7 + c - lead + 1;
            row.add(
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: n < 1 || n > days
                      ? const SizedBox.shrink()
                      : _cell(
                          DateTime(_month.year, _month.month, n),
                          logicalToday,
                          fit,
                        ),
                ),
              ),
            );
          }
          cells.add(
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: row,
              ),
            ),
          );
        }
        return Column(children: cells);
      },
    );
  }

  Widget _cell(DateTime d, DateTime logicalToday, int fit) {
    final today = _sameDay(d, logicalToday);
    final events = _svc.eventsOn(d);
    const gap = 2.0;
    final overflow = events.length > fit;
    final shown = overflow ? (fit - 1).clamp(0, 99) : events.length;
    // Screen readers: the date and how many events it has (no hover
    // tooltip on every cell).
    return Semantics(
      label: '${_dayLabel(d)}, ${tr('подій', 'events')}: ${events.length}',
      child: DfPressable(
        onTap: () => _openDay(context, d),
        scale: 0.96,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          decoration: BoxDecoration(
            color: AppTheme.bg,
            borderRadius: BorderRadius.circular(10),
          ),
          padding: const EdgeInsets.fromLTRB(2, 5, 2, 3),
          child: Column(
            children: [
              Container(
                height: 22,
                constraints: const BoxConstraints(minWidth: 26),
                padding: const EdgeInsets.symmetric(horizontal: 5),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: today ? AppTheme.accentFill : Colors.transparent,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Text(
                  '${d.day}',
                  style: dfNum(
                    size: 13.5,
                    color: today ? AppTheme.accentFg : AppTheme.text,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              for (var i = 0; i < shown; i++) ...[
                _chip(events[i]),
                const SizedBox(height: gap),
              ],
              if (overflow && fit > 0)
                Text(
                  '+${events.length - shown}',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.text2,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(GoogleCalendarEventItem e) {
    final c = _eventColor(e);
    return Container(
      height: 16,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        e.summary,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.1,
          fontWeight: FontWeight.w500,
          color: _onColor(c),
        ),
      ),
    );
  }

  Future<void> _connectGoogle() async {
    final t = await applyCalendarTarget(context, 'google');
    if (t != null) await _svc.ensureMonth(_month, force: true);
  }

  /// One short line when events cannot be shown; nothing when sync is off.
  Widget _issueBar() {
    String? text;
    String action = '';
    VoidCallback? onTap;
    switch (_svc.issue) {
      case CalendarIssue.needsSignIn:
        text = tr(
          'Увійдіть у Google, щоб бачити події',
          'Sign in to Google to see events',
        );
        action = tr('Увійти', 'Sign in');
        onTap = _connectGoogle;
      case CalendarIssue.noPermission:
        text = tr('Немає доступу до календаря', 'No calendar access');
        action = tr('Дозволити', 'Allow');
        onTap = () => _svc.ensureMonth(_month, force: true);
      case CalendarIssue.unsupported:
        text = tr(
          'Календар телефону тут недоступний',
          'Phone calendar unavailable here',
        );
        action = 'Google';
        onTap = _connectGoogle;
      case CalendarIssue.error:
        text = tr('Не вдалося завантажити події', 'Could not load events');
        action = tr('Повторити', 'Retry');
        onTap = () => _svc.ensureMonth(_month, force: true);
      case CalendarIssue.off:
        // Cloud sign-in does not connect the calendar: offer it here.
        text = tr(
          'Google Календар не підключено',
          'Google Calendar is not connected',
        );
        action = tr('Підключити', 'Connect');
        onTap = _connectGoogle;
      case CalendarIssue.none:
        text = null;
    }
    return AnimatedSize(
      duration: AppMotion.of(context, AppMotion.slow),
      curve: AppMotion.easeOut,
      child: text == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 2, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      text,
                      style: TextStyle(fontSize: 13, color: AppTheme.text2),
                    ),
                  ),
                  const SizedBox(width: 10),
                  DfButton(
                    label: action,
                    small: true,
                    kind: DfButtonKind.secondary,
                    onTap: onTap,
                  ),
                ],
              ),
            ),
    );
  }
}

/// Day popup: events of one day and "+" to add a new one.
Future<void> _openDay(BuildContext context, DateTime day) =>
    _popup(context, (_) => _DayPopup(day: day));

/// Adds an event to the connected calendar (Settings → Sync).
Future<void> addCalendarEvent(BuildContext context, DateTime day) async {
  if (ExternalCalendarService().source == CalendarSource.none) {
    // No calendar yet: connect Google right here, then add the event.
    final t = await applyCalendarTarget(context, 'google');
    if (t == null || !context.mounted) return;
  }
  await openEventEditor(context, day: day);
}

class _DayPopup extends StatefulWidget {
  final DateTime day;
  const _DayPopup({required this.day});

  @override
  State<_DayPopup> createState() => _DayPopupState();
}

class _DayPopupState extends State<_DayPopup> {
  final _svc = ExternalCalendarService();

  @override
  void initState() {
    super.initState();
    _svc.addListener(_onChange);
  }

  @override
  void dispose() {
    _svc.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.day;
    final events = _svc.eventsOn(d);
    final mq = MediaQuery.of(context);
    return Center(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          mq.padding.top + 16,
          16,
          mq.padding.bottom + 16,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 440,
            maxHeight: mq.size.height * 0.72,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: AppTheme.elev,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppTheme.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr(
                                _ukWdLong[d.weekday - 1],
                                _enWdLong[d.weekday - 1],
                              ),
                              style: TextStyle(
                                fontSize: 13,
                                color: AppTheme.text3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _dayLabel(d),
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.4,
                                color: AppTheme.text,
                              ),
                            ),
                          ],
                        ),
                      ),
                      DfIconButton(
                        svg: StudyOsSvgIcons.plusSvg,
                        filled: true,
                        tooltip: tr('Нова подія', 'New event'),
                        onTap: () => addCalendarEvent(context, d),
                      ),
                      const SizedBox(width: 4),
                      DfIconButton(
                        svg: StudyOsSvgIcons.closeSvg,
                        tooltip: tr('Закрити', 'Close'),
                        onTap: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: AnimatedSize(
                    duration: AppMotion.of(context, AppMotion.slow),
                    curve: AppMotion.easeOut,
                    alignment: Alignment.topCenter,
                    child: events.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(18, 6, 18, 22),
                            child: Text(
                              tr('Подій немає', 'No events'),
                              style: TextStyle(
                                fontSize: 14,
                                color: AppTheme.text3,
                              ),
                            ),
                          )
                        : SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                            child: DfAnimatedColumn<GoogleCalendarEventItem>(
                              items: events,
                              idOf: (e) => '${e.calendarId}/${e.id}',
                              itemBuilder: (_, e) => _row(e),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(GoogleCalendarEventItem e) {
    final day = widget.day;
    // An event without a start (bad cache data) is shown on this day.
    final s = e.start ?? day;
    final end = e.end ?? s;
    final allDay = e.isAllDay || (!_sameDay(s, day) && !_sameDay(end, day));
    final from = _sameDay(s, day) ? hhmmOf(s) : '…';
    final to = _sameDay(end, day) ? hhmmOf(end) : '…';
    final time = allDay ? tr('Весь день', 'All day') : '$from – $to';
    final place = (e.location ?? '').trim();
    return DfRow(
      onTap: () => openEventEditor(context, day: day, event: e),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      leading: Container(
        width: 4,
        height: 36,
        decoration: BoxDecoration(
          color: _eventColor(e),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      body: DfRowText(
        title: e.summary,
        subtitle: place.isEmpty ? time : '$time · $place',
        titleLines: 2,
        subtitleLines: 1,
      ),
    );
  }
}

/// Opens the create/edit window (Google Calendar layout). Saves two-way.
Future<void> openEventEditor(
  BuildContext context, {
  required DateTime day,
  GoogleCalendarEventItem? event,
}) {
  return _popup(context, (_) => _EventEditor(day: day, event: event));
}

const _ukWdShort = DateNames.ukWeekdays;
const _ukMonShort = DateNames.ukMonthsAbbr;
const _enMonShort = DateNames.enMonthsShort;

/// "Пт, 20 лист. 2026" like Google Calendar.
String _longDate(DateTime d) => tr(
  '${_ukWdShort[d.weekday - 1]}, ${d.day} ${_ukMonShort[d.month - 1]} ${d.year}',
  '${_enWd[d.weekday - 1]}, ${_enMonShort[d.month - 1]} ${d.day}, ${d.year}',
);

String _reminderLabel(int m) {
  if (m == 0) return tr('В час події', 'At the start');
  if (m % 1440 == 0) {
    final d = m ~/ 1440;
    return tr('За $d дн.', '$d day${d == 1 ? '' : 's'} before');
  }
  if (m % 60 == 0) {
    final h = m ~/ 60;
    return tr('За $h год', '$h hour${h == 1 ? '' : 's'} before');
  }
  return tr('За $m хв', '$m ${enPlural(m, 'minute', 'minutes')} before');
}

String _repeatLabel(String? r, DateTime d) => switch (r) {
  'daily' => tr('Щодня', 'Every day'),
  'weekly' => tr(
    'Щотижня (${_ukWdLong[d.weekday - 1].toLowerCase()})',
    'Every week on ${_enWdLong[d.weekday - 1]}',
  ),
  'monthly' => tr('Щомісяця (${d.day} числа)', 'Every month on day ${d.day}'),
  'yearly' => tr('Щороку (${_dayLabel(d)})', 'Every year on ${_dayLabel(d)}'),
  _ => tr('Не повторюється', 'Does not repeat'),
};

class _EventEditor extends StatefulWidget {
  final DateTime day;
  final GoogleCalendarEventItem? event;
  const _EventEditor({required this.day, this.event});

  @override
  State<_EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends State<_EventEditor> {
  late final TextEditingController _title;
  late final TextEditingController _place;
  late final TextEditingController _notes;
  final _guest = TextEditingController();
  final _shake = GlobalKey<DfShakeState>();
  late DateTime _startDate;
  late DateTime _endDate;
  late TimeOfDay _start;
  late TimeOfDay _end;
  late bool _allDay;
  String? _repeat;
  late List<String> _guests;
  bool _addMeet = false;
  List<int>? _reminders;
  String? _colorId;
  bool _busy = false;

  GoogleCalendarEventItem? get _e => widget.event;
  bool get _readOnly => _e?.readOnly ?? false;
  bool get _google => ExternalCalendarService().source == CalendarSource.google;
  bool get _instance => _e?.recurringEventId != null;

  @override
  void initState() {
    super.initState();
    final e = _e;
    _title = TextEditingController(text: e?.summary ?? '');
    _place = TextEditingController(text: e?.location ?? '');
    _notes = TextEditingController(text: e?.description ?? '');
    _allDay = e?.isAllDay ?? false;
    _repeat = e?.repeat;
    _guests = [...?e?.attendees];
    // A new event reminds like the app: Settings → Notifications.
    _reminders = e == null
        ? [SettingsService().cachedSettings.alarmLeadMinutes]
        : (e.reminders == null ? null : [...e.reminders!]);
    _colorId = e?.colorId;
    if (e?.start != null) {
      final s = e!.start!;
      var end = e.end ?? s.add(const Duration(hours: 1));
      // All-day end from the API is exclusive: show the last day.
      if (_allDay && end.isAfter(s)) {
        // A calendar day back (a DST day has 23 or 25 hours).
        end = DateTime(end.year, end.month, end.day - 1, end.hour, end.minute);
      }
      _startDate = _dateOnly(s);
      _endDate = _dateOnly(end);
      _start = TimeOfDay.fromDateTime(s);
      _end = TimeOfDay.fromDateTime(end);
    } else {
      _startDate = _dateOnly(widget.day);
      final now = TimeOfDay.now();
      _start = CupertinoWheelTimePicker.snapToNextHour(now);
      // After 23:00 the next full hour is 00:00 of the next day.
      if (_start.hour * 60 + _start.minute < now.hour * 60 + now.minute) {
        _startDate = LogicalDateHelper.addDays(_startDate, 1);
      }
      _endDate = _startDate;
      _end = CupertinoWheelTimePicker.addOneHour(_start);
      if (_end.hour < _start.hour) {
        _endDate = LogicalDateHelper.addDays(_endDate, 1);
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    _notes.dispose();
    _guest.dispose();
    super.dispose();
  }

  DateTime get _startDt => DateTime(
    _startDate.year,
    _startDate.month,
    _startDate.day,
    _start.hour,
    _start.minute,
  );
  DateTime get _endDt => DateTime(
    _endDate.year,
    _endDate.month,
    _endDate.day,
    _end.hour,
    _end.minute,
  );

  Future<DateTime?> _pickDate(DateTime initial) {
    // An event outside 2000..2100 (imported) must not crash the picker.
    final minD = DateTime(2000), maxD = DateTime(2100);
    return showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: initial.isBefore(minD) ? initial : minD,
      lastDate: initial.isAfter(maxD) ? initial : maxD,
    );
  }

  Future<void> _pickStartDate() async {
    final d = await _pickDate(_startDate);
    if (d == null || !mounted) return;
    // Keep the length of the event, like Google Calendar.
    // Whole calendar days, not hours: a shift over a DST change would
    // otherwise land the end date one day early.
    final shiftDays = LogicalDateHelper.daysBetween(_startDate, d);
    setState(() {
      _startDate = d;
      _endDate = DateTime(
        _endDate.year,
        _endDate.month,
        _endDate.day + shiftDays,
      );
    });
  }

  Future<void> _pickEndDate() async {
    final d = await _pickDate(_endDate);
    if (d == null || !mounted) return;
    setState(() => _endDate = d.isBefore(_startDate) ? _startDate : d);
  }

  Future<void> _pickTime(bool start) async {
    final t = await CupertinoWheelTimePicker.show(
      context,
      initialTime: start ? _start : _end,
      title: start ? tr('Початок', 'Start') : tr('Кінець', 'End'),
    );
    if (t == null || !mounted) return;
    setState(() {
      if (start) {
        final len = _endDt.difference(_startDt);
        _start = t;
        final newEnd = _startDt.add(
          len.isNegative ? const Duration(hours: 1) : len,
        );
        _endDate = _dateOnly(newEnd);
        _end = TimeOfDay.fromDateTime(newEnd);
      } else {
        _end = t;
        if (!_endDt.isAfter(_startDt)) {
          // Ends after midnight.
          _endDate = LogicalDateHelper.addDays(_startDate, 1);
        }
      }
    });
  }

  /// Personalization → Forms: the add form or the edit form.
  bool _on(String field) => UiPrefsService().fieldOn(
    _e != null ? 'calendar_edit' : 'calendar',
    field,
  );

  Future<void> _pickRepeat() async {
    final options = <String?>[null, 'daily', 'weekly', 'monthly', 'yearly'];
    final picked = await showDfSheet<String>(
      context,
      builder: (ctx) => DfSheetBody(
        title: tr('Повторення', 'Repeat'),
        children: [
          DfGroup(
            color: AppTheme.field,
            children: [
              for (final o in options)
                DfRow(
                  onTap: () => Navigator.pop(ctx, o ?? 'none'),
                  leading: DfRadio(selected: _repeat == o),
                  body: DfRowText(title: _repeatLabel(o, _startDate)),
                ),
            ],
          ),
        ],
      ),
    );
    if (picked != null && mounted) {
      setState(() => _repeat = picked == 'none' ? null : picked);
    }
  }

  Future<void> _addReminder() async {
    const presets = [0, 5, 10, 15, 30, 60, 1440];
    final custom = TextEditingController();
    // 0..40320 minutes (4 weeks, the Google Calendar limit); else say why.
    void submitCustom(BuildContext ctx, String v) {
      final m = int.tryParse(v.trim());
      if (m != null && m >= 0 && m <= 40320) {
        Navigator.pop(ctx, m);
      } else {
        AppToast.showError(
          ctx,
          tr('Від 0 до 40320 хвилин', 'From 0 to 40320 minutes'),
        );
      }
    }

    final picked = await showDfSheet<int>(
      context,
      builder: (ctx) => DfSheetBody(
        title: tr('Сповіщення', 'Notification'),
        children: [
          DfGroup(
            color: AppTheme.field,
            children: [
              for (final m in presets)
                DfRow(
                  onTap: () => Navigator.pop(ctx, m),
                  body: DfRowText(title: _reminderLabel(m)),
                ),
            ],
          ),
          DfLabel(tr('Свій час, хв', 'Custom, minutes')),
          TextField(
            controller: custom,
            keyboardType: TextInputType.number,
            style: dfNum(size: 16),
            decoration: const InputDecoration(hintText: '45'),
            onSubmitted: (v) => submitCustom(ctx, v),
          ),
          DfButton(
            label: tr('Додати', 'Add'),
            kind: DfButtonKind.secondary,
            expand: true,
            onTap: () => submitCustom(ctx, custom.text),
          ),
        ],
      ),
    );
    disposeAfterClose([custom]);
    if (picked == null || !mounted) return;
    setState(() {
      final list = [...?_reminders];
      if (!list.contains(picked) && list.length < 5) list.add(picked);
      list.sort();
      _reminders = list;
    });
  }

  Future<void> _pickColor() async {
    final picked = await showDfSheet<String>(
      context,
      builder: (ctx) => DfSheetBody(
        title: tr('Колір', 'Colour'),
        children: [
          DfGroup(
            color: AppTheme.field,
            children: [
              DfRow(
                onTap: () => Navigator.pop(ctx, 'default'),
                leading: DfRadio(selected: _colorId == null),
                body: DfRowText(
                  title: tr('Колір календаря', 'Calendar colour'),
                ),
              ),
              for (final c
                  in GoogleCalendarEventItem.planColorNames.entries.where(
                    (c) => GoogleCalendarEventItem.googleEventColors
                        .containsKey(c.key),
                  ))
                DfRow(
                  onTap: () => Navigator.pop(ctx, c.key),
                  leading: DfRadio(selected: _colorId == c.key),
                  body: Row(
                    children: [
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: Color(
                            GoogleCalendarEventItem.googleEventColors[c.key]!,
                          ),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        tr(c.value.$1, c.value.$2),
                        style: TextStyle(fontSize: 15, color: AppTheme.text),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    if (picked != null && mounted) {
      setState(() => _colorId = picked == 'default' ? null : picked);
    }
  }

  /// Adds the typed guest. Returns false (and shows why) for a bad address.
  bool _addGuest() {
    final v = _guest.text.trim();
    if (!emailPattern.hasMatch(v)) {
      AppToast.showError(
        context,
        tr('Невірна адреса пошти', 'Invalid email address'),
      );
      return false;
    }
    setState(() {
      if (!_guests.contains(v)) _guests.add(v);
      _guest.clear();
    });
    return true;
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      _shake.currentState?.shake();
      return;
    }
    // A typed but bad address stops the save, so it is not lost silently.
    if (_guest.text.trim().isNotEmpty && !_addGuest()) return;
    final start = _allDay ? _startDate : _startDt;
    var end = _allDay ? _endDate : _endDt;
    if (!_allDay && !end.isAfter(start)) {
      end = start.add(const Duration(hours: 1));
    }
    setState(() => _busy = true);
    final err = await ExternalCalendarService().save(
      existing: _e,
      title: title,
      start: start,
      end: end,
      allDay: _allDay,
      location: _place.text.trim(),
      notes: _notes.text.trim(),
      repeat: _repeat,
      reminders: _reminders,
      attendees: _google ? _guests : null,
      addMeet: _google && _addMeet,
      colorId: _google ? _colorId : null,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      AppToast.showError(context, err);
      return;
    }
    Navigator.pop(context);
    AppToast.showSuccess(
      context,
      _e == null
          ? tr('Подію додано', 'Event added')
          : tr('Подію збережено', 'Event saved'),
    );
  }

  Future<void> _delete() async {
    final ok = await AppConfirmDialog.show(
      context,
      title: tr('Видалити подію?', 'Delete event?'),
      message: _instance
          ? tr(
              'Буде видалено лише цей день повторюваної події.',
              'Only this occurrence will be deleted.',
            )
          : tr(
              'Вона зникне і з вашого календаря.',
              'It will also be removed from your calendar.',
            ),
      confirmLabel: tr('Видалити', 'Delete'),
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final err = await ExternalCalendarService().delete(_e!);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      AppToast.showError(context, err);
      return;
    }
    Navigator.pop(context);
    AppToast.showSuccess(context, tr('Подію видалено', 'Event deleted'));
  }

  // ------------------------------------------------------------ layout

  Widget _line() => Divider(height: 1, thickness: 1, color: AppTheme.line);

  /// One row: icon column (40px) + content, Google Calendar style.
  Widget _row({
    String? svg,
    Widget? lead,
    required Widget child,
    VoidCallback? onTap,
    Widget? trailing,
  }) {
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            child:
                lead ??
                (svg == null
                    ? null
                    : Align(
                        alignment: Alignment.centerLeft,
                        child: StudyOsSvgIcons.icon(
                          svg,
                          size: 21,
                          color: AppTheme.text2,
                        ),
                      )),
          ),
          Expanded(child: child),
          ?trailing,
        ],
      ),
    );
    if (onTap == null || _readOnly) return body;
    return InkWell(onTap: onTap, child: body);
  }

  Text _t(String s, {Color? color, double size = 15.5}) => Text(
    s,
    style: TextStyle(
      fontSize: size,
      color: color ?? AppTheme.text,
      height: 1.25,
    ),
  );

  Widget _input(TextEditingController c, String hint, {int lines = 1}) =>
      TextField(
        controller: c,
        enabled: !_readOnly,
        minLines: 1,
        maxLines: lines,
        style: TextStyle(fontSize: 15.5, color: AppTheme.text),
        decoration: InputDecoration(
          hintText: hint,
          isDense: true,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          contentPadding: EdgeInsets.zero,
          hintStyle: TextStyle(fontSize: 15.5, color: AppTheme.text3),
        ),
      );

  Widget _dateTimeRow(
    DateTime date,
    TimeOfDay time,
    VoidCallback onDate,
    VoidCallback onTime,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(56, 4, 14, 4),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: _readOnly ? null : onDate,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: _t(_longDate(date)),
              ),
            ),
          ),
          if (!_allDay)
            InkWell(
              onTap: _readOnly ? null : onTime,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 10,
                  horizontal: 4,
                ),
                child: Text(
                  hhmm(time.hour, time.minute),
                  style: dfNum(size: 15.5, weight: FontWeight.w500),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final desk = dfIsDesktop(context);
    final pad = desk ? 40.0 : 12.0;
    final colorDot = _colorId == null
        ? AppTheme.accent
        // An unknown colour id (another app, an old version) must not break
        // the editor.
        : Color(
            GoogleCalendarEventItem.planColorValue(_colorId) ??
                AppTheme.accent.toARGB32(),
          );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        pad,
        mq.padding.top + pad,
        pad,
        mq.padding.bottom + pad + mq.viewInsets.bottom,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            decoration: BoxDecoration(
              color: AppTheme.elev,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppTheme.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top bar: close + Save
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 12, 4),
                  child: Row(
                    children: [
                      DfIconButton(
                        svg: StudyOsSvgIcons.closeSvg,
                        tooltip: tr('Закрити', 'Close'),
                        onTap: () => Navigator.pop(context),
                      ),
                      const Spacer(),
                      if (_e != null && !_readOnly)
                        DfIconButton(
                          svg: StudyOsSvgIcons.trashSvg,
                          tooltip: tr('Видалити', 'Delete'),
                          color: AppTheme.danger,
                          onTap: _busy ? null : _delete,
                        ),
                      if (!_readOnly) ...[
                        const SizedBox(width: 6),
                        DfButton(
                          label: tr('Зберегти', 'Save'),
                          small: true,
                          busy: _busy,
                          onTap: _busy ? null : _save,
                        ),
                      ],
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(56, 4, 16, 14),
                          child: DfShake(
                            key: _shake,
                            controller: _title,
                            hint: tr('Додайте назву', 'Add a name'),
                            child: TextField(
                              controller: _title,
                              enabled: !_readOnly,
                              autofocus: _e == null,
                              minLines: 1,
                              maxLines: 3,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w500,
                                color: AppTheme.text,
                              ),
                              decoration: InputDecoration(
                                hintText: tr('Додайте назву', 'Add title'),
                                isDense: true,
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                                contentPadding: EdgeInsets.zero,
                                hintStyle: TextStyle(
                                  fontSize: 22,
                                  color: AppTheme.text3,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_readOnly)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(56, 0, 16, 10),
                            child: _t(
                              tr(
                                'Цей календар лише для перегляду',
                                'This calendar is read only',
                              ),
                              color: AppTheme.text3,
                              size: 13,
                            ),
                          ),
                        _line(),
                        if (_on('allday'))
                          _row(
                            svg: StudyOsSvgIcons.clockHourSvg,
                            onTap: () => setState(() => _allDay = !_allDay),
                            child: _t(tr('Весь день', 'All-day')),
                            trailing: DfSwitch(
                              value: _allDay,
                              onChanged: _readOnly
                                  ? null
                                  : (v) => setState(() => _allDay = v),
                            ),
                          ),
                        _dateTimeRow(
                          _startDate,
                          _start,
                          _pickStartDate,
                          () => _pickTime(true),
                        ),
                        if (_on('end'))
                          _dateTimeRow(
                            _endDate,
                            _end,
                            _pickEndDate,
                            () => _pickTime(false),
                          ),
                        const SizedBox(height: 4),
                        if (_on('repeat'))
                          _row(
                            svg: StudyOsSvgIcons.repeatSvg,
                            onTap: _instance ? null : _pickRepeat,
                            child: _t(
                              _instance
                                  ? tr(
                                      'Повторювана подія (змінюється лише цей день)',
                                      'Repeating event (this day only)',
                                    )
                                  : _repeatLabel(_repeat, _startDate),
                              color: _instance ? AppTheme.text3 : null,
                            ),
                          ),
                        if (_google && _on('guests')) ...[
                          _line(),
                          _row(
                            svg: StudyOsSvgIcons.peopleSvg,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final g in _guests)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Row(
                                      children: [
                                        Expanded(child: _t(g)),
                                        if (!_readOnly)
                                          DfIconButton(
                                            svg: StudyOsSvgIcons.closeSvg,
                                            small: true,
                                            tooltip: tr('Прибрати', 'Remove'),
                                            onTap: () => setState(
                                              () => _guests.remove(g),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                if (!_readOnly)
                                  TextField(
                                    controller: _guest,
                                    keyboardType: TextInputType.emailAddress,
                                    onSubmitted: (_) => _addGuest(),
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      color: AppTheme.text,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: tr(
                                        'Додати людей (email)',
                                        'Add people (email)',
                                      ),
                                      isDense: true,
                                      filled: false,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      contentPadding: EdgeInsets.zero,
                                      hintStyle: TextStyle(
                                        fontSize: 15.5,
                                        color: AppTheme.text3,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          _line(),
                          if (_e?.meetLink != null)
                            _row(
                              svg: StudyOsSvgIcons.videoCameraSvg,
                              // The link comes from a calendar event that
                              // anyone can send: open only web links.
                              onTap: () async {
                                final u = Uri.tryParse(_e!.meetLink!);
                                if (u == null ||
                                    (u.scheme != 'https' &&
                                        u.scheme != 'http')) {
                                  return;
                                }
                                var ok = false;
                                try {
                                  ok = await launchUrl(
                                    u,
                                    mode: LaunchMode.externalApplication,
                                  );
                                } catch (_) {}
                                if (!ok && context.mounted) {
                                  AppToast.showError(
                                    context,
                                    tr(
                                      'Не вдалося відкрити посилання',
                                      'Could not open the link',
                                    ),
                                  );
                                }
                              },
                              child: _t(
                                tr(
                                  'Приєднатися до Google Meet',
                                  'Join Google Meet',
                                ),
                                color: AppTheme.accent,
                              ),
                            )
                          else
                            _row(
                              svg: StudyOsSvgIcons.videoCameraSvg,
                              onTap: () => setState(() => _addMeet = !_addMeet),
                              child: _t(
                                tr('Додати Google Meet', 'Add Google Meet'),
                              ),
                              trailing: DfSwitch(
                                value: _addMeet,
                                onChanged: _readOnly
                                    ? null
                                    : (v) => setState(() => _addMeet = v),
                              ),
                            ),
                        ],
                        if (_on('location')) ...[
                          _line(),
                          _row(
                            svg: StudyOsSvgIcons.pinSvg,
                            child: _input(
                              _place,
                              tr('Додати місце', 'Add location'),
                            ),
                          ),
                        ],
                        if (_on('reminders')) ...[
                          _line(),
                          _row(
                            svg: StudyOsSvgIcons.bellSvg,
                            child: _reminders == null
                                ? _t(
                                    tr(
                                      'Як у календарі за замовчуванням',
                                      'Calendar default',
                                    ),
                                  )
                                : _reminders!.isEmpty
                                ? _t(
                                    tr('Без сповіщень', 'No notifications'),
                                    color: AppTheme.text3,
                                  )
                                : _t(_reminderLabel(_reminders!.first)),
                            trailing:
                                _reminders != null &&
                                    _reminders!.isNotEmpty &&
                                    !_readOnly
                                ? DfIconButton(
                                    svg: StudyOsSvgIcons.closeSvg,
                                    small: true,
                                    tooltip: tr('Прибрати', 'Remove'),
                                    onTap: () => setState(
                                      () =>
                                          _reminders = [..._reminders!]
                                            ..removeAt(0),
                                    ),
                                  )
                                : null,
                          ),
                          if (_reminders != null)
                            for (var i = 1; i < _reminders!.length; i++)
                              _row(
                                child: _t(_reminderLabel(_reminders![i])),
                                trailing: _readOnly
                                    ? null
                                    : DfIconButton(
                                        svg: StudyOsSvgIcons.closeSvg,
                                        small: true,
                                        tooltip: tr('Прибрати', 'Remove'),
                                        onTap: () => setState(
                                          () =>
                                              _reminders = [..._reminders!]
                                                ..removeAt(i),
                                        ),
                                      ),
                              ),
                          if (!_readOnly && (_reminders?.length ?? 0) < 5)
                            _row(
                              onTap: _addReminder,
                              child: _t(
                                tr('Додати сповіщення', 'Add notification'),
                                color: AppTheme.text2,
                              ),
                            ),
                        ],
                        if (_google && _on('color')) ...[
                          _line(),
                          _row(
                            lead: Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                width: 18,
                                height: 18,
                                margin: const EdgeInsets.only(left: 1),
                                decoration: BoxDecoration(
                                  color: colorDot,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                            onTap: _pickColor,
                            child: _t(
                              _colorId == null
                                  ? tr('Колір календаря', 'Calendar colour')
                                  : tr(
                                      GoogleCalendarEventItem
                                              .planColorNames[_colorId]
                                              ?.$1 ??
                                          'Колір',
                                      GoogleCalendarEventItem
                                              .planColorNames[_colorId]
                                              ?.$2 ??
                                          'Colour',
                                    ),
                            ),
                          ),
                        ],
                        if (_on('description')) ...[
                          _line(),
                          _row(
                            svg: StudyOsSvgIcons.notesSvg,
                            child: _input(
                              _notes,
                              tr('Додати опис', 'Add description'),
                              lines: 6,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
