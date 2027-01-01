import 'package:flutter/rendering.dart' show BoxHitTestResult, PaintingContext, RenderProxyBox;
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassBackdropGroup, GlassFrostBudget;

import '../look.dart' show InfLook;
import '../motion.dart' show RouteTransitionGate;

/// Keeps a full page cheap and visually consistent while another full page moves over it.
///
/// For classic and frosted-glass styles, the page underneath is frozen into one [SnapshotWidget]
/// raster while a full page opens or closes over it.
///
/// For [VisualStyle.liquid], [SnapshotWidget] (`offsetLayer.toImageSync`) rasterises into an
/// isolated offscreen layer whose transform and backdrop do not match live Impeller glass — causing
/// the app bottom bar and detail comment bar to look shifted/flat during transitions and visibly
/// pop back at the end. Liquid pages therefore stay live (never snapshotted):
///
/// - When [groupBackdrop] is true (every pushed single-screen page), a page-level
///   [GlassBackdropGroup] shares one Impeller backdrop copy across all non-overlapping glass
///   controls on the page (back button, action capsule, tabs, bottom bar).
/// - While a route transition is running, [GlassFrostBudget] temporarily pauses the two-pass iOS 27
///   frost blur (substituting the cheap shared regular blur) without changing [GlassQuality], so
///   `RenderLiquidGlassLayer`s and `GlassMerge` bars are never torn down or rebuilt at the start
///   and end of a transition.
/// - While a fullscreen non-opaque overlay (such as the image viewer or video player) is resting at
///   full black opacity over the screen, it marks itself via [CoveredSnapshot.setOccluded] so every
///   covered page skips painting and ticking completely without altering layout or remounting state.
class CoveredSnapshot extends StatefulWidget {
  const CoveredSnapshot({
    super.key,
    this.groupBackdrop = true,
    required this.child,
  });

  /// Marks [token] (typically the overlay's [ModalRoute]) as fully covering every page beneath it.
  ///
  /// Fullscreen media routes are pushed with `opaque: false` so drag-to-dismiss can reveal the page
  /// underneath, which otherwise forces Flutter to paint live liquid-glass shaders behind solid
  /// black on every swipe frame. Calling `setOccluded(route, true)` once settled — and `false` as
  /// soon as a drag or pop begins — eliminates that invisible GPU work without any layout jump.
  static void setOccluded(Object token, bool occluded) => _occluded.mark(token, occluded);

  /// Whether this page owns a page-level [GlassBackdropGroup]. Set false on [RootShell], which
  /// manages its own group so offstage tabs are excluded.
  final bool groupBackdrop;

  final Widget child;

  @override
  State<CoveredSnapshot> createState() => _CoveredSnapshotState();
}

/// The wrapped pages whose route is opening, closing, or being dragged by a back gesture.
class _Moving extends ChangeNotifier {
  final Set<Route<dynamic>> routes = {};

  void mark(Route<dynamic> route, bool moving) {
    if (moving ? routes.add(route) : routes.remove(route)) {
      RouteTransitionGate.mark(route, moving);
      notifyListeners();
    }
  }
}

/// Fullscreen non-opaque routes currently resting at 100% solid coverage over the pages beneath.
class _Occluded extends ChangeNotifier {
  final Set<Object> tokens = {};

  void mark(Object token, bool occluded) {
    if (occluded ? tokens.add(token) : tokens.remove(token)) {
      notifyListeners();
    }
  }
}

final _moving = _Moving();
final _occluded = _Occluded();

class _CoveredSnapshotState extends State<CoveredSnapshot> {
  final _controller = SnapshotController(allowSnapshotting: false);
  final _backdropKey = BackdropKey();
  ModalRoute<dynamic>? _route;
  Animation<double>? _animation;
  bool _liquid = false;
  bool _isMoving = false;
  bool _covered = false;
  bool _hidden = false;
  bool _snapshotting = false;

  @override
  void initState() {
    super.initState();
    _moving.addListener(_sync);
    _occluded.addListener(_syncOccluded);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final liquid = InfLook.of(context).liquid;
    final route = ModalRoute.of(context);
    if (route == _route) {
      if (liquid != _liquid) {
        _liquid = liquid;
        _sync(allowSetState: false);
      }
      _updateAnimation(allowSetState: false);
      _syncOccluded(allowSetState: false);
      return;
    }
    _liquid = liquid;
    _forget();
    _route = route;
    _isMoving = false;
    _animation = route?.animation
      ?..addStatusListener(_onStatus)
      ..addListener(_onValue);
    _updateAnimation(allowSetState: false);
    _sync(allowSetState: false);
    _syncOccluded(allowSetState: false);
  }

  void _onStatus(AnimationStatus _) => _updateAnimation(allowSetState: true);

  void _onValue() => _updateAnimation(allowSetState: true);

  void _updateAnimation({required bool allowSetState}) {
    final animation = _animation;
    if (animation == null) {
      _isMoving = false;
      return;
    }
    final offstage = _route?.offstage ?? false;
    // Partial progress (0 < value < 1) covers interactive back gestures whose status stays
    // `completed` until the finger lets go.
    final moving = !offstage &&
        (animation.status.isAnimating || (animation.value > 0.0 && animation.value < 1.0));
    if (moving != _isMoving) {
      _isMoving = moving;
      final route = _route;
      if (route != null) _moving.mark(route, moving);
      _sync(allowSetState: allowSetState);
      if (allowSetState && _liquid && mounted) setState(() {});
    }
  }

  void _sync({bool allowSetState = true}) {
    final covered = _moving.routes.isNotEmpty && !_moving.routes.contains(_route);
    final shouldSnapshot = !_liquid && covered;
    if (shouldSnapshot != _snapshotting) {
      _snapshotting = shouldSnapshot;
      if (shouldSnapshot) _controller.clear();
      _controller.allowSnapshotting = shouldSnapshot;
    }
    if (covered != _covered) {
      _covered = covered;
      if (allowSetState && _liquid && mounted) setState(() {});
    }
  }

  void _syncOccluded({bool allowSetState = true}) {
    final hidden = _occluded.tokens.isNotEmpty && !_occluded.tokens.contains(_route);
    if (hidden != _hidden) {
      _hidden = hidden;
      if (allowSetState && mounted) setState(() {});
    }
  }

  void _forget() {
    _animation?.removeStatusListener(_onStatus);
    _animation?.removeListener(_onValue);
    final route = _route;
    if (route != null) _moving.mark(route, false);
  }

  @override
  void dispose() {
    _moving.removeListener(_sync);
    _occluded.removeListener(_syncOccluded);
    _forget();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parentFrost = GlassFrostBudget.frostEnabledOf(context);
    final frostEnabled = parentFrost && !(_liquid && (_covered || _isMoving));
      final parentTicker = TickerMode.valuesOf(context).enabled;
    final grouped = GlassFrostBudget(
      frostEnabled: frostEnabled,
      child: GlassBackdropGroup(
        enabled: _liquid && widget.groupBackdrop,
        child: widget.child,
      ),
    );
    // Fixed widget tree shape across every transition, occlusion and style change so the page's
    // State is never disposed or remounted, and no RenderOpacity sits above GlassBackdropGroup.
    // A Flutter BackdropGroup lets frosted FadeSafeBackdrop panes on the page share one Impeller
    // backdrop copy; LiquidGlassLayer manages its own BackdropGroup via GlassBackdropGroup.
    return _PaintGate(
      paintChild: !_hidden,
      child: TickerMode(
        enabled: parentTicker && !_hidden,
        child: SnapshotWidget(
          controller: _controller,
          mode: SnapshotMode.permissive,
          child: widget.groupBackdrop
              ? BackdropGroup(backdropKey: _backdropKey, child: grouped)
              : grouped,
        ),
      ),
    );
  }
}

/// Skips painting and hit-testing [child] when [paintChild] is false while keeping layout and
/// render-object state intact — and without introducing a [RenderOpacity] that would break
/// [GlassBackdropGroup] sharing.
class _PaintGate extends SingleChildRenderObjectWidget {
  const _PaintGate({required this.paintChild, required super.child});

  final bool paintChild;

  @override
  _RenderPaintGate createRenderObject(BuildContext context) => _RenderPaintGate(paintChild);

  @override
  void updateRenderObject(BuildContext context, _RenderPaintGate renderObject) {
    renderObject.paintChild = paintChild;
  }
}

class _RenderPaintGate extends RenderProxyBox {
  _RenderPaintGate(this._paintChild);

  bool _paintChild;
  set paintChild(bool value) {
    if (_paintChild == value) return;
    _paintChild = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_paintChild) return;
    super.paint(context, offset);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!_paintChild) return false;
    return super.hitTest(result, position: position);
  }
}
