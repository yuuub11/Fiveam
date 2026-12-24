import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/item_categories.dart';
import 'app_confirm_dialog.dart';
import 'df_ui.dart';
import 'study_os_svg_icons.dart';

export '../../data/services/item_categories.dart';

/// True while a category sheet is opening or open: a double tap must not open
/// a second one.
bool _categorySheetOpen = false;

Future<String?> pickItemCategory(BuildContext context, String current) async {
  if (_categorySheetOpen) return null;
  _categorySheetOpen = true;
  try {
    return await _pickItemCategory(context, current);
  } finally {
    _categorySheetOpen = false;
  }
}

Future<String?> _pickItemCategory(BuildContext context, String current) async {
  final types = await ItemCategories.load();
  if (!context.mounted) return null;
  final input = TextEditingController();
  // One pop per sheet: a second tap during the close animation must not
  // pop the screen underneath.
  var closed = false;
  void closeWith(BuildContext ctx, String value) {
    if (closed || !ctx.mounted) return;
    closed = true;
    Navigator.pop(ctx, value);
  }

  final picked = await showDfSheet<String>(
    context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
      Future<void> create() async {
        final typed = input.text.trim();
        if (typed.isEmpty || closed) return;
        // "спорт" and "Спорт" are one category: reuse the existing name.
        final v = types.firstWhere(
            (t) => t.toLowerCase() == typed.toLowerCase(),
            orElse: () => typed);
        if (!types.contains(v)) {
          types.add(v);
          // Saved before the sheet closes: the caller reads the list again
          // right after.
          await ItemCategories.save(types);
        }
        if (ctx.mounted) closeWith(ctx, v);
      }

      return DfSheetBody(
        title: tr('Категорія', 'Category'),
        children: [
          DfGroup(
            color: AppTheme.field,
            children: [
              DfRow(
                onTap: () => closeWith(ctx, ''),
                leading: DfRadio(selected: current.isEmpty),
                body: DfRowText(title: tr('Без категорії', 'No category')),
              ),
              for (final t in [
                ...types,
                if (current.isNotEmpty && !types.contains(current)) current,
              ])
                DfRow(
                  key: ValueKey('cat_$t'),
                  onTap: () => closeWith(ctx, t),
                  leading: DfRadio(selected: current == t),
                  body:
                      DfRowText(title: ItemCategories.label(t), titleLines: 1),
                  trailing: types.contains(t)
                      ? DfIconButton(
                          svg: StudyOsSvgIcons.trashSvg,
                          small: true,
                          tooltip: tr('Видалити категорію', 'Delete category'),
                          onTap: () async {
                            if (!await AppConfirmDialog.show(
                                  ctx,
                                  title: tr('Видалити категорію?',
                                      'Delete the category?'),
                                ) ||
                                !ctx.mounted) {
                              return;
                            }
                            setSheet(() => types.remove(t));
                            unawaited(ItemCategories.save(types));
                            // Its emoji goes with it.
                            unawaited(ItemCategories.setIcon(t, null));
                          },
                        )
                      : null,
                ),
            ],
          ),
          TextField(
            controller: input,
            textCapitalization: TextCapitalization.sentences,
            onSubmitted: (_) => create(),
            style: TextStyle(color: AppTheme.text, fontSize: 15),
            decoration: InputDecoration(
              hintText: tr('Нова категорія, наприклад «Спорт»',
                  'New category, e.g. "Sport"'),
            ),
          ),
          DfButton(
            label: tr('Створити категорію', 'Create category'),
            svg: StudyOsSvgIcons.plusSvg,
            kind: DfButtonKind.secondary,
            expand: true,
            onTap: create,
          ),
        ],
      );
    }),
  );
  disposeAfterClose([input]);
  return picked;
}

/// A field-like row that shows the category and opens [pickItemCategory].
class CategoryField extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  const CategoryField(
      {super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return DfPressable(
      borderRadius: BorderRadius.circular(12),
      onTap: () async {
        final v = await pickItemCategory(context, value);
        if (v != null && context.mounted) onChanged(v);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.line),
        ),
        child: Row(
          children: [
            StudyOsSvgIcons.icon(
              StudyOsSvgIcons.layersSvg,
              size: 18,
              color: AppTheme.text2,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                value.isEmpty
                    ? tr('Без категорії', 'No category')
                    : ItemCategories.label(value),
                style: TextStyle(
                  fontSize: 16,
                  color: value.isEmpty ? AppTheme.text3 : AppTheme.text,
                ),
              ),
            ),
            StudyOsSvgIcons.icon(StudyOsSvgIcons.chevronRightSvg,
                size: 16, color: AppTheme.text3),
          ],
        ),
      ),
    );
  }
}
