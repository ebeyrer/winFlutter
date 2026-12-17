import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

final sharedPreferencesProvider = Provider<SharedPreferences>((_) {
  throw UnimplementedError('sharedPreferencesProvider must be overridden');
});

final themeControllerProvider =
    StateNotifierProvider<ThemeController, AppThemeSettings>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return ThemeController(prefs);
});

enum AppThemeMode {
  slate,
  forest,
  sunset,
  grape;

  static AppThemeMode fromString(String? raw) {
    return AppThemeMode.values.firstWhere(
      (t) => t.name == raw,
      orElse: () => AppThemeMode.slate,
    );
  }
}

@immutable
class AppThemeSettings {
  const AppThemeSettings({
    required this.palette,
    required this.themeMode,
  });

  final AppThemeMode palette;
  final ThemeMode themeMode;

  AppThemeSettings copyWith({
    AppThemeMode? palette,
    ThemeMode? themeMode,
  }) {
    return AppThemeSettings(
      palette: palette ?? this.palette,
      themeMode: themeMode ?? this.themeMode,
    );
  }
}

class ThemeController extends StateNotifier<AppThemeSettings> {
  ThemeController(this._prefs)
      : super(
          AppThemeSettings(
            palette: AppThemeMode.fromString(_prefs.getString(_paletteKey)),
            themeMode: _themeModeFromString(_prefs.getString(_themeModeKey)),
          ),
        );

  // Back-compat: this key previously stored the palette enum name.
  static const _paletteKey = 'app_theme_mode';
  static const _themeModeKey = 'app_theme_brightness';
  final SharedPreferences _prefs;

  Future<void> setPalette(AppThemeMode palette) async {
    state = state.copyWith(palette: palette);
    await _prefs.setString(_paletteKey, palette.name);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    await _prefs.setString(_themeModeKey, mode.name);
  }
}

ThemeMode _themeModeFromString(String? raw) {
  return switch (raw) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };
}

/// Design system radius constants.
///
/// - `kRadiusSmall` (8px): Chips, pills, tags
/// - `kRadiusMedium` (12px): Buttons, inputs, cards
/// - `kRadiusSheet` (20px): The top corners of bottom sheets and dialogs
const double kRadiusSmall = 8;
const double kRadiusMedium = 12;
const double kRadiusSheet = 20;

/// Design system elevation constants.
/// - `kElevationNone` (0): Default flat surfaces. In light mode, cards have
///   no outline: the white card on the warm paper and the spacing group
///   them. In dark mode, cards keep a hairline.
/// - `kElevationRaised` (2): Floating elements (sheets, FABs)
const double kElevationNone = 0;

/// The border of inputs in light mode. It meets 3:1 on the card (3.4:1) and
/// on the paper (3.1:1), unlike the hairline (1.3:1).
const Color kLightInputBorder = Color(0xFF8E8B83);
const double kElevationRaised = 2;

/// The standard duration for state changes.
const Duration kMotionShort = Duration(milliseconds: 200);

/// The standard duration for large layout changes.
const Duration kMotionMedium = Duration(milliseconds: 300);

/// The standard curve for state changes.
const Curve kMotionCurve = Curves.easeOutCubic;

/// Design tokens that [ColorScheme] does not hold.
///
/// Read them with `AppTokens.of(context)`.
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  const AppTokens({
    required this.paper,
    required this.card,
    required this.raised,
    required this.hairline,
    required this.ink,
    required this.muted,
    required this.accentSoft,
    required this.win,
    required this.onWin,
    required this.loss,
    required this.onLoss,
  });

  /// The screen background.
  final Color paper;

  /// The color of cards, inputs and the nav bar.
  final Color card;

  /// A surface above a card (for example, a selected segment in dark mode).
  final Color raised;

  /// The 1 px border of cards, inputs and dividers.
  final Color hairline;

  /// The main text color.
  final Color ink;

  /// The text color for secondary text. It meets AA on [paper] and [card].
  final Color muted;

  /// A light tint of the accent for selected backgrounds.
  final Color accentSoft;

  /// The color of a won day (W). It does not change with the palette.
  final Color win;
  final Color onWin;

  /// The color of a lost day (L). It does not change with the palette.
  final Color loss;
  final Color onLoss;

  static const light = AppTokens(
    paper: Color(0xFFF6F5F2),
    card: Color(0xFFFFFFFF),
    raised: Color(0xFFEDEBE6),
    hairline: Color(0xFFE4E2DC),
    ink: Color(0xFF15171A),
    muted: Color(0xFF5F6368),
    accentSoft: Color(0xFFE9EDFB),
    win: Color(0xFF0E8040),
    onWin: Color(0xFFFFFFFF),
    loss: Color(0xFFD93036),
    onLoss: Color(0xFFFFFFFF),
  );

  static const dark = AppTokens(
    paper: Color(0xFF0D0E10),
    card: Color(0xFF17181B),
    raised: Color(0xFF202226),
    hairline: Color(0xFF2A2C31),
    ink: Color(0xFFF2F2F0),
    muted: Color(0xFFA3A6AD),
    accentSoft: Color(0xFF1E2333),
    win: Color(0xFF3DD68C),
    onWin: Color(0xFF0D0E10),
    loss: Color(0xFFFF6369),
    onLoss: Color(0xFF0D0E10),
  );

  static AppTokens of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppTokens>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  AppTokens copyWith({
    Color? paper,
    Color? card,
    Color? raised,
    Color? hairline,
    Color? ink,
    Color? muted,
    Color? accentSoft,
    Color? win,
    Color? onWin,
    Color? loss,
    Color? onLoss,
  }) {
    return AppTokens(
      paper: paper ?? this.paper,
      card: card ?? this.card,
      raised: raised ?? this.raised,
      hairline: hairline ?? this.hairline,
      ink: ink ?? this.ink,
      muted: muted ?? this.muted,
      accentSoft: accentSoft ?? this.accentSoft,
      win: win ?? this.win,
      onWin: onWin ?? this.onWin,
      loss: loss ?? this.loss,
      onLoss: onLoss ?? this.onLoss,
    );
  }

  @override
  AppTokens lerp(ThemeExtension<AppTokens>? other, double t) {
    if (other is! AppTokens) return this;
    return AppTokens(
      paper: Color.lerp(paper, other.paper, t)!,
      card: Color.lerp(card, other.card, t)!,
      raised: Color.lerp(raised, other.raised, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      win: Color.lerp(win, other.win, t)!,
      onWin: Color.lerp(onWin, other.onWin, t)!,
      loss: Color.lerp(loss, other.loss, t)!,
      onLoss: Color.lerp(onLoss, other.onLoss, t)!,
    );
  }
}

/// The accent color of a palette.
///
/// Dark mode uses a brighter accent with dark text on it. All pairs meet
/// WCAG AA with the `onPrimary` color of the same brightness.
Color accentFor(AppThemeMode mode, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return switch (mode) {
    AppThemeMode.slate =>
      dark ? const Color(0xFF8DA2FF) : const Color(0xFF2747D6),
    AppThemeMode.forest =>
      dark ? const Color(0xFF5FD196) : const Color(0xFF1E7A4C),
    AppThemeMode.sunset =>
      dark ? const Color(0xFFFF9259) : const Color(0xFFC4470F),
    AppThemeMode.grape =>
      dark ? const Color(0xFFB9A0FF) : const Color(0xFF6B2FD6),
  };
}

/// The swatch color that the palette picker shows.
Color seedFor(AppThemeMode mode) => accentFor(mode, Brightness.light);

TextTheme _textTheme(Color ink, Color muted) {
  const tabular = [FontFeature.tabularFigures()];
  return TextTheme(
    displayLarge: TextStyle(
      fontSize: 57,
      height: 1.1,
      fontWeight: FontWeight.w800,
      letterSpacing: -1.5,
      color: ink,
      fontFeatures: tabular,
    ),
    displayMedium: TextStyle(
      fontSize: 48,
      height: 1.1,
      fontWeight: FontWeight.w800,
      letterSpacing: -1.2,
      color: ink,
      fontFeatures: tabular,
    ),
    displaySmall: TextStyle(
      fontSize: 40,
      height: 1.1,
      fontWeight: FontWeight.w800,
      letterSpacing: -1,
      color: ink,
      fontFeatures: tabular,
    ),
    headlineLarge: TextStyle(
      fontSize: 32,
      height: 1.2,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.8,
      color: ink,
    ),
    headlineMedium: TextStyle(
      fontSize: 28,
      height: 1.2,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.6,
      color: ink,
    ),
    headlineSmall: TextStyle(
      fontSize: 24,
      height: 1.25,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
      color: ink,
    ),
    titleLarge: TextStyle(
      fontSize: 20,
      height: 1.3,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.3,
      color: ink,
    ),
    titleMedium: TextStyle(
      fontSize: 17,
      height: 1.3,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
      color: ink,
    ),
    titleSmall: TextStyle(
      fontSize: 15,
      height: 1.33,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.1,
      color: ink,
    ),
    bodyLarge: TextStyle(
      fontSize: 16,
      height: 1.38,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      color: ink,
    ),
    bodyMedium: TextStyle(
      fontSize: 15,
      height: 1.4,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      color: ink,
    ),
    bodySmall: TextStyle(
      fontSize: 13,
      height: 1.38,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      color: muted,
    ),
    labelLarge: TextStyle(
      fontSize: 15,
      height: 1.33,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      color: ink,
    ),
    labelMedium: TextStyle(
      fontSize: 13,
      height: 1.33,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      color: ink,
    ),
    labelSmall: TextStyle(
      fontSize: 12,
      height: 1.33,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
      color: muted,
    ),
  );
}

ThemeData themeFor(AppThemeMode mode, Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final t = isDark ? AppTokens.dark : AppTokens.light;
  final accent = accentFor(mode, brightness);
  final onAccent = isDark ? const Color(0xFF0D0E10) : Colors.white;
  final accentSoft =
      Color.alphaBlend(accent.withValues(alpha: isDark ? 0.18 : 0.10), t.card);
  final onAccentSoft = isDark
      ? Color.lerp(accent, Colors.white, 0.35)!
      : Color.lerp(accent, Colors.black, 0.35)!;
  final tokens = t.copyWith(accentSoft: accentSoft);

  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: brightness,
  ).copyWith(
    primary: accent,
    onPrimary: onAccent,
    primaryContainer: accentSoft,
    onPrimaryContainer: onAccentSoft,
    secondary: t.ink,
    onSecondary: t.paper,
    secondaryContainer: accentSoft,
    onSecondaryContainer: onAccentSoft,
    tertiary: t.win,
    onTertiary: t.onWin,
    error: t.loss,
    onError: t.onLoss,
    surface: t.paper,
    onSurface: t.ink,
    onSurfaceVariant: t.muted,
    surfaceContainerLowest: t.card,
    surfaceContainerLow: t.card,
    surfaceContainer:
        isDark ? const Color(0xFF1B1C20) : const Color(0xFFF1EFEB),
    surfaceContainerHigh:
        isDark ? const Color(0xFF1E2024) : const Color(0xFFEDEBE6),
    surfaceContainerHighest: t.raised,
    outline: isDark ? const Color(0xFF55585F) : const Color(0xFFB4B1A9),
    outlineVariant: t.hairline,
    inverseSurface: t.ink,
    onInverseSurface: t.paper,
    inversePrimary:
        accentFor(mode, isDark ? Brightness.light : Brightness.dark),
    surfaceTint: Colors.transparent,
    shadow: Colors.black,
    scrim: Colors.black,
  );

  final radiusMedium = BorderRadius.circular(kRadiusMedium);
  final radiusSmall = BorderRadius.circular(kRadiusSmall);
  final hairlineSide = BorderSide(color: t.hairline);
  // In light mode, surfaces are grouped by shade and spacing, not by 1 px
  // outlines. Dark mode keeps the hairline: the shade steps there are small.
  final surfaceSide = isDark ? hairlineSide : BorderSide.none;
  // Inputs keep a border for affordance. In light mode it is darker than the
  // hairline, so that it meets 3:1 (WCAG 1.4.11) on the card and the paper.
  final inputSide =
      isDark ? hairlineSide : const BorderSide(color: kLightInputBorder);
  // Merge the type scale onto the platform typography here, as ThemeData
  // does. Component styles below then get the platform font family too.
  final typography = Typography.material2021(platform: defaultTargetPlatform);
  final textTheme = (isDark ? typography.white : typography.black)
      .merge(_textTheme(t.ink, t.muted));

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: t.paper,
    canvasColor: t.paper,
    textTheme: textTheme,
    extensions: [tokens],
    splashFactory: InkSparkle.splashFactory,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    appBarTheme: AppBarTheme(
      centerTitle: false,
      backgroundColor: t.paper,
      foregroundColor: t.ink,
      elevation: kElevationNone,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle:
          textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
      iconTheme: IconThemeData(color: t.ink, size: 24),
      actionsIconTheme: IconThemeData(color: t.ink, size: 24),
    ),
    dividerTheme: DividerThemeData(color: t.hairline, thickness: 1, space: 1),
    cardTheme: CardThemeData(
      elevation: kElevationNone,
      color: t.card,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: radiusMedium,
        side: surfaceSide,
      ),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.card,
      hintStyle: TextStyle(color: t.muted),
      labelStyle: TextStyle(color: t.muted),
      floatingLabelStyle: TextStyle(color: t.ink, fontWeight: FontWeight.w600),
      helperStyle: TextStyle(color: t.muted),
      // Let long helper and error text wrap at large text sizes.
      helperMaxLines: 3,
      errorMaxLines: 3,
      // In a multi-line field, keep the label at the top, not in the middle.
      alignLabelWithHint: true,
      errorStyle: TextStyle(color: t.loss),
      prefixIconColor: t.muted,
      suffixIconColor: t.muted,
      border: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: inputSide,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: inputSide,
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: hairlineSide,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: BorderSide(color: accent, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: BorderSide(color: t.loss),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: BorderSide(color: t.loss, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: accent,
      selectionColor: accent.withValues(alpha: isDark ? 0.35 : 0.22),
      selectionHandleColor: accent,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: radiusMedium),
        textStyle: textTheme.labelLarge?.copyWith(fontSize: 16),
        disabledBackgroundColor: t.raised,
        disabledForegroundColor: t.muted,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: const Size(48, 48),
        elevation: 0,
        // In light mode, a shade (not an outline) marks the button, so it
        // shows on the white card and on the paper.
        backgroundColor: isDark ? t.card : t.raised,
        foregroundColor: t.ink,
        shape: RoundedRectangleBorder(
          borderRadius: radiusMedium,
          side: surfaceSide,
        ),
        textStyle: textTheme.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        foregroundColor: t.ink,
        backgroundColor: t.card,
        side: BorderSide(color: scheme.outline.withValues(alpha: 0.6)),
        shape: RoundedRectangleBorder(borderRadius: radiusMedium),
        textStyle: textTheme.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        foregroundColor: isDark ? accent : onAccentSoft,
        shape: RoundedRectangleBorder(borderRadius: radiusMedium),
        textStyle: textTheme.labelLarge,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.standard,
        minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
        textStyle: WidgetStatePropertyAll(textTheme.labelLarge),
        // A segmented button is an input: keep its border (it also divides
        // the segments), at the input contrast.
        side: WidgetStatePropertyAll(inputSide),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? (isDark ? t.ink : t.ink)
              : t.card,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? t.paper
              : (states.contains(WidgetState.disabled) ? t.muted : t.ink),
        ),
        iconColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? t.paper : t.ink,
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: radiusMedium),
        ),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: isDark ? t.raised : t.ink,
      foregroundColor: isDark ? t.ink : t.paper,
      elevation: kElevationRaised,
      focusElevation: kElevationRaised,
      hoverElevation: kElevationRaised + 1,
      highlightElevation: kElevationRaised + 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: isDark ? hairlineSide : BorderSide.none,
      ),
      extendedTextStyle: textTheme.labelLarge,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: t.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 64,
      indicatorColor: Colors.transparent,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 24,
          color: states.contains(WidgetState.selected) ? accent : t.muted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => textTheme.labelSmall?.copyWith(
          fontSize: 11,
          letterSpacing: 0.1,
          color: states.contains(WidgetState.selected) ? accent : t.muted,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: t.card,
      indicatorColor: accentSoft,
      selectedIconTheme: IconThemeData(color: accent),
      unselectedIconTheme: IconThemeData(color: t.muted),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: t.card,
      modalBackgroundColor: t.card,
      surfaceTintColor: Colors.transparent,
      elevation: kElevationRaised,
      modalElevation: kElevationRaised,
      dragHandleColor: t.hairline,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusSheet)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: t.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusSheet),
      ),
      titleTextStyle: textTheme.titleLarge,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: t.muted),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: t.card,
      surfaceTintColor: Colors.transparent,
      elevation: kElevationRaised,
      shape: RoundedRectangleBorder(
        borderRadius: radiusMedium,
        side: surfaceSide,
      ),
      textStyle: textTheme.bodyMedium,
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(t.card),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: radiusMedium,
            side: surfaceSide,
          ),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: t.ink,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: t.paper),
      actionTextColor: isDark
          ? accentFor(mode, Brightness.light)
          : accentFor(mode, Brightness.dark),
      shape: RoundedRectangleBorder(borderRadius: radiusMedium),
      elevation: kElevationRaised,
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: radiusSmall),
      // In light mode an unselected chip is a shade, not an outline.
      side: surfaceSide,
      backgroundColor: isDark ? t.card : t.raised,
      selectedColor: t.ink,
      secondarySelectedColor: t.ink,
      disabledColor: t.raised,
      showCheckmark: false,
      // The label color follows the selected state: paper on ink.
      labelStyle: textTheme.labelMedium?.copyWith(
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected) ? t.paper : t.ink,
        ),
      ),
      secondaryLabelStyle: textTheme.labelMedium?.copyWith(color: t.paper),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      color: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? t.ink
            : (isDark ? t.card : t.raised),
      ),
      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      checkmarkColor: t.paper,
      iconTheme: IconThemeData(color: t.muted, size: 18),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? onAccent
            : (isDark ? t.muted : Colors.white),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? accent : t.raised,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.transparent
            : scheme.outline.withValues(alpha: 0.5),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      side: BorderSide(color: t.muted, width: 2),
      fillColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? accent : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll(onAccent),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? accent : t.muted,
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: accent,
      linearTrackColor: t.hairline,
      circularTrackColor: Colors.transparent,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: accent,
      inactiveTrackColor: t.hairline,
      thumbColor: accent,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: t.ink,
      unselectedLabelColor: t.muted,
      indicatorColor: accent,
      dividerColor: t.hairline,
      labelStyle: textTheme.labelLarge,
      unselectedLabelStyle: textTheme.labelLarge,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: t.ink, borderRadius: radiusSmall),
      textStyle: textTheme.labelMedium?.copyWith(color: t.paper),
    ),
    listTileTheme: ListTileThemeData(
      minVerticalPadding: 10,
      minTileHeight: 52,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      iconColor: t.muted,
      titleTextStyle: textTheme.bodyLarge,
      subtitleTextStyle: textTheme.bodySmall,
      shape: RoundedRectangleBorder(borderRadius: radiusMedium),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: const Border(),
      collapsedShape: const Border(),
      iconColor: t.muted,
      collapsedIconColor: t.muted,
    ),
    badgeTheme: BadgeThemeData(backgroundColor: t.loss, textColor: t.onLoss),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      },
    ),
  );
}
