import 'package:material_ui/material_ui.dart';

/// Dark palette shared by every screen.
abstract final class AppPalette {
  static const Color background = Color(0xFF08080D);
  static const Color surface = Color(0xFF12121B);
  static const Color surfaceElevated = Color(0xFF1A1A26);
  static const Color outline = Color(0xFF33334A);
  static const Color outlineMuted = Color(0xFF23232F);
  static const Color primary = Color(0xFF9B6BFF);
  static const Color primaryDeep = Color(0xFF6D3DF5);
  static const Color secondary = Color(0xFFFF5C8A);
  static const Color tertiary = Color(0xFF35D6C4);
  static const Color onSurface = Color(0xFFF3F1FA);
  static const Color onSurfaceMuted = Color(0xFF9C99B4);

  /// Accent gradient used for hero areas, artwork placeholders and avatars.
  static const LinearGradient brandGradient = LinearGradient(
    colors: [Color(0xFF8B5CF6), Color(0xFFEC4899)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Soft vertical glow used as a screen background.
  static const LinearGradient screenGlow = LinearGradient(
    colors: [Color(0xFF1B1035), Color(0xFF08080D)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  /// Cover gradients cycled by recommendation artwork placeholders.
  static const List<LinearGradient> artGradients = [
    brandGradient,
    LinearGradient(
      colors: [Color(0xFF38BDF8), Color(0xFF6366F1)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFFF97316), Color(0xFFEC4899)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFF14B8A6), Color(0xFF3B82F6)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
  ];
}

/// Builds the app-wide dark Material 3 theme.
ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppPalette.primary,
    brightness: Brightness.dark,
  ).copyWith(
    primary: AppPalette.primary,
    onPrimary: Colors.white,
    primaryContainer: AppPalette.primaryDeep,
    onPrimaryContainer: Colors.white,
    secondary: AppPalette.secondary,
    onSecondary: Colors.white,
    secondaryContainer: Color(0xFF2C1B33),
    onSecondaryContainer: Color(0xFFFFD9E5),
    tertiary: AppPalette.tertiary,
    onTertiary: Colors.black,
    tertiaryContainer: Color(0xFF12312E),
    onTertiaryContainer: Color(0xFFB9F5EE),
    surface: AppPalette.surface,
    onSurface: AppPalette.onSurface,
    onSurfaceVariant: AppPalette.onSurfaceMuted,
    surfaceContainerLowest: AppPalette.background,
    surfaceContainerLow: Color(0xFF101019),
    surfaceContainer: AppPalette.surfaceElevated,
    surfaceContainerHigh: Color(0xFF20202E),
    surfaceContainerHighest: Color(0xFF272738),
    outline: AppPalette.outline,
    outlineVariant: AppPalette.outlineMuted,
    error: Color(0xFFFF6B81),
    onError: Colors.white,
    errorContainer: Color(0xFF3A1420),
    onErrorContainer: Color(0xFFFFC9D2),
  );

  final baseText = Typography.material2021().white;
  final textTheme = baseText.copyWith(
    headlineMedium: baseText.headlineMedium?.copyWith(
      fontSize: 28,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
    ),
    headlineSmall: baseText.headlineSmall?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
    ),
    titleLarge: baseText.titleLarge?.copyWith(fontWeight: FontWeight.w700),
    titleMedium: baseText.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    bodyMedium: baseText.bodyMedium?.copyWith(
      height: 1.35,
      color: AppPalette.onSurfaceMuted,
    ),
    bodySmall: baseText.bodySmall?.copyWith(color: AppPalette.onSurfaceMuted),
    labelLarge: baseText.labelLarge?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    textTheme: textTheme,
    scaffoldBackgroundColor: AppPalette.background,
    canvasColor: AppPalette.background,
    iconTheme: const IconThemeData(color: AppPalette.onSurfaceMuted),
    appBarTheme: AppBarThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge?.copyWith(fontSize: 22),
      iconTheme: const IconThemeData(color: AppPalette.onSurface),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xFF0B0B12),
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppPalette.primary.withValues(alpha: 0.22),
      elevation: 0,
      height: 66,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 24,
          color: selected ? AppPalette.primary : AppPalette.onSurfaceMuted,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          letterSpacing: 0.2,
          color: selected ? AppPalette.primary : AppPalette.onSurfaceMuted,
        );
      }),
    ),
    cardTheme: CardThemeData(
      color: AppPalette.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppPalette.outlineMuted),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: AppPalette.surfaceElevated,
      hintStyle: const TextStyle(color: AppPalette.onSurfaceMuted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppPalette.outlineMuted),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppPalette.outlineMuted),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppPalette.primary, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.error),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppPalette.surfaceElevated,
      selectedColor: AppPalette.primary.withValues(alpha: 0.24),
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      labelStyle: const TextStyle(
        color: AppPalette.onSurface,
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: const TextStyle(
        color: AppPalette.primary,
        fontWeight: FontWeight.w700,
      ),
      shape: const StadiumBorder(
        side: BorderSide(color: AppPalette.outlineMuted),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: AppPalette.outlineMuted,
      thickness: 1,
      space: 1,
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: AppPalette.onSurfaceMuted,
      textColor: AppPalette.onSurface,
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        textStyle: textTheme.labelLarge?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppPalette.onSurface,
        side: const BorderSide(color: AppPalette.outline),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: Colors.transparent,
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: BoxDecoration(
        color: AppPalette.primary.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(12),
      ),
      labelColor: AppPalette.primary,
      unselectedLabelColor: AppPalette.onSurfaceMuted,
      labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      unselectedLabelStyle: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppPalette.primary,
      linearTrackColor: Color(0xFF2A2A3A),
      circularTrackColor: Color(0xFF2A2A3A),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppPalette.surfaceElevated,
      contentTextStyle: const TextStyle(color: AppPalette.onSurface),
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppPalette.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
  );
}
