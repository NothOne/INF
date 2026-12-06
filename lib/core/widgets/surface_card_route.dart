import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../chrome.dart';
import '../motion.dart';

/// How a style makes a panel that is typed in: solid in every style, because words being written
/// sit on something solid. The same hook `InfChrome.typingSheet` gives a sheet, so the route does
/// not have to know which style it is drawing.
typedef SurfaceCardSurface = Widget Function(
  BuildContext context, {
  required BorderRadius radius,
  required Widget child,
});

/// Opens [builder]'s panel above the soft keyboard or screen foot.
///
/// When [foldToAnchor] is true and [anchor] is mounted (used for the bottom comment bar pill on
/// detail and comment-floor pages), the panel expands out of that bottom box and folds cleanly back
/// into it on close, tracking its live rectangle as the keyboard opens or dismisses. Otherwise it
/// rises from and retracts straight back into the bottom edge of the available room.
Future<T?> showSurfaceCard<T>(
  BuildContext context, {
  BuildContext? anchor,
  bool foldToAnchor = false,
  required WidgetBuilder builder,
  double originRadius = 20,
  BorderRadius radius = const BorderRadius.vertical(top: Radius.circular(20)),
}) {
  final target = (anchor != null && anchor.mounted) ? anchor : context;
  return Navigator.of(target).push<T>(
    SurfaceCardRoute<T>(
      anchor: foldToAnchor ? anchor : null,
      originRadius: originRadius,
      radius: radius,
      surface: InfChrome.of(context).typingSheet,
      builder: builder,
    ),
  );
}

/// The width a typed-in panel takes in a window of [room].
///
/// A phone gets the full width. Only a window wide enough to look odd does the panel keep a margin,
/// and it stops growing well before it spans a tablet.
double panelWidthFor(Size room) {
  const maxWidth = 560.0;
  const edge = 16.0;
  const wideThreshold = 600.0;
  final usable = room.width > wideThreshold ? room.width - edge * 2 : room.width;
  return usable.clamp(240.0, maxWidth);
}

/// The route behind [showSurfaceCard].
class SurfaceCardRoute<T> extends PopupRoute<T> {
  SurfaceCardRoute({
    this.anchor,
    this.originRadius = 20,
    required this.builder,
    required this.surface,
    required this.radius,
  });

  /// The bottom comment box the panel expands from and folds back into, or null to slide from the
  /// bottom edge of the room.
  final BuildContext? anchor;

  /// Corner radius of [anchor] when folded.
  final double originRadius;

  /// What the panel is made of, per style.
  final SurfaceCardSurface surface;

  /// The panel's own corner radius at rest.
  final BorderRadius radius;

  final WidgetBuilder builder;

  @override
  Color? get barrierColor => Colors.black.withValues(alpha: 0.18);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => '关闭';

  @override
  Duration get transitionDuration => InfMotion.scale(const Duration(milliseconds: 300));

  @override
  Duration get reverseTransitionDuration => InfMotion.scale(const Duration(milliseconds: 230));

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      _SurfaceCardPage<T>(route: this, animation: animation);
}

Rect? _anchorRect(BuildContext? anchor, BuildContext stageContext) {
  if (anchor == null || !anchor.mounted) return null;
  final box = anchor.findRenderObject();
  final stage = stageContext.findRenderObject();
  if (box is! RenderBox || !box.hasSize || stage is! RenderBox || !stage.hasSize) return null;
  final topLeft = box.localToGlobal(Offset.zero, ancestor: stage);
  if (!topLeft.dx.isFinite || !topLeft.dy.isFinite) return null;
  return topLeft & box.size;
}

class _SurfaceCardPage<T> extends StatelessWidget {
  const _SurfaceCardPage({required this.route, required this.animation});

  final SurfaceCardRoute<T> route;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // Built once outside the animation builder so the panel's subtree (TextField, toolbar, emoji
    // keyboard) is never rebuilt on every frame of the slide/morph.
    final panel = route.surface(context, radius: route.radius, child: route.builder(context));
    return LayoutBuilder(
      builder: (context, constraints) {
        final room = Size(
          constraints.maxWidth,
          (constraints.maxHeight - media.viewInsets.bottom).clamp(0.0, constraints.maxHeight),
        );
        final width = panelWidthFor(room);
        return AnimatedBuilder(
          animation: animation,
          child: panel,
          builder: (context, child) {
            final reversing = animation.status == AnimationStatus.reverse;
            final eased = (reversing ? InfMotion.exit : Curves.easeOutCubic)
                .transform(animation.value.clamp(0.0, 1.0));
            final origin = _anchorRect(route.anchor, context);
            final currentRadius = origin == null
                ? route.radius
                : BorderRadius.lerp(BorderRadius.circular(route.originRadius), route.radius, eased)!;
            // Fade the inner typing controls softly during the final fold into a thin pill so text
            // does not look abruptly cropped inside the 40–46dp comment bar. Keeping Opacity mounted
            // preserves CommentSheet's State/FocusNode across the 0.28 threshold (opacity 1.0 is a
            // no-op in RenderOpacity).
            final content = Opacity(
              opacity: origin != null && eased < 0.28 ? (eased / 0.28).clamp(0.0, 1.0) : 1.0,
              child: child,
            );
            // Measured and positioned synchronously in one layout pass so switching between the
            // soft keyboard and the emoji panel never suffers a 1-frame height lag.
            return _SurfaceCardStage(
              child: _SurfaceCardWindow(
                key: const ValueKey('surface-card-window'),
                progress: eased,
                width: width,
                room: room,
                safe: media.padding,
                origin: origin,
                radius: currentRadius,
                child: content,
              ),
            );
          },
        );
      },
    );
  }
}

class _SurfaceCardStage extends SingleChildRenderObjectWidget {
  const _SurfaceCardStage({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSurfaceCardStage();
}

class _RenderSurfaceCardStage extends RenderShiftedBox {
  _RenderSurfaceCardStage() : super(null);

  @override
  void performLayout() {
    size = constraints.biggest;
    final child = this.child;
    if (child == null) return;
    child.layout(BoxConstraints.loose(size), parentUsesSize: true);
    final offset = child is _RenderSurfaceCardWindow ? child.windowTopLeft : Offset.zero;
    (child.parentData! as BoxParentData).offset = offset;
  }
}

class _SurfaceCardWindow extends SingleChildRenderObjectWidget {
  const _SurfaceCardWindow({
    super.key,
    required this.progress,
    required this.width,
    required this.room,
    required this.safe,
    required this.origin,
    required this.radius,
    required super.child,
  });

  final double progress;
  final double width;
  final Size room;
  final EdgeInsets safe;
  final Rect? origin;
  final BorderRadius radius;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSurfaceCardWindow(
        progress: progress,
        width: width,
        room: room,
        safe: safe,
        origin: origin,
        radius: radius,
      );

  @override
  void updateRenderObject(BuildContext context, _RenderSurfaceCardWindow renderObject) {
    renderObject
      ..progress = progress
      ..width = width
      ..room = room
      ..safe = safe
      ..origin = origin
      ..radius = radius;
  }
}

class _RenderSurfaceCardWindow extends RenderShiftedBox {
  _RenderSurfaceCardWindow({
    required this._progress,
    required this._width,
    required this._room,
    required this._safe,
    required this._origin,
    required this._radius,
  }) : super(null);

  double _progress;
  set progress(double value) {
    if (_progress == value) return;
    _progress = value;
    markNeedsLayout();
  }

  double _width;
  set width(double value) {
    if (_width == value) return;
    _width = value;
    markNeedsLayout();
  }

  Size _room;
  set room(Size value) {
    if (_room == value) return;
    _room = value;
    markNeedsLayout();
  }

  EdgeInsets _safe;
  set safe(EdgeInsets value) {
    if (_safe == value) return;
    _safe = value;
    markNeedsLayout();
  }

  Rect? _origin;
  set origin(Rect? value) {
    if (_origin == value) return;
    _origin = value;
    markNeedsLayout();
  }

  BorderRadius _radius;
  set radius(BorderRadius value) {
    if (_radius == value) return;
    _radius = value;
    markNeedsPaint();
  }

  Offset windowTopLeft = Offset.zero;
  final LayerHandle<ClipRRectLayer> _clipHandle = LayerHandle<ClipRRectLayer>();

  Rect _rest(double height) {
    final left = (_room.width - _width) / 2;
    final available = (_room.height - _safe.top - 8).clamp(0.0, _room.height);
    final fitted = math.min(height, available);
    return Rect.fromLTWH(left, _room.height - fitted, _width, fitted);
  }

  Rect _clampedOrigin(Rect raw, Rect target) {
    final w = math.min(raw.width, target.width);
    final h = math.min(raw.height, target.height);
    return Rect.fromCenter(center: raw.center, width: w, height: h);
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = Size.zero;
      windowTopLeft = Offset.zero;
      return;
    }
    child.layout(
      BoxConstraints(minWidth: _width, maxWidth: _width, minHeight: 0, maxHeight: double.infinity),
      parentUsesSize: true,
    );
    final target = _rest(child.size.height);
    final origin = _origin;
    if (origin != null && !origin.isEmpty) {
      final start = _clampedOrigin(origin, target);
      final current = Rect.lerp(start, target, _progress)!;
      size = Size(
        current.width.clamp(0.0, constraints.maxWidth),
        current.height.clamp(0.0, constraints.maxHeight),
      );
      windowTopLeft = current.topLeft;
      // Keep the panel's inner content horizontally centred as the window narrows into the pill.
      (child.parentData! as BoxParentData).offset = Offset((size.width - child.size.width) / 2, 0);
      return;
    }
    final visibleHeight = (target.height * _progress).clamp(0.0, constraints.maxHeight);
    size = Size(target.width.clamp(0.0, constraints.maxWidth), visibleHeight);
    windowTopLeft = Offset(target.left, _room.height - visibleHeight);
    (child.parentData! as BoxParentData).offset = Offset.zero;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty) {
      _clipHandle.layer = null;
      return;
    }
    final bounds = Offset.zero & size;
    _clipHandle.layer = context.pushClipRRect(
      needsCompositing,
      offset,
      bounds,
      _radius.toRRect(bounds),
      super.paint,
      clipBehavior: Clip.antiAlias,
      oldLayer: _clipHandle.layer,
    );
  }

  @override
  void dispose() {
    _clipHandle.layer = null;
    super.dispose();
  }
}
