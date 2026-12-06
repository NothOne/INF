import 'dart:math' as math;
import 'dart:ui' show ImageFilter, TileMode, lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';

import 'liquid_glass.dart' show GlassQuiet;
import 'motion.dart' show InfMotion;
import 'touches.dart';


/// Where the next page grows from, captured from the tapped widget just before navigating.
class ContainerOrigin {
  const ContainerOrigin({
    required this.rect,
    this.radius = 0,
    this.color,
    this.alignTop,
  });

  /// In global (screen) coordinates.
  final Rect rect;
  final double radius;

  /// What the origin is filled with, faded out as the page arrives (a button's colour, say).
  final Color? color;

  /// Where the origin's own content sits on the new page, from the top of the screen. When set,
  /// the page is shifted so that content stays exactly where it was and the page grows around
  /// it; when null, the page fades in inside the growing shape.
  final double? alignTop;

  /// What a page opened without a captured origin grows out of: a small disc where the finger
  /// last went down, or the middle of the screen.
  static ContainerOrigin atTouch(Size screen) {
    const side = 56.0;
    final at = Touches.lastDown ?? screen.center(Offset.zero);
    return ContainerOrigin(rect: Rect.fromCenter(center: at, width: side, height: side), radius: side / 2);
  }

  static ContainerOrigin? _pending;
  static DateTime _capturedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Records [context]'s box as the origin of the next [pushInf].
  static void capture(BuildContext context, {double radius = 0, Color? color, double? alignTop}) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    _pending = ContainerOrigin(
      rect: box.localToGlobal(Offset.zero) & box.size,
      radius: radius,
      color: color,
      alignTop: alignTop,
    );
    _capturedAt = DateTime.now();
  }

  /// The origin captured by the tap that is navigating now, if any. A capture whose navigation
  /// never happened must not hijack a later, unrelated one.
  static ContainerOrigin? take() {
    final origin = _pending;
    _pending = null;
    if (origin == null || DateTime.now().difference(_capturedAt) > const Duration(milliseconds: 500)) {
      return null;
    }
    return origin;
  }
}

/// A page that grows out of the widget that opened it (Material's container transform), and
/// shrinks back into it — following the finger during the system back gesture.
class ContainerTransformRoute<T> extends PageRoute<T> {
  ContainerTransformRoute({required this.origin, required this.builder, super.settings});

  final ContainerOrigin origin;
  final WidgetBuilder builder;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => InfMotion.scale(const Duration(milliseconds: 450));

  @override
  Duration get reverseTransitionDuration => InfMotion.scale(const Duration(milliseconds: 400));

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      builder(context);

  // The back gesture is tracked here rather than as the navigator's user gesture. The routes
  // below read that navigator-wide flag too, and the stock page transition swaps its whole widget
  // tree on it, so the page underneath — which this transition never moves — was re-laid out
  // from scratch as the finger went down, and again once the pop finished.
  bool _gesture = false;

  @override
  bool get popGestureInProgress => _gesture;

  @override
  void handleStartBackGesture({double progress = 0.0}) {
    assert(isCurrent);
    controller?.value = progress;
    _gesture = true;
  }

  @override
  void handleUpdateBackGestureProgress({required double progress}) {
    if (!isCurrent) return;
    controller?.value = progress;
  }

  @override
  void handleCancelBackGesture() => _endGesture(pop: false);

  @override
  void handleCommitBackGesture() => _endGesture(pop: true);

  void _endGesture({required bool pop}) {
    final controller = this.controller!;
    if (isCurrent) {
      if (!pop) {
        if (!controller.isCompleted) controller.forward();
      } else {
        navigator?.pop();
        if (controller.isAnimating) controller.reverse(from: controller.upperBound);
      }
    }
    if (!controller.isAnimating) {
      _gesture = false;
      return;
    }
    // Still in progress until the page settles: the transition scales the rest of the shrink
    // from where the finger let go.
    late final AnimationStatusListener settle;
    settle = (status) {
      _gesture = false;
      controller.removeStatusListener(settle);
    };
    controller.addStatusListener(settle);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _BackGestureDriver(
      route: this,
      child: _ContainerTransition(route: this, animation: animation, child: child),
    );
  }
}

/// Hands the system back gesture's progress to the route, which drives its own animation with
/// it; the page then shrinks toward its origin under the finger and pops on release.
class _BackGestureDriver extends StatefulWidget {
  const _BackGestureDriver({required this.route, required this.child});

  final ContainerTransformRoute<dynamic> route;
  final Widget child;

  @override
  State<_BackGestureDriver> createState() => _BackGestureDriverState();
}

class _BackGestureDriverState extends State<_BackGestureDriver>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  /// Only the part of the gesture that pulls the page back; the edge swipe itself travels the
  /// whole screen width.
  static const double _reach = 0.55;

  /// Keeps a frame scheduled at every vsync while the finger is down. Progress arrives over a
  /// platform channel just after a vsync, and a frame requested from there is only drawn a vsync
  /// later, so on its own the page followed the finger at half the display rate.
  late final Ticker _pacer = createTicker((_) {});

  double _progress(PredictiveBackEvent event) => 1 - (event.progress / _reach).clamp(0.0, 1.0) * 0.6;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pacer.dispose();
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    final route = widget.route;
    if (backEvent.isButtonEvent || !route.isCurrent || !route.popGestureEnabled) return false;
    route.handleStartBackGesture(progress: _progress(backEvent));
    if (!_pacer.isActive) _pacer.start();
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    widget.route.handleUpdateBackGestureProgress(progress: _progress(backEvent));
  }

  @override
  void handleCancelBackGesture() {
    _pacer.stop();
    widget.route.handleCancelBackGesture();
  }

  @override
  void handleCommitBackGesture() {
    _pacer.stop();
    widget.route.handleCommitBackGesture();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The part of the aligned transition the page spends crossfading with the card underneath; what
/// is left of the travel it spends sliding from over the card to its own place.
const double _alignFadeSpan = 0.3;

/// How much the page is blurred at mid-flight, in sigma. Kept at 5.5 (down from 8) to trim
/// full-screen GPU Gaussian fill cost on high-DPI 120 Hz screens while still hiding the handoff.
const double _alignBlur = 5.5;

/// Shared no-op filter reused when `ImageFiltered` is disabled so settled or invisible frames do
/// not allocate a fresh `ImageFilter.blur(0, 0)` every tick.
final ImageFilter _identityBlur = ImageFilter.blur(sigmaX: 0, sigmaY: 0, tileMode: TileMode.decal);

/// Opacity, blur and offset of the aligned page at curved progress [t]. The route has no barrier,
/// so a part-transparent page shows the very card the post was tapped on, and fading one out of
/// the other hands the place over without a jump. Sharp, the page's copy of the post is not the
/// card — the feed cuts a long post at six lines and a 全文 link — and that difference stayed on
/// screen as the blur reached zero while the page was still opaque.
///
/// [travel] is how far the copy has moved from over the card to where the page puts it, and stays
/// zero for the whole fade: crossed while apart, the two would both be seen at once.
///
/// The fade starts at the card end of [t] rather than after a slice of clock time, because the
/// curve lingers there in both directions.
@visibleForTesting
({double opacity, double blur, double travel}) containerAlignProfile(double t) {
  final fade = (t / _alignFadeSpan).clamp(0.0, 1.0);
  // Rises as a quarter sine, so the blur is already several sigma while the page is only just
  // showing; peaks a third of the way in, where the crossfade is past and the copy starts to move.
  final focus = math.sin(math.pi * t / 2);
  return (
    // Smoothstep: eased at both ends, and exactly 0 and 1 at them.
    opacity: fade * fade * (3 - 2 * fade),
    // Zero exactly where the page is invisible or settled, and nowhere else.
    blur: 4 * _alignBlur * focus * (1 - focus),
    travel: ((t - _alignFadeSpan) / (1 - _alignFadeSpan)).clamp(0.0, 1.0),
  );
}

class _ContainerTransition extends StatefulWidget {
  const _ContainerTransition({required this.route, required this.animation, required this.child});

  final ContainerTransformRoute<dynamic> route;
  final Animation<double> animation;
  final Widget child;

  @override
  State<_ContainerTransition> createState() => _ContainerTransitionState();
}

class _ContainerTransitionState extends State<_ContainerTransition> {
  /// Where the finger left the page; a committed back gesture restarts the route's animation
  /// from fully open, so the shrink is scaled down from this instead of jumping back first.
  double _released = 1;

  /// The page has settled since it last opened, so it leaves as an unaligned page does, shrinking
  /// into the card as it fades. Aligned, it stayed opaque while the shape cut it down at the
  /// curve's fastest and only then crossfaded, so leaving a post looked unlike leaving the post
  /// it reposts. Back out of a page still opening, it keeps the alignment it is already in.
  bool _settledOnce = false;

  /// Starts slowly, so the origin is seen to grow before the page rushes in; a decelerating
  /// curve would make it pop.
  static const _curve = Curves.easeInOutCubicEmphasized;

  /// The way back. The opening's curve flipped does nearly all its travel in a burst at the very
  /// start, so the page had shrunk into the card within the first ~100ms and the rest of the
  /// return showed only a fading blur.
  static const _exitCurve = Curves.easeInOutCubic;

  double _progress() {
    final animation = widget.animation;
    final value = animation.value;
    final reversing = animation.status == AnimationStatus.reverse;
    if (widget.route.popGestureInProgress) {
      if (!reversing) {
        // The finger, not a curve, decides where the page is.
        _released = value;
        return value;
      }
      return _released * _exitCurve.transform(value);
    }
    _released = 1;
    return reversing ? _exitCurve.transform(value) : _curve.transform(value);
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    final animation = widget.animation;
    final origin = route.origin;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    // One widget shape at every stage, including at rest: a change of shape would rebuild the
    // page from scratch.
    return AnimatedBuilder(
      animation: animation,
      // The page itself is not rebuilt as the transition runs: only the wrapper changes. A page
      // rebuilt every frame would undo everything the rest of this route does to keep it still.
      child: RepaintBoundary(child: widget.child),
      builder: (context, page) {
        final settled = animation.isCompleted;
        if (settled) {
          _settledOnce = true;
        } else if (animation.status == AnimationStatus.forward && !route.popGestureInProgress) {
          _settledOnce = false;
        }
        final t = settled ? 1.0 : _progress();
        final rect = Rect.lerp(origin.rect, screen, t)!;
        final radius = lerpDouble(origin.radius, route.popGestureInProgress ? 22 : 0, t)!;
        final aligned = origin.alignTop != null && !_settledOnce;
        final profile = containerAlignProfile(t);
        // Aligned, the copy holds over the card for the whole crossfade and only then moves off
        // it; otherwise the page arrives later and slower.
        final dy = aligned ? lerpDouble(origin.rect.top - origin.alignTop!, 0, profile.travel)! : 0.0;
        // Pages centre their reading column on the screen, while the origin sits in a narrower
        // area beside the side rail; without this the copy lands off to one side of it.
        final dx = aligned ? lerpDouble(origin.rect.center.dx - screen.center.dx, 0, profile.travel)! : 0.0;
        final pageOpacity = settled
            ? 1.0
            : aligned
                ? profile.opacity
                : Curves.easeOut.transform(((t - 0.18) / 0.5).clamp(0.0, 1.0));
        // Unaligned, the page comes into focus as it fades in (capped at 6 sigma to keep
        // high-DPI blur fill cost light, and skipped completely while the page is invisible).
        final blur = settled ? 0.0 : (aligned ? profile.blur : 6.0 * (1 - pageOpacity));
        final blurActive = blur > 0.25 && pageOpacity > 0.01;
        final fill = origin.color;
        final fillOpacity = fill == null ? 0.0 : 1 - Curves.easeIn.transform((t / 0.45).clamp(0.0, 1.0));
        final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius));
        return Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(color: Colors.black.withValues(alpha: (dark ? 0.32 : 0.14) * t)),
              ),
            ),
            Positioned.fill(
              child: CustomPaint(
                painter: _ShadowPainter(
                  shape,
                  // Fade the shadow out with the page so it never lingers over the page beneath
                  // once the returning copy has dissolved, and skip blur work at the tail.
                  alpha: (dark ? 0.45 : 0.16) *
                      (1 - (t - 0.85).clamp(0.0, 0.15) / 0.15) *
                      pageOpacity,
                ),
              ),
            ),
            Positioned.fill(
              child: ClipRRect(
                clipper: _ShapeClipper(shape),
                clipBehavior: settled ? Clip.none : Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fromRect(
                      rect: rect,
                      child: ColoredBox(color: (fill ?? Colors.transparent).withValues(alpha: fillOpacity)),
                    ),
                    Opacity(
                      opacity: pageOpacity,
                      child: ImageFiltered(
                        enabled: blurActive,
                        imageFilter: blurActive
                            ? ImageFilter.blur(
                                sigmaX: blur,
                                sigmaY: blur,
                                tileMode: TileMode.decal,
                              )
                            : _identityBlur,
                        child: Transform.translate(
                          offset: Offset(dx, dy),
                          // Quiet only while the page is actually inside a translucent or blurred
                          // pass: on return (and during an interactive back-gesture drag), the page
                          // stays fully opaque and sharp for the first third of the shrink, so
                          // bottom liquid-glass bars stay live instead of flashing flat on frame 0.
                          child: GlassQuiet(
                            quiet: !settled && (pageOpacity < 0.999 || blurActive),
                            child: page!,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ShapeClipper extends CustomClipper<RRect> {
  _ShapeClipper(this.shape);

  final RRect shape;

  @override
  RRect getClip(Size size) => shape;

  @override
  bool shouldReclip(_ShapeClipper oldClipper) => oldClipper.shape != shape;
}

class _ShadowPainter extends CustomPainter {
  _ShadowPainter(this.shape, {required this.alpha});

  final RRect shape;
  final double alpha;

  @override
  void paint(Canvas canvas, Size size) {
    if (alpha <= 0) return;
    canvas.drawRRect(
      shape.shift(const Offset(0, 6)),
      Paint()
        ..color = Colors.black.withValues(alpha: alpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );
  }

  @override
  bool shouldRepaint(_ShadowPainter oldDelegate) => oldDelegate.shape != shape || oldDelegate.alpha != alpha;
}
