import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'liquid_glass.dart' show GlassQuiet;
import 'look.dart';
import 'motion.dart';
import 'native.dart';
import 'prefs.dart';

/// Numeric and display style backed by the subsetted `InfDisplay` font (Inter Display, OFL-1.1)
/// with tabular figures enabled so counters, ranks and timestamps stay aligned across updates.
TextStyle infDisplayStyle(
  TextStyle? base, {
  double? fontSize,
  FontWeight fontWeight = FontWeight.w600,
  Color? color,
  double? letterSpacing,
  double? height,
}) =>
    (base ?? const TextStyle()).copyWith(
      fontFamily: 'InfDisplay',
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing ?? -0.02 * (fontSize ?? base?.fontSize ?? 14),
      height: height,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

Color accentColor(AccentTheme accent, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return switch (accent) {
    AccentTheme.brand => Color(dark ? 0xFF9DB0FF : 0xFF3B5BDB),
    AccentTheme.orange => Color(dark ? 0xFFFFB866 : 0xFFFF6D00),
    AccentTheme.green => Color(dark ? 0xFF7FD3A3 : 0xFF2E9E5B),
    AccentTheme.purple => Color(dark ? 0xFFCBA8F0 : 0xFF7B3FBF),
  };
}

typedef _DarkPalette = ({
  Color surface,
  Color lowest,
  Color low,
  Color container,
  Color high,
  Color highest,
  Color onSurface,
  Color onSurfaceVariant,
  Color outlineVariant,
  Color snackBar,
});

_DarkPalette _darkPaletteFor(DarkTone tone) => switch (tone) {
      DarkTone.oled => (
          surface: const Color(0xFF000000),
          lowest: const Color(0xFF000000),
          low: const Color(0xFF0D0E12),
          container: const Color(0xFF14151B),
          high: const Color(0xFF1C1D25),
          highest: const Color(0xFF252731),
          onSurface: const Color(0xFFF5F4FA),
          onSurfaceVariant: const Color(0xFFAEACBF),
          outlineVariant: const Color(0xFF2C2E3A),
          snackBar: const Color(0xFF1F2029),
        ),
      DarkTone.deep => (
          surface: const Color(0xFF111218),
          lowest: const Color(0xFF0C0D11),
          low: const Color(0xFF16171D),
          container: const Color(0xFF1B1C23),
          high: const Color(0xFF22232C),
          highest: const Color(0xFF2A2B36),
          onSurface: const Color(0xFFF3F1FA),
          onSurfaceVariant: const Color(0xFFB8B6C8),
          outlineVariant: const Color(0xFF353644),
          snackBar: const Color(0xFF2D2E3A),
        ),
      DarkTone.slate => (
          surface: const Color(0xFF1F2026),
          lowest: const Color(0xFF18191E),
          low: const Color(0xFF25262E),
          container: const Color(0xFF2B2C35),
          high: const Color(0xFF32343F),
          highest: const Color(0xFF3B3D4A),
          onSurface: const Color(0xFFF0EFF7),
          onSurfaceVariant: const Color(0xFFBEBCCE),
          outlineVariant: const Color(0xFF464857),
          snackBar: const Color(0xFF3A3C49),
        ),
    };

ThemeData infTheme(Brightness brightness, AccentTheme accent, [InfLook look = InfLook.classic]) {
  final dark = brightness == Brightness.dark;
  final glass = look.glass;
  final seed = accentColor(accent, brightness);
  final base = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: brightness,
    dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
  );
  final darkPalette = _darkPaletteFor(look.darkTone);
  final scheme = base.copyWith(
    primary: seed,
    secondary: Color(dark ? 0xFFFFB866 : 0xFFFF8C00),
    surface: dark ? darkPalette.surface : const Color(0xFFFBFAFF),
    surfaceContainerLowest: dark ? darkPalette.lowest : const Color(0xFFFFFFFF),
    surfaceContainerLow: dark ? darkPalette.low : const Color(0xFFF7F5FF),
    surfaceContainer: dark ? darkPalette.container : const Color(0xFFF3F1FC),
    surfaceContainerHigh: dark ? darkPalette.high : const Color(0xFFEFEDF9),
    surfaceContainerHighest: dark ? darkPalette.highest : const Color(0xFFE9E6F5),
    onSurface: dark ? darkPalette.onSurface : const Color(0xFF1B1B21),
    onSurfaceVariant: dark ? darkPalette.onSurfaceVariant : const Color(0xFF666477),
    outlineVariant: dark ? darkPalette.outlineVariant : const Color(0xFFE2DFF0),
    surfaceTint: Colors.transparent,
  );

  // Material's Android typography names Roboto; on Linux that resolves to the distro's unhinted
  // build, and on Windows Roboto is missing. Prefer each desktop's crisp native sans + CJK font.
  final linuxFonts = Native.isLinux;
  final windowsFonts = Native.isWindows;
  final textTheme = Typography.material2021(platform: TargetPlatform.android).black.apply(
    fontFamily: linuxFonts ? 'Noto Sans' : (windowsFonts ? 'Segoe UI' : null),
    fontFamilyFallback: linuxFonts
        ? const ['Noto Sans CJK SC', 'Noto Sans SC', 'WenQuanYi Micro Hei']
        : (windowsFonts ? const ['Microsoft YaHei UI', 'Microsoft YaHei', 'Noto Sans SC'] : null),
    bodyColor: scheme.onSurface,
    displayColor: scheme.onSurface,
  );
  final body = textTheme.bodyLarge?.copyWith(fontSize: 16, height: 1.62);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    extensions: [look],
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        // Opaque horizontal slide + subtle parallax: neither the leaving page nor the page
        // underneath ever enters a translucent Opacity layer, so liquid-glass bars stay live and
        // uncorrupted throughout the entire push and return.
        TargetPlatform.android: const _InfSlidePageTransitionsBuilder(),
        TargetPlatform.windows: const _InfSlidePageTransitionsBuilder(),
        TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: const CupertinoPageTransitionsBuilder(),
        // Found by name: only the OpenHarmony fork of Flutter has this platform.
        for (final platform in TargetPlatform.values)
          if (platform.name == 'ohos') platform: const _InfSlidePageTransitionsBuilder(),
      },
    ),
    colorScheme: scheme,
    actionIconTheme: InfChrome.forLook(look).actionIconTheme,
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: scheme.surface,
    splashFactory: InkSparkle.splashFactory,
    textTheme: textTheme.copyWith(
      bodyLarge: body,
      bodyMedium: textTheme.bodyMedium?.copyWith(fontSize: 15, height: 1.55),
      bodySmall: textTheme.bodySmall?.copyWith(fontSize: 12, height: 1.4),
      titleLarge: textTheme.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.25),
      titleMedium: textTheme.titleMedium?.copyWith(fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: -0.15),
      titleSmall: textTheme.titleSmall?.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
      labelLarge: textTheme.labelLarge?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
      labelMedium: textTheme.labelMedium?.copyWith(fontSize: 12),
      labelSmall: textTheme.labelSmall?.copyWith(fontSize: 11),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge?.copyWith(
        fontSize: 21,
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
      iconTheme: IconThemeData(color: scheme.onSurface, size: 24),
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: 0.7),
      thickness: 0.7,
      space: 0.7,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? darkPalette.snackBar : const Color(0xFF2B2B33),
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: Colors.white, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: glass ? scheme.surfaceContainerLow.withValues(alpha: dark ? 0.94 : 0.96) : null,
      surfaceTintColor: Colors.transparent,
      elevation: glass ? 10 : null,
      shadowColor: glass ? Colors.black.withValues(alpha: dark ? 0.5 : 0.18) : null,
      shape: glass
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: GlassSurface.rimOf(scheme, look.darkTone), width: 0.8),
            )
          : null,
    ),
    dialogTheme: glass
        ? DialogThemeData(
            backgroundColor: scheme.surfaceContainerLow.withValues(alpha: dark ? 0.95 : 0.97),
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(28),
              side: BorderSide(color: GlassSurface.rimOf(scheme, look.darkTone), width: 0.8),
            ),
          )
        : null,
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: scheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: InfChrome.forLook(look).fill(scheme, scheme.surfaceContainerHigh, 0.7),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      hintStyle: TextStyle(color: scheme.onSurfaceVariant.withValues(alpha: 0.8)),
    ),
  );
}

/// Opaque horizontal slide with gentle parallax and a soft scrim over the covered page.
///
/// Unlike [FadeForwardsPageTransitionsBuilder], neither page is wrapped in a [FadeTransition]
/// (`Opacity`), so liquid-glass and frosted-glass bars keep their real backdrop refraction on every
/// frame of both push and return without darkening, snapping or flashing.
class _InfSlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const _InfSlidePageTransitionsBuilder();

  @override
  Duration get transitionDuration => InfMotion.scale(const Duration(milliseconds: 340));

  @override
  Duration get reverseTransitionDuration => InfMotion.scale(const Duration(milliseconds: 300));

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // Fixed widget tree shape (FractionalTranslation -> Stack) at every progress value so the
    // page's State is never remounted when an animation starts or settles.
    // Wrapping `child` in a RepaintBoundary keeps the sliding page on a GPU TransformLayer, and
    // GlassQuiet on the moving route (`pRaw < 1.0`) pauses live liquid-glass refraction shaders on
    // the entering/leaving page while it translates across screen coordinates (leaving the
    // underlying route untouched so popping back does not pay a teardown/remount spike on settle).
    return AnimatedBuilder(
      animation: Listenable.merge([animation, secondaryAnimation]),
      child: RepaintBoundary(child: child),
      builder: (context, foreground) {
        final pRaw = animation.value.clamp(0.0, 1.0);
        final pCurve = animation.status == AnimationStatus.reverse ? Curves.easeInCubic : Curves.easeOutCubic;
        final p = pCurve.transform(pRaw);

        final sRaw = secondaryAnimation.value.clamp(0.0, 1.0);
        final sCurve = secondaryAnimation.status == AnimationStatus.reverse ? Curves.easeInCubic : Curves.easeOutCubic;
        final s = sCurve.transform(sRaw);

        final dx = (1.0 - p) - 0.22 * s;
        return FractionalTranslation(
          translation: Offset(dx, 0.0),
          transformHitTests: dx == 0.0,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              GlassQuiet(quiet: pRaw < 1.0, child: foreground!),
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: s > 0.001 ? Colors.black.withValues(alpha: s * 0.14) : Colors.transparent,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
