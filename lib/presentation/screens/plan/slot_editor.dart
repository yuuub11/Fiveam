part of '../daily_tasks_screen.dart';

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

  final DateTime? until;
  final String location;
  final List<String> guests;
  final bool addMeet;
  final String? colorId;
  final bool delete;
  final bool following;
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
    this.following = false,
    this.switchKind,
  });
}

class _SlotEditor extends StatefulWidget {
  final _ScheduleSlotModel? slot;
  final DateTime day;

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
  late bool _alarm = widget.slot?.alarmEnabled ?? true;
  late bool _weekly = widget.slot?.isRecurring ?? false;
  late List<int> _days = (widget.slot?.recurringDays.isNotEmpty ?? false)
      ? [...widget.slot!.recurringDays]
      : [widget.day.weekday];
  int _weeks = 10;
  DateTime? _until;
  late String _type = widget.slot?.category ?? '';
  late final TextEditingController _place = TextEditingController(
    text: widget.slot?.location ?? '',
  );
  final TextEditingController _guest = TextEditingController();
  late final List<String> _guests = [...?widget.slot?.guests];
  late bool _addMeet = widget.slot?.addMeet ?? false;
  late String? _colorId = widget.slot != null
      ? widget.slot!.colorId
      : (UiPrefsService().itemColors ? _randomColorId() : null);

  String _randomColorId() {
    final all = GoogleCalendarEventItem.planColorIds;
    final free = all.where((k) => !widget.usedColorIds.contains(k)).toList();
    final pool = free.isEmpty ? all : free;
    return pool[math.Random().nextInt(pool.length)];
  }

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
    final d = await pickDateSheet(
      context,
      initialDate: _until ?? LogicalDateHelper.addDays(first, 28),
      firstDate: first,
      lastDate: LogicalDateHelper.addDays(first, 366),
    );
    if (d != null && mounted) setState(() => _until = d);
  }

  bool get _isEdit => widget.slot != null;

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

  static TimeOfDay _plusDefault(TimeOfDay t) {
    final m =
        (t.hour * 60 + t.minute + UiPrefsService().defaultDuration) % 1440;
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
    final snapped = CupertinoWheelTimePicker.snapToNextHour(
        TimeOfDay.fromDateTime(LogicalDateHelper.clock()));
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

  bool get _inSeries => widget.slot?.seriesId != null;

  bool get _endsAfterStart =>
      _end.hour * 60 + _end.minute > _start.hour * 60 + _start.minute ||
      LogicalDateHelper.endsLater(_fmt(_start), _fmt(_end));

  Future<bool?> _askFollowing(String title, {DfButtonKind? kind}) async {
    final later = TasksStorageService().laterInSeries(widget.slot!.id).length;
    if (later == 0) return false;
    return showAppDialog<bool>(
      context: context,
      barrierColor: AppTheme.scrim,
      animationStyle: AppMotion.styleOf(context, AppTheme.dialogAnimation),
      builder: (ctx) => DfDialog(
        title: title,
        actions: [
          DfButton(
            label: AppStrings.cancel,
            kind: DfButtonKind.secondary,
            onTap: () => Navigator.pop(ctx),
          ),
          DfButton(
            label: tr('Цей і наступні ($later)', 'This and next ($later)'),
            kind: kind ?? DfButtonKind.secondary,
            onTap: () => Navigator.pop(ctx, true),
          ),
          DfButton(
            label: tr('Лише цей пункт', 'Only this item'),
            kind: kind ?? DfButtonKind.primary,
            onTap: () => Navigator.pop(ctx, false),
          ),
        ],
        children: [DfText(widget.slot!.title)],
      ),
    );
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      _shake.currentState?.shake();
      return;
    }
    if (_guest.text.trim().isNotEmpty && !_addGuest()) return;
    if (!_endsAfterStart) {
      AppToast.showError(
        context,
        tr(
          'Кінець має бути пізніше за початок',
          'The end must be after the start',
        ),
      );
      return;
    }
    final following = _inSeries && _weekly
        ? await _askFollowing(tr('Що змінити?', 'What to change?'))
        : false;
    if (following == null || !mounted) return;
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
        following: following,
      ),
    );
  }

  Future<void> _delete() async {
    final inSeries =
        _inSeries &&
        TasksStorageService().laterInSeries(widget.slot!.id).isNotEmpty;
    if (inSeries) {
      final following = await _askFollowing(
        tr('Що видалити?', 'What to delete?'),
        kind: DfButtonKind.danger,
      );
      if (following != null && mounted) {
        Navigator.pop(context, _SlotDraft(delete: true, following: following));
      }
      return;
    }
    final ok = await AppConfirmDialog.show(
      context,
      title: tr('Видалити пункт?', 'Delete item?'),
      message: widget.slot!.title,
    );
    if (ok && mounted) Navigator.pop(context, const _SlotDraft(delete: true));
  }

  Text _t(String s, {Color? color}) => Text(
    s,
    style: TextStyle(fontSize: 16, height: 1.25, color: color ?? AppTheme.text),
  );

  Widget _timePick(String label, TimeOfDay t, bool start) => Expanded(
    child: DfPick(
      label: label,
      svg: StudyOsSvgIcons.clockHourSvg,
      value: _fmt(t),
      onTap: () => _pickTime(start),
    ),
  );

  void _setWeekly(bool v) => setState(() {
    _weekly = v;
    if (v && _days.isEmpty) _days = [widget.day.weekday];
  });

  @override
  Widget build(BuildContext context) {
    final d = widget.day;
    final dayLabels = AppStrings.weekdaysShort;
    final rows = <Widget>[
      if (_on('repeat'))
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DfFormRow(
              svg: StudyOsSvgIcons.repeatSvg,
              onTap: () => _setWeekly(!_weekly),
              trailing: DfSwitch(value: _weekly, onChanged: _setWeekly),
              child: _t(
                _weekly
                    ? tr('Щотижня', 'Every week')
                    : tr('Не повторюється', 'Does not repeat'),
              ),
            ),
                            DfFold(
                              title: '',
                              showHeader: false,
                              open: _weekly && !_inSeries,
                              onToggle: () {},
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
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
                                                        : AppTheme.surface3,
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
                                    if (!_inSeries) ...[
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
        ),
      if (_on('category'))
        DfFormRow(
          svg: StudyOsSvgIcons.layersSvg,
          onTap: _pickType,
          trailing: StudyOsSvgIcons.icon(
            StudyOsSvgIcons.chevronRightSvg,
            size: 18,
            color: AppTheme.text3,
          ),
          child: _t(
            _type.isEmpty ? tr('Без категорії', 'No category') : _type,
            color: _type.isEmpty ? AppTheme.text2 : null,
          ),
        ),
      if (_on('guests')) ...[
        DfFormRow(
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
                      onTap: () => setState(() => _guests.remove(g)),
                    ),
                  ],
                ),
              DfBareField(
                controller: _guest,
                keyboardType: TextInputType.emailAddress,
                onSubmitted: (_) => _addGuest(),
                hint: tr('Додати гостя (email)', 'Add a guest (email)'),
              ),
            ],
          ),
        ),
        DfFormRow(
          svg: StudyOsSvgIcons.videoCameraSvg,
          onTap: () => setState(() => _addMeet = !_addMeet),
          trailing: DfSwitch(
            value: _addMeet,
            onChanged: (v) => setState(() => _addMeet = v),
          ),
          child: _t(tr('Додати Google Meet', 'Add Google Meet')),
        ),
      ],
      if (_on('location'))
        DfFormRow(
          svg: StudyOsSvgIcons.pinSvg,
          child: DfBareField(
            controller: _place,
            hint: tr('Додати місце', 'Add location'),
          ),
        ),
      if (_on('reminders'))
        DfFormRow(
          svg: StudyOsSvgIcons.bellSvg,
          onTap: () => setState(() => _alarm = !_alarm),
          trailing: DfSwitch(
            value: _alarm,
            onChanged: (v) => setState(() => _alarm = v),
          ),
          child: _t(
            _alarm
                ? tr('Нагадування', 'Reminder')
                : tr('Без нагадування', 'No reminder'),
          ),
        ),
    ];

    return DfSheetBody(
      title: _isEdit ? tr('Подія', 'Event') : tr('Нова подія', 'New event'),
      subtitle: tr(
        '${_ukWdLongPlan[d.weekday - 1]}, ${d.day} ${_ukMonthsGenPlan[d.month - 1]}',
        '${_enWdLongPlan[d.weekday - 1]}, ${DateNames.enMonths[d.month - 1]} ${d.day}',
      ),
      showClose: true,
      trailing: _isEdit
          ? DfIconButton(
              svg: StudyOsSvgIcons.trashSvg,
              color: AppTheme.danger,
              tooltip: tr('Видалити', 'Delete'),
              onTap: _delete,
            )
          : null,
      footer: DfButton(
        expand: true,
        label: _isEdit
            ? tr('Зберегти', 'Save')
            : tr('Додати в розклад', 'Add to the schedule'),
        onTap: _save,
      ),
      children: [
        if (!_isEdit)
          DfSegmented<int>(
            value: 0,
            onChanged: (v) {
              if (v == 0) return;
              Navigator.pop(context, _SlotDraft(switchKind: v));
            },
            items: [
              DfSeg(0, tr('Розклад', 'Schedule')),
              DfSeg(1, tr('Задача', 'Task')),
              DfSeg(2, tr('Звичка', 'Habit')),
            ],
          ),
        DfShake(
          key: _shake,
          controller: _title,
          hint: tr('Додайте назву', 'Add a name'),
          child: DfField(
            controller: _title,
            label: tr('Назва', 'Title'),
            autofocus: !_isEdit,
            minLines: 1,
            maxLines: 3,
          ),
        ),
        Row(
          children: [
            _timePick(tr('Початок', 'Start'), _start, true),
            if (_on('end')) ...[
              const SizedBox(width: 10),
              _timePick(tr('Кінець', 'End'), _end, false),
            ],
          ],
        ),
        if (rows.isNotEmpty) DfGroup(dividerIndent: 44, children: rows),
        if (_on('color'))
          DfLabeled(
            tr('Колір', 'Color'),
            child: DfCard(
              padding: const EdgeInsets.all(14),
              child: Material(
                type: MaterialType.transparency,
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
                              )
              ),
            ),
          ),
        if (_on('description'))
          DfField(
            controller: _desc,
            label: tr('Опис', 'Description'),
            hint: tr('Необовʼязково', 'Optional'),
            minLines: 2,
            maxLines: 5,
          ),
      ],
    );
  }
}
