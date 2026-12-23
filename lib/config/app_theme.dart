import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// DocScanner v2 Color Constants.
class AppColors {
  AppColors._();

  // Light Mode Surfaces & Ink
  static const Color canvas = Color(0xFFF6F4EF);
  static const Color card = Color(0xFFFFFFFF);
  static const Color thumbTray = Color(0xFFF2EEE7);
  static const Color thumbTrack = Color(0xFFECE7DE);
  static const Color sheetHandle = Color(0xFFCFC7BA);
  static const Color hair = Color(0xFFE4DDD2);
  static const Color paperStackStroke = Color(0xFFE1DACF);
  static const Color ink = Color(0xFF1C1917);
  static const Color bodyMuted = Color(0xFF4A4540);
  static const Color mute = Color(0xFF6E675F);

  // Dark Mode Surfaces & Ink
  static const Color studio = Color(0xFF12110F);
  static const Color panel = Color(0xFF1D1B18);
  static const Color studioBorder = Color(0x1FFFFFFF);
  static const Color studioSubtleBorder = Color(0x14FFFFFF);

  static const Color canvasDark = Color(0xFF12110F);
  static const Color cardDark = Color(0xFF1D1B18);
  static const Color sheetDark = Color(0xFF1A1815);
  static const Color trayDark = Color(0xFF26231E);
  static const Color trackDark = Color(0xFF2B2721);
  static const Color handleDark = Color(0xFF524B42);
  static const Color hairDark = Color(0xFF35302A);
  static const Color inkDark = Color(0xFFF5F2EC);
  static const Color bodyDark = Color(0xFFC9C2B8);
  static const Color muteDark = Color(0xFF9E968B);

  // Functional Accents
  static const Color coral = Color(0xFFC1502E);
  static const Color sage = Color(0xFF4E7A5B);
  static const Color sageTextLight = Color(0xFF9CC5A8);
  static const Color amber = Color(0xFFD99B26);
  static const Color amberText = Color(0xFF7A520B);
  static const Color amberTextDark = Color(0xFFF2C46D);
  static const Color crimson = Color(0xFFB33951);
  static const Color crimsonDark = Color(0xFFE56B81);

  // Signature Ink Options (always real ink colors on white paper)
  static const Color penBlack = Color(0xFF1C1917);
  static const Color penBlue = Color(0xFF24407A);
  static const Color penSage = Color(0xFF4E7A5B);
  static const Color penBrown = Color(0xFF8C3B22);

  // Legacy aliases
  static const Color primary = ink;
  static const Color primaryLight = muteDark;
  static const Color secondary = sage;
  static const Color accent1 = amber;
  static const Color accent2 = coral;
  static const Color error = crimson;
  static const Color info = bodyMuted;
  static const Color surfaceLight = card;
  static const Color surfaceDark = cardDark;
  static const Color dividerLight = hair;
  static const Color dividerDark = hairDark;
  static const Color textPrimaryLight = ink;
  static const Color textSecondaryLight = bodyMuted;
  static const Color textPrimaryDark = inkDark;
  static const Color textSecondaryDark = muteDark;
  static const Color edgeOverlay = sage;
}

/// Resolved semantic palette that guarantees high-contrast text, icons, buttons,
/// sheets, and studio surfaces in BOTH Light and Dark themes across every screen.
@immutable
class AppPalette {
  final bool isDark;
  final Color canvas;
  final Color surface;
  final Color elevated;
  final Color sheet;
  final Color previewBackdrop;
  final Color tray;
  final Color track;
  final Color border;
  final Color subtleBorder;
  final Color handle;
  final Color ink;
  final Color body;
  final Color mute;
  final Color accent;
  final Color sage;
  final Color sageSoftText;
  final Color amber;
  final Color amberLabel;
  final Color danger;
  final Color primaryActionBg;
  final Color primaryActionFg;
  final SystemUiOverlayStyle systemOverlay;

  const AppPalette({
    required this.isDark,
    required this.canvas,
    required this.surface,
    required this.elevated,
    required this.sheet,
    required this.previewBackdrop,
    required this.tray,
    required this.track,
    required this.border,
    required this.subtleBorder,
    required this.handle,
    required this.ink,
    required this.body,
    required this.mute,
    required this.accent,
    required this.sage,
    required this.sageSoftText,
    required this.amber,
    required this.amberLabel,
    required this.danger,
    required this.primaryActionBg,
    required this.primaryActionFg,
    required this.systemOverlay,
  });

  static const AppPalette light = AppPalette(
    isDark: false,
    canvas: AppColors.canvas,
    surface: AppColors.card,
    elevated: AppColors.card,
    sheet: AppColors.canvas,
    previewBackdrop: Color(0xFFEAE5DC),
    tray: AppColors.thumbTray,
    track: AppColors.thumbTrack,
    border: AppColors.hair,
    subtleBorder: Color(0xFFE8E2D8),
    handle: AppColors.sheetHandle,
    ink: AppColors.ink,
    body: AppColors.bodyMuted,
    mute: AppColors.mute,
    accent: AppColors.coral,
    sage: AppColors.sage,
    sageSoftText: Color(0xFF345940),
    amber: AppColors.amber,
    amberLabel: AppColors.amberText,
    danger: AppColors.crimson,
    primaryActionBg: AppColors.ink,
    primaryActionFg: Colors.white,
    systemOverlay: SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: AppColors.canvas,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  static const AppPalette dark = AppPalette(
    isDark: true,
    canvas: AppColors.canvasDark,
    surface: AppColors.cardDark,
    elevated: Color(0xFF25221D),
    sheet: AppColors.sheetDark,
    previewBackdrop: Color(0xFF171512),
    tray: AppColors.trayDark,
    track: AppColors.trackDark,
    border: AppColors.hairDark,
    subtleBorder: Color(0xFF2C2822),
    handle: AppColors.handleDark,
    ink: AppColors.inkDark,
    body: AppColors.bodyDark,
    mute: AppColors.muteDark,
    accent: AppColors.coral,
    sage: Color(0xFF5B8E6A),
    sageSoftText: AppColors.sageTextLight,
    amber: Color(0xFFE5A93B),
    amberLabel: AppColors.amberTextDark,
    danger: AppColors.crimsonDark,
    primaryActionBg: AppColors.coral,
    primaryActionFg: Colors.white,
    systemOverlay: SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: AppColors.canvasDark,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  static AppPalette of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}

class AppRadius {
  AppRadius._();

  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 30;
  static const double full = 999;

  static BorderRadius get cardRadius => BorderRadius.circular(lg);
  static BorderRadius get buttonRadius => BorderRadius.circular(full);
  static BorderRadius get chipRadius => BorderRadius.circular(full);
  static BorderRadius get sheetRadius => const BorderRadius.vertical(
        top: Radius.circular(xxl),
      );
}

class AppSpacing {
  AppSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;
}

class AppTheme {
  AppTheme._();

  static const List<FontFeature> tabularNums = [FontFeature.tabularFigures()];

  static TextStyle jakarta({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    double? height,
    double? letterSpacing,
    bool tabular = false,
  }) {
    final effectiveTracking = letterSpacing ??
        ((fontSize >= 17 && fontWeight.value >= FontWeight.w700.value)
            ? -0.02 * fontSize
            : 0.0);
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return TextStyle(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: effectiveTracking,
        fontFeatures: tabular ? tabularNums : null,
      );
    }
    return GoogleFonts.plusJakartaSans(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: effectiveTracking,
      fontFeatures: tabular ? tabularNums : null,
    );
  }

  static TextTheme _buildTextTheme(Color primaryColor, Color secondaryColor) {
    return TextTheme(
      displayLarge: jakarta(
        fontSize: 30,
        fontWeight: FontWeight.w800,
        color: primaryColor,
      ),
      displayMedium: jakarta(
        fontSize: 26,
        fontWeight: FontWeight.w700,
        color: primaryColor,
      ),
      headlineLarge: jakarta(
        fontSize: 22,
        fontWeight: FontWeight.w800,
        color: primaryColor,
      ),
      headlineMedium: jakarta(
        fontSize: 19,
        fontWeight: FontWeight.w800,
        color: primaryColor,
      ),
      titleLarge: jakarta(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: primaryColor,
      ),
      titleMedium: jakarta(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: primaryColor,
      ),
      bodyLarge: jakarta(
        fontSize: 15,
        fontWeight: FontWeight.w400,
        color: primaryColor,
      ),
      bodyMedium: jakarta(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: secondaryColor,
      ),
      labelLarge: jakarta(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: primaryColor,
      ),
      labelMedium: jakarta(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: secondaryColor,
      ),
    );
  }

  static ThemeData get lightTheme {
    const p = AppPalette.light;
    return ThemeData(
      switchTheme: SwitchThemeData(
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        trackColor: WidgetStatePropertyAll(p.handle),
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        thumbIcon: const WidgetStatePropertyAll(Icon(null)),
      ),
      useMaterial3: true,
      brightness: Brightness.light,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      colorScheme: ColorScheme.light(
        primary: p.ink,
        onPrimary: Colors.white,
        secondary: p.sage,
        onSecondary: Colors.white,
        tertiary: p.accent,
        surface: p.surface,
        onSurface: p.ink,
        error: p.danger,
        onError: Colors.white,
      ),
      scaffoldBackgroundColor: p.canvas,
      textTheme: _buildTextTheme(p.ink, p.body),
      iconTheme: IconThemeData(color: p.ink),
      listTileTheme: ListTileThemeData(
        iconColor: p.ink,
        textColor: p.ink,
        titleTextStyle: jakarta(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: p.ink,
        ),
        subtitleTextStyle: jakarta(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: p.body,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.canvas,
        foregroundColor: p.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        systemOverlayStyle: p.systemOverlay,
        titleTextStyle: jakarta(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          color: p.ink,
        ),
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.cardRadius,
          side: BorderSide(color: p.border),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: Colors.white,
          elevation: 0,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.buttonRadius),
          textStyle: jakarta(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.buttonRadius),
          textStyle: jakarta(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.ink,
          backgroundColor: p.track,
          minimumSize: const Size(48, 48),
          side: BorderSide.none,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.buttonRadius),
          textStyle: jakarta(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.ink,
          textStyle: jakarta(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        labelStyle: jakarta(
          color: p.body,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: p.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: p.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: p.accent, width: 1.6),
        ),
        hintStyle: jakarta(
          color: p.mute,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.track,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        showCheckmark: false,
      ),
      dividerTheme: DividerThemeData(
        color: p.border,
        thickness: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        titleTextStyle: jakarta(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          color: p.ink,
        ),
        contentTextStyle: jakarta(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: p.body,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.sheet,
        modalBackgroundColor: p.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
        dragHandleColor: p.handle,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.ink,
        contentTextStyle: jakarta(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  static ThemeData get darkTheme {
    const p = AppPalette.dark;
    return ThemeData(
      switchTheme: SwitchThemeData(
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        trackColor: WidgetStatePropertyAll(p.handle),
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        thumbIcon: const WidgetStatePropertyAll(Icon(null)),
      ),
      useMaterial3: true,
      brightness: Brightness.dark,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      colorScheme: ColorScheme.dark(
        primary: p.ink,
        onPrimary: AppColors.ink,
        secondary: p.sage,
        onSecondary: Colors.white,
        tertiary: p.accent,
        surface: p.surface,
        onSurface: p.ink,
        error: p.danger,
        onError: Colors.white,
      ),
      scaffoldBackgroundColor: p.canvas,
      textTheme: _buildTextTheme(p.ink, p.body),
      iconTheme: IconThemeData(color: p.ink),
      listTileTheme: ListTileThemeData(
        iconColor: p.ink,
        textColor: p.ink,
        titleTextStyle: jakarta(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: p.ink,
        ),
        subtitleTextStyle: jakarta(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: p.body,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.canvas,
        foregroundColor: p.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        systemOverlayStyle: p.systemOverlay,
        titleTextStyle: jakarta(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          color: p.ink,
        ),
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.cardRadius,
          side: BorderSide(color: p.border),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: Colors.white,
          elevation: 0,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.buttonRadius),
          textStyle: jakarta(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.buttonRadius),
          textStyle: jakarta(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.ink,
          backgroundColor: p.track,
          minimumSize: const Size(48, 48),
          side: BorderSide.none,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.buttonRadius),
          textStyle: jakarta(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.ink,
          textStyle: jakarta(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        labelStyle: jakarta(
          color: p.body,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: p.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: p.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: p.accent, width: 1.6),
        ),
        hintStyle: jakarta(
          color: p.mute,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.track,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        showCheckmark: false,
      ),
      dividerTheme: DividerThemeData(
        color: p.border,
        thickness: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
        titleTextStyle: jakarta(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          color: p.ink,
        ),
        contentTextStyle: jakarta(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: p.body,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.sheet,
        modalBackgroundColor: p.sheet,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
        dragHandleColor: p.handle,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.elevated,
        contentTextStyle: jakarta(
          color: p.ink,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
