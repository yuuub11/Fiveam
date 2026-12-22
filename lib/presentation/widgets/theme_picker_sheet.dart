import 'package:material_ui/material_ui.dart';
import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/ui_prefs_service.dart';
import '../../domain/models/planner_entities.dart';
import 'df_ui.dart';
import 'study_os_svg_icons.dart';

/// Theme + accent picker: horizontal theme strip + accent swatches.
class ThemePickerPanel extends StatefulWidget {
  /// Kept for call-site compatibility (compact is the only layout).
  final bool compact;

  const ThemePickerPanel({
    super.key,
    this.compact = true,
  });

  @override
  State<ThemePickerPanel> createState() => _ThemePickerPanelState();
}

class _ThemePickerPanelState extends State<ThemePickerPanel> {
  final SettingsService _settingsService = SettingsService();
  late UserSettings _settings;

  @override
  void initState() {
    super.initState();
    _settings = _settingsService.cachedSettings;
    _settingsService.addListener(_onChanged);
  }

  @override
  void dispose() {
    _settingsService.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() => _settings = _settingsService.cachedSettings);
  }

  Future<void> _selectPalette(String id) async {
    if (AppTheme.paletteId == id) return;
    await _settingsService.saveSettings(
      _settings.copyWith(colorPaletteId: id, themeModeDarkAmoled: false),
    );
  }

  Future<void> _selectAccent(String id) async {
    if (AppTheme.accentId == id) return;
    await _settingsService.saveSettings(_settings.copyWith(accentColorId: id));
  }

  /// All accents in one row: the circles shrink to fit the width.
  Widget _accentRow() => LayoutBuilder(
    builder: (context, box) {
      final n = AppTheme.accents.length;
      final size = ((box.maxWidth - 6.0 * (n - 1)) / n).clamp(22.0, 34.0);
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final a in AppTheme.accents)
            _Swatch(
              size: size,
              color: a.id == 'auto'
                  ? null
                  : (AppTheme.isDark ? a.accent : a.light),
              selected: AppTheme.accentId == a.id,
              tooltip: a.localizedName,
              onTap: () => _selectAccent(a.id),
            ),
        ],
      );
    },
  );

  String _themeName(String id) {
    if (id == 'auto') return tr('Системна', 'System');
    return AppTheme.paletteById(id).localizedName;
  }

  @override
  Widget build(BuildContext context) {
    final current = AppTheme.paletteId;
    const ids = AppTheme.pickerPaletteIds;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        DfLabel(tr('Тема', 'Theme')),
        const SizedBox(height: 8),
        SizedBox(
          // The names grow with the text size.
          height: 74 + MediaQuery.textScalerOf(context).scale(22),
          child: DfWheelScroll(
            builder: (_, wheel) => ListView.separated(
              controller: wheel,
              scrollDirection: Axis.horizontal,
              itemCount: ids.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) => _ThemeTile(
                id: ids[i],
                name: _themeName(ids[i]),
                selected: current == ids[i],
                onTap: () => _selectPalette(ids[i]),
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        DfLabel(tr('Акцент', 'Accent')),
        const SizedBox(height: 10),
        _accentRow(),
        const SizedBox(height: 22),
        const _TextSizeSlider(),
      ],
    );
  }
}

class _ThemeTile extends StatelessWidget {
  final String id;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  const _ThemeTile({
    required this.id,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final system = id == 'auto';
    final pal = AppTheme.paletteById(system ? 'graphite' : id);
    final light = AppTheme.paletteById('light');
    return Semantics(
      button: true,
      selected: selected,
      child: DfPressable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 64),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: AppMotion.of(context, AppMotion.fast),
                width: 64,
                height: 64,
                padding: const EdgeInsets.all(8),
                alignment: Alignment.bottomRight,
                decoration: BoxDecoration(
                  color: system ? null : pal.cardSurface,
                  // System: half dark, half light, with a sharp edge.
                  gradient: system
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          stops: const [0.5, 0.5],
                          colors: [pal.cardSurface, light.canvas],
                        )
                      : null,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    width: selected ? 2 : 1,
                    color: selected ? AppTheme.text : AppTheme.lineStrong,
                  ),
                ),
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: system ? light.defaultAccent : pal.defaultAccent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Text(
                name,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? AppTheme.text : AppTheme.text2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Text size as a slider. The sample line changes while the thumb moves; the
/// app follows when it is released.
class _TextSizeSlider extends StatefulWidget {
  const _TextSizeSlider();

  @override
  State<_TextSizeSlider> createState() => _TextSizeSliderState();
}

class _TextSizeSliderState extends State<_TextSizeSlider> {
  static const _sizes = UiPrefsService.textSizes;
  int? _drag;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: UiPrefsService(),
      builder: (context, _) {
        final ui = UiPrefsService();
        final now = _sizes.indexOf(ui.textScale).clamp(0, _sizes.length - 1);
        final i = _drag ?? now;
        final pct = '${(_sizes[i] * 100).round()}%';
        TextStyle a(double size) => TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w600,
          color: AppTheme.text2,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DfLabel(
              tr('Розмір тексту', 'Text size'),
              trailing: Text(
                pct,
                style: dfNum(
                  size: 14,
                  weight: FontWeight.w500,
                  color: AppTheme.text2,
                ),
              ),
            ),
            Row(
              children: [
                Text('A', style: a(13)),
                Expanded(
                  child: Slider(
                    value: i.toDouble(),
                    max: _sizes.length - 1,
                    divisions: _sizes.length - 1,
                    semanticFormatterCallback: (v) =>
                        '${(_sizes[v.round()] * 100).round()}%',
                    onChanged: (v) => setState(() => _drag = v.round()),
                    onChangeEnd: (v) async {
                      await ui.setTextScale(_sizes[v.round()]);
                      if (mounted) setState(() => _drag = null);
                    },
                  ),
                ),
                Text('A', style: a(20)),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                tr(
                  'Так виглядатиме текст у плані',
                  'Text in the plan will look like this',
                ),
                style: TextStyle(
                  fontSize: 16 * _sizes[i] / _sizes[now],
                  color: AppTheme.text,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Swatch extends StatelessWidget {
  final Color? color;
  final bool selected;
  final String tooltip;
  final VoidCallback onTap;
  final double size;

  const _Swatch({
    required this.color,
    required this.selected,
    required this.tooltip,
    required this.onTap,
    this.size = 34,
  });

  @override
  Widget build(BuildContext context) {
    final ring = color ?? AppTheme.text2;
    return Semantics(
      selected: selected,
      child: DfPressable(
        onTap: onTap,
        scale: 0.9,
        tooltip: tooltip,
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.fast),
          width: size,
          height: size,
          padding: EdgeInsets.all(size < 30 ? 2 : 3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? ring : Colors.transparent,
              width: 2,
            ),
          ),
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              gradient: color == null
                  ? SweepGradient(
                      colors: [
                        AppTheme.info,
                        AppTheme.violet,
                        AppTheme.danger,
                        AppTheme.warning,
                        AppTheme.success,
                        AppTheme.info,
                      ],
                    )
                  : null,
            ),
            child: selected
                ? Center(
                    child: StudyOsSvgIcons.icon(
                      StudyOsSvgIcons.checkSvg,
                      size: 14,
                      color: color == null
                          ? Colors.white
                          : (ThemeData.estimateBrightnessForColor(color!) ==
                                    Brightness.dark
                                ? Colors.white
                                : const Color(0xFF0B0D10)),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}
