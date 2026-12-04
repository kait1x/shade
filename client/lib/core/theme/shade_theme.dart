import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Graphite Frost surfaces, text and default accent.
class ShadeColors {
  static const Color background = Color(0xFF18181A);
  static const Color black = background;
  static const Color chatListCanvas = Color(0xFF121215);
  static const Color surfaceDark = Color(0xFF1D1D20);
  static const Color incomingBubble = Color(0xFF252528);
  static const Color surfaceCard = Color(0xFF222225);
  static const Color surfaceElevated = Color(0xFF2C2C31);
  static const Color surfaceActive = Color(0xFF3B3B42);
  static const Color greyBorder = Color(0x27DDE4EF);
  static const Color accent = Color(0xFFBBCFE7);
  static const Color lightAccent = Color(0xFF486486);

  static const Color violet = Color(0xFFDEDEDE);
  static const Color violetLight = Color(0xFFF2F2F2);
  static const Color violetDark = Color(0xFF383838);

  static const Color cyan = Color(0xFFC9C9C9);
  static const Color cyanLight = Color(0xFFE6E6E6);

  static const Color textPrimary = Color(0xFFF3F3F4);
  static const Color textSecondary = Color(0xFFA0A0A5);
  static const Color textMuted = Color(0xFF8E8E93);

  static const Color greenAccent = Color(0xFFBDBDBD);
}

extension ShadeThemeColors on BuildContext {
  Color shadeColor(Color dark) =>
      Theme.of(this).brightness == Brightness.light ? _lightTone(dark) : dark;
  Color get shadeAccent => Theme.of(this).colorScheme.secondary;
}

Color _lightTone(Color dark) => switch (dark) {
      ShadeColors.black => Colors.white,
      ShadeColors.chatListCanvas => Colors.white,
      ShadeColors.surfaceDark => const Color(0xFFF7F7F8),
      ShadeColors.incomingBubble => const Color(0xFFF0F2F4),
      ShadeColors.surfaceCard => const Color(0xFFF3F4F5),
      ShadeColors.surfaceElevated => const Color(0xFFE8EAEC),
      ShadeColors.surfaceActive => const Color(0xFFDCE3EB),
      ShadeColors.greyBorder => const Color(0xFFD5D8DD),
      ShadeColors.textPrimary => const Color(0xFF17191D),
      ShadeColors.textSecondary => const Color(0xFF4C535D),
      ShadeColors.textMuted => const Color(0xFF5D626B),
      ShadeColors.violet => const Color(0xFF252A31),
      ShadeColors.violetLight => const Color(0xFF303640),
      ShadeColors.violetDark => const Color(0xFF2C323B),
      ShadeColors.cyan => const Color(0xFF394451),
      ShadeColors.cyanLight => const Color(0xFF475363),
      ShadeColors.greenAccent => const Color(0xFF35664D),
      const Color(0xFF99999F) => const Color(0xFF5D626B),
      const Color(0xFF626267) => const Color(0xFF8A94A1),
      const Color(0xFF171719) => const Color(0xFFF0F2F4),
      _ => dark,
    };

final shadeLightTheme = ValueNotifier<bool>(false);
const _appearanceKey = 'shade.appearance.light';

Future<void> loadShadeAppearance() async {
  final preferences = await SharedPreferences.getInstance();
  shadeLightTheme.value = preferences.getBool(_appearanceKey) ?? false;
}

class ShadeAppearanceTile extends StatelessWidget {
  const ShadeAppearanceTile({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: shadeLightTheme,
        builder: (context, light, _) => SwitchListTile(
          secondary: const Icon(Icons.light_mode_outlined),
          title: const Text('Светлая тема'),
          value: light,
          onChanged: (value) async {
            shadeLightTheme.value = value;
            final preferences = await SharedPreferences.getInstance();
            await preferences.setBool(_appearanceKey, value);
          },
        ),
      );
}

ThemeData buildShadeLightTheme({Color accent = ShadeColors.lightAccent}) {
  final dark = buildShadeTheme();
  final scheme = ColorScheme.light(
    primary: _lightTone(ShadeColors.textPrimary),
    onPrimary: Colors.white,
    primaryContainer: _lightTone(ShadeColors.surfaceElevated),
    onPrimaryContainer: _lightTone(ShadeColors.textPrimary),
    secondary: accent,
    surface: Colors.white,
    surfaceContainerHighest: _lightTone(ShadeColors.surfaceElevated),
    onSurface: _lightTone(ShadeColors.textPrimary),
    onSurfaceVariant: _lightTone(ShadeColors.textSecondary),
    outline: _lightTone(ShadeColors.greyBorder),
    outlineVariant: _lightTone(ShadeColors.greyBorder),
    error: const Color(0xFFBA2424),
  );
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: 'Roboto',
    scaffoldBackgroundColor: scheme.surface,
  );
  final card = _lightTone(ShadeColors.surfaceCard);
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
    side: BorderSide(color: scheme.outline),
  );
  OutlineInputBorder border(Color color) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: color),
      );
  return base.copyWith(
    appBarTheme: dark.appBarTheme.copyWith(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
      titleTextStyle: dark.appBarTheme.titleTextStyle?.copyWith(
        color: scheme.onSurface,
      ),
      iconTheme: IconThemeData(color: scheme.onSurface),
    ),
    cardTheme: dark.cardTheme.copyWith(color: card, shape: shape),
    dialogTheme: dark.dialogTheme.copyWith(
      backgroundColor: scheme.surface,
      shape: shape,
    ),
    dividerTheme: dark.dividerTheme.copyWith(color: scheme.outline),
    inputDecorationTheme: dark.inputDecorationTheme.copyWith(
      fillColor: card,
      hintStyle: TextStyle(color: scheme.onSurfaceVariant),
      border: border(scheme.outline),
      enabledBorder: border(scheme.outline),
      focusedBorder: border(scheme.primary),
    ),
    bottomSheetTheme: dark.bottomSheetTheme.copyWith(
      backgroundColor: scheme.surface,
      dragHandleColor: scheme.outline,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
  );
}

ThemeData buildShadeTheme({Color accent = ShadeColors.accent}) {
  final base = ThemeData(
      brightness: Brightness.dark, useMaterial3: true, fontFamily: 'Roboto');

  final colorScheme = ColorScheme.dark(
    primary: ShadeColors.violet,
    onPrimary: ShadeColors.black,
    primaryContainer: ShadeColors.violetDark,
    onPrimaryContainer: ShadeColors.violetLight,
    secondary: accent,
    onSecondary: ShadeColors.background,
    surface: ShadeColors.black,
    onSurface: ShadeColors.textPrimary,
    surfaceContainerHighest: ShadeColors.surfaceElevated,
    onSurfaceVariant: ShadeColors.textSecondary,
    outline: ShadeColors.greyBorder,
    outlineVariant: ShadeColors.greyBorder.withValues(alpha: 0.5),
    error: const Color(0xFFEF4444),
    onError: Colors.white,
  );

  return base.copyWith(
    colorScheme: colorScheme,
    scaffoldBackgroundColor: ShadeColors.black,

    // ── AppBar ──────────────────────────────────────────────
    appBarTheme: const AppBarTheme(
      backgroundColor: ShadeColors.black,
      elevation: 0,
      toolbarHeight: 72,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 20,
        fontWeight: FontWeight.bold,
        color: ShadeColors.textPrimary,
        letterSpacing: -0.3,
      ),
      iconTheme: IconThemeData(color: ShadeColors.textPrimary),
    ),

    // ── Cards ───────────────────────────────────────────────
    cardTheme: CardThemeData(
      color: ShadeColors.surfaceCard,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: ShadeColors.greyBorder, width: 0.5),
      ),
    ),

    // ── FAB ─────────────────────────────────────────────────
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: ShadeColors.violetDark,
      foregroundColor: Colors.white,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
    ),

    // ── Text ────────────────────────────────────────────────
    textTheme: base.textTheme.apply(
      fontFamily: 'Roboto',
      bodyColor: ShadeColors.textPrimary,
      displayColor: ShadeColors.textPrimary,
    ),

    // ── Dividers ────────────────────────────────────────────
    dividerTheme: const DividerThemeData(
      color: ShadeColors.greyBorder,
      thickness: 0.5,
    ),

    // ── Dialogs ─────────────────────────────────────────────
    dialogTheme: DialogThemeData(
      backgroundColor: ShadeColors.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: ShadeColors.greyBorder, width: 0.5),
      ),
    ),

    // ── SnackBar ────────────────────────────────────────────
    snackBarTheme: SnackBarThemeData(
      backgroundColor: ShadeColors.surfaceElevated,
      contentTextStyle: const TextStyle(color: ShadeColors.textPrimary),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      behavior: SnackBarBehavior.floating,
    ),

    // ── Input fields ────────────────────────────────────────
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: ShadeColors.surfaceCard,
      hintStyle: const TextStyle(color: ShadeColors.textMuted),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ShadeColors.greyBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ShadeColors.greyBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ShadeColors.violet, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 14,
      ),
    ),

    // ── Buttons ─────────────────────────────────────────────
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: ShadeColors.violetDark,
        foregroundColor: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
        textStyle: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.5,
        ),
      ),
    ),

    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ShadeColors.textPrimary,
        foregroundColor: Colors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    ),

    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            foregroundColor: ShadeColors.violetLight,
            side: const BorderSide(color: ShadeColors.greyBorder),
            textStyle: const TextStyle(
                fontFamily: 'Roboto',
                fontSize: 14,
                fontWeight: FontWeight.w700),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15)))),
    // ── Progress indicator ──────────────────────────────────
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: ShadeColors.violet,
    ),

    chipTheme: base.chipTheme.copyWith(
        backgroundColor: ShadeColors.surfaceDark,
        selectedColor: const Color(0xFF303030),
        side: BorderSide.none,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        labelStyle: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: ShadeColors.violetLight)),
    bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: ShadeColors.surfaceCard,
        showDragHandle: true,
        dragHandleColor: ShadeColors.textMuted,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)))),
    // ── ListTile
    //  ────────────────────────────────────────────
    listTileTheme: const ListTileThemeData(
      textColor: ShadeColors.textPrimary,
      iconColor: ShadeColors.textSecondary,
    ),
  );
}
