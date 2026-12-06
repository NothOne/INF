import 'dart:async';

import 'package:flutter/material.dart';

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

  /// Upper bound on how long a data commit will wait for a route transition to settle, so an
  /// interrupted or held interactive back gesture can never stall a load.
  static const Duration _maxWait = Duration(milliseconds: 550);

  static bool get isAnimating => _active.isNotEmpty;

  static void mark(Object token, bool moving) {
    final changed = moving ? _active.add(token) : _active.remove(token);
    if (!changed) return;
    if (_active.isEmpty) {
      final completer = _idle;
      _idle = null;
      if (completer != null && !completer.isCompleted) completer.complete();
    }
  }

  /// Returns `null` synchronously when idle; otherwise a bounded [Future] that completes as soon
  /// as all active route transitions settle.
  static Future<void>? waitUntilIdle() {
    if (_active.isEmpty) return null;
    final completer = _idle ??= Completer<void>();
    return completer.future.timeout(_maxWait, onTimeout: () {});
  }

  @visibleForTesting
  static void reset() {
    _active.clear();
    final completer = _idle;
    _idle = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }
}