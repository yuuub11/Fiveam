part of '../daily_tasks_screen.dart';

/// Result of the plan item editor.
class _SlotDraft {
  final String title;
  final String category;
  final String description;
  final String start;
  final String end;
  final bool alarm;
  final bool weekly;
  final List<int> days;
  final int weeks;

  /// Repeat until this day (inclusive) instead of a number of weeks.
  final DateTime? until;
  final String location;
  final List<String> guests;
  final bool addMeet;
  final String? colorId;
  final bool delete;
  final int? switchKind;

  const _SlotDraft({
    this.title = '',
    this.category = '',
    this.description = '',
    this.start = '',
    this.end = '',
    this.alarm = true,
    this.weekly = false,
    this.days = const [],
    this.weeks = 10,
    this.until,
    this.location = '',
    this.guests = const [],
    this.addMeet = false,
    this.colorId,
    this.delete = false,
    this.switchKind,
  });
}

/// Plan item editor in the Google Calendar layout: start time first,
/// optional weekly repeat, optional user-made type (none by default).
class _SlotEditor extends StatefulWidget {
  final _ScheduleSlotModel? slot;
  final DateTime day;

  /// Google colours the day's items already have; a new item gets another.
  final Set<String> usedColorIds;
  const _SlotEditor({
    this.slot,
    required this.day,
    this.usedColorIds = const {},
  });

  @override
  State<_SlotEditor> createState() => _SlotEditorState();
}

class _SlotEditorState extends State<_SlotEditor> {
  late final TextEditingController _title = TextEditingController(
    text: widget.slot?.title ?? '',
  );
  late final TextEditingController _desc = TextEditingController(
    text: widget.slot?.description ?? '',
  );
  FormDraft? _draft;
  final _shake = GlobalKey<DfShakeState>();
  late TimeOfDay _start;
  late TimeOfDay _end;
  // Per item: off silences this item only (Settings → Notifications
  // decides when reminders come).
  late bool _alarm = widget.slot?.alarmEnabled ?? true;
  late bool _weekly = widget.slot?.isRecurring ?? false;
  // The item's own weekday when nothing was chosen before (it was Mon and
  // Wed for every item).
  late List<int> _days = (widget.slot?.recurringDays.isNotEmpty ?? false)
      ? [...widget.slot!.recurringDays]
      : [widget.day.weekday];
  int _weeks = 10;
  DateTime? _until; // null = a number of weeks
  late String _type = widget.slot?.category ?? '';
  late final TextEditingController _place = TextEditingController(
    text: widget.slot?.location ?? '',
  );
  final TextEditingController _guest = TextEditingController();
  late final List<String> _guests = [...?widget.slot?.guests];
  late bool _addMeet = widget.slot?.addMeet ?? false;
  // A new item shows its random colour right away (Personalization →
  // Colours on); the user can change it before saving.
  late String? _colorId = widget.slot != null
      ? widget.slot!.colorId
      : (UiPrefsService().itemColors ? _randomColorId() : null);

  String _randomColorId() {
    final all = GoogleCalendarEventItem.planColorIds;
    final free = all.where((k) => !widget.usedColorIds.contains(k)).toList();
    final pool = free.isEmpty ? all : free;
    return pool[math.Random().nextInt(pool.length)];
  }

  /// Adds the typed guest. Returns false (and shows why) for a bad address.
  bool _addGuest() {
    final e = _guest.text.trim();
    if (!emailPattern.hasMatch(e)) {
      AppToast.showError(
        context,
        tr('Невірна адреса пошти', 'Invalid email address'),
      );
      return false;
    }
    setState(() {
      if (!_guests.contains(e)) _guests.add(e);
      _guest.clear();
    });
    return true;
  }

  Future<void> _pickUntil() async {
    final first = widget.day;
    final d = await showDatePicker(
      context: context,
      initialDate: _until ?? LogicalDateHelper.addDays(first, 28),
      firstDate: first,
      lastDate: LogicalDateHelper.addDays(first, 366),
    );
    if (d != null && mounted) setState(() => _until = d);
  }

  bool get _isEdit => widget.slot != null;

  /// Personalization → Add forms. An existing item shows every field.
  /// Personalization → Forms: the add form or the edit form.
  bool _on(String field) =>
      UiPrefsService().fieldOn(_isEdit ? 'plan_edit' : 'plan', field);

  static TimeOfDay _parse(String? s, TimeOfDay fallback) {
    final p = (s ?? '').split(':');
    final h = int.tryParse(p.isNotEmpty ? p[0] : '');
    final m = int.tryParse(p.length > 1 ? p[1] : '');
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return fallback;
    }
    return TimeOfDay(hour: h, minute: m);
  }

  /// Start + the default item length (Settings → Personalization).
  static TimeOfDay _plusDefault(TimeOfDay t) {
    final m = (t.hour * 60 + t.minute + UiPrefsService().defaultDuration).clamp(
      0,
      23 * 60 + 59,
    );
    return TimeOfDay(hour: m ~/ 60, minute: m % 60);
  }

  static String _colorName(String? key) => key == null
      ? tr('Колір календаря', 'Calendar colour')
      : tr(
          GoogleCalendarEventItem.planColorNames[key]?.$1 ?? '',
          GoogleCalendarEventItem.planColorNames[key]?.$2 ?? '',
        );

  static String _fmt(TimeOfDay t) => hhmm(t.hour, t.minute);

  @override
  void initState() {
    super.initState();
    final snapped = CupertinoWheelTimePicker.snapToNextHour(TimeOfDay.now());
    _start = _parse(widget.slot?.startTime, snapped);
    _end = _parse(widget.slot?.endTime, _plusDefault(_start));
    if (!_isEdit) {
      _days = [];
      _draft = FormDraft(
          'plan', {'title': _title, 'desc': _desc, 'place': _place});
    }
    if (_weekly && _days.isEmpty) _days = [widget.day.weekday];
  }

  @override
  void dispose() {
    _draft?.close();
    _title.dispose();
    _desc.dispose();
    _place.dispose();
    _guest.dispose();
    super.dispose();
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
        // Keep the length, like Google Calendar.
        var len =
            (_end.hour * 60 + _end.minute) - (_start.hour * 60 + _start.minute);
        if (len <= 0) len = 60;
        _start = t;
        final m = (t.hour * 60 + t.minute + len) % 1440;
        _end = TimeOfDay(hour: m ~/ 60, minute: m % 60);
      } else {
        _end = t;
      }
    });
  }

  Future<void> _pickType() async {
    final picked = await pickItemCategory(context, _type);
    if (picked == null || !mounted) return;
    setState(() => _type = picked);
  }

  void _save() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      _shake.currentState?.shake();
      return;
    }
    // A typed but not added guest is added now; a bad address stops the save.
    if (_guest.text.trim().isNotEmpty && !_addGuest()) return;
    Navigator.pop(
      context,
      _SlotDraft(
        title: title,
        category: _type,
        description: _desc.text.trim(),
        start: _fmt(_start),
        end: _fmt(_end),
        alarm: _alarm,
        weekly: _weekly,
        days: _weekly && _days.isEmpty ? [widget.day.weekday] : _days,
        weeks: _weeks,
        until: _until,
        location: _place.text.trim(),
        guests: List.of(_guests),
        addMeet: _addMeet,
        colorId: _colorId,
      ),
    );
  }

  Future<void> _delete() async {
    final ok = await AppConfirmDialog.show(
      context,
      title: tr('Видалити пункт?', 'Delete item?'),
      message: widget.slot!.title,
    );
    if (ok && mounted) Navigator.pop(context, const _SlotDraft(delete: true));
  }

  Widget _line() => Divider(height: 1, thickness: 1, color: AppTheme.line);

  Widget _row({
    String? svg,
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
            child: svg == null
                ? null
                : Align(
                    alignment: Alignment.centerLeft,
                    child: StudyOsSvgIcons.icon(
                      svg,
                      size: 21,
                      color: AppTheme.text2,
                    ),
                  ),
          ),
          Expanded(child: child),
          ?trailing,
        ],
      ),
    );
    return onTap == null ? body : InkWell(onTap: onTap, child: body);
  }

  InputDecoration _bare(String hint) => InputDecoration(
    hintText: hint,
    isDense: true,
    filled: false,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    contentPadding: EdgeInsets.zero,
    hintStyle: TextStyle(fontSize: 15.5, color: AppTheme.text3),
  );

  Text _t(String s, {Color? color}) => Text(
    s,
    style: TextStyle(
      fontSize: 15.5,
      height: 1.25,
      color: color ?? AppTheme.text,
    ),
  );

  Widget _timeRow(String label, TimeOfDay t, VoidCallback onTap) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(56, 11, 16, 11),
      child: Row(
        children: [
          Expanded(child: _t(label, color: AppTheme.text2)),
          Text(_fmt(t), style: dfNum(size: 17, weight: FontWeight.w500)),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final desk = dfIsDesktop(context);
    final pad = desk ? 40.0 : 12.0;
    final d = widget.day;
    final dayLabels = AppStrings.weekdaysShort;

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
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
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
                        if (_isEdit)
                          DfIconButton(
                            svg: StudyOsSvgIcons.trashSvg,
                            color: AppTheme.danger,
                            tooltip: tr('Видалити', 'Delete'),
                            onTap: _delete,
                          ),
                        const SizedBox(width: 6),
                        DfButton(
                          label: tr('Зберегти', 'Save'),
                          small: true,
                          onTap: _save,
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!_isEdit)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                              child: DfSegmented<int>.small(
                                value: 0,
                                onChanged: (v) {
                                  if (v == 0) return;
                                  Navigator.pop(
                                    context,
                                    _SlotDraft(switchKind: v),
                                  );
                                },
                                items: [
                                  DfSeg(0, tr('Розклад', 'Schedule')),
                                  DfSeg(1, tr('Задача', 'Task')),
                                  DfSeg(2, tr('Звичка', 'Habit')),
                                ],
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(56, 4, 16, 14),
                            child: DfShake(
                              key: _shake,
                              controller: _title,
                              hint: tr('Додайте назву', 'Add a name'),
                              child: TextField(
                                controller: _title,
                                autofocus: !_isEdit,
                                minLines: 1,
                                maxLines: 3,
                                textCapitalization:
                                    TextCapitalization.sentences,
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
                                  contentPadding: EdgeInsets.zero,
                                  hintStyle: TextStyle(
                                    fontSize: 22,
                                    color: AppTheme.text3,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          _line(),
                          _row(
                            svg: StudyOsSvgIcons.clockHourSvg,
                            child: _t(
                              tr(
                                '${_ukWdLongPlan[d.weekday - 1]}, ${d.day} ${_ukMonthsGenPlan[d.month - 1]}',
                                '${_enWdLongPlan[d.weekday - 1]}, ${d.day}.${d.month}',
                              ),
                            ),
                          ),
                          _timeRow(
                            tr('Початок', 'Start'),
                            _start,
                            () => _pickTime(true),
                          ),
                          if (_on('end'))
                            _timeRow(
                              tr('Кінець', 'End'),
                              _end,
                              () => _pickTime(false),
                            ),
                          const SizedBox(height: 4),
                          if (_on('repeat')) ...[
                            _row(
                              svg: StudyOsSvgIcons.repeatSvg,
                              onTap: () => setState(() {
                                _weekly = !_weekly;
                                if (_weekly && _days.isEmpty) {
                                  _days = [d.weekday];
                                }
                              }),
                              child: _t(
                                _weekly
                                    ? tr('Щотижня', 'Every week')
                                    : tr('Не повторюється', 'Does not repeat'),
                              ),
                              trailing: DfSwitch(
                                value: _weekly,
                                onChanged: (v) => setState(() {
                                  _weekly = v;
                                  if (v && _days.isEmpty) _days = [d.weekday];
                                }),
                              ),
                            ),
                            DfFold(
                              title: '',
                              showHeader: false,
                              open: _weekly,
                              onToggle: () {},
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  56,
                                  0,
                                  16,
                                  12,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // All seven days fit in one row.
                                    Row(
                                      children: [
                                        for (var i = 0; i < 7; i++)
                                          Expanded(
                                            child: Padding(
                                              padding: EdgeInsets.only(
                                                right: i < 6 ? 4 : 0,
                                              ),
                                              child: DfPressable(
                                                minTouch: 48,
                                                onTap: () => setState(() {
                                                  _days.contains(i + 1)
                                                      ? _days.remove(i + 1)
                                                      : _days.add(i + 1);
                                                }),
                                                child: AnimatedContainer(
                                                  duration: AppMotion.of(
                                                    context,
                                                    AppMotion.fast,
                                                  ),
                                                  height: 34,
                                                  alignment: Alignment.center,
                                                  decoration: BoxDecoration(
                                                    color: _days.contains(i + 1)
                                                        ? AppTheme.primaryAccent
                                                        : AppTheme.surface2,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          9,
                                                        ),
                                                  ),
                                                  child: Text(
                                                    dayLabels[i],
                                                    maxLines: 1,
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color:
                                                          _days.contains(i + 1)
                                                          ? AppTheme.accentFg
                                                          : AppTheme.text2,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    if (!_isEdit) ...[
                                      const SizedBox(height: 12),
                                      DfSegmented<bool>.small(
                                        value: _until != null,
                                        onChanged: (v) {
                                          if (v) {
                                            _pickUntil();
                                          } else {
                                            setState(() => _until = null);
                                          }
                                        },
                                        items: [
                                          DfSeg(
                                            false,
                                            tr('Кількість тижнів', 'Weeks'),
                                          ),
                                          DfSeg(
                                            true,
                                            tr('До дати', 'Until a date'),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      if (_until == null)
                                        Row(
                                          children: [
                                            Expanded(
                                              child: _t(
                                                tr(
                                                  'Протягом $_weeks тиж.',
                                                  'For $_weeks weeks',
                                                ),
                                                color: AppTheme.text2,
                                              ),
                                            ),
                                            DfIconButton(
                                              svg: StudyOsSvgIcons.minusSvg,
                                              small: true,
                                              tooltip: tr('Менше', 'Less'),
                                              onTap: _weeks > 1
                                                  ? () =>
                                                        setState(() => _weeks--)
                                                  : null,
                                            ),
                                            DfIconButton(
                                              svg: StudyOsSvgIcons.plusSvg,
                                              small: true,
                                              tooltip: tr('Більше', 'More'),
                                              onTap: _weeks < 52
                                                  ? () =>
                                                        setState(() => _weeks++)
                                                  : null,
                                            ),
                                          ],
                                        )
                                      else
                                        InkWell(
                                          onTap: _pickUntil,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 6,
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: _t(
                                                    tr(
                                                      'До (включно)',
                                                      'Until (inclusive)',
                                                    ),
                                                    color: AppTheme.text2,
                                                  ),
                                                ),
                                                Text(
                                                  formatShortDate(_until!),
                                                  style: dfNum(
                                                    size: 15,
                                                    weight: FontWeight.w500,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                          if (_on('category')) ...[
                            _line(),
                            _row(
                              svg: StudyOsSvgIcons.layersSvg,
                              onTap: _pickType,
                              child: _t(
                                _type.isEmpty
                                    ? tr('Без категорії', 'No category')
                                    : _type,
                                color: _type.isEmpty ? AppTheme.text3 : null,
                              ),
                            ),
                          ],
                          if (_on('guests')) ...[
                            _line(),
                            _row(
                              svg: StudyOsSvgIcons.peopleSvg,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final g in _guests)
                                    Row(
                                      children: [
                                        Expanded(child: _t(g)),
                                        DfIconButton(
                                          svg: StudyOsSvgIcons.closeSvg,
                                          small: true,
                                          tooltip: tr('Прибрати', 'Remove'),
                                          onTap: () =>
                                              setState(() => _guests.remove(g)),
                                        ),
                                      ],
                                    ),
                                  TextField(
                                    controller: _guest,
                                    keyboardType: TextInputType.emailAddress,
                                    onSubmitted: (_) => _addGuest(),
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      color: AppTheme.text,
                                    ),
                                    decoration: _bare(
                                      tr(
                                        'Додати гостя (email)',
                                        'Add a guest (email)',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _row(
                              svg: StudyOsSvgIcons.videoCameraSvg,
                              onTap: () => setState(() => _addMeet = !_addMeet),
                              child: _t(
                                tr('Додати Google Meet', 'Add Google Meet'),
                              ),
                              trailing: DfSwitch(
                                value: _addMeet,
                                onChanged: (v) => setState(() => _addMeet = v),
                              ),
                            ),
                          ],
                          if (_on('location')) ...[
                            _line(),
                            _row(
                              svg: StudyOsSvgIcons.pinSvg,
                              child: TextField(
                                controller: _place,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  color: AppTheme.text,
                                ),
                                decoration: _bare(
                                  tr('Додати місце', 'Add location'),
                                ),
                              ),
                            ),
                          ],
                          if (_on('reminders')) ...[
                            _line(),
                            _row(
                              svg: StudyOsSvgIcons.bellSvg,
                              onTap: () => setState(() => _alarm = !_alarm),
                              child: _t(
                                _alarm
                                    ? tr('Нагадування', 'Reminder')
                                    : tr('Без нагадування', 'No reminder'),
                              ),
                              trailing: DfSwitch(
                                value: _alarm,
                                onChanged: (v) => setState(() => _alarm = v),
                              ),
                            ),
                          ],
                          if (_on('color')) ...[
                            _line(),
                            _row(
                              svg: StudyOsSvgIcons.paletteSvg,
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final e in [
                                    const MapEntry<String?, int>(null, 0),
                                    for (final id
                                        in GoogleCalendarEventItem.planColorIds)
                                      MapEntry<String?, int>(
                                        id,
                                        GoogleCalendarEventItem.planColorValue(
                                              id,
                                            ) ??
                                            0,
                                      ),
                                  ])
                                    Tooltip(
                                      message: _colorName(e.key),
                                      // A screen reader names the colour and
                                      // says which one is chosen; the keyboard
                                      // can reach it (InkWell is focusable).
                                      child: Semantics(
                                        button: true,
                                        selected: _colorId == e.key,
                                        label: _colorName(e.key),
                                        onTap: () =>
                                            setState(() => _colorId = e.key),
                                        excludeSemantics: true,
                                        child: InkWell(
                                          customBorder: const CircleBorder(),
                                          onTap: () =>
                                              setState(() => _colorId = e.key),
                                          child: Container(
                                            width: 24,
                                            height: 24,
                                            decoration: BoxDecoration(
                                              color: e.key == null
                                                  ? AppTheme.primaryAccent
                                                  : Color(e.value),
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: _colorId == e.key
                                                    ? AppTheme.text
                                                    : Colors.transparent,
                                                width: 2,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                          if (_on('description')) ...[
                            _line(),
                            _row(
                              svg: StudyOsSvgIcons.notesSvg,
                              child: TextField(
                                controller: _desc,
                                minLines: 1,
                                maxLines: 5,
                                textCapitalization:
                                    TextCapitalization.sentences,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  color: AppTheme.text,
                                ),
                                decoration: InputDecoration(
                                  hintText: tr(
                                    'Додати опис',
                                    'Add description',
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
      ),
    );
  }
}
