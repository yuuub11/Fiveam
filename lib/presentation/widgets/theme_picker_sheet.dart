import 'package:material_ui/material_ui.dart';
import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/settings_service.dart';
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
          height: 112,
          child: DfWheelScroll(
            builder: (_, wheel) => ListView.separated(
              controller: wheel,
              scrollDirection: Axis.horizontal,
              itemCount: ids.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) => SizedBox(
                width: 118,
                child: _ThemeTile(
                  id: ids[i],
                  name: _themeName(ids[i]),
                  selected: current == ids[i],
                  onTap: () => _selectPalette(ids[i]),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        _accentRow(),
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

  static const double radius = 14;
  static const double inset = 9;

  Widget _preview(AppPalettePreset p) {
    Widget bar(double w, Color c) => FractionallySizedBox(
      widthFactor: w,
      child: Container(
        height: 7,
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
    return Expanded(
      child: Semantics(
        selected: selected,
        child: Container(
          height: 56,
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: p.canvas,
            // Nested in the tile: tile radius minus its padding.
            borderRadius: BorderRadius.circular(
                AppTheme.rInner(_ThemeTile.radius, _ThemeTile.inset)),
            border: Border.all(
                color: p.textPrimary.withValues(
                    alpha: p.isDark
                        ? AppTheme.lineAlphaDark
                        : AppTheme.lineAlphaLight)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              bar(0.58, p.textPrimary.withValues(alpha: 0.85)),
              bar(1, p.cardSurfaceActive),
              bar(0.32, p.defaultAccent),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final previews = id == 'auto'
        ? [AppTheme.paletteById('light'), AppTheme.paletteById('graphite')]
        : [AppTheme.paletteById(id)];
    return DfPressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.fast),
        padding: const EdgeInsets.all(inset),
        // The outline is the tile's own edge: no ring outside it.
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: selected ? AppTheme.primaryAccent : AppTheme.line,
            width: 1.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                for (var i = 0; i < previews.length; i++) ...[
                  if (i > 0) const SizedBox(width: 4),
                  _preview(previews[i]),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: AppTheme.text,
              ),
            ),
          ],
        ),
      ),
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
