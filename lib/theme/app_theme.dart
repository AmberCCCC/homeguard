// Visual identity matching the FYP1 prototypes (Section 5.2): a navy,
// gold and off-white colour palette.

import 'package:flutter/material.dart';

class AppColors {
  static const navy = Color(0xFF0B1E3D);
  static const navyDark = Color(0xFF071530);
  static const navyLight = Color(0xFF13294F);
  static const gold = Color(0xFFE4B23A);
  static const goldLight = Color(0xFFF4D98B);
  static const offWhite = Color(0xFFF6F5F1);
  static const cardWhite = Color(0xFFFFFFFF);
  static const textMuted = Color(0xFF6B7280);

  static const low = Color(0xFF2E9E5B);
  static const moderate = Color(0xFFE4B23A);
  static const high = Color(0xFFE2772E);
  static const critical = Color(0xFFD64545);

  static Color forSeverityLabel(String label) {
    switch (label.toLowerCase()) {
      case 'low':
        return low;
      case 'moderate':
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
        return const Color(0xFF4F9E6B);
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
}

class AppTheme {
  static ThemeData get light {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.navy,
        primary: AppColors.navy,
        secondary: AppColors.gold,
        surface: AppColors.cardWhite,
      ),
      scaffoldBackgroundColor: AppColors.offWhite,
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: const Color(0xFF1A2333),
        displayColor: const Color(0xFF1A2333),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.offWhite,
        foregroundColor: Color(0xFF1A2333),
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: AppColors.cardWhite,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.black.withValues(alpha: 0.06)),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.navy,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          elevation: 0,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.gold,
          foregroundColor: AppColors.navyDark,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          elevation: 0,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.navy,
          side: const BorderSide(color: AppColors.navy),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.black.withValues(alpha: 0.03),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: Colors.black.withValues(alpha: 0.08)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.navy, width: 1.6),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: Colors.black.withValues(alpha: 0.05),
        labelStyle: const TextStyle(fontSize: 12),
      ),
      dividerColor: Colors.black.withValues(alpha: 0.08),
    );
  }
}
