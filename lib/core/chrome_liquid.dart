import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassButton, GlassContainer, GlassQuality, GlassSheet, LiquidRoundedSuperellipse;

import 'liquid_glass.dart';
import 'look.dart' hide GlassSheet;

/// Wraps every glass surface this style draws.
///
/// While [GlassQuiet] says the page is being animated by a route transition, the surface is drawn
/// as flat colour instead: the glass would read the empty backdrop of the translucent layer the
/// transition puts the page in and come out as black blocks. See [GlassQuiet] for why stepping the
/// quality down is not enough.
///
/// The flat version keeps the same size, shape and content, so nothing moves when the transition
/// ends and the glass comes back.
Widget _glass(
  BuildContext context, {
  required Widget child,
  BorderRadius? radius,
  double? height,
  Color? fill,
  EdgeInsetsGeometry? padding,
  GlassQuality? quality,
}) {
  if (GlassQuiet.of(context)) {
    return Container(
      height: height,
      padding: padding,
      decoration: quietGlassDecoration(
        context,
        borderRadius: radius ?? BorderRadius.circular(16),
        fill: fill,
      ),
      child: child,
    );
  }
  return GlassContainer(
    useOwnLayer: true,
    quality: quality ?? glassQualityOf(InfLook.of(context)),
    height: height,
    padding: padding,
    shape: LiquidRoundedSuperellipse(borderRadius: radius?.topLeft.x ?? 16),
    child: child,
  );
}

/// Liquid glass, drawn by `liquid_glass_widgets`: floating controls and sheets are its glass, under
/// the theme the sliders set (see [liquidGlassTheme]). Top bars, edge panels and the page behind
/// are the plain page colour: no frost, no veil, nothing tinted for glass to pick up.
class LiquidChrome extends GlassChrome {
  const LiquidChrome();

  /// Plain page colour, except on ultra, where the bar frosts over the list as it scrolls up
  /// behind it. Nothing is drawn at rest, so at the top of a page it is still the page.
  @override
  Widget? barBackground(BuildContext context) =>
      InfLook.of(context).liquidUltra ? const _LiquidBarFrost() : ColoredBox(color: Theme.of(context).colorScheme.surface);

  @override
  Widget backdrop(BuildContext context, {required Widget child}) =>
      ColoredBox(color: Theme.of(context).colorScheme.surface, child: child);

  @override
  ActionIconThemeData get actionIconTheme => ActionIconThemeData(
        backButtonIconBuilder: (context) => const _BarRoundButton(icon: Icons.arrow_back_rounded, tooltip: '返回'),
        closeButtonIconBuilder: (context) => const _BarRoundButton(icon: Icons.close_rounded, tooltip: '关闭'),
      );

  /// The buttons share one glass capsule, as iOS 26 groups a bar's trailing items.
  @override
  List<Widget> barActions(BuildContext context, List<Widget> actions) {
    if (actions.isEmpty) return const [SizedBox(width: 4)];
    return [
      Center(
        child: _glass(
          context,
          height: _barControl,
          radius: BorderRadius.circular(_barControl / 2),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: IconButtonTheme(
              data: IconButtonThemeData(
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(_barControl),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  iconSize: 21,
                ),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: actions),
            ),
          ),
        ),
      ),
      const SizedBox(width: 10),
    ];
  }

  static const _barTabsHeight = 38.0;

  @override
  Widget barTabsFrame(BuildContext context, {required Widget child}) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 3, 12, InfChrome.barTabsHeight - _barTabsHeight - 3),
        child: _glass(
          context,
          height: _barTabsHeight,
          radius: BorderRadius.circular(_barTabsHeight / 2),
          quality: GlassQuality.standard,
          child: child,
        ),
      );

  /// The tabs lie on a glass capsule, the chosen one on a tinted pill.
  @override
  Widget barTabs(
    BuildContext context, {
    required TabController controller,
    required List<Widget> labels,
    EdgeInsetsGeometry? labelPadding,
    bool framed = true,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final bar = TabBar(
      controller: controller,
      indicatorSize: TabBarIndicatorSize.tab,
      indicatorPadding: const EdgeInsets.all(3),
      indicator: ShapeDecoration(shape: const StadiumBorder(), color: scheme.primary.withValues(alpha: 0.14)),
      // A custom indicator would otherwise jump from one tab to the next; its own decoration
      // does not carry a position animation the way Material's default bar does.
      indicatorAnimation: TabIndicatorAnimation.elastic,
      dividerHeight: 0,
      splashBorderRadius: BorderRadius.circular(_barTabsHeight / 2),
      labelPadding: labelPadding,
      tabs: [for (final label in labels) Tab(height: _barTabsHeight, child: label)],
    );
    return framed ? barTabsFrame(context, child: bar) : bar;
  }

  @override
  Widget actionSheet(BuildContext context, {required Widget child}) => GlassSheet(
        quality: GlassQuality.standard,
        interactionScale: 1.0,
        stretch: 0.0,
        enableInteractionGlow: false,
        enableSaturationGlow: false,
        child: child,
      );

  @override
  Widget edgePanel(BuildContext context, {required Widget child}) =>
      ColoredBox(color: Theme.of(context).colorScheme.surface, child: child);

  @override
  Widget floatingPanel(BuildContext context, {required BorderRadius radius, required Widget child, double body = 0}) =>
      _glass(context, radius: radius, quality: GlassQuality.standard, child: child);

  /// Glass with the accent as its icon, as iOS 26 draws a compose button: the colour marks the
  /// action without flooding a disc of it over the page. The tint carries only enough of it to keep
  /// the button findable at the clear end of 通透度.
  @override
  Widget floatingButton(
    BuildContext context, {
    required String tooltip,
    required Widget icon,
    required ValueChanged<BuildContext> onPressed,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return LiquidGlassTheme(
      tint: floatingButtonTint(context),
      child: Builder(
        builder: (buttonContext) => Tooltip(
          message: tooltip,
          child: GlassQuiet.of(context)
              // A route is animating: a filled disc, sized like the button it stands in for.
              ? RawMaterialButton(
                  onPressed: () => onPressed(buttonContext),
                  shape: const CircleBorder(),
                  fillColor: floatingButtonTint(context),
                  child: Padding(
                    padding: const EdgeInsets.all(13),
                    child: IconTheme(data: IconThemeData(color: scheme.primary, size: 26), child: icon),
                  ),
                )
              : GlassButton(
                  useOwnLayer: true,
                  quality: glassQualityOf(InfLook.of(context)),
                  icon: icon,
                  iconSize: 26,
                  iconColor: scheme.primary,
                  onTap: () => onPressed(buttonContext),
                ),
        ),
      ),
    );
  }

  /// The faint wash under the compose button's glass: the accent at a fifth, enough to tell it from
  /// the page behind it, nowhere near a filled button.
  @override
  Color floatingButtonTint(BuildContext context) =>
      Theme.of(context).colorScheme.primary.withValues(alpha: 0.32 - 0.22 * InfLook.of(context).liquidClarity);

  /// What [floatingCapsule]'s content is drawn in: on the glass, so it is the accent rather than
  /// white — the colour marks the action and the capsule stays clear.
  @override
  Color floatingCapsuleInk(BuildContext context) => Theme.of(context).colorScheme.primary;

  /// 通透度 thins the colour as it thins every other glass, so the sliders show on this button too:
  /// 0.32 at the solid end, 0.10 at the clear one.
  @override
  Widget floatingCapsule(BuildContext context, {required Widget child, VoidCallback? onTap}) {
    if (GlassQuiet.of(context)) {
      return Material(
        color: floatingCapsuleInk(context).withValues(alpha: 0.12),
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: child,
        ),
      );
    }
    return GlassButton.custom(
      useOwnLayer: true,
      quality: glassQualityOf(InfLook.of(context)),
      shape: const LiquidRoundedSuperellipse(borderRadius: 20),
      enabled: onTap != null,
      onTap: onTap ?? () {},
      child: child,
    );
  }

  @override
  SnackBar snackBar(BuildContext context, Widget content) {
    final dark = Theme.of(context).colorScheme.brightness == Brightness.dark;
    // White text needs a dark body whatever lies behind it; a translucent pill avoids a live
    // backdrop copy and refraction pass for transient toasts.
    final tint = dark ? const Color(0xFF33343E) : const Color(0xFF2B2B33);
    return SnackBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      padding: EdgeInsets.zero,
      content: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: tint.withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.7),
          boxShadow: const [
            BoxShadow(color: Color(0x33000000), blurRadius: 16, offset: Offset(0, 6)),
          ],
        ),
        child: DefaultTextStyle(
          style: const TextStyle(color: Colors.white, fontSize: 14),
          child: content,
        ),
      ),
    );
  }

  @override
  AnimationStyle? get sheetMotion => const AnimationStyle(
        duration: Duration(milliseconds: 420),
        reverseDuration: Duration(milliseconds: 220),
        curve: Cubic(0.16, 1, 0.3, 1),
        reverseCurve: Curves.easeInCubic,
      );

  /// Glass, thick enough to read a list of words over whatever it covers: the `menu` style the
  /// package measures for iOS 27's own menus, on the tier this look is set to, plus the two
  /// legibility knobs the theme cannot carry (see [legibleGlassSettings]).
  ///
  /// No `backerColor`: it is painted as a separate pad under the glass and re-clipped to the
  /// panel's shape, which changes every frame of the menu's travel — that showed through as a black
  /// block while the menu opened, on this app, which is why the dim is done inside the frost instead.
  @override
  Widget statusMenuSurface(BuildContext context, Widget child, BorderRadius radius) {
    return GlassContainer(
      useOwnLayer: true,
      quality: glassQualityOf(InfLook.of(context)),
      settings: legibleGlassSettings(context, InfLook.of(context)),
      shape: LiquidRoundedSuperellipse(borderRadius: radius.topLeft.x),
      padding: EdgeInsets.zero,
      child: child,
    );
  }
}

/// Height of the glass controls in a top bar.
const _barControl = 40.0;

/// The top bar's scrolled-under veil on ultra: nothing at the top of a page, then a soft surface
/// fade down from the status bar edge as content scrolls up beneath the floating glass controls.
///
/// Intentionally a gradient veil rather than a full-width [BackdropFilter] (`GlassSurface`): the
/// bar's back button, action capsule and tab capsule already draw live liquid glass on top of this
/// area, so stacking a second full-width blur behind them doubled GPU backdrop copies, blurred
/// behind glass, and rebuilt a new `ImageFilter.blur` on every frame of the 260 ms scroll fade.
class _LiquidBarFrost extends StatefulWidget {
  const _LiquidBarFrost();

  @override
  State<_LiquidBarFrost> createState() => _LiquidBarFrostState();
}

class _LiquidBarFrostState extends State<_LiquidBarFrost> {
  ScrollNotificationObserverState? _observer;
  bool _scrolledUnder = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _observer?.removeListener(_onScroll);
    _observer = ScrollNotificationObserver.maybeOf(context);
    _observer?.addListener(_onScroll);
  }

  @override
  void dispose() {
    _observer?.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll(ScrollNotification notification) {
    // Any depth: tabbed pages keep their lists inside a horizontal TabBarView.
    if (notification is! ScrollUpdateNotification || notification.metrics.axis != Axis.vertical) return;
    final under = notification.metrics.extentBefore > 0;
    if (under != _scrolledUnder) setState(() => _scrolledUnder = under);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final surface = scheme.surface;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: _scrolledUnder ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, t, _) {
        if (t <= 0.001) return const SizedBox.expand();
        final topAlpha = (dark ? 0.90 : 0.92) * t;
        final midAlpha = (dark ? 0.72 : 0.76) * t;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                surface.withValues(alpha: topAlpha),
                surface.withValues(alpha: midAlpha),
                surface.withValues(alpha: 0),
              ],
              stops: const [0, 0.72, 1],
            ),
            border: Border(
              bottom: BorderSide(color: scheme.onSurface.withValues(alpha: 0.05 * t), width: 0.6),
            ),
          ),
          child: const SizedBox.expand(),
        );
      },
    );
  }
}

/// The back or close button of a top bar: a glass disc that pops the route. It stands in for the
/// icon of Material's button, and takes the tap itself so the glass can give under the finger.
class _BarRoundButton extends StatelessWidget {
  const _BarRoundButton({required this.icon, required this.tooltip});

  final IconData icon;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (GlassQuiet.of(context)) {
      return DecoratedBox(
        decoration: quietGlassDecoration(context, shape: BoxShape.circle),
        child: IconButton(
          onPressed: () => Navigator.maybePop(context),
          tooltip: tooltip,
          icon: Icon(icon, size: 21, color: scheme.onSurface),
          style: IconButton.styleFrom(
            shape: const CircleBorder(),
            minimumSize: const Size.square(_barControl),
          ),
        ),
      );
    }
    return GlassButton(
      useOwnLayer: true,
      quality: glassQualityOf(InfLook.of(context)),
      label: tooltip,
      width: _barControl,
      height: _barControl,
      iconSize: 21,
      iconColor: scheme.onSurface,
      icon: Icon(icon),
      onTap: () => Navigator.maybePop(context),
    );
  }
}
