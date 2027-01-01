import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'look.dart';
import 'prefs.dart' show MotionSpeed;

/// One file for every duration and curve, like the Compose app's InfMotion — but this time the
/// transitions are built around Flutter's own scheduling instead of fighting predictive back.
class InfMotion {
  /// Global multiplier synced from [Prefs.motionSpeed] at startup and on change. Defaults to
  /// [MotionSpeed.normal] so fresh installs and uninitialised tests use the standard rhythm.
  static double speedFactor = MotionSpeed.normal.factor;

  static Duration scale(Duration base) {
    if (speedFactor == 1.0 || base == Duration.zero) return base;
    return Duration(milliseconds: (base.inMilliseconds * speedFactor).round().clamp(1, 10000));
  }

  static AnimationStyle? scaleStyle(AnimationStyle? style) {
    if (style == null || speedFactor == 1.0) return style;
    return AnimationStyle(
      duration: style.duration == null ? null : scale(style.duration!),
      reverseDuration: style.reverseDuration == null ? null : scale(style.reverseDuration!),
      curve: style.curve,
      reverseCurve: style.reverseCurve,
    );
  }

  static Duration get tap => scale(const Duration(milliseconds: 110));
  static Duration get feedback => scale(const Duration(milliseconds: 160));
  static Duration get content => scale(const Duration(milliseconds: 190));
  static Duration get push => scale(const Duration(milliseconds: 270));
  static Duration get pop => scale(const Duration(milliseconds: 230));
  static Duration get overlay => scale(const Duration(milliseconds: 190));
  static Duration get tabOut => scale(const Duration(milliseconds: 110));
  static Duration get tabIn => scale(const Duration(milliseconds: 230));
  static Duration get tabDelay => scale(const Duration(milliseconds: 55));
  static Duration get sheet => scale(const Duration(milliseconds: 250));
  static Duration get hero => scale(const Duration(milliseconds: 300));
  static const breath = Duration(milliseconds: 1250);

  /// The shell's bars sliding out of the way and back, bottom and top together.
  static Duration get bar => scale(const Duration(milliseconds: 240));
  static Duration get barFade => scale(const Duration(milliseconds: 180));
  static const barCurve = Curves.easeOutCubic;

  static const enter = Cubic(0.2, 0.0, 0.0, 1.0);
  static const exit = Cubic(0.3, 0.0, 1.0, 1.0);
  static const emphasized = Curves.easeOutCubic;
  static const spring = SpringDescription(mass: 1, stiffness: 260, damping: 28);

  /// Spring-driven popup menu motion (iOS 26/27-inspired).
  static final popupOpenSpring = SpringDescription.withDampingRatio(mass: 1, stiffness: 400, ratio: 0.754);
  static final popupCornerSpring = SpringDescription.withDampingRatio(mass: 1, stiffness: 324, ratio: 0.75);
  static Duration get popupOpen => scale(const Duration(milliseconds: 450));
  static Duration get popupDismiss => scale(const Duration(milliseconds: 300));

  /// Smooth unimodal bell curve that starts at 0, peaks at 1 when [time] == [peak], and decays
  /// back toward 0 with steepness controlled by [sharpness].
  static double riseAndFall(double time, double peak, double sharpness) {
    if (time <= 0) return 0;
    final x = time / peak;
    return math.pow(x, sharpness).toDouble() * math.exp(sharpness * (1 - x));
  }

  static const incomingTravel = 0.16;
}

/// A sheet that behaves like a panel of the page behind it: the page is not pushed anywhere.
Future<T?> showInfSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool dismissible = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: dismissible,
    backgroundColor: Colors.transparent,
    sheetAnimationStyle: InfMotion.scaleStyle(InfChrome.of(context).sheetMotion) ??
        AnimationStyle(
          duration: InfMotion.sheet,
          reverseDuration: InfMotion.scale(const Duration(milliseconds: 190)),
          curve: InfMotion.enter,
          reverseCurve: InfMotion.exit,
        ),
    builder: (context) => builder(context),
  );
}

/// A sheet of actions or a picker, with a drag handle. Under glass it is frosted over the page
/// unless [frosted] is false, which keeps it solid in every style.
Future<T?> showActionSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool useSafeArea = false,
  Color? backgroundColor,
  bool frosted = true,
}) {
  final style = InfChrome.of(context);
  final chrome = frosted ? style : const ClassicChrome();
  final own = chrome.drawsActionSheet;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    showDragHandle: !own,
    backgroundColor: own ? Colors.transparent : backgroundColor,
    elevation: own ? 0 : null,
    sheetAnimationStyle: frosted
        ? InfMotion.scaleStyle(style.sheetMotion)
        : AnimationStyle(
            duration: InfMotion.sheet,
            reverseDuration: InfMotion.scale(const Duration(milliseconds: 190)),
            curve: InfMotion.enter,
            reverseCurve: InfMotion.exit,
          ),
    builder: (context) => chrome.actionSheet(context, child: builder(context)),
  );
}

/// The app's scrolling: Material's, with a fling that carries a little further on the platforms
/// that clamp (Android, HarmonyOS). iOS keeps its own bouncing physics.
class InfScrollBehavior extends MaterialScrollBehavior {
  const InfScrollBehavior();

  /// On desktop the default excludes the mouse, which leaves horizontal pages (the feed's
  /// three tabs, the image viewer) undraggable; a mouse drag should scroll them like a finger.
  @override
  Set<PointerDeviceKind> get dragDevices => {...super.dragDevices, PointerDeviceKind.mouse};

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    final physics = super.getScrollPhysics(context);
    return physics is ClampingScrollPhysics
        ? const InfFlingPhysics(parent: RangeMaintainingScrollPhysics())
        : physics;
  }
}

/// [ClampingScrollPhysics] with less friction on the fling. Android's 0.015 stops a feed fling
/// sooner than reading a long list wants; 0.0125 runs about 14% further, and as much longer.
class InfFlingPhysics extends ClampingScrollPhysics {
  const InfFlingPhysics({super.parent});

  static const double friction = 0.0125;

  @override
  InfFlingPhysics applyTo(ScrollPhysics? ancestor) => InfFlingPhysics(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    final simulation = super.createBallisticSimulation(position, velocity);
    if (simulation is! ClampingScrollSimulation) return simulation;
    return ClampingScrollSimulation(
      position: simulation.position,
      velocity: simulation.velocity,
      friction: friction,
      tolerance: simulation.tolerance,
    );
  }
}

/// Runs [action] once the route is on screen; used by the shared-element pages.
void afterFrame(VoidCallback action) {
  WidgetsBinding.instance.addPostFrameCallback((_) => action());
}

/// Coordinates arriving first-load network commits with active full-page route transitions.
///
/// Requests still start immediately in `initState` (zero added network latency), but if a fast
/// response lands while the route's push/pop animation is still running, committing a heavy list
/// or profile header mid-flight causes layout jank and forces every glass surface on screen to
/// resample at once. Callers await [waitUntilIdle] right before `setState` / `notifyListeners`;
/// when no transition is running it returns `null` synchronously (zero microtask overhead).
abstract final class RouteTransitionGate {
  static final Set<Object> _active = {};
  static Completer<void>? _idle;

  /// The last transition has settled and the frame it settled in has not finished yet.
  static bool _settling = false;

  /// Upper bound on how long a data commit will wait for a route transition to settle, so an
  /// interrupted or held interactive back gesture can never stall a load.
  static const Duration _maxWait = Duration(milliseconds: 550);

  static bool get isAnimating => _active.isNotEmpty;

  static void mark(Object token, bool moving) {
    final changed = moving ? _active.add(token) : _active.remove(token);
    if (!changed || _active.isNotEmpty || _settling) return;
    // The frame a transition settles in is the one CoveredSnapshot gives the glass its frost back
    // in; what waited for the transition is built on the frame after it rather than on top of it.
    _settling = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _settling = false;
        if (_active.isNotEmpty) return;
        final completer = _idle;
        _idle = null;
        if (completer != null && !completer.isCompleted) completer.complete();
      })
      ..ensureVisualUpdate();
  }

  /// Returns `null` synchronously when idle; otherwise a bounded [Future] that completes once all
  /// active route transitions have settled and the frame they settled in is over.
  static Future<void>? waitUntilIdle() {
    if (_active.isEmpty && !_settling) return null;
    final completer = _idle ??= Completer<void>();
    return completer.future.timeout(_maxWait, onTimeout: () {});
  }

  @visibleForTesting
  static void reset() {
    _active.clear();
    _settling = false;
    final completer = _idle;
    _idle = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }
}
