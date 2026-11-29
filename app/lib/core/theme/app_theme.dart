import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'app_spacing.dart';

/// Centralised brand colour tokens for SaloneMarket — "Blue & White".
///
/// A calm, trustworthy fintech-style palette: royal blue for brand and
/// primary actions, crisp white surfaces, cool blue-tinted neutrals, and a
/// single warm amber reserved for ratings/highlights.
class SaloneColors {
  SaloneColors._();

  // Brand blues
  static const Color primary = Color(0xFF1A56DB); // Royal blue (brand, primary CTA)
  static const Color primaryDark = Color(0xFF0B2A6F); // Navy (gradients, headers)
  static const Color secondary = Color(0xFF3B82F6); // Bright blue (links, highlights)
  static const Color sky = Color(0xFF60A5FA); // Light blue (decorative)
  static const Color primaryTint = Color(0xFFEAF1FF); // Blue wash for chips/selected

  /// Kept for backwards compatibility: now a soft blue tint (was cream).
  static const Color cream = primaryTint;

  /// Warm accent, used only for star ratings & small highlights.
  static const Color gold = Color(0xFFF59E0B);

  // Neutrals (cool, blue-leaning)
  static const Color textPrimary = Color(0xFF0F1B3D); // Deep navy text
  static const Color textSecondary = Color(0xFF5B6B8C); // Slate-blue secondary
  static const Color surface = Color(0xFFFFFFFF); // White
  static const Color background = Color(0xFFF4F7FD); // Blue-white page
  static const Color surfaceContainer = Color(0xFFEAF0FB); // Tinted container
  static const Color border = Color(0xFFDDE5F2); // Hairline

  // Semantic
  static const Color error = Color(0xFFDC2626);
  static const Color success = Color(0xFF16A34A);
  static const Color warning = Color(0xFFD97706);
  static const Color info = Color(0xFF0284C7);

  // Dark theme counterparts
  static const Color darkBackground = Color(0xFF0A1226);
  static const Color darkSurface = Color(0xFF111C36);
  static const Color darkSurfaceContainer = Color(0xFF18264A);
  static const Color darkBorder = Color(0xFF243457);
  static const Color darkTextPrimary = Color(0xFFF1F5FF);
  static const Color darkTextSecondary = Color(0xFF9FB0D3);

  /// Signature brand gradient (hero banners, headers, primary highlights).
  static const LinearGradient brandGradient = LinearGradient(
    colors: [Color(0xFF1E63F0), Color(0xFF0B2A6F)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Lighter gradient for secondary hero surfaces.
  static const LinearGradient skyGradient = LinearGradient(
    colors: [Color(0xFF3B82F6), Color(0xFF1A56DB)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

/// SaloneMarket design system theme.
class SaloneMarketTheme {
  SaloneMarketTheme._();

  // ── Backward-compatible semantic aliases ──────────────────────────────────
  static const Color primary = SaloneColors.primary;
  static const Color primaryDark = SaloneColors.primaryDark;
  static const Color secondary = SaloneColors.secondary;
  static const Color cream = SaloneColors.cream;

  /// Action accent (CTA buttons such as Add to Cart / Place Order).
  static const Color accent = Color(0xFF2563EB);
  static const Color background = SaloneColors.background;
  static const Color surface = SaloneColors.surface;
  static const Color muted = SaloneColors.textSecondary;
  static const Color textSecondary = SaloneColors.textSecondary;
  static const Color textPrimary = SaloneColors.textPrimary;
  static const Color surfaceContainer = SaloneColors.surfaceContainer;
  static const Color success = SaloneColors.success;
  static const Color error = SaloneColors.error;
  static const Color warning = SaloneColors.warning;
  static const Color vendorAccent = SaloneColors.secondary;
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color onAccent = Color(0xFFFFFFFF);
  static const Color onBackground = SaloneColors.textPrimary;
  static const Color border = SaloneColors.border;
  static const Color cardBackground = SaloneColors.surface;

  // ── Typography helpers ────────────────────────────────────────────────────
  /// Manrope for prominent headings, titles, and numerical KPIs.
  static TextStyle headingStyle({
    double fontSize = 20,
    FontWeight fontWeight = FontWeight.w700,
    Color color = SaloneColors.textPrimary,
    double? height,
    double? letterSpacing,
  }) {
    return GoogleFonts.manrope(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  /// Inter for body copy, labels, and interface controls.
  static TextStyle bodyStyle({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w400,
    Color color = SaloneColors.textPrimary,
    double? height,
    double? letterSpacing,
  }) {
    return GoogleFonts.inter(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  static TextTheme _buildTextTheme(Color primaryText, Color secondaryText) {
    return TextTheme(
      displayLarge: GoogleFonts.manrope(
        fontSize: 32,
        fontWeight: FontWeight.w800,
        color: primaryText,
        letterSpacing: -0.8,
        height: 1.15,
      ),
      displayMedium: GoogleFonts.manrope(
        fontSize: 26,
        fontWeight: FontWeight.w800,
        color: primaryText,
        letterSpacing: -0.5,
        height: 1.2,
      ),
      headlineLarge: GoogleFonts.manrope(
        fontSize: 22,
        fontWeight: FontWeight.w800,
        color: primaryText,
        letterSpacing: -0.4,
        height: 1.25,
      ),
      headlineMedium: GoogleFonts.manrope(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: primaryText,
        letterSpacing: -0.2,
        height: 1.3,
      ),
      titleLarge: GoogleFonts.manrope(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: primaryText,
        height: 1.35,
      ),
      titleMedium: GoogleFonts.inter(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: primaryText,
        height: 1.4,
      ),
      titleSmall: GoogleFonts.inter(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: primaryText,
        height: 1.4,
      ),
      bodyLarge: GoogleFonts.inter(
        fontSize: 16,
        fontWeight: FontWeight.w400,
        color: primaryText,
        height: 1.5,
      ),
      bodyMedium: GoogleFonts.inter(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: primaryText,
        height: 1.45,
      ),
      bodySmall: GoogleFonts.inter(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: secondaryText,
        height: 1.4,
      ),
      labelLarge: GoogleFonts.inter(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: onPrimary,
        letterSpacing: 0.1,
      ),
      labelMedium: GoogleFonts.inter(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: secondaryText,
      ),
    );
  }

  static OutlineInputBorder _inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.large),
        borderSide: BorderSide(color: color, width: width),
      );

  // ── Light theme (Primary) ─────────────────────────────────────────────────
  static ThemeData get lightTheme => ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        colorScheme: const ColorScheme(
          brightness: Brightness.light,
          primary: SaloneColors.primary,
          onPrimary: Colors.white,
          primaryContainer: SaloneColors.primaryTint,
          onPrimaryContainer: SaloneColors.primaryDark,
          secondary: SaloneColors.secondary,
          onSecondary: Colors.white,
          secondaryContainer: SaloneColors.primaryTint,
          onSecondaryContainer: SaloneColors.primaryDark,
          tertiary: SaloneColors.gold,
          onTertiary: Colors.white,
          surface: SaloneColors.surface,
          onSurface: SaloneColors.textPrimary,
          onSurfaceVariant: SaloneColors.textSecondary,
          error: SaloneColors.error,
          onError: Colors.white,
          outline: SaloneColors.border,
          outlineVariant: SaloneColors.border,
          surfaceContainerHighest: SaloneColors.surfaceContainer,
          surfaceContainerHigh: SaloneColors.surfaceContainer,
          surfaceContainer: SaloneColors.background,
          surfaceContainerLow: SaloneColors.surface,
          surfaceContainerLowest: SaloneColors.surface,
        ),
        scaffoldBackgroundColor: SaloneColors.background,
        splashFactory: InkSparkle.splashFactory,
        textTheme: _buildTextTheme(
          SaloneColors.textPrimary,
          SaloneColors.textSecondary,
        ),
        appBarTheme: AppBarTheme(
          backgroundColor: SaloneColors.surface,
          foregroundColor: SaloneColors.textPrimary,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0.6,
          shadowColor: const Color(0x1A0B2A6F),
          centerTitle: false,
          systemOverlayStyle: SystemUiOverlayStyle.dark.copyWith(
            statusBarColor: Colors.transparent,
          ),
          titleTextStyle: GoogleFonts.manrope(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: SaloneColors.textPrimary,
            letterSpacing: -0.3,
          ),
          iconTheme: const IconThemeData(color: SaloneColors.textPrimary),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: SaloneColors.primary,
            foregroundColor: Colors.white,
            disabledBackgroundColor: SaloneColors.surfaceContainer,
            disabledForegroundColor: SaloneColors.textSecondary,
            minimumSize: const Size(64, 50),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.large),
            ),
            textStyle: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.1,
            ),
            elevation: 0,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: SaloneColors.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size(64, 50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.large),
            ),
            textStyle: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: SaloneColors.primary,
            side: const BorderSide(color: SaloneColors.border, width: 1.25),
            minimumSize: const Size(64, 50),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.large),
            ),
            textStyle: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: SaloneColors.primary,
            textStyle: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(foregroundColor: SaloneColors.textPrimary),
        ),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: SaloneColors.primary,
          foregroundColor: Colors.white,
          elevation: 2,
          shape: StadiumBorder(),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: SaloneColors.surface,
          border: _inputBorder(SaloneColors.border),
          enabledBorder: _inputBorder(SaloneColors.border),
          disabledBorder: _inputBorder(SaloneColors.surfaceContainer),
          focusedBorder: _inputBorder(SaloneColors.primary, 1.6),
          errorBorder: _inputBorder(SaloneColors.error),
          focusedErrorBorder: _inputBorder(SaloneColors.error, 1.6),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 15,
          ),
          prefixIconColor: SaloneColors.textSecondary,
          suffixIconColor: SaloneColors.textSecondary,
          hintStyle: GoogleFonts.inter(
            fontSize: 14,
            color: SaloneColors.textSecondary.withValues(alpha: 0.8),
          ),
          labelStyle: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: SaloneColors.textSecondary,
          ),
          floatingLabelStyle: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: SaloneColors.primary,
          ),
          helperStyle: GoogleFonts.inter(fontSize: 12, color: SaloneColors.textSecondary),
          errorStyle: GoogleFonts.inter(fontSize: 12, color: SaloneColors.error),
        ),
        cardTheme: CardThemeData(
          color: SaloneColors.surface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            side: const BorderSide(color: SaloneColors.border, width: 1),
          ),
          margin: EdgeInsets.zero,
        ),
        chipTheme: ChipThemeData(
          backgroundColor: SaloneColors.surface,
          selectedColor: SaloneColors.primary,
          secondarySelectedColor: SaloneColors.primary,
          checkmarkColor: Colors.white,
          side: const BorderSide(color: SaloneColors.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          labelStyle: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: SaloneColors.textPrimary,
          ),
          secondaryLabelStyle: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: SaloneColors.surface,
          surfaceTintColor: Colors.transparent,
          indicatorColor: SaloneColors.primaryTint,
          elevation: 0,
          height: 68,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          iconTheme: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return IconThemeData(
              size: 24,
              color: selected ? SaloneColors.primary : SaloneColors.textSecondary,
            );
          }),
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? SaloneColors.primary : SaloneColors.textSecondary,
            );
          }),
        ),
        bottomNavigationBarTheme: BottomNavigationBarThemeData(
          backgroundColor: SaloneColors.surface,
          selectedItemColor: SaloneColors.primary,
          unselectedItemColor: SaloneColors.textSecondary,
          type: BottomNavigationBarType.fixed,
          elevation: 0,
          selectedLabelStyle: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
          unselectedLabelStyle: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
        tabBarTheme: TabBarThemeData(
          labelColor: SaloneColors.primary,
          unselectedLabelColor: SaloneColors.textSecondary,
          indicatorColor: SaloneColors.primary,
          indicatorSize: TabBarIndicatorSize.label,
          dividerColor: SaloneColors.border,
          labelStyle: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700),
          unselectedLabelStyle: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w500),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: SaloneColors.surface,
          surfaceTintColor: Colors.transparent,
          showDragHandle: true,
          dragHandleColor: SaloneColors.border,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl + 4)),
          ),
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: SaloneColors.surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.xl + 4),
          ),
          titleTextStyle: GoogleFonts.manrope(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            color: SaloneColors.textPrimary,
          ),
          contentTextStyle: GoogleFonts.inter(
            fontSize: 14,
            height: 1.5,
            color: SaloneColors.textSecondary,
          ),
        ),
        listTileTheme: ListTileThemeData(
          iconColor: SaloneColors.primary,
          titleTextStyle: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: SaloneColors.textPrimary,
          ),
          subtitleTextStyle: GoogleFonts.inter(
            fontSize: 12.5,
            color: SaloneColors.textSecondary,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.large),
          ),
        ),
        progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: SaloneColors.primary,
          linearTrackColor: SaloneColors.primaryTint,
          circularTrackColor: Colors.transparent,
        ),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? Colors.white : SaloneColors.textSecondary,
          ),
          trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? SaloneColors.primary : SaloneColors.surfaceContainer,
          ),
          trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
        ),
        checkboxTheme: CheckboxThemeData(
          fillColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? SaloneColors.primary : Colors.transparent,
          ),
          checkColor: WidgetStateProperty.all(Colors.white),
          side: const BorderSide(color: SaloneColors.textSecondary, width: 1.4),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        ),
        radioTheme: RadioThemeData(
          fillColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? SaloneColors.primary : SaloneColors.textSecondary,
          ),
        ),
        badgeTheme: const BadgeThemeData(
          backgroundColor: SaloneColors.error,
          textColor: Colors.white,
        ),
        dividerTheme: const DividerThemeData(
          color: SaloneColors.border,
          thickness: 1,
          space: 1,
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: SaloneColors.textPrimary,
          actionTextColor: SaloneColors.sky,
          contentTextStyle: GoogleFonts.inter(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: Colors.white,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.large),
          ),
        ),
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          },
        ),
      );

  // ── Dark theme ────────────────────────────────────────────────────────────
  static ThemeData get darkTheme => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: const ColorScheme(
          brightness: Brightness.dark,
          primary: SaloneColors.sky,
          onPrimary: SaloneColors.primaryDark,
          secondary: SaloneColors.secondary,
          onSecondary: Colors.white,
          tertiary: SaloneColors.gold,
          onTertiary: Colors.black,
          surface: SaloneColors.darkSurface,
          onSurface: SaloneColors.darkTextPrimary,
          error: Color(0xFFF87171),
          onError: Colors.black,
          outline: SaloneColors.darkBorder,
          surfaceContainerHighest: SaloneColors.darkSurfaceContainer,
        ),
        scaffoldBackgroundColor: SaloneColors.darkBackground,
        textTheme: _buildTextTheme(
          SaloneColors.darkTextPrimary,
          SaloneColors.darkTextSecondary,
        ),
        appBarTheme: AppBarTheme(
          backgroundColor: SaloneColors.darkSurface,
          foregroundColor: SaloneColors.darkTextPrimary,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          titleTextStyle: GoogleFonts.manrope(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: SaloneColors.darkTextPrimary,
          ),
        ),
        cardTheme: CardThemeData(
          color: SaloneColors.darkSurface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            side: const BorderSide(color: SaloneColors.darkBorder, width: 1),
          ),
          margin: EdgeInsets.zero,
        ),
      );
}
