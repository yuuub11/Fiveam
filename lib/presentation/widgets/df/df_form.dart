import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../study_os_svg_icons.dart';
import 'df_controls.dart';
import 'df_core.dart';
import 'df_layout.dart';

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

class DfField extends StatefulWidget {
  final TextEditingController controller;
  final String? label;
  final String? hint;
  final String? suffixText;
  final int? minLines;
  final int maxLines;
  final int? maxLength;
  final bool autofocus;
  final bool enabled;
  final TextInputType? keyboardType;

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
    this.enabled = true,
    this.keyboardType,
    this.paste = false,
  });

  @override
  State<DfField> createState() => _DfFieldState();
}

class _DfFieldState extends State<DfField> {
  late final _focus = FocusNode();
  late bool _waits = widget.autofocus && DfPressable.touch;
  Animation<double>? _opening;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_waits || _opening != null) return;
    final opening = ModalRoute.of(context)?.animation;
    if (opening == null || opening.isCompleted) {
      _waits = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _askFocus());
      return;
    }
    _opening = opening..addStatusListener(_onOpening);
  }

  void _onOpening(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _opening?.removeStatusListener(_onOpening);
    _waits = false;
    _askFocus();
  }

  void _askFocus() {
    if (!mounted || FocusScope.of(context).focusedChild != null) return;
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _opening?.removeStatusListener(_onOpening);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DfLabeled(
    widget.label,
    child: TextField(
      controller: widget.controller,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      maxLength: widget.maxLength,
      focusNode: _focus,
      autofocus: widget.autofocus && !DfPressable.touch,
      enabled: widget.enabled,
      keyboardType: widget.keyboardType,
      style: TextStyle(color: AppTheme.text, fontSize: 16),
      decoration: InputDecoration(
        hintText: widget.hint,
        hintMaxLines: 1,
        suffixText: widget.suffixText,
        filled: true,
        fillColor: AppTheme.surface,
        suffixIcon: widget.paste
            ? DfIconButton(
                svg: StudyOsSvgIcons.pasteSvg,
                small: true,
                tooltip: tr('Вставити', 'Paste'),
                onTap: () async {
                  final clip = await Clipboard.getData(Clipboard.kTextPlain);
                  final t = clip?.text?.trim() ?? '';
                  if (t.isEmpty || !context.mounted) return;
                  widget.controller.text = t;
                },
              )
            : null,
      ),
    ),
  );
}

class DfPick extends StatelessWidget {
  final String? label;
  final String value;
  final String svg;
  final VoidCallback? onTap;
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

class DfFormRow extends StatelessWidget {
  final String? svg;
  final Widget? leading;
  final Widget child;
  final Widget? trailing;
  final VoidCallback? onTap;
  const DfFormRow({
    super.key,
    this.svg,
    this.leading,
    required this.child,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final body = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 30,
              child: Align(
                alignment: Alignment.centerLeft,
                child:
                    leading ??
                    (svg == null
                        ? null
                        : StudyOsSvgIcons.icon(
                            svg!,
                            size: 18,
                            color: AppTheme.text2,
                          )),
              ),
            ),
            Expanded(child: child),
            ?trailing,
          ],
        ),
      ),
    );
    final row = Material(
      type: MaterialType.transparency,
      child: onTap == null ? body : InkWell(onTap: onTap, child: body),
    );
    return trailing is DfSwitch ? MergeSemantics(child: row) : row;
  }
}

class DfBareField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final bool enabled;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onSubmitted;
  const DfBareField({
    super.key,
    required this.controller,
    required this.hint,
    this.enabled = true,
    this.keyboardType,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    enabled: enabled,
    keyboardType: keyboardType,
    onSubmitted: onSubmitted,
    style: TextStyle(fontSize: 16, color: AppTheme.text),
    decoration: InputDecoration(
      hintText: hint,
      isDense: true,
      filled: false,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      contentPadding: EdgeInsets.zero,
      hintStyle: TextStyle(fontSize: 16, color: AppTheme.text3),
    ),
  );
}
