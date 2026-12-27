import 'package:material_ui/material_ui.dart';

import 'ara_colors.dart';

/// Material 3 dark theme wired to the §25.2 color tokens.
ThemeData buildAraTheme() {
  const colorScheme = ColorScheme.dark(
    surface: AraColors.bgPrimary,
    surfaceContainerHigh: AraColors.bgPanel,
    surfaceContainerHighest: AraColors.bgPanelAlt,
    primary: AraColors.buttonPrimary,
    onPrimary: AraColors.selectionFg,
    secondary: AraColors.accentInfo,
    error: AraColors.errorText,
    // Banners fill with errorContainer, which falls back to error: keep them
    // Fault Red rather than the lighter error text colour.
    errorContainer: AraColors.accentError,
    outline: AraColors.border,
    // ChoiceChips/outlined controls key off outlineVariant — pin it to the app
    // border token so every control's border matches (M3's default outlineVariant
    // is a bluish gray that clashes with the app's neutral borders).
    outlineVariant: AraColors.border,
    onSurface: AraColors.textPrimary,
    onSurfaceVariant: AraColors.textSecondary,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: AraColors.bgPrimary,
    dividerColor: AraColors.border,
    appBarTheme: const AppBarTheme(
      backgroundColor: AraColors.bgPanel,
      foregroundColor: AraColors.textPrimary,
      elevation: 0,
    ),
    // Android's back swipe comes in like its Back button, and so to what lies
    // above the pages first. Material's own transition hands the swipe straight
    // to the top page, under a window that covers it. This is the same
    // transition without that.
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: const FadeForwardsPageTransitionsBuilder(),
      },
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: AraColors.bgPanel,
      indicatorColor: AraColors.selectionBg,
      selectedIconTheme: IconThemeData(color: AraColors.selectionFg),
      unselectedIconTheme: IconThemeData(color: AraColors.textSecondary),
      selectedLabelTextStyle: TextStyle(color: AraColors.textPrimary),
      unselectedLabelTextStyle: TextStyle(color: AraColors.textSecondary),
    ),
    cardTheme: CardThemeData(
      color: AraColors.bgPanel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: const BorderSide(color: AraColors.border),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: AraColors.bgInput,
      border: OutlineInputBorder(),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AraColors.linkText),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AraColors.buttonPrimary,
        foregroundColor: AraColors.selectionFg,
      ),
    ),
  );
}

/// The one [ThemeData] the app runs with. `MaterialApp.theme` compares by
/// identity, so a fresh [buildAraTheme] per root build made every root
/// rebuild re-theme the whole tree (#1111); build it once instead.
final ThemeData araTheme = buildAraTheme();
