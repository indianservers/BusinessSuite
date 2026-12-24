import 'package:flutter/material.dart';

const suitePurple = Color(0xff5924cf);
const suiteInk = Color(0xff201949);
const suiteMist = Color(0xfff6f6fe);
const suiteLine = Color(0xffdcdff0);
const suiteHeader = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xff5033c4), Color(0xff312283), Color(0xff18194d)],
);

/// Keep the selected app's accent on nested routes, sheets and dialogs.
ThemeData suiteTheme([Color accent = suitePurple]) {
  final scheme = ColorScheme.fromSeed(seedColor: accent).copyWith(
    primary: accent,
    onPrimary: Colors.white,
    secondary: accent,
    surface: Colors.white,
    onSurface: suiteInk,
    onSurfaceVariant: const Color(0xff555878),
    outlineVariant: suiteLine,
    surfaceTint: Colors.transparent,
    secondaryContainer: Color.lerp(Colors.white, accent, .12),
    onSecondaryContainer: accent,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  final text = base.textTheme;
  const bold = FontWeight.w700;
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );
  return base.copyWith(
    scaffoldBackgroundColor: Color.lerp(suiteMist, accent, .012),
    textTheme: text.copyWith(
      headlineLarge: text.headlineLarge?.copyWith(
        fontWeight: bold,
        letterSpacing: -1,
      ),
      headlineMedium: text.headlineMedium?.copyWith(
        fontWeight: bold,
        letterSpacing: -.7,
      ),
      titleLarge: text.titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: bold,
        letterSpacing: -.4,
      ),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    appBarTheme: AppBarThemeData(
      centerTitle: false,
      backgroundColor: Colors.white,
      foregroundColor: suiteInk,
      elevation: 0,
      scrolledUnderElevation: 1,
      shadowColor: suiteLine,
      shape: const Border(bottom: BorderSide(color: suiteLine)),
      iconTheme: IconThemeData(color: accent, size: 22),
      actionsIconTheme: IconThemeData(color: accent, size: 22),
      titleTextStyle: text.titleLarge?.copyWith(
        color: suiteInk,
        fontWeight: bold,
        fontSize: 19,
        letterSpacing: -.4,
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: shape.copyWith(side: const BorderSide(color: suiteLine)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: accent,
      titleTextStyle: text.bodyLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: suiteInk,
      ),
      subtitleTextStyle: text.bodyMedium?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
      selectedColor: accent,
      selectedTileColor: scheme.secondaryContainer,
    ),
    dividerTheme: const DividerThemeData(color: suiteLine, thickness: 1),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: Colors.white,
      hintStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      border: field(suiteLine),
      enabledBorder: field(const Color(0xffcbd0e8)),
      focusedBorder: field(accent, 2),
      errorBorder: field(scheme.error),
      focusedErrorBorder: field(scheme.error, 2),
      prefixIconColor: accent,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      errorMaxLines: 3,
      helperMaxLines: 3,
      suffixIconColor: scheme.onSurfaceVariant,
      floatingLabelStyle: TextStyle(color: accent, fontWeight: bold),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        minimumSize: const Size(48, 48),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: accent,
        minimumSize: const Size(48, 48),
        foregroundColor: Colors.white,
        elevation: 0,
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        minimumSize: const Size(48, 48),
        side: BorderSide(color: accent.withValues(alpha: .35)),
        shape: shape,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: accent,
      foregroundColor: Colors.white,
      elevation: 3,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: suiteInk,
        borderRadius: BorderRadius.circular(10),
      ),
      textStyle: text.labelMedium?.copyWith(color: Colors.white),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(shape),
        side: const WidgetStatePropertyAll(BorderSide(color: suiteLine)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: scheme.secondaryContainer,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: Colors.white,
      selectedColor: scheme.secondaryContainer,
      checkmarkColor: accent,
      labelStyle: text.labelMedium?.copyWith(fontWeight: FontWeight.w600),
      side: const BorderSide(color: suiteLine),
      shape: shape,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: accent,
      unselectedLabelColor: scheme.onSurfaceVariant,
      indicatorColor: accent,
      dividerColor: suiteLine,
      labelStyle: text.labelLarge?.copyWith(fontWeight: bold),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: accent,
      linearTrackColor: scheme.secondaryContainer,
      borderRadius: BorderRadius.circular(8),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      iconColor: accent,
      textColor: accent,
      shape: const Border(),
      collapsedShape: const Border(),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Colors.white,
      elevation: 5,
      shadowColor: suiteInk.withValues(alpha: .22),
      shape: shape.copyWith(side: const BorderSide(color: suiteLine)),
    ),
    dialogTheme: DialogThemeData(backgroundColor: Colors.white, shape: shape),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: suiteInk,
      actionTextColor: const Color(0xffded2ff),
      shape: shape,
      behavior: SnackBarBehavior.floating,
    ),
  );
}

class SuiteMark extends StatelessWidget {
  const SuiteMark({super.key, this.size = 38});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(size * .3),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xffb699ff), Color(0xff6324ee)],
      ),
    ),
    child: Icon(
      Icons.space_dashboard_rounded,
      size: size * .62,
      color: Colors.white,
    ),
  );
}
