import 'package:material_ui/material_ui.dart';
import '../localization/app_strings.dart';

class AppPalettePreset {
  final String id;
  final String name;
  final String subtitle;
  final String subtitleEn;
  final Color canvas;
  final Color surfaceLowest;
  final Color surfaceLow;
  final Color cardSurface;
  final Color surfaceContainer;
  final Color cardSurfaceActive;
  final Color surfaceHighest;
  final Color borderSubtle;
  final Color borderMuted;
  final Color borderHover;
  final Color defaultAccent;
  final Color defaultLight;
  final Color defaultTint;
  final Color secondaryLive;
  final Color secondaryGlow;
  final Color dangerRose;
  final Color streak;
  final Color streakSubtle;
  final Color badgeLek;
  final Color badgeLekBg;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final bool isDark;

  const AppPalettePreset({
    required this.id,
    required this.name,
    required this.subtitle,
    this.subtitleEn = '',
    required this.canvas,
    required this.surfaceLowest,
    required this.surfaceLow,
    required this.cardSurface,
    required this.surfaceContainer,
    required this.cardSurfaceActive,
    required this.surfaceHighest,
    required this.borderSubtle,
    required this.borderMuted,
    required this.borderHover,
    required this.defaultAccent,
    required this.defaultLight,
    required this.defaultTint,
    required this.secondaryLive,
    required this.secondaryGlow,
    this.dangerRose = const Color(0xFFEE6C7A),
    this.streak = const Color(0xFFF59E0B),
    this.streakSubtle = const Color(0xFF2D1F08),
    this.badgeLek = const Color(0xFF91C3F6),
    this.badgeLekBg = const Color(0xFF192A3C),
    this.textPrimary = const Color(0xFFE8E8E8),
    this.textSecondary = const Color(0xFFB4B4B4),
    this.textTertiary = const Color(0xFF8F8F8F),
    this.isDark = true,
  });

  String get nameEn => subtitleEn.isNotEmpty ? subtitleEn : subtitle;

  /// The theme name in the interface language.
  String get localizedName => tr(name, nameEn);
}

class AppAccentPreset {
  final String id;
  final String name;
  final String nameEn;
  final Color accent;
  final Color light;
  final Color tint;

  const AppAccentPreset({
    required this.id,
    required this.name,
    this.nameEn = '',
    required this.accent,
    required this.light,
    required this.tint,
  });

  String get localizedName => tr(name, nameEn.isNotEmpty ? nameEn : name);
}

/// Motion tokens shared by every animation in the app (see showcase/REDESIGN.md, section 6).
class AppMotion {
  static const Curve easeOut = Cubic(0.23, 1, 0.32, 1);
  static const Curve drawer = Cubic(0.32, 0.72, 0, 1);
  static const Duration press = Duration(milliseconds: 120);
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration base = Duration(milliseconds: 220);
  static const Duration slide = Duration(milliseconds: 260);
  static const Duration slow = Duration(milliseconds: 300);
  static const Duration sheet = Duration(milliseconds: 420);
  static const Duration sheetOut = Duration(milliseconds: 240);

  /// Blur of an icon that is swapped out (DfIconSwap).
  static const double swapBlur = 4;

  /// True when the system asks for reduced motion, or the app's own
  /// switch (Personalization → Animations → Off) does: the app's builder
  /// sets disableAnimations for both.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [d], or no animation at all with reduced motion.
  static Duration of(BuildContext context, Duration d) =>
      reduced(context) ? Duration.zero : d;
}

/// Semantic design tokens: every UI color comes from here.
/// [bg] screen, [surface] card, [surface2] nested block, [surface3] tracks,
/// [line] hairlines, [lineStrong] control borders, [text] / [text2] / [text3].
class AppTheme {
  static String paletteId = 'graphite';
  static String accentId = 'auto';

  /// Accent of the open tab (Personalization → tab accents). Null = [accentId].
  static final ValueNotifier<String?> accentOverride = ValueNotifier(null);

  /// The accent id in use now: the tab's own, else the global one.
  static String get effectiveAccentId => accentOverride.value ?? accentId;

  static const List<AppPalettePreset> palettes = [
    AppPalettePreset(
      id: 'graphite',
      name: 'Графіт',
      subtitle: 'Графіт',
      subtitleEn: 'Graphite',
      canvas: Color(0xFF0E1014),
      surfaceLowest: Color(0xFF0E1014),
      surfaceLow: Color(0xFF15181E),
      cardSurface: Color(0xFF15181E),
      surfaceContainer: Color(0xFF1E222A),
      cardSurfaceActive: Color(0xFF252A34),
      surfaceHighest: Color(0xFF252A34),
      borderSubtle: Color(0xFF262B34),
      borderMuted: Color(0xFF262B34),
      borderHover: Color(0xFF3B424E),
      defaultAccent: Color(0xFF4C7EFF),
      defaultLight: Color(0xFF4C7EFF),
      defaultTint: Color(0xFF4C7EFF),
      secondaryLive: Color(0xFF3FB950),
      secondaryGlow: Color(0xFF3FB950),
      dangerRose: Color(0xFFEE6C7A),
      streak: Color(0xFFE3B04F),
      streakSubtle: Color(0xFF1E222A),
      badgeLek: Color(0xFF6FA8FF),
      badgeLekBg: Color(0xFF1E222A),
      textPrimary: Color(0xFFF3F4F6),
      textSecondary: Color(0xFF9BA3B0),
      textTertiary: Color(0xFF848C98),
      isDark: true,
    ),
    AppPalettePreset(
      id: 'light',
      name: 'Світла',
      subtitle: 'Світла',
      subtitleEn: 'Light',
      canvas: Color(0xFFF4F5F7),
      surfaceLowest: Color(0xFFEFF1F4),
      surfaceLow: Color(0xFFFFFFFF),
      cardSurface: Color(0xFFFFFFFF),
      surfaceContainer: Color(0xFFEFF1F4),
      cardSurfaceActive: Color(0xFFE4E7EB),
      surfaceHighest: Color(0xFFE4E7EB),
      borderSubtle: Color(0xFFE4E7EB),
      borderMuted: Color(0xFFE4E7EB),
      borderHover: Color(0xFFC9CFD6),
      defaultAccent: Color(0xFF2B66E6),
      defaultLight: Color(0xFF2B66E6),
      defaultTint: Color(0xFF2B66E6),
      secondaryLive: Color(0xFF177030),
      secondaryGlow: Color(0xFF177030),
      dangerRose: Color(0xFFB4293A),
      streak: Color(0xFF835810),
      streakSubtle: Color(0xFFEFF1F4),
      badgeLek: Color(0xFF1555DC),
      badgeLekBg: Color(0xFFEFF1F4),
      textPrimary: Color(0xFF15181C),
      textSecondary: Color(0xFF59626C),
      textTertiary: Color(0xFF5F6872),
      isDark: false,
    ),
    AppPalettePreset(
      id: 'black',
      name: 'Чорна OLED',
      subtitle: 'Чорна OLED',
      subtitleEn: 'Black OLED',
      canvas: Color(0xFF000000),
      surfaceLowest: Color(0xFF000000),
      surfaceLow: Color(0xFF0D0D0E),
      cardSurface: Color(0xFF0D0D0E),
      surfaceContainer: Color(0xFF161618),
      cardSurfaceActive: Color(0xFF202023),
      surfaceHighest: Color(0xFF202023),
      borderSubtle: Color(0xFF1F1F22),
      borderMuted: Color(0xFF1F1F22),
      borderHover: Color(0xFF38383D),
      defaultAccent: Color(0xFF8E97F8),
      defaultLight: Color(0xFF8E97F8),
      defaultTint: Color(0xFF8E97F8),
      secondaryLive: Color(0xFF3FB950),
      secondaryGlow: Color(0xFF3FB950),
      dangerRose: Color(0xFFEE6C7A),
      streak: Color(0xFFE3B04F),
      streakSubtle: Color(0xFF161618),
      badgeLek: Color(0xFF6FA0F7),
      badgeLekBg: Color(0xFF161618),
      textPrimary: Color(0xFFF3F3F4),
      textSecondary: Color(0xFF9B9BA1),
      textTertiary: Color(0xFF87878D),
      isDark: true,
    ),
    AppPalettePreset(
      id: 'midnight',
      name: 'Північ',
      subtitle: 'Північ',
      subtitleEn: 'Midnight',
      canvas: Color(0xFF0B111D),
      surfaceLowest: Color(0xFF0B111D),
      surfaceLow: Color(0xFF101829),
      cardSurface: Color(0xFF101829),
      surfaceContainer: Color(0xFF162135),
      cardSurfaceActive: Color(0xFF1D2B44),
      surfaceHighest: Color(0xFF1D2B44),
      borderSubtle: Color(0xFF1D2A42),
      borderMuted: Color(0xFF1D2A42),
      borderHover: Color(0xFF324566),
      defaultAccent: Color(0xFF62B0F4),
      defaultLight: Color(0xFF62B0F4),
      defaultTint: Color(0xFF62B0F4),
      secondaryLive: Color(0xFF3FB950),
      secondaryGlow: Color(0xFF3FB950),
      dangerRose: Color(0xFFEE6C7A),
      streak: Color(0xFFE3B04F),
      streakSubtle: Color(0xFF162135),
      badgeLek: Color(0xFF6FA0F7),
      badgeLekBg: Color(0xFF162135),
      textPrimary: Color(0xFFE6ECF6),
      textSecondary: Color(0xFF93A2BA),
      textTertiary: Color(0xFF8393AB),
      isDark: true,
    ),
    AppPalettePreset(
      id: 'forest',
      name: 'Ліс',
      subtitle: 'Ліс',
      subtitleEn: 'Forest',
      canvas: Color(0xFF0C1310),
      surfaceLowest: Color(0xFF0C1310),
      surfaceLow: Color(0xFF121B17),
      cardSurface: Color(0xFF121B17),
      surfaceContainer: Color(0xFF18241E),
      cardSurfaceActive: Color(0xFF1F2F27),
      surfaceHighest: Color(0xFF1F2F27),
      borderSubtle: Color(0xFF203028),
      borderMuted: Color(0xFF203028),
      borderHover: Color(0xFF354C3F),
      defaultAccent: Color(0xFF55C795),
      defaultLight: Color(0xFF55C795),
      defaultTint: Color(0xFF55C795),
      secondaryLive: Color(0xFF3FB950),
      secondaryGlow: Color(0xFF3FB950),
      dangerRose: Color(0xFFEE6C7A),
      streak: Color(0xFFE3B04F),
      streakSubtle: Color(0xFF18241E),
      badgeLek: Color(0xFF6FA0F7),
      badgeLekBg: Color(0xFF18241E),
      textPrimary: Color(0xFFE7EFEA),
      textSecondary: Color(0xFF95A79C),
      textTertiary: Color(0xFF85978C),
      isDark: true,
    ),
    AppPalettePreset(
      id: 'dusk',
      name: 'Сутінки',
      subtitle: 'Сутінки',
      subtitleEn: 'Dusk',
      canvas: Color(0xFF14111A),
      surfaceLowest: Color(0xFF14111A),
      surfaceLow: Color(0xFF1B1723),
      cardSurface: Color(0xFF1B1723),
      surfaceContainer: Color(0xFF231E2D),
      cardSurfaceActive: Color(0xFF2C2639),
      surfaceHighest: Color(0xFF2C2639),
      borderSubtle: Color(0xFF2B2537),
      borderMuted: Color(0xFF2B2537),
      borderHover: Color(0xFF463C58),
      defaultAccent: Color(0xFFB097FA),
      defaultLight: Color(0xFFB097FA),
      defaultTint: Color(0xFFB097FA),
      secondaryLive: Color(0xFF3FB950),
      secondaryGlow: Color(0xFF3FB950),
      dangerRose: Color(0xFFEE6C7A),
      streak: Color(0xFFE3B04F),
      streakSubtle: Color(0xFF231E2D),
      badgeLek: Color(0xFF6FA0F7),
      badgeLekBg: Color(0xFF231E2D),
      textPrimary: Color(0xFFEEEAF4),
      textSecondary: Color(0xFFA49CB3),
      textTertiary: Color(0xFF948CA3),
      isDark: true,
    ),
    AppPalettePreset(
      id: 'paper',
      name: 'Папір',
      subtitle: 'Папір',
      subtitleEn: 'Paper',
      canvas: Color(0xFFF3EEE5),
      surfaceLowest: Color(0xFFECE6DA),
      surfaceLow: Color(0xFFFBF8F2),
      cardSurface: Color(0xFFFBF8F2),
      surfaceContainer: Color(0xFFECE6DA),
      cardSurfaceActive: Color(0xFFE2DACB),
      surfaceHighest: Color(0xFFE2DACB),
      borderSubtle: Color(0xFFE2DACB),
      borderMuted: Color(0xFFE2DACB),
      borderHover: Color(0xFFCBC0AC),
      defaultAccent: Color(0xFF984625),
      defaultLight: Color(0xFF984625),
      defaultTint: Color(0xFF984625),
      secondaryLive: Color(0xFF116329),
      secondaryGlow: Color(0xFF116329),
      dangerRose: Color(0xFFA92636),
      streak: Color(0xFF7C530F),
      streakSubtle: Color(0xFFECE6DA),
      badgeLek: Color(0xFF144FCF),
      badgeLekBg: Color(0xFFECE6DA),
      textPrimary: Color(0xFF27221D),
      textSecondary: Color(0xFF695F54),
      textTertiary: Color(0xFF695F54),
      isDark: false,
    ),
  ];

  /// In an accent preset: [AppAccentPreset.accent] is the value for dark
  /// themes, [AppAccentPreset.light] is the value for light themes.
  static const List<AppAccentPreset> accents = [
    AppAccentPreset(
        id: 'auto',
        name: 'Від теми',
        nameEn: 'From theme',
        accent: Color(0xFF4C7EFF),
        light: Color(0xFF2B66E6),
        tint: Color(0xFF4C7EFF)),
    AppAccentPreset(
        id: 'mineral_blue',
        name: 'Синій',
        nameEn: 'Blue',
        accent: Color(0xFF4C7EFF),
        light: Color(0xFF2B66E6),
        tint: Color(0xFF4C7EFF)),
    AppAccentPreset(
        id: 'muted_violet',
        name: 'Фіолетовий',
        nameEn: 'Violet',
        accent: Color(0xFFA78BFA),
        light: Color(0xFF623DDE),
        tint: Color(0xFFA78BFA)),
    AppAccentPreset(
        id: 'sage_emerald',
        name: 'Смарагд',
        nameEn: 'Emerald',
        accent: Color(0xFF4CC38A),
        light: Color(0xFF126C43),
        tint: Color(0xFF4CC38A)),
    AppAccentPreset(
        id: 'warm_amber',
        name: 'Бурштин',
        nameEn: 'Amber',
        accent: Color(0xFFE8B04A),
        light: Color(0xFF865308),
        tint: Color(0xFFE8B04A)),
    AppAccentPreset(
        id: 'rose',
        name: 'Рожевий',
        nameEn: 'Rose',
        accent: Color(0xFFF0788A),
        light: Color(0xFFAE2941),
        tint: Color(0xFFF0788A)),
    AppAccentPreset(
        id: 'sky_cyan',
        name: 'Блакить',
        nameEn: 'Cyan',
        accent: Color(0xFF4CC3D9),
        light: Color(0xFF0A677A),
        tint: Color(0xFF4CC3D9)),
    AppAccentPreset(
        id: 'terracotta',
        name: 'Теракот',
        nameEn: 'Terracotta',
        accent: Color(0xFFE38D68),
        light: Color(0xFF984625),
        tint: Color(0xFFE38D68)),
    AppAccentPreset(
        id: 'mono_silver',
        name: 'Моно',
        nameEn: 'Mono',
        accent: Color(0xFFE9EBEE),
        light: Color(0xFF1B1E22),
        tint: Color(0xFFE9EBEE)),
  ];

  /// Theme ids shown in the picker. 'auto' follows the system brightness.
  static const List<String> pickerPaletteIds = [
    'auto',
    'graphite',
    'light',
    'black',
    'paper',
    'midnight',
    'forest',
    'dusk',
  ];

  static String normalizePaletteId(String palette) => switch (palette) {
        'nordic_obsidian' => 'graphite',
        'amoled_pitch' => 'black',
        'navy' => 'midnight',
        'deep_space' => 'midnight',
        'nordic_sage' => 'forest',
        'warm_quartz' => 'paper',
        _ => palette,
      };

  /// [amoledOverride] is not used any more (the AMOLED look is the
  /// 'amoled_pitch' palette); it stays so callers and tests keep working.
  static void applySettings({
    required String palette,
    required String accent,
    bool? amoledOverride,
  }) {
    final normalized = normalizePaletteId(palette);
    paletteId = normalized == 'auto' || palettes.any((p) => p.id == normalized)
        ? normalized
        : 'graphite';
    final acc = accent == 'steel_indigo' ? 'muted_violet' : accent;
    accentId = accents.any((a) => a.id == acc) ? acc : 'auto';
  }

  /// The palette id after 'auto' is resolved against the system brightness.
  static String get resolvedPaletteId {
    if (paletteId != 'auto') return paletteId;
    final b = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    return b == Brightness.dark ? 'graphite' : 'light';
  }

  static AppPalettePreset paletteById(String id) {
    for (final p in palettes) {
      if (p.id == id) return p;
    }
    return palettes.first;
  }

  // Cached resolved theme snapshot: avoids linear palette/accent scans and
  // Color.withValues() allocations on every getter access during build().
  static String? _cachePalKey;
  static String? _cacheAccKey;
  static AppPalettePreset _cachePal = palettes.first;
  static Color _cacheLine = const Color(0x14FFFFFF);
  static Color _cacheLineStrong = const Color(0x30FFFFFF);
  static Color _cacheControl = const Color(0x66FFFFFF);
  static Color _cacheHover = const Color(0x0FFFFFFF);
  static Color _cacheAccent = palettes.first.defaultAccent;
  static Color _cacheAccentSoft = palettes.first.defaultAccent;

  static void _ensureCache() {
    final palKey = resolvedPaletteId;
    final accKey = effectiveAccentId;
    if (_cachePalKey == palKey && _cacheAccKey == accKey) return;
    _cachePalKey = palKey;
    _cacheAccKey = accKey;
    final pal = paletteById(palKey);
    _cachePal = pal;
    final dark = pal.isDark;
    final txt = pal.textPrimary;
    _cacheLine = txt.withValues(alpha: dark ? lineAlphaDark : lineAlphaLight);
    _cacheLineStrong =
        txt.withValues(alpha: dark ? lineStrongAlphaDark : lineStrongAlphaLight);
    _cacheControl =
        txt.withValues(alpha: dark ? controlAlphaDark : controlAlphaLight);
    _cacheHover = txt.withValues(alpha: 0.06);
    AppAccentPreset? custom;
    if (accKey != 'auto') {
      for (final a in accents) {
        if (a.id == accKey) {
          custom = a;
          break;
        }
      }
    }
    final acc = custom == null
        ? pal.defaultAccent
        : (dark ? custom.accent : custom.light);
    _cacheAccent = acc;
    _cacheAccentSoft = acc.withValues(alpha: 0.14);
  }

  static AppPalettePreset get currentPalette {
    _ensureCache();
    return _cachePal;
  }

  static bool get isDark {
    _ensureCache();
    return _cachePal.isDark;
  }

  // ---- Core roles ----
  static Color get bg => currentPalette.canvas;
  static Color get surface => currentPalette.cardSurface;
  static Color get surface2 => currentPalette.surfaceContainer;
  static Color get surface3 => currentPalette.cardSurfaceActive;
  /// Borders are the text colour with alpha, so they blend with any surface
  /// (DESIGN.md, UI rules).
  static Color get line {
    _ensureCache();
    return _cacheLine;
  }
  static Color get lineStrong {
    _ensureCache();
    return _cacheLineStrong;
  }
  /// Border of an empty checkbox or radio and the off switch track: a
  /// control, not a hairline, so it needs 3:1 against the card (WCAG
  /// 1.4.11). lineStrong gave 1.6:1.
  static Color get control {
    _ensureCache();
    return _cacheControl;
  }
  static const double controlAlphaDark = 0.40;
  static const double controlAlphaLight = 0.52;
  static const double lineAlphaDark = 0.08;
  static const double lineAlphaLight = 0.12;
  static const double lineStrongAlphaDark = 0.19;
  static const double lineStrongAlphaLight = 0.23;
  static Color get text => currentPalette.textPrimary;
  static Color get text2 => currentPalette.textSecondary;
  static Color get text3 => currentPalette.textTertiary;

  /// Recessed fill for inputs.
  static Color get field => currentPalette.surfaceLowest;

  /// Segmented control track and thumb.
  static Color get track => isDark ? surface : surface3;
  static Color get thumb => isDark ? surface3 : surface;

  /// Sheets and dialogs.
  static Color get elev => isDark ? surface2 : surface;
  static Color get scrim =>
      isDark ? const Color(0x99000000) : const Color(0x5C14161C);
  static Color get hover {
    _ensureCache();
    return _cacheHover;
  }

  /// Fill of a chip that is not chosen.
  static Color get chip => text.withValues(alpha: isDark ? 0.08 : 0.07);

  // ---- Accent ----
  static Color get primaryAccent {
    _ensureCache();
    return _cacheAccent;
  }

  static Color get accent => primaryAccent;

  /// The blue accent on dark themes: too light under white text.
  static const Color _blueAccent = Color(0xFF4C7EFF);
  static bool get _blueOnDark => isDark && primaryAccent == _blueAccent;

  /// Fill of buttons and chosen chips: [accentFg] on it reads at 4.5:1.
  static Color get accentFill => _blueOnDark
      ? const Color(0xFF3A69E6)
      : _lightFills[primaryAccent.toARGB32()] ?? primaryAccent;

  /// Light themes: accent text is deeper than the button fill.
  static const Map<int, Color> _lightFills = {
    0xFF623DDE: Color(0xFF6D4AE0), // violet
    0xFF126C43: Color(0xFF168653), // emerald
    0xFF865308: Color(0xFFA66809), // amber
    0xFFAE2941: Color(0xFFD23F59), // rose
    0xFF0A677A: Color(0xFF0D8098), // cyan
    0xFF984625: Color(0xFFB4532C), // terracotta, paper
  };

  /// Text and icons placed on [accentFill].
  static Color get accentFg => isDark && !_blueOnDark
      ? const Color(0xFF0B0D10)
      : const Color(0xFFFFFFFF);
  static Color get accentSoft {
    _ensureCache();
    return _cacheAccentSoft;
  }

  // ---- Semantic ----
  static Color get success => currentPalette.secondaryLive;
  static Color get warning => currentPalette.streak;
  static Color get danger => currentPalette.dangerRose;
  /// Text on a [danger] fill.
  static Color get dangerFg =>
      isDark ? const Color(0xFF0B0D10) : const Color(0xFFFFFFFF);
  static Color get info => currentPalette.badgeLek;
  static Color get violet =>
      isDark ? const Color(0xFFA893F5) : const Color(0xFF5E3CD4);
  static Color get cyan =>
      isDark ? const Color(0xFF4CC3D9) : const Color(0xFF0A6375);

  /// Soft tinted background for a tag, pill or banner of color [c].
  static Color soft(Color c, [double alpha = 0.13]) =>
      c.withValues(alpha: alpha);


  // ---- Streak levels ----
  // The streak color shows how long the run is:
  // 0 = none, 1-6 = start, 7-29 = week, 30-99 = month, 100+ = hundred.
  static const int streakWeekDays = 7;
  static const int streakMonthDays = 30;
  static const int streakHundredDays = 100;

  /// Level 0..4 of a streak of [days] days. Negative values count as 0.
  static int streakLevel(int days) {
    if (days >= streakHundredDays) return 4;
    if (days >= streakMonthDays) return 3;
    if (days >= streakWeekDays) return 2;
    if (days >= 1) return 1;
    return 0;
  }

  static const _fireDark = [
    Color(0xFFFFD166),
    Color(0xFFFF9F43),
    Color(0xFFFF6B6B),
    Color(0xFFC084FC),
  ];
  static const _fireLight = [
    Color(0xFF975F0E),
    Color(0xFFC2560C),
    Color(0xFFC53030),
    Color(0xFF7E3BCB),
  ];

  /// Fire color of a streak of [days] days.
  static Color streakColor(int days) {
    final l = streakLevel(days);
    return l == 0 ? text3 : (isDark ? _fireDark : _fireLight)[l - 1];
  }

  /// Text on a [streakColor] pill.
  static Color get streakFg =>
      isDark ? const Color(0xFF1A1206) : const Color(0xFFFFFFFF);

  static const List<BoxShadow> _floatShadowDark = [
    BoxShadow(color: Color(0x80000000), offset: Offset(0, 16), blurRadius: 48),
  ];
  static const List<BoxShadow> _floatShadowLight = [
    BoxShadow(color: Color(0x29000000), offset: Offset(0, 16), blurRadius: 48),
  ];
  static const List<BoxShadow> _fabShadowDark = [
    BoxShadow(color: Color(0x47000000), offset: Offset(0, 6), blurRadius: 18),
  ];
  static const List<BoxShadow> _fabShadowLight = [
    BoxShadow(color: Color(0x29000000), offset: Offset(0, 6), blurRadius: 18),
  ];

  /// The only shadows in the design: FAB, sheets, dialogs.
  static List<BoxShadow> get floatShadow =>
      isDark ? _floatShadowDark : _floatShadowLight;
  static List<BoxShadow> get fabShadow =>
      isDark ? _fabShadowDark : _fabShadowLight;

  // ---- Shape ----
  static const double rCard = 18;
  static const double rCtl = 12;

  /// Width of the faded edge of a horizontal list.
  static const double fadeEdge = 24;

  /// Gap between a control's track and its thumb.
  static const double ctlInset = 3;

  /// Radius of a thumb or chip inside a track: nested corners keep one
  /// curve when the inner radius is the outer one minus the gap.
  static const double rCtlInner = rCtl - ctlInset;

  /// Inner radius for any nested shape: [outer] minus the [gap] between.
  static double rInner(double outer, double gap) =>
      outer - gap < 2 ? 2 : outer - gap;
  static const double rBtn = 14;
  static const double rSheet = 24;

  // ---- Typography ----
  /// The whole interface uses Geist (user choice), including codes and numbers.
  static const String uiFontFamily = 'Geist';

  /// Code strings only: keys, ids, urls. Numbers use the UI font + [tabular].
  static const String monoFontFamily = 'Geist';
  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  // Lesson type badges: text color; background is soft(color).
  // KPI pair types: the colours of the KPI schedule and the home widget.
  static Color get tagLectureText => const Color(0xFF4B3FB5);
  static Color get tagLabText => const Color(0xFFA0521C);
  static Color get tagPracText => const Color(0xFFC62836);
  static const Color tagLectureBg = Color(0xFFE6E3FA);
  static const Color tagLabBg = Color(0xFFF6EBCB);
  static const Color tagPracBg = Color(0xFFFCE6EA);

  /// Habit colors for the color picker (saved per habit as hex).
  static const List<Color> habitPalette = [
    Color(0xFF8F7CF0), // violet
    Color(0xFF3FB67F), // green
    Color(0xFF35AFC6), // cyan
    Color(0xFF5B8DEF), // blue
    Color(0xFFD9A441), // amber
    Color(0xFFE5677A), // rose
    Color(0xFFD9805C), // terracotta
    Color(0xFF7C8794), // slate
  ];

  // Palette colors as shown: lighter in dark themes, deeper in light ones.
  static const Map<int, (int, int)> _habitTones = {
    0xFF8F7CF0: (0xFFA594FF, 0xFF6D57E0),
    0xFF3FB67F: (0xFF4FD394, 0xFF1F9A63),
    0xFF35AFC6: (0xFF4CC6DC, 0xFF1A8FA6),
    0xFF5B8DEF: (0xFF7AA6FF, 0xFF2F66D8),
    0xFFD9A441: (0xFFEDB955, 0xFFB07D18),
    0xFFE5677A: (0xFFF58A9A, 0xFFC8405A),
    0xFFD9805C: (0xFFEE9B78, 0xFFB55A34),
    0xFF7C8794: (0xFF9AA6B4, 0xFF5C6875),
  };

  /// [c] of a habit for the current theme.
  static Color habitTone(Color c) {
    final t = _habitTones[c.toARGB32()];
    return t == null ? c : Color(isDark ? t.$1 : t.$2);
  }

  static double _contrast(Color a, Color b) {
    final x = a.computeLuminance(), y = b.computeLuminance();
    return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
  }

  /// Fill, border and text of a habit card. The fill gets darker until white
  /// text reads on it (a bright custom color).
  static ({Color fill, Color border, Color fg, Color fg2}) habitCard(Color c) {
    final t = habitTone(c);
    if (!isDark) {
      return (
        fill: Color.lerp(const Color(0xFFFFFFFF), t, 0.40)!,
        border: Color.lerp(const Color(0xFFFFFFFF), t, 0.58)!,
        fg: text,
        fg2: text.withValues(alpha: 0.78),
      );
    }
    const white = Color(0xFFFFFFFF), black = Color(0xFF000000);
    var k = 0.60;
    while (k > 0.2 && _contrast(white, Color.lerp(black, t, k)!) < 4.6) {
      k -= 0.02;
    }
    return (
      fill: Color.lerp(black, t, k)!,
      border: Color.lerp(black, t, k + 0.22)!,
      fg: white,
      fg2: white.withValues(alpha: 0.85),
    );
  }

  static const AnimationStyle sheetAnimation = AnimationStyle(
    duration: AppMotion.sheet,
    reverseDuration: AppMotion.sheetOut,
    curve: AppMotion.drawer,
    reverseCurve: Cubic(0.68, 0, 0.77, 0),
  );

  static const AnimationStyle dialogAnimation = AnimationStyle(
    duration: AppMotion.base,
    reverseDuration: Duration(milliseconds: 150),
    curve: AppMotion.easeOut,
    reverseCurve: Curves.easeIn,
  );

  static String? _cachedThemeKey;
  static ThemeData? _cachedThemeData;

  /// The theme for the current palette and accent. Built once per look
  /// (it is large) and reused until a colour it is made from changes.
  static ThemeData get darkTheme {
    final key = '$resolvedPaletteId|$isDark|${primaryAccent.toARGB32()}|'
        '${accentFg.toARGB32()}|${bg.toARGB32()}|${surface.toARGB32()}|'
        '${elev.toARGB32()}|${text.toARGB32()}|${line.toARGB32()}';
    final cached = _cachedThemeData;
    if (cached != null && key == _cachedThemeKey) return cached;
    final built = _buildTheme();
    _cachedThemeKey = key;
    _cachedThemeData = built;
    return built;
  }

  static ThemeData _buildTheme() {
    const smoothBuilder = _SmoothPageTransitionsBuilder();
    final dark = isDark;
    final base = TextTheme(
      headlineSmall: TextStyle(
          color: text,
          fontSize: 21,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4),
      titleLarge: TextStyle(
          color: text,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3),
      titleMedium: TextStyle(
          color: text,
          fontSize: 15,
          fontWeight: FontWeight.w500,
          letterSpacing: -0.1),
      bodyLarge: TextStyle(color: text, fontSize: 15, height: 1.4),
      bodyMedium: TextStyle(color: text, fontSize: 15, height: 1.4),
      bodySmall: TextStyle(color: text2, fontSize: 13, height: 1.4),
      labelLarge:
          TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w600),
      labelSmall:
          TextStyle(color: text3, fontSize: 11, fontWeight: FontWeight.w500),
    );
    final scheme =
        (dark ? const ColorScheme.dark() : const ColorScheme.light()).copyWith(
      surface: surface,
      onSurface: text,
      onSurfaceVariant: text2,
      surfaceContainerLowest: field,
      surfaceContainerLow: surface,
      surfaceContainer: surface2,
      surfaceContainerHigh: surface3,
      surfaceContainerHighest: surface3,
      primary: primaryAccent,
      onPrimary: accentFg,
      secondary: success,
      error: danger,
      outline: lineStrong,
      outlineVariant: line,
      surfaceTint: Colors.transparent,
    );
    return ThemeData(
      brightness: dark ? Brightness.dark : Brightness.light,
      fontFamily: uiFontFamily,
      fontFamilyFallback: const [
        'Segoe UI Variable Text',
        'Segoe UI',
        'Roboto',
        'sans-serif'
      ],
      textTheme: base.apply(fontFamily: uiFontFamily),
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      primaryColor: primaryAccent,
      cardColor: surface,
      dividerColor: line,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: hover,
      iconTheme: IconThemeData(color: text2),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: primaryAccent,
        selectionColor: primaryAccent.withValues(alpha: 0.3),
        selectionHandleColor: primaryAccent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: elev,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        dragHandleColor: lineStrong,
        dragHandleSize: const Size(38, 4),
        backgroundColor: elev,
        surfaceTintColor: Colors.transparent,
        modalBarrierColor: scrim,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? accentFg : Colors.white),
        trackColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? accentFill : control),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        side: BorderSide(color: control, width: 1.75),
        fillColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected)
                ? accentFill
                : Colors.transparent),
        checkColor: WidgetStatePropertyAll(accentFg),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? primaryAccent : control),
      ),
      inputDecorationTheme: InputDecorationTheme(
        hintStyle: TextStyle(color: text3),
        labelStyle: TextStyle(color: text2),
        floatingLabelStyle: TextStyle(color: primaryAccent),
        prefixIconColor: text3,
        suffixIconColor: text3,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(rCtl),
            borderSide: BorderSide(color: line)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(rCtl),
            borderSide: BorderSide(color: primaryAccent, width: 1.5)),
        errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(rCtl),
            borderSide: BorderSide(color: danger)),
        focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(rCtl),
            borderSide: BorderSide(color: danger, width: 1.5)),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: accentFill,
          foregroundColor: accentFg,
          disabledBackgroundColor: surface3,
          elevation: 0,
          shadowColor: Colors.transparent,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontFamily: uiFontFamily,
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(rBtn),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accentFill,
          foregroundColor: accentFg,
          minimumSize: const Size(0, 44),
          textStyle: const TextStyle(
            fontFamily: uiFontFamily,
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(rBtn),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: text,
          backgroundColor: surface2,
          side: BorderSide(color: line),
          minimumSize: const Size(0, 44),
          textStyle: const TextStyle(
            fontFamily: uiFontFamily,
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(rBtn),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primaryAccent,
          textStyle: const TextStyle(
            fontFamily: uiFontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: text2,
          highlightColor: hover,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: accentFill,
        foregroundColor: accentFg,
        elevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surface,
        selectedColor: text,
        side: BorderSide(color: line),
        labelStyle: TextStyle(
            color: text2, fontSize: 13.5, fontWeight: FontWeight.w500),
        secondaryLabelStyle:
            TextStyle(color: bg, fontSize: 13.5, fontWeight: FontWeight.w500),
        shape: const StadiumBorder(),
        showCheckmark: false,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: track,
          selectedBackgroundColor: thumb,
          foregroundColor: text2,
          selectedForegroundColor: text,
          side: BorderSide(color: line),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: text,
        contentTextStyle:
            TextStyle(color: bg, fontSize: 13.5, fontWeight: FontWeight.w500),
        actionTextColor: bg,
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: primaryAccent,
        linearTrackColor: surface3,
        circularTrackColor: Colors.transparent,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: primaryAccent,
        inactiveTrackColor: surface3,
        thumbColor: Colors.white,
        overlayColor: accentSoft,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: text2,
        textColor: text,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: elev,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: line),
        ),
        textStyle: TextStyle(color: text, fontSize: 14),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: elev,
        hourMinuteColor: surface3,
        hourMinuteTextColor: text,
        dialBackgroundColor: surface3,
        dialHandColor: primaryAccent,
        dayPeriodColor: accentSoft,
        entryModeIconColor: text2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: elev,
        surfaceTintColor: Colors.transparent,
        headerBackgroundColor: elev,
        headerForegroundColor: text,
        todayBorder: BorderSide(color: primaryAccent),
        dayStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        weekdayStyle: TextStyle(fontSize: 13, color: text3),
        dayShape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(isDark ? surface3 : surface),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: lineStrong),
            ),
          ),
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        iconColor: text2,
        collapsedIconColor: text3,
        textColor: text,
        collapsedTextColor: text,
        shape: const RoundedRectangleBorder(side: BorderSide.none),
        collapsedShape: const RoundedRectangleBorder(side: BorderSide.none),
      ),
      cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(rCard),
          side: BorderSide(color: line),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: text,
        elevation: 0,
      ),
      tooltipTheme: TooltipThemeData(
        decoration:
            BoxDecoration(color: text, borderRadius: BorderRadius.circular(8)),
        textStyle: TextStyle(color: bg, fontSize: 12),
        waitDuration: const Duration(milliseconds: 500),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: smoothBuilder,
          TargetPlatform.iOS: smoothBuilder,
          TargetPlatform.windows: smoothBuilder,
          TargetPlatform.macOS: smoothBuilder,
          TargetPlatform.linux: smoothBuilder,
          TargetPlatform.fuchsia: smoothBuilder,
        },
      ),
      colorScheme: scheme,
      dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
      useMaterial3: true,
    );
  }
}

class _SmoothPageTransitionsBuilder extends PageTransitionsBuilder {
  const _SmoothPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // drive() adds no listener that must be disposed (a CurvedAnimation made
    // on every call would).
    final curved = animation.drive(CurveTween(curve: AppMotion.easeOut));
    return FadeTransition(
      opacity: Tween<double>(begin: 0.0, end: 1.0).animate(curved),
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(0.04, 0), end: Offset.zero)
            .animate(curved),
        child: child,
      ),
    );
  }
}
