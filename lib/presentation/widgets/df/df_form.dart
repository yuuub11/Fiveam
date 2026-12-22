// DayForge UI kit, part: Form fields of sheets and dialogs.
// Shared by every screen through df_ui.dart.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../study_os_svg_icons.dart';
import 'df_controls.dart';
import 'df_core.dart';
import 'df_layout.dart';

/// A form control with its label above.
class DfLabeled extends StatelessWidget {
  final String? label;
  final Widget child;
  const DfLabeled(this.label, {super.key, required this.child});

  @override
  Widget build(BuildContext context) => label == null
      ? child
      : Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [DfLabel(label!), const SizedBox(height: 8), child],
        );
}

/// Text field with its label above.
class DfField extends StatelessWidget {
  final TextEditingController controller;
  final String? label;
  final String? hint;
  final String? suffixText;
  final int? minLines;
  final int maxLines;
  final int? maxLength;
  final bool autofocus;
  final TextInputType? keyboardType;

  /// Shows a button that pastes the clipboard into the field.
  final bool paste;
  const DfField({
    super.key,
    required this.controller,
    this.label,
    this.hint,
    this.suffixText,
    this.minLines,
    this.maxLines = 1,
    this.maxLength,
    this.autofocus = false,
    this.keyboardType,
    this.paste = false,
  });

  @override
  Widget build(BuildContext context) => DfLabeled(
    label,
    child: TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      maxLength: maxLength,
      autofocus: autofocus,
      keyboardType: keyboardType,
      style: TextStyle(color: AppTheme.text, fontSize: 16),
      decoration: InputDecoration(
        hintText: hint,
        hintMaxLines: 1,
        suffixText: suffixText,
        filled: true,
        fillColor: AppTheme.surface,
        suffixIcon: paste
            ? DfIconButton(
                svg: StudyOsSvgIcons.pasteSvg,
                small: true,
                tooltip: tr('Вставити', 'Paste'),
                onTap: () async {
                  final clip = await Clipboard.getData(Clipboard.kTextPlain);
                  final t = clip?.text?.trim() ?? '';
                  if (t.isEmpty || !context.mounted) return;
                  controller.text = t;
                },
              )
            : null,
      ),
    ),
  );
}

/// A field that opens a picker (date, time).
class DfPick extends StatelessWidget {
  final String? label;
  final String value;
  final String svg;
  final VoidCallback onTap;
  const DfPick({
    super.key,
    this.label,
    required this.value,
    required this.svg,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => DfLabeled(
    label,
    child: DfPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.rCtl),
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(AppTheme.rCtl),
          border: Border.all(color: AppTheme.line),
        ),
        child: Row(
          children: [
            StudyOsSvgIcons.icon(svg, size: 18, color: AppTheme.text2),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  color: AppTheme.text,
                  fontFeatures: AppTheme.tabular,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Drop-down list as wide as its place.
class DfDropdown<T> extends StatelessWidget {
  final String? label;
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T> onChanged;
  const DfDropdown({
    super.key,
    this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final chevron = StudyOsSvgIcons.icon(
      StudyOsSvgIcons.chevronDownSvg,
      size: 20,
      color: AppTheme.text2,
    );
    return DfLabeled(
      label,
      child: LayoutBuilder(
        builder: (_, box) => DropdownMenu<T>(
          width: box.maxWidth,
          menuHeight: 320,
          requestFocusOnTap: false,
          initialSelection: value,
          trailingIcon: chevron,
          selectedTrailingIcon: chevron,
          textStyle: TextStyle(fontSize: 16, color: AppTheme.text),
          onSelected: (v) {
            if (v != null) onChanged(v);
          },
          dropdownMenuEntries: [
            for (final (v, l) in items) DropdownMenuEntry(value: v, label: l),
          ],
        ),
      ),
    );
  }
}

/// One choice of several, each on its own row.
class DfOptions<T> extends StatelessWidget {
  final T value;
  final List<(T, String, String?)> items;
  final ValueChanged<T> onChanged;
  const DfOptions({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => DfGroup(
    color: AppTheme.surface,
    dividerIndent: 46,
    children: [
      for (final (v, title, sub) in items)
        DfRow(
          onTap: () => onChanged(v),
          leading: DfRadio(selected: v == value),
          body: DfRowText(
            title: title,
            subtitle: sub,
            titleSize: 15,
            titleWeight: FontWeight.w500,
          ),
        ),
    ],
  );
}
