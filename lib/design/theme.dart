import 'dimensions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum Palette {
  violet('Refined Violet'),
  blue('Midnight Blue'),
  mint('Slate Mint');

  const Palette(this.label);
  final String label;

  ColorScheme scheme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final (background, surface, ink, muted, accent, tint) = switch ((
      this,
      dark,
    )) {
      (violet, false) => (
        0xfff7f6fb,
        0xffffffff,
        0xff24212c,
        0xff625c70,
        0xff5740a5,
        0xffe9e3fc,
      ),
      (violet, true) => (
        0xff111116,
        0xff1c1c26,
        0xfff5f3fa,
        0xffb2adbf,
        0xffb8aaff,
        0xff252038,
      ),
      (blue, false) => (
        0xfff3f6fa,
        0xffffffff,
        0xff192535,
        0xff506277,
        0xff1b5b9d,
        0xffe1eefd,
      ),
      (blue, true) => (
        0xff0f141c,
        0xff192330,
        0xffedf4ff,
        0xffa7b7cb,
        0xff91c6ff,
        0xff14283e,
      ),
      (mint, false) => (
        0xfff2f7f5,
        0xffffffff,
        0xff17332c,
        0xff506a61,
        0xff146b50,
        0xffddf2e8,
      ),
      (mint, true) => (
        0xff101817,
        0xff1c2927,
        0xffeef7f3,
        0xffa7bfb6,
        0xff92e0c1,
        0xff14352b,
      ),
    };
    final a = Color(accent),
        bg = Color(background),
        fg = Color(ink),
        t = Color(tint);
    final onAccent = dark ? bg : Colors.white;
    return ColorScheme.fromSeed(seedColor: a, brightness: brightness).copyWith(
      primary: a,
      onPrimary: onAccent,
      primaryContainer: t,
      onPrimaryContainer: fg,
      secondary: a,
      onSecondary: onAccent,
      secondaryContainer: t,
      onSecondaryContainer: fg,
      tertiary: a,
      onTertiary: onAccent,
      tertiaryContainer: t,
      onTertiaryContainer: fg,
      surface: bg,
      onSurface: fg,
      onSurfaceVariant: Color(muted),
      surfaceContainerLowest: Color(surface),
      surfaceContainerLow: Color(surface),
      surfaceContainer: Color.lerp(bg, t, .35),
      surfaceContainerHigh: t,
      surfaceContainerHighest: Color.lerp(bg, t, .7),
      surfaceTint: Colors.transparent,
      outline: Color(muted),
      outlineVariant: Color.lerp(Color(surface), Color(muted), .28),
      error: dark ? const Color(0xffffb4a7) : const Color(0xffa03024),
      onError: dark ? const Color(0xff40231f) : Colors.white,
      errorContainer: dark ? const Color(0xff40231f) : const Color(0xffffe8e1),
      onErrorContainer: dark
          ? const Color(0xffffcec5)
          : const Color(0xff78261b),
    );
  }
}

enum Signal {
  active,
  pause,
  pending;

  Color ink(Brightness b) => switch ((this, b)) {
    (active, Brightness.light) => const Color(0xff21634a),
    (active, Brightness.dark) => const Color(0xff9cdfba),
    (pause, Brightness.light) => const Color(0xff754816),
    (pause, Brightness.dark) => const Color(0xfff3c58a),
    (pending, Brightness.light) => const Color(0xff275b85),
    (pending, Brightness.dark) => const Color(0xffa7d4ff),
  };
}

abstract final class AppTypography {
  static const family = 'Manrope';
  static TextStyle style(
    double size,
    int weight,
    double height,
    double tracking, {
    bool numeric = false,
  }) => TextStyle(
    fontFamily: family,
    fontSize: size,
    height: height,
    letterSpacing: tracking,
    fontWeight: FontWeight.values[weight ~/ 100 - 1],
    fontVariations: [FontVariation('wght', weight.toDouble())],
    fontFeatures: numeric ? const [FontFeature.tabularFigures()] : null,
  );
  static final screen = style(24, 700, 1.25, -.8);
  static final status = style(26, 600, 1.19, -.8);
  static final statusPill = style(12, 700, 1.2, .4);
  static final pauseDeadline = style(20, 600, 1.25, -.35, numeric: true);
  static final deadline = style(36, 600, 1.12, -1.3, numeric: true);
  static final time = style(23, 600, 1.25, -.65, numeric: true);
  static final section = style(18, 700, 1.3, -.4);
  static final title = style(16, 600, 1.35, -.2);
  static final body = style(14, 400, 1.45, 0);
  static final meta = style(13, 500, 1.4, .05);
  static final action = style(14, 700, 1.35, 0);
  static final nav = style(12, 600, 1.3, .05);
}

WidgetStateProperty<Color?> interactionOverlay(
  Color color,
) => WidgetStateProperty.resolveWith((states) {
  if (states.contains(WidgetState.disabled)) return null;
  if (states.contains(WidgetState.pressed)) return color.withValues(alpha: .09);
  if (states.contains(WidgetState.focused)) return color.withValues(alpha: .20);
  if (states.contains(WidgetState.hovered)) return color.withValues(alpha: .06);
  return null;
});

ButtonStyle destructiveButtonStyle(ColorScheme colors, {bool filled = false}) =>
    ButtonStyle(
      backgroundColor: filled ? WidgetStatePropertyAll(colors.error) : null,
      foregroundColor: WidgetStatePropertyAll(
        filled ? colors.onError : colors.error,
      ),
      overlayColor: interactionOverlay(filled ? colors.onError : colors.error),
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(
                color: filled ? colors.onError : colors.error,
                width: 2,
              )
            : BorderSide.none,
      ),
    );

final _themes = <(Palette, Brightness), ThemeData>{};

ThemeData productTheme(Palette palette, Brightness brightness) => _themes
    .putIfAbsent((palette, brightness), () => _buildTheme(palette, brightness));

ThemeData _buildTheme(Palette palette, Brightness brightness) {
  final c = palette.scheme(brightness);
  final dark = brightness == Brightness.dark;
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: AppTypography.family,
    colorScheme: c,
  );
  final text = base.textTheme
      .copyWith(
        titleLarge: AppTypography.screen,
        titleMedium: AppTypography.section,
        titleSmall: AppTypography.title,
        headlineSmall: AppTypography.status,
        bodyLarge: AppTypography.title,
        bodyMedium: AppTypography.body,
        bodySmall: AppTypography.meta,
        labelLarge: AppTypography.action,
        labelMedium: AppTypography.meta,
        labelSmall: AppTypography.nav,
      )
      .apply(bodyColor: c.onSurface, displayColor: c.onSurface);
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(Corners.control),
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(Corners.control),
    borderSide: BorderSide(color: c.outline),
  );
  final button = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
    shape: WidgetStatePropertyAll(shape),
    textStyle: WidgetStatePropertyAll(AppTypography.action),
  );
  WidgetStateColor selected(Color yes, Color no) =>
      WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.selected) ? yes : no,
      );
  WidgetStateProperty<BorderSide?> focusOutline(Color color) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(color: color, width: 2)
            : BorderSide.none,
      );
  return base.copyWith(
    splashFactory: InkRipple.splashFactory,
    splashColor: c.primary.withValues(alpha: .09),
    highlightColor: c.primary.withValues(alpha: .09),
    focusColor: c.primary.withValues(alpha: .20),
    hoverColor: c.primary.withValues(alpha: .06),
    textTheme: text,
    scaffoldBackgroundColor: c.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: c.surface,
      foregroundColor: c.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: AppTypography.screen.copyWith(color: c.onSurface),
      systemOverlayStyle:
          (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: c.surfaceContainerLow,
                systemNavigationBarIconBrightness: dark
                    ? Brightness.light
                    : Brightness.dark,
              ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: button.copyWith(
        side: focusOutline(c.onPrimary),
        overlayColor: interactionOverlay(c.onPrimary),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: button.copyWith(
        side: focusOutline(c.primary),
        overlayColor: interactionOverlay(c.primary),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(overlayColor: interactionOverlay(c.primary)),
    ),
    dividerTheme: DividerThemeData(
      thickness: 1,
      space: 1,
      color: c.outlineVariant,
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: shape,
      color: c.surfaceContainerLow,
      textStyle: AppTypography.body.copyWith(color: c.onSurface),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corners.dialog),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: shape,
    ),
    switchTheme: SwitchThemeData(
      overlayColor: interactionOverlay(c.primary),
      trackOutlineWidth: const WidgetStatePropertyAll(1),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled)
            ? c.surfaceContainerHighest
            : s.contains(WidgetState.selected)
            ? c.primaryContainer
            : c.surfaceContainerLow,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.primary : c.outline,
      ),
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled)
            ? c.outline
            : s.contains(WidgetState.selected)
            ? c.primary
            : c.onSurfaceVariant,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      overlayColor: interactionOverlay(c.primary),
      elevation: 0,
      backgroundColor: c.surfaceContainerLow,
      indicatorColor: c.primaryContainer,
      indicatorShape: shape,
      labelTextStyle: WidgetStatePropertyAll(
        AppTypography.nav.copyWith(color: c.onSurface),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          size: 22,
          color: s.contains(WidgetState.selected)
              ? c.primary
              : c.onSurfaceVariant,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surfaceContainerLow,
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: c.primary, width: 2),
      ),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: c.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corners.dialog),
      ),
      hourMinuteShape: shape,
      dayPeriodShape: shape,
      dayPeriodBorderSide: BorderSide(color: c.outline),
      hourMinuteTextStyle: AppTypography.deadline,
      dayPeriodTextStyle: AppTypography.action,
      hourMinuteColor: selected(c.primaryContainer, c.surface),
      hourMinuteTextColor: selected(c.primary, c.onSurface),
      dayPeriodColor: selected(c.primary, c.surface),
      dayPeriodTextColor: selected(c.onPrimary, c.onSurfaceVariant),
      dialBackgroundColor: c.surface,
      dialHandColor: c.primary,
      dialTextColor: selected(c.onPrimary, c.onSurface),
      entryModeIconColor: c.primary,
    ),
  );
}
