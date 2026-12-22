import 'package:flutter/services.dart';
import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/kpi_schedule_service.dart';
import '../../../core/utils/zoom_scope_helper.dart';
import '../../widgets/study_os_svg_icons.dart';
import '../../../core/localization/date_names.dart';

/// Settings → Zoom links: one link per subject or per class.
class ZoomWindow extends StatefulWidget {
  /// The links the Settings screen has read.
  final Map<String, String> links;

  /// Subjects of the group, offered when a link is added.
  final List<String> groupSubjects;

  /// The links changed here: the Settings screen keeps its copy (the KPI
  /// window and the section list show them too).
  final ValueChanged<Map<String, String>> onLinksChanged;

  const ZoomWindow({
    super.key,
    required this.links,
    required this.groupSubjects,
    required this.onLinksChanged,
  });

  @override
  State<ZoomWindow> createState() => _ZoomWindowState();
}

class _ZoomWindowState extends State<ZoomWindow> {
  final KpiScheduleService _kpiService = KpiScheduleService();
  late Map<String, String> _zoomLinks = Map.of(widget.links);

  /// A raw lesson id used as a link key (compiled once, not per item).
  static final RegExp _rawIdRe = RegExp(r'^[0-9a-fA-F-]{16,}$');

  @override
  void didUpdateWidget(ZoomWindow old) {
    super.didUpdateWidget(old);
    // The Settings screen read the links again (restore, reload).
    if (!identical(old.links, widget.links)) {
      _zoomLinks = Map.of(widget.links);
    }
  }

  void _setLinks(Map<String, String> links) {
    if (!mounted) return;
    setState(() => _zoomLinks = links);
    widget.onLinksChanged(links);
  }

  void _showAddZoomLinkDialog() {
    // Nothing chosen at first: the field shows a grey hint.
    String selectedSubject = '';
    final customSubjectCtrl = TextEditingController(text: selectedSubject);
    final urlCtrl = TextEditingController();
    String selectedScope = 'ALL'; // 'ALL', 'Лек', 'Прак', 'Лаб'
    int selectedWeek = 0; // 0 = Both weeks, 1 = Week 1, 2 = Week 2
    int selectedDay = 0; // 0 = any day, 1..6 = Mon..Sat

    showDfSheet<void>(
      context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final ready = customSubjectCtrl.text.trim().isNotEmpty &&
            urlCtrl.text.trim().isNotEmpty;
        final custom =
            widget.groupSubjects.isEmpty || selectedSubject == '__custom__';

        Future<void> save() async {
        final subj = customSubjectCtrl.text.trim();
        final link = urlCtrl.text.trim();
        if (subj.isEmpty || link.isEmpty) return;

        // One day of the week: a key per week, any class type.
        if (selectedDay != 0) {
          final weeks = selectedWeek == 0 ? [1, 2] : [selectedWeek];
          // One read and one write for all keys.
          final updates = <String, String>{};
          for (final w in weeks) {
            updates[KpiScheduleService.buildLessonKey(
                  week: w,
                  day: DateNames.kpiDayKey(selectedDay),
                  type: selectedScope,
                  name: subj,
                )] = link;
          }
          await _kpiService.saveZoomLinkBatch(updates);
          final updated = await _kpiService.getZoomLinks();
          if (mounted) _setLinks(updated);
          if (ctx.mounted) Navigator.pop(ctx);
          return;
        }

        String key;
        final updates = <String, String>{};
        if (selectedWeek == 0) {
          key = selectedScope == 'ALL'
              ? subj
              : KpiScheduleService.buildTypeKey(
                  type: selectedScope, name: subj);
        } else {
          // A link for one week only. The links for both weeks stay:
          // this key wins in its week (resolveZoomLink), and the
          // other week keeps its link (removing it erased it).
          key = selectedScope == 'ALL'
              ? 'w${selectedWeek}_$subj'
              : KpiScheduleService.buildWeekTypeKey(
                  week: selectedWeek, type: selectedScope, name: subj);
        }

        updates[key] = link;
        await _kpiService.saveZoomLinkBatch(updates);
        final updatedLinks = await _kpiService.getZoomLinks();
        if (mounted) {
          _setLinks(updatedLinks);
        }
        if (ctx.mounted) Navigator.pop(ctx);
        }

        InputDecoration deco(String hint, {Widget? suffix}) => InputDecoration(
              hintText: hint,
              filled: true,
              fillColor: AppTheme.surface,
              suffixIcon: suffix,
            );
        Widget chips(List<(Object, String)> items, Object value,
                ValueChanged<Object> onPick) =>
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in items)
                  DfChip(
                    label: c.$2,
                    selected: c.$1 == value,
                    onTap: () => setSheet(() => onPick(c.$1)),
                  ),
              ],
            );

        return DfSheetBody(
          title: tr('Нове посилання', 'New link'),
          showClose: true,
          gap: 10,
          children: [
            DfLabel(tr('Дисципліна', 'Subject')),
            if (widget.groupSubjects.isNotEmpty)
              LayoutBuilder(
                builder: (_, box) => DropdownMenu<String>(
                  width: box.maxWidth,
                  menuHeight: 320,
                  requestFocusOnTap: false,
                  trailingIcon: _chevron,
                  selectedTrailingIcon: _chevron,
                  hintText: tr('Оберіть дисципліну', 'Choose a subject'),
                  textStyle: TextStyle(fontSize: 16, color: AppTheme.text),
                  onSelected: (v) => setSheet(() {
                    selectedSubject = v ?? '';
                    customSubjectCtrl.text = v == '__custom__' ? '' : v ?? '';
                  }),
                  dropdownMenuEntries: [
                    for (final s in widget.groupSubjects)
                      DropdownMenuEntry(value: s, label: s),
                    DropdownMenuEntry(
                      value: '__custom__',
                      label: tr('Інша дисципліна', 'Another subject'),
                    ),
                  ],
                ),
              ),
            if (custom)
              TextField(
                controller: customSubjectCtrl,
                onChanged: (_) => setSheet(() {}),
                style: TextStyle(color: AppTheme.text, fontSize: 16),
                decoration: deco(tr('Назва дисципліни', 'Subject name')),
              ),
            DfLabel(tr('Тип заняття', 'Class type')),
            chips([
              ('ALL', tr('Усі типи', 'All types')),
              ('Лек', tr('Лекції', 'Lectures')),
              ('Прак', tr('Практики', 'Practicals')),
              ('Лаб', tr('Лабораторні', 'Labs')),
            ], selectedScope, (v) => selectedScope = v as String),
            DfLabel(tr('Тиждень', 'Week')),
            DfSegmented<int>(
              value: selectedWeek,
              onChanged: (w) => setSheet(() => selectedWeek = w),
              items: [
                DfSeg(0, tr('Обидва', 'Both')),
                DfSeg(1, tr('1-й', '1')),
                DfSeg(2, tr('2-й', '2')),
              ],
            ),
            DfLabel(tr('День', 'Day')),
            chips([
              (0, tr('Будь-який', 'Any')),
              for (var i = 1; i < 7; i++) (i, AppStrings.weekdaysShort[i - 1]),
            ], selectedDay, (v) => selectedDay = v as int),
            DfLabel(tr('Посилання', 'Link')),
            TextField(
              controller: urlCtrl,
              keyboardType: TextInputType.url,
              onChanged: (_) => setSheet(() {}),
              style: TextStyle(color: AppTheme.text, fontSize: 16),
              decoration: deco(
                'https://zoom.us/j/…',
                suffix: DfIconButton(
                  svg: StudyOsSvgIcons.pasteSvg,
                  small: true,
                  tooltip: tr('Вставити', 'Paste'),
                  onTap: () async {
                    final clip = await Clipboard.getData(Clipboard.kTextPlain);
                    final t = clip?.text?.trim() ?? '';
                    if (t.isEmpty || !ctx.mounted) return;
                    setSheet(() => urlCtrl.text = t);
                  },
                ),
              ),
            ),
            const SizedBox(height: 4),
            DfButton(
              expand: true,
              label: AppStrings.save,
              onTap: ready ? save : null,
            ),
          ],
        );
      }),
    ).whenComplete(() => disposeAfterClose([customSubjectCtrl, urlCtrl]));
  }

  void _editExistingZoomLink(
      String key, String displayTitle, String currentLink) {
    final controller = TextEditingController(text: currentLink);
    showAppDialog(
      barrierColor: AppTheme.scrim,
      context: context,
      animationStyle: AppTheme.dialogAnimation,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.elev,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          '${tr('Редагувати Zoom лінк', 'Edit Zoom link')}: $displayTitle',
          style: TextStyle(
              color: AppTheme.text, fontSize: 15, fontWeight: FontWeight.w600),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'Змініть збережене посилання на онлайн-пару (Zoom / Google Meet):',
                'Update the saved online class link (Zoom / Google Meet):',
              ),
              style: TextStyle(color: AppTheme.text2, fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              style: TextStyle(color: AppTheme.text, fontSize: 13),
              decoration: InputDecoration(
                filled: true,
                fillColor: AppTheme.field,
                hintText: 'https://zoom.us/j/...',
                hintStyle: TextStyle(color: AppTheme.text3, fontSize: 12),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.rCtl)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(AppStrings.cancel,
                style: TextStyle(color: AppTheme.text2)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.accentFill),
            onPressed: () async {
              final newLink = controller.text.trim();
              await _kpiService.saveZoomLinkKey(key, newLink);
              if (!mounted) return;
              final next = Map<String, String>.from(_zoomLinks);
              if (newLink.isEmpty) {
                next.remove(key);
              } else {
                next[key] = newLink;
              }
              _setLinks(next);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(AppStrings.save,
                style: TextStyle(
                    color: AppTheme.accentFg, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    ).whenComplete(() => disposeAfterClose([controller]));
  }

  // 1. Zoom Links Sub-window (Supports both Adding AND Editing/Deleting!)
  Widget get _chevron => StudyOsSvgIcons.icon(StudyOsSvgIcons.chevronDownSvg,
      size: 20, color: AppTheme.text2);

  @override
  Widget build(BuildContext context) {
    // Filter and deduplicate redundant internal keys (e.g. id_..., raw uuid) when a descriptive exact_ key exists
    final validEntries = _zoomLinks.entries
        .where((e) => e.value.trim().isNotEmpty && e.value.trim() != '__NONE__')
        .toList();

    final descriptiveUrls = validEntries
        .where((e) =>
            e.key.startsWith('exact_') ||
            (!e.key.startsWith('id_') &&
                !_rawIdRe.hasMatch(e.key)))
        .map((e) => e.value.trim())
        .toSet();

    final filteredEntries = validEntries.where((e) {
      final isRedundantId = e.key.startsWith('id_') ||
          _rawIdRe.hasMatch(e.key);
      if (isRedundantId && descriptiveUrls.contains(e.value.trim())) {
        return false;
      }
      return true;
    }).toList();

    final seen = <String>{};
    final entriesWithLinks = <MapEntry<String, String>>[];
    for (final e in filteredEntries) {
      final label = ZoomScopeHelper.formatKeyToLabel(e.key);
      final signature = '$label|${e.value.trim()}';
      if (!seen.contains(signature)) {
        seen.add(signature);
        entriesWithLinks.add(e);
      }
    }

    final add = DfButton(
      expand: true,
      svg: StudyOsSvgIcons.plusSvg,
      label: tr('Додати посилання', 'Add a link'),
      onTap: _showAddZoomLinkDialog,
    );
    if (entriesWithLinks.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DfEmpty(
            svg: StudyOsSvgIcons.linkSvg,
            title: tr('Посилань ще немає', 'No links yet'),
            text: tr(
              'Додайте Zoom або Meet до пари, і кнопка зʼявиться прямо в розкладі.',
              'Add Zoom or Meet to a class, and the button shows in the schedule.',
            ),
          ),
          const SizedBox(height: 14),
          add,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfGroup(
          children: [
            for (final e in entriesWithLinks) _linkRow(e.key, e.value),
          ],
        ),
        const SizedBox(height: 14),
        add,
      ],
    );
  }

  Widget _linkRow(String rawKey, String link) {
    // "Subject (type, week)": the part in brackets goes to the second line.
    final label = ZoomScopeHelper.formatKeyToLabel(rawKey);
    final cut = label.endsWith(')') ? label.lastIndexOf(' (') : -1;
    final name = cut < 0 ? label : label.substring(0, cut);
    final scope = cut < 0 ? '' : label.substring(cut + 2, label.length - 1);
    return DfRow(
      padding: const EdgeInsets.fromLTRB(16, 9, 4, 9),
      onTap: () => _editExistingZoomLink(rawKey, label, link),
      body: DfRowText(
        title: name,
        titleLines: 2,
        subtitle: [
          if (scope.isNotEmpty) scope,
          link.replaceFirst(RegExp(r'^https?://'), ''),
        ].join('\n'),
      ),
      trailing: DfIconButton(
        svg: StudyOsSvgIcons.trashSvg,
        small: true,
        color: AppTheme.text2,
        tooltip: tr('Видалити посилання', 'Delete the link'),
        onTap: () async {
    // The key and its lesson-id copies: one
    // write for all of them.
    final removed = <String, String>{rawKey: ''};
    for (final entry in _zoomLinks.entries) {
      if (entry.value.trim() == link.trim() &&
          entry.key.startsWith('id_')) {
        removed[entry.key] = '';
      }
    }
    await _kpiService.saveZoomLinkBatch(removed);
    final updated =
        Map<String, String>.from(_zoomLinks)
          ..removeWhere(
              (k, _) => removed.containsKey(k));
    if (!mounted) return;
    _setLinks(updated);
        },
      ),
    );
  }
}
