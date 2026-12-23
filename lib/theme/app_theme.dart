// "Sentinel" visual identity: a graphite dark UI with gold as the one
// interface accent, cyan reserved for AI and the 3D digital twin, and one
// colour per module (Inspector teal, Appliances amber, Sound violet,
// Floor plan blue, Family coral, Alerts rose) used sparingly on that
// module's navigation item, card edges and primary actions. Severity
// colours are only used where they carry data.

import 'package:flutter/material.dart';

class AppColors {
  // ---- surfaces (dark → light)
  static const sidebar = Color(0xFF101216);
  static const background = Color(0xFF14161B);
  static const inset = Color(0xFF16191F);
  static const card = Color(0xFF1C1F26);
  static const cardHi = Color(0xFF22252D);
  static const raised = Color(0xFF262A33);
  static const line = Color(0x12FFFFFF); // ~7% white hairline
  static const line2 = Color(0x1FFFFFFF); // ~12% white

  // ---- text
  static const ink = Color(0xFFECEEF2);
  static const ink2 = Color(0xFFBCC1CB);
  static const textMuted = Color(0xFF8A909C);
  static const muted2 = Color(0xFF5F6570);

  // ---- accents
  static const gold = Color(0xFFD9B45A);
  static const goldLight = Color(0xFFECD18F);
  static const onGold = Color(0xFF15110A);
  static const cyan = Color(0xFF5CC8DC);
  static const cyanLight = Color(0xFF9AD8E4);

  // ---- severity / risk (data only)
  static const low = Color(0xFF4FB38A);
  static const good = Color(0xFF6CBF8E);
  static const moderate = Color(0xFFD9B45A);
  static const high = Color(0xFFE08A5A);
  static const critical = Color(0xFFE05A66);

  // ---- legacy names kept so older call sites still compile; they now map
  // onto the dark palette (foreground, text on gold, AI accent, inset tile,
  // card).
  static const navy = ink;
  static const navyDark = onGold;
  static const navyLight = cyan;
  static const offWhite = inset;
  static const cardWhite = card;

  static Color forSeverityLabel(String label) {
    switch (label.toLowerCase()) {
      case 'low':
        return low;
      case 'moderate':
      case 'medium':
        return moderate;
      case 'high':
        return high;
      case 'critical':
        return critical;
      default:
        return moderate;
    }
  }

  static Color forRiskLevel(String level) {
    switch (level.toLowerCase()) {
      case 'excellent':
        return low;
      case 'good':
        return good;
      case 'moderate':
        return moderate;
      case 'high risk':
        return high;
      case 'critical':
        return critical;
      default:
        return moderate;
    }
  }

  /// Risk label for a 0-100 score (same thresholds as the scoring engine).
  static String riskLabelFor(int score) => score >= 90
      ? 'Excellent'
      : score >= 75
          ? 'Good'
          : score >= 60
              ? 'Moderate'
              : score >= 40
                  ? 'High Risk'
                  : 'Critical';

  static Color forScore(int score) => forRiskLevel(riskLabelFor(score));
}

/// One colour per module, so users always know where they are.
class ModuleColors {
  static const dashboard = AppColors.gold;
  static const inspector = Color(0xFF3FB6A8);
  static const appliances = Color(0xFFE0A84F);
  static const sound = Color(0xFF8F86E8);
  static const floorplan = Color(0xFF5B9BF0);
  static const family = Color(0xFFE8846B);
  static const alerts = Color(0xFFE06A7A);
  static const settings = Color(0xFF9AA3B5);

  static Color forLocation(String location) {
    if (location.startsWith('/inspector')) return inspector;
    if (location.startsWith('/appliances')) return appliances;
    if (location.startsWith('/sound')) return sound;
    if (location.startsWith('/floorplan')) return floorplan;
    if (location.startsWith('/family')) return family;
    if (location.startsWith('/alerts')) return alerts;
    if (location.startsWith('/settings') || location.startsWith('/more')) {
      return settings;
    }
    return dashboard;
  }
}

/// Font families bundled in assets/fonts.
class AppFonts {
  static const display = 'ChakraPetch';
  static const body = 'Manrope';
  static const mono = 'JetBrainsMono';

  /// Small upper-case technical label ("HOUSEHOLD SAFETY STATUS").
  static TextStyle label({Color color = AppColors.textMuted, double size = 10.5}) =>
      TextStyle(
          fontFamily: mono,
          fontSize: size,
          fontWeight: FontWeight.w500,
          letterSpacing: 1.5,
          color: color);

  /// Large display numbers and titles.
  static TextStyle displayStyle(double size,
          {Color color = AppColors.ink, FontWeight weight = FontWeight.w600}) =>
      TextStyle(
          fontFamily: display,
          fontSize: size,
          fontWeight: weight,
          color: color,
          height: 1.1);
}

class AppTheme {
  /// The app's dark theme, with [accent] as the module colour for primary
  /// actions and focus (gold on the dashboard).
  static ThemeData dark({Color accent = AppColors.gold}) {
    const onAccent = AppColors.sidebar;
    final scheme = ColorScheme.fromSeed(
            seedColor: accent, brightness: Brightness.dark)
        .copyWith(
      primary: accent,
      onPrimary: onAccent,
      primaryContainer: Color.alphaBlend(
          accent.withValues(alpha: 0.18), AppColors.cardHi),
      onPrimaryContainer: AppColors.ink,
      secondary: AppColors.cyan,
      onSecondary: AppColors.sidebar,
      secondaryContainer: Color.alphaBlend(
          accent.withValues(alpha: 0.16), AppColors.cardHi),
      onSecondaryContainer: AppColors.ink,
      surface: AppColors.card,
      onSurface: AppColors.ink,
      onSurfaceVariant: AppColors.ink2,
      surfaceContainerLowest: AppColors.inset,
      surfaceContainerLow: AppColors.card,
      surfaceContainer: AppColors.card,
      surfaceContainerHigh: AppColors.cardHi,
      surfaceContainerHighest: AppColors.raised,
      outline: AppColors.line2,
      outlineVariant: AppColors.line,
      error: AppColors.critical,
    );
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: AppFonts.body,
      scaffoldBackgroundColor: AppColors.background,
      canvasColor: AppColors.background,
    );
    final radius12 =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    const btnText = TextStyle(
        fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5);
    return base.copyWith(
      textTheme: base.textTheme
          .apply(
              bodyColor: AppColors.ink,
              displayColor: AppColors.ink,
              fontFamily: AppFonts.body)
          .copyWith(
            displayLarge: AppFonts.displayStyle(48),
            displayMedium: AppFonts.displayStyle(40),
            displaySmall: AppFonts.displayStyle(32),
            headlineMedium: AppFonts.displayStyle(26),
            headlineSmall: AppFonts.displayStyle(22),
          ),
      iconTheme: const IconThemeData(color: AppColors.ink2),
      dividerColor: AppColors.line,
      dividerTheme: const DividerThemeData(
          color: AppColors.line, space: 1, thickness: 1),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
            fontFamily: AppFonts.display,
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: AppColors.ink),
      ),
      cardTheme: CardThemeData(
        color: AppColors.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppColors.line2),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          disabledBackgroundColor: AppColors.raised,
          disabledForegroundColor: AppColors.muted2,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
          textStyle: btnText,
          shape: radius12,
          elevation: 0,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          disabledBackgroundColor: AppColors.raised,
          disabledForegroundColor: AppColors.muted2,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
          textStyle: btnText,
          shape: radius12,
          elevation: 0,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.ink,
          backgroundColor: AppColors.card,
          side: const BorderSide(color: AppColors.line2),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
          textStyle: btnText,
          shape: radius12,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.ink2,
          textStyle: const TextStyle(
              fontFamily: AppFonts.body,
              fontWeight: FontWeight.w700,
              fontSize: 13),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.inset,
        labelStyle: const TextStyle(color: AppColors.textMuted),
        hintStyle: const TextStyle(color: AppColors.muted2),
        prefixIconColor: AppColors.textMuted,
        suffixIconColor: AppColors.textMuted,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.line2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.line2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: accent, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.critical),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: Colors.white.withValues(alpha: 0.045),
        selectedColor:
            Color.alphaBlend(accent.withValues(alpha: 0.18), AppColors.cardHi),
        side: const BorderSide(color: AppColors.line2),
        labelStyle: const TextStyle(
            fontSize: 12, color: AppColors.ink2, fontWeight: FontWeight.w600),
        shape: const StadiumBorder(),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((s) =>
              s.contains(WidgetState.selected)
                  ? Color.alphaBlend(
                      accent.withValues(alpha: 0.18), AppColors.cardHi)
                  : AppColors.inset),
          foregroundColor: WidgetStateProperty.resolveWith((s) =>
              s.contains(WidgetState.selected)
                  ? AppColors.ink
                  : AppColors.textMuted),
          side: const WidgetStatePropertyAll(
              BorderSide(color: AppColors.line2)),
          textStyle: const WidgetStatePropertyAll(TextStyle(
              fontFamily: AppFonts.body,
              fontWeight: FontWeight.w700,
              fontSize: 12.5)),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? AppColors.low : AppColors.textMuted),
        trackColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected)
                ? AppColors.low.withValues(alpha: 0.25)
                : AppColors.inset),
        trackOutlineColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected)
                ? AppColors.low.withValues(alpha: 0.6)
                : AppColors.line2),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? accent : Colors.transparent),
        checkColor: const WidgetStatePropertyAll(AppColors.sidebar),
        side: const BorderSide(color: AppColors.textMuted, width: 1.4),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
          color: accent, linearTrackColor: AppColors.inset),
      sliderTheme: SliderThemeData(
          activeTrackColor: accent,
          thumbColor: accent,
          inactiveTrackColor: AppColors.line2),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.cardHi,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppColors.line2),
        ),
        titleTextStyle: const TextStyle(
            fontFamily: AppFonts.display,
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: AppColors.ink),
        contentTextStyle: const TextStyle(
            fontFamily: AppFonts.body,
            fontSize: 13.5,
            color: AppColors.ink2,
            height: 1.5),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.cardHi,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: AppColors.cardHi,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.raised,
        contentTextStyle: const TextStyle(
            fontFamily: AppFonts.body, color: AppColors.ink, fontSize: 13),
        actionTextColor: accent,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AppColors.line2),
        ),
      ),
      popupMenuTheme: const PopupMenuThemeData(
          color: AppColors.cardHi, surfaceTintColor: Colors.transparent),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AppColors.raised,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.line2),
        ),
        textStyle: const TextStyle(color: AppColors.ink, fontSize: 12),
      ),
      listTileTheme: const ListTileThemeData(
        textColor: AppColors.ink,
        iconColor: AppColors.ink2,
        subtitleTextStyle: TextStyle(
            fontFamily: AppFonts.body, fontSize: 12.5, color: AppColors.textMuted),
      ),
      badgeTheme: const BadgeThemeData(
          backgroundColor: AppColors.critical, textColor: Colors.white),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.sidebar,
        surfaceTintColor: Colors.transparent,
        indicatorColor: accent.withValues(alpha: 0.16),
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            color: s.contains(WidgetState.selected)
                ? accent
                : AppColors.textMuted)),
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontFamily: AppFonts.body,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: s.contains(WidgetState.selected)
                ? accent
                : AppColors.textMuted)),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: AppColors.sidebar,
        indicatorColor: accent.withValues(alpha: 0.16),
        selectedIconTheme: IconThemeData(color: accent),
        unselectedIconTheme: const IconThemeData(color: AppColors.textMuted),
        selectedLabelTextStyle: TextStyle(
            color: accent, fontSize: 11, fontWeight: FontWeight.w700),
        unselectedLabelTextStyle:
            const TextStyle(color: AppColors.textMuted, fontSize: 11),
      ),
      datePickerTheme: const DatePickerThemeData(
        backgroundColor: AppColors.cardHi,
        surfaceTintColor: Colors.transparent,
      ),
    );
  }

  /// Kept for older call sites.
  static ThemeData get light => dark();
}
