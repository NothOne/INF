import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../motion.dart';

/// Imperative handle for driving an [InfElasticPress] from a carried pointer gesture.
abstract interface class InfElasticPressHandle {
  void press(Offset globalPosition);
  void drag(Offset globalPosition);
  void release();
}

/// Gives a settled popup panel a soft elastic press scale and rubber-band pull past its edges.
///
/// Purely transform-based (never wraps its child in an `OpacityLayer`), so it stays safe around
/// `LiquidChrome`'s `GlassContainer`.
class InfElasticPress extends StatefulWidget {
  const InfElasticPress({
    super.key,
    this.enabled = true,
    this.pullPastEdges = true,
    this.maxGrowth = 6.0,
    this.maxPull = 14.0,
    required this.child,
  });

  final bool enabled;
  final bool pullPastEdges;

  /// Maximum uniform expansion in logical pixels when pressed.
  final double maxGrowth;

  /// Asymptotic pull-past-edge limit in logical pixels.
  final double maxPull;

  final Widget child;

  /// Returns the handle of the nearest enclosing [InfElasticPress], if any.
  static InfElasticPressHandle? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<_InfElasticPressState>();

  /// Smooth asymptotic rubber-band curve clamped strictly inside `(-limit, limit)`.
  static double rubberBand(double delta, double limit) {
    if (delta == 0 || limit <= 0) return 0;
    final abs = delta.abs();
    return delta.sign * limit * (1 - math.exp(-abs / (limit * 2.5)));
  }

  @override
  State<InfElasticPress> createState() => _InfElasticPressState();
}

class _InfElasticPressState extends State<InfElasticPress>
    with TickerProviderStateMixin
    implements InfElasticPressHandle {
  static const double _pressStiffness = 360;
  static const double _pressRatio = 0.78;
  static const double _releaseRatio = 0.70;
  static const double _pullStiffness = 300;
  static const double _pullRatio = 0.72;

  late final AnimationController _lift = AnimationController.unbounded(vsync: this, value: 0);
  late final AnimationController _pullX = AnimationController.unbounded(vsync: this, value: 0);
  late final AnimationController _pullY = AnimationController.unbounded(vsync: this, value: 0);
  late final Listenable _motion = Listenable.merge([_lift, _pullX, _pullY]);

  SpringDescription? _cachedPressSpring;
  SpringDescription? _cachedReleaseSpring;
  SpringDescription? _cachedPullSpring;
  double _cachedSpeedFactor = -1;

  bool _pressed = false;
  int? _activePointer;

  void _ensureSprings() {
    final factor = InfMotion.speedFactor;
    if (_cachedSpeedFactor == factor && _cachedPressSpring != null) return;
    _cachedSpeedFactor = factor;
    final stiffnessScale = 1.0 / (factor * factor);
    _cachedPressSpring = SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: _pressStiffness * stiffnessScale,
      ratio: _pressRatio,
    );
    _cachedReleaseSpring = SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: _pressStiffness * stiffnessScale,
      ratio: _releaseRatio,
    );
    _cachedPullSpring = SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: _pullStiffness * stiffnessScale,
      ratio: _pullRatio,
    );
  }

  @override
  void didUpdateWidget(covariant InfElasticPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      release();
    }
  }

  @override
  void dispose() {
    _lift.dispose();
    _pullX.dispose();
    _pullY.dispose();
    super.dispose();
  }

  @override
  void press(Offset globalPosition) {
    if (!widget.enabled || !mounted) return;
    _ensureSprings();
    _pressed = true;
    _lift.animateWith(SpringSimulation(_cachedPressSpring!, _lift.value, 1, _lift.velocity));
    _updatePull(globalPosition);
  }

  @override
  void drag(Offset globalPosition) {
    if (!widget.enabled || !mounted) return;
    if (!_pressed) {
      press(globalPosition);
      return;
    }
    _updatePull(globalPosition);
  }

  @override
  void release() {
    if (!mounted) return;
    _activePointer = null;
    if (!_pressed && _lift.value == 0 && _pullX.value == 0 && _pullY.value == 0) return;
    _ensureSprings();
    _pressed = false;
    _lift.animateWith(SpringSimulation(_cachedReleaseSpring!, _lift.value, 0, _lift.velocity));
    _pullX.animateWith(SpringSimulation(_cachedPullSpring!, _pullX.value, 0, _pullX.velocity));
    _pullY.animateWith(SpringSimulation(_cachedPullSpring!, _pullY.value, 0, _pullY.velocity));
  }

  void _updatePull(Offset globalPosition) {
    if (!widget.pullPastEdges) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final size = box.size;
    final local = box.globalToLocal(globalPosition);
    final dx = local.dx < 0 ? local.dx : (local.dx > size.width ? local.dx - size.width : 0.0);
    final dy = local.dy < 0 ? local.dy : (local.dy > size.height ? local.dy - size.height : 0.0);
    _setPullAxis(_pullX, InfElasticPress.rubberBand(dx, widget.maxPull), dx == 0);
    _setPullAxis(_pullY, InfElasticPress.rubberBand(dy, widget.maxPull), dy == 0);
  }

  void _setPullAxis(AnimationController axis, double target, bool inside) {
    if (inside && axis.value.abs() > 0.5) {
      _ensureSprings();
      axis.animateWith(SpringSimulation(_cachedPullSpring!, axis.value, 0, axis.velocity));
      return;
    }
    if (axis.isAnimating) axis.stop();
    axis.value = target;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    press(event.position);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer) return;
    drag(event.position);
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointer) return;
    release();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    release();
  }

  Matrix4 _matrix() {
    final lift = _lift.value;
    final pullX = _pullX.value;
    final pullY = _pullY.value;
    if (lift == 0 && pullX == 0 && pullY == 0) return Matrix4.identity();
    final box = context.findRenderObject();
    final size = box is RenderBox && box.hasSize ? box.size : Size.zero;
    final longest = math.max(size.width, size.height);
    final growth = longest > 0 ? math.min(0.025, widget.maxGrowth / longest) : 0.0;
    final baseScale = 1.0 + lift * growth;
    final stretchX = widget.maxPull > 0 ? 1.0 + (pullX.abs() / widget.maxPull) * 0.018 : 1.0;
    final stretchY = widget.maxPull > 0 ? 1.0 + (pullY.abs() / widget.maxPull) * 0.018 : 1.0;
    final matrix = Matrix4.identity();
    matrix.setEntry(0, 0, baseScale * stretchX);
    matrix.setEntry(1, 1, baseScale * stretchY);
    matrix.setEntry(0, 3, pullX);
    matrix.setEntry(1, 3, pullY);
    return matrix;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: widget.enabled ? _onPointerDown : null,
      onPointerMove: widget.enabled ? _onPointerMove : null,
      onPointerUp: widget.enabled ? _onPointerUp : null,
      onPointerCancel: widget.enabled ? _onPointerCancel : null,
      child: AnimatedBuilder(
        animation: _motion,
        child: widget.child,
        builder: (context, child) => Transform(
          alignment: Alignment.center,
          transform: _matrix(),
          child: child,
        ),
      ),
    );
  }
}
