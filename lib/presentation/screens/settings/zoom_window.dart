import '../../widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/kpi_schedule_service.dart';
import '../../../core/utils/zoom_scope_helper.dart';
import '../../widgets/study_os_svg_icons.dart';
import '../../../core/localization/date_names.dart';
import 'settings_window_card.dart';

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
    // No group: the subject field starts empty with a grey hint.
    String selectedSubject =
        widget.groupSubjects.isNotEmpty ? widget.groupSubjects.first : '';
    final customSubjectCtrl = TextEditingController(text: selectedSubject);
    final urlCtrl = TextEditingController();
    String selectedScope = 'ALL'; // 'ALL', 'Лек', 'Прак', 'Лаб'
    int selectedWeek = 0; // 0 = Both weeks, 1 = Week 1, 2 = Week 2
    int selectedDay = 0; // 0 = any day, 1..6 = Mon..Sat

    showAppDialog(
      barrierColor: AppTheme.scrim,
      context: context,
      animationStyle: AppTheme.dialogAnimation,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: AppTheme.elev,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(
            tr('Додати Zoom / Meet лінк', 'Add Zoom / Meet Link'),
            style: TextStyle(
                color: AppTheme.text,
                fontSize: 16,
                fontWeight: FontWeight.w600),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.groupSubjects.isNotEmpty) ...[
                  Text(
                    tr('Оберіть дисципліну:', 'Select subject:'),
                    style:
                        TextStyle(color: AppTheme.text2, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: widget.groupSubjects.contains(selectedSubject)
                        ? selectedSubject
                        : widget.groupSubjects.firstOrNull,
                    isExpanded: true,
                    dropdownColor: AppTheme.surface3,
                    style: TextStyle(color: AppTheme.text, fontSize: 12),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: AppTheme.field,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppTheme.rCtl)),
                    ),
                    items: [
                      ...widget.groupSubjects.map((s) => DropdownMenuItem(
                            value: s,
                            child: Text(s, overflow: TextOverflow.ellipsis),
                          )),
                      DropdownMenuItem(
                        value: '__custom__',
                        child: Text(
                          tr('+ Інша дисципліна...', '+ Other subject...'),
                          style: TextStyle(color: AppTheme.primaryAccent),
                        ),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setDialogState(() {
                          selectedSubject = v;
                          if (v != '__custom__') {
                            customSubjectCtrl.text = v;
                          } else {
                            customSubjectCtrl.clear();
                          }
                        });
                      }
                    },
                  ),
                ],
                if (widget.groupSubjects.isEmpty ||
                    selectedSubject == '__custom__') ...[
                  const SizedBox(height: 10),
                  Text(
                    tr('Дисципліна:', 'Subject:'),
                    style:
                        TextStyle(color: AppTheme.text2, fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: customSubjectCtrl,
                    autofocus: selectedSubject == '__custom__',
                    style: TextStyle(color: AppTheme.text, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: tr('Вища математика', 'Higher Mathematics'),
                      hintStyle:
                          TextStyle(color: AppTheme.text3, fontSize: 13),
                      filled: true,
                      fillColor: AppTheme.field,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppTheme.rCtl)),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  tr('Тиждень:', 'Week:'),
                  style: TextStyle(color: AppTheme.text2, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    (0, tr('Обидва тижні', 'Both weeks')),
                    (1, tr('1-й тиждень', 'Week 1')),
                    (2, tr('2-й тиждень', 'Week 2')),
                  ].map((w) {
                    final isSel = selectedWeek == w.$1;
                    return ChoiceChip(
                      label: Text(w.$2),
                      selected: isSel,
                      selectedColor: AppTheme.primaryAccent,
                      backgroundColor: AppTheme.field,
                      labelStyle: TextStyle(
                        color:
                            isSel ? AppTheme.accentFg : AppTheme.text2,
                        fontSize: 12,
                        fontWeight: isSel ? FontWeight.w600 : FontWeight.normal,
                      ),
                      onSelected: (_) =>
                          setDialogState(() => selectedWeek = w.$1),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                Text(
                  tr('День:', 'Day:'),
                  style: TextStyle(color: AppTheme.text2, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < 7; i++)
                      ChoiceChip(
                        label: Text(i == 0
                            ? tr('Будь-який', 'Any')
                            : AppStrings.weekdaysShort[i - 1]),
                        selected: selectedDay == i,
                        selectedColor: AppTheme.primaryAccent,
                        backgroundColor: AppTheme.field,
                        labelStyle: TextStyle(
                          color: selectedDay == i
                              ? AppTheme.accentFg
                              : AppTheme.text2,
                          fontSize: 12,
                          fontWeight: selectedDay == i
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                        onSelected: (_) =>
                            setDialogState(() => selectedDay = i),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  tr('Тип заняття:', 'Class type:'),
                  style: TextStyle(color: AppTheme.text2, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    ('ALL', tr('Усі типи', 'All types')),
                    ('Лек', tr('Лекції', 'Lectures')),
                    ('Прак', tr('Практики', 'Practicals')),
                    ('Лаб', tr('Лабораторні', 'Labs')),
                  ].map((opt) {
                    final isSel = selectedScope == opt.$1;
                    return ChoiceChip(
                      label: Text(opt.$2),
                      selected: isSel,
                      selectedColor: AppTheme.primaryAccent,
                      backgroundColor: AppTheme.field,
                      labelStyle: TextStyle(
                        color: isSel ? AppTheme.accentFg : AppTheme.text2,
                        fontSize: 12,
                        fontWeight: isSel ? FontWeight.w600 : FontWeight.normal,
                      ),
                      onSelected: (_) =>
                          setDialogState(() => selectedScope = opt.$1),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  style: TextStyle(color: AppTheme.text, fontSize: 13),
                  decoration: InputDecoration(
                    labelText: tr('Посилання (Zoom / Google Meet)',
                        'Conference URL (Zoom / Meet)'),
                    labelStyle:
                        TextStyle(color: AppTheme.text3, fontSize: 12),
                    hintText: 'https://zoom.us/j/...',
                    hintStyle:
                        TextStyle(color: AppTheme.text3, fontSize: 12),
                    filled: true,
                    fillColor: AppTheme.field,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppTheme.rCtl)),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(AppStrings.cancel,
                  style: TextStyle(color: AppTheme.text2)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryAccent),
              onPressed: () async {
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
              },
              child: Text(AppStrings.save,
                  style: TextStyle(
                      color: AppTheme.accentFg, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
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
                backgroundColor: AppTheme.primaryAccent),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsWindowCard(
          title: tr('Zoom / Meet лінки на пари', 'Zoom / Meet Class Links'),
          svg: StudyOsSvgIcons.videoCameraSvg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Додавайте або редагуйте посилання Zoom / Google Meet для ваших дисциплін. Також лінки можна додавати прямо на картці пари у вкладці КПІ:',
                  'Add or edit Zoom / Google Meet links for your subjects. You can also add links directly on any class card in the KPI tab:',
                ),
                style:
                    TextStyle(color: AppTheme.text2, fontSize: 14, height: 1.4),
              ),
              const SizedBox(height: 14),
              DfButton(
                expand: true,
                kind: DfButtonKind.primary,
                svg: StudyOsSvgIcons.linkSvg,
                label: tr('Додати посилання', 'Add New Zoom / Meet Link'),
                onTap: _showAddZoomLinkDialog,
              ),
              const SizedBox(height: 14),
              if (entriesWithLinks.isEmpty)
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                  decoration: BoxDecoration(
                    color: AppTheme.surface2,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.line),
                  ),
                  child: Column(
                    children: [
                      StudyOsSvgIcons.icon(StudyOsSvgIcons.linkOffSvg,
                          color: AppTheme.text3, size: 32),
                      const SizedBox(height: 12),
                      Text(
                        tr('Немає збережених лінків на пари',
                            'No saved class links yet'),
                        style: TextStyle(
                            color: AppTheme.text,
                            fontSize: 15,
                            fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tr(
                          'Натисніть кнопку «Додати нове посилання» вище або кнопку Zoom на потрібній парі у розкладі.',
                          'Tap "Add New Zoom / Meet Link" above or the Zoom button on any class in the schedule.',
                        ),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppTheme.text3, fontSize: 13),
                      ),
                    ],
                  ),
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: entriesWithLinks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final item = entriesWithLinks[idx];
                    final rawKey = item.key;
                    final link = item.value;
                    final displayTitle =
                        ZoomScopeHelper.formatKeyToLabel(rawKey);

                    return Container(
                      decoration: BoxDecoration(
                        color: AppTheme.surface2,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.line),
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 4),
                          title: Text(
                            displayTitle,
                            style: TextStyle(
                                color: AppTheme.text,
                                fontSize: 15,
                                fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            link,
                            style: TextStyle(
                              color: AppTheme.primaryAccent,
                              fontSize: 12,
                              fontFamily: AppTheme.monoFontFamily,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: StudyOsSvgIcons.icon(
                                    StudyOsSvgIcons.editPencilSvg,
                                    color: AppTheme.text2,
                                    size: 16),
                                tooltip: tr('Редагувати лінк', 'Edit link'),
                                onPressed: () => _editExistingZoomLink(
                                    rawKey, displayTitle, link),
                              ),
                              IconButton(
                                icon: StudyOsSvgIcons.icon(
                                    StudyOsSvgIcons.trashSvg,
                                    color: AppTheme.danger,
                                    size: 16),
                                tooltip: tr('Видалити лінк', 'Delete link'),
                                onPressed: () async {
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
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}
