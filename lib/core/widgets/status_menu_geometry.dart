import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../motion.dart';

/// Where a post's menu sits and how it travels, shared by all three styles so the gesture is the
/// same whichever material the menu is made of.
///
/// The menu is not anchored beside the card: it opens **at the middle of the screen**, from the
/// rectangle that was held, and goes back into it on the way out. A card sits anywhere in a long
/// list, so a menu pinned to it would hang off an edge or need to pick a side; the middle is the
/// same place every time, and the growth from the card is what shows where it came from.
@immutable
class StatusMenuGeometry {
  const StatusMenuGeometry._({
    required this.origin,
    required this.target,
  });

  /// A menu that opens at the middle of the screen, growing out of [origin].
  ///
  /// For a card held in a list: the card sits anywhere, so a menu pinned to it would hang off an
  /// edge or have to pick a side, while the middle is the same place every time and the growth
  /// from the card is what shows where it came from.
  factory StatusMenuGeometry.centred({
    required Rect origin,
    required Size screen,
    required EdgeInsets safe,
    required Size menu,
  }) {
    final width = math.min(menu.width, screen.width - 32);
    final height = math.min(menu.height, screen.height - safe.top - safe.bottom - 24);
    final left = (screen.width - width) / 2;
    final top = math.max(
      safe.top + 12,
      (screen.height - height) / 2,
    );
    return StatusMenuGeometry._(
      origin: origin,
      target: Rect.fromLTWH(left, top, width, height),
    );
  }

  /// A menu horizontally centred like [centred], but vertically centred on [origin]'s finger point,
  /// clamped inside the safe area so it stays on screen near the top or bottom edge.
  factory StatusMenuGeometry.atPointer({
    required Rect origin,
    required Size screen,
    required EdgeInsets safe,
    required Size menu,
  }) {
    final width = math.min(menu.width, screen.width - 32);
    final height = math.min(menu.height, screen.height - safe.top - safe.bottom - 24);
    final left = (screen.width - width) / 2;
    final minTop = safe.top + 12;
    final maxTop = math.max(minTop, screen.height - safe.bottom - 12 - height);
    final top = (origin.center.dy - height / 2).clamp(minTop, maxTop);
    return StatusMenuGeometry._(
      origin: origin,
      target: Rect.fromLTWH(left, top, width, height),
    );
  }

  /// A menu that opens beside [origin], against the screen edge that origin sits on.
  ///
  /// For a bar's `⋯`: the button is already where the finger is, and a menu in the middle of the
  /// screen would be a second place to look. It hangs under the button, its far edge lined up with
  /// the button's, and flips above or to the other side when there is no room.
  factory StatusMenuGeometry.anchored({
    required Rect origin,
    required Size screen,
    required EdgeInsets safe,
    required Size menu,
    double gap = 6,
  }) {
    final width = math.min(menu.width, screen.width - 32);
    final height = math.min(menu.height, screen.height - safe.top - safe.bottom - 24);

    // Right-aligned to a button near the right edge, left-aligned near the left one.
    final wantsEnd = origin.center.dx > screen.width / 2;
    var left = wantsEnd ? origin.right - width : origin.left;
    left = left.clamp(8.0, screen.width - width - 8);

    // Below the button, unless that runs off the bottom; then above it.
    final below = origin.bottom + gap;
    final fitsBelow = below + height <= screen.height - safe.bottom - 8;
    var top = fitsBelow ? below : origin.top - gap - height;
    top = top.clamp(safe.top + 8, screen.height - height - safe.bottom - 8);

    return StatusMenuGeometry._(
      origin: origin,
      target: Rect.fromLTWH(left, top, width, height),
    );
  }

  static const _openSeconds = 0.45;
  static const _cornersDelay = 0.07;
  static const _cornerDuration = _openSeconds - _cornersDelay;

  static final _openSim = SpringSimulation(InfMotion.popupOpenSpring, 0, 1, 0);
  static final _openResidual = 1 - _openSim.x(_openSeconds);

  static final _cornerSim = SpringSimulation(InfMotion.popupCornerSpring, 1, 0, 0);
  static final _cornerResidual = _cornerSim.x(_cornerDuration);

  /// The held widget, in global coordinates: the menu grows out of and returns into this.
  final Rect origin;

  /// Where the menu rests.
  final Rect target;

  /// The largest rectangle at [origin] that is no bigger than [target], centred on origin's centre.
  Rect get _start => Rect.fromCenter(
        center: origin.center,
        width: math.min(origin.width, target.width),
        height: math.min(origin.height, target.height),
      );

  static double _openProgress(double t) {
    final clamped = t.clamp(0.0, 1.0);
    if (clamped == 0) return 0;
    if (clamped == 1) return 1;
    return _openSim.x(clamped * _openSeconds) + _openResidual * clamped;
  }

  /// The menu's rectangle at [t], 0 at the held widget and 1 at rest.
  ///
  /// Opening uses a spring with residual correction so `t == 0` matches [_start] and `t == 1`
  /// lands strictly on [target], plus a brief vertical dip toward the resting card. Closing uses a
  /// monotonic curve so the panel tucks cleanly back into its origin without bouncing outward.
  Rect rectAt(double t, {bool closing = false}) {
    final clamped = t.clamp(0.0, 1.0);
    if (clamped == 0) return _start;
    if (clamped == 1) return target;
    if (closing) {
      return Rect.lerp(_start, target, Curves.easeInOutCubic.transform(clamped))!;
    }
    final progress = _openProgress(clamped);
    final lerped = Rect.lerp(_start, target, progress)!;
    var rect = Rect.fromCenter(
      center: lerped.center,
      width: math.max(0.0, lerped.width),
      height: math.max(0.0, lerped.height),
    );

    final toCard = target.center.dy - _start.center.dy;
    final distance = toCard.abs();
    if (distance > 1) {
      final dipFade = 1 - Curves.easeIn.transform(((clamped - 0.8) / 0.2).clamp(0.0, 1.0));
      final dip = toCard.sign *
          (math.min(1.0, distance / 30.0) * 12.0 + 0.06 * distance) *
          InfMotion.riseAndFall(clamped * _openSeconds, 0.098, 3.3) *
          dipFade;
      rect = rect.shift(Offset(0, dip));
    }
    return rect;
  }

  /// The panel's corner radius at [t], starting at [from] and ending strictly at [to].
  ///
  /// While opening, the corner briefly lingers near a rounder capsule radius during the first
  /// `_cornersDelay` seconds before springing down to [to].
  double radiusAt(double t, {required double from, required double to, bool closing = false}) {
    final clamped = t.clamp(0.0, 1.0);
    if (closing) {
      return lerpDouble(from, to, Curves.easeInOutCubic.transform(clamped))!;
    }
    if (clamped == 0) return from;
    if (clamped == 1) return to;

    final elapsed = clamped * _openSeconds;
    final currentRect = rectAt(clamped);
    final maxRadius = math.max(0.0, currentRect.shortestSide / 2);
    final capsuleBoost = math.min(12.0, target.width * 0.06);
    final peakRadius = math.min(maxRadius, math.max(from, to + capsuleBoost));
    if (elapsed <= _cornersDelay) {
      final phase = Curves.easeOut.transform((elapsed / _cornersDelay).clamp(0.0, 1.0));
      return lerpDouble(from, peakRadius, phase)!.clamp(0.0, maxRadius);
    }
    final cornerT = ((elapsed - _cornersDelay) / _cornerDuration).clamp(0.0, 1.0);
    final remaining = _cornerSim.x(cornerT * _cornerDuration) - _cornerResidual * cornerT;
    return (to + (peakRadius - to) * remaining).clamp(0.0, maxRadius);
  }

  /// Inner row opacity at [t]. Applied only inside the menu surface, never above a glass layer.
  static double contentRevealAt(double t, {required bool closing}) {
    final clamped = t.clamp(0.0, 1.0);
    if (!closing) return _openProgress(clamped).clamp(0.0, 1.0);
    final dismissFraction = 1 - clamped;
    return 1 - Curves.easeOut.transform((dismissFraction / 0.30).clamp(0.0, 1.0));
  }

  /// Inner row blur sigma at [t]. Resolves to exact 0 at rest and once faded out on dismiss.
  static double contentBlurAt(double t, {required bool closing}) {
    final clamped = t.clamp(0.0, 1.0);
    final reveal = contentRevealAt(clamped, closing: closing);
    if (!closing) {
      if (clamped >= 1.0) return 0.0;
      final base = 4.0 * (1 - reveal);
      final bump = 1.9 * InfMotion.riseAndFall(clamped * _openSeconds, 0.069, 2.1);
      final sigma = math.sqrt(base * base + bump * bump);
      return sigma < 0.1 ? 0.0 : sigma;
    }
    if (reveal <= 0.0) return 0.0;
    final sigma = 6.0 * (1 - reveal);
    return sigma < 0.1 ? 0.0 : sigma;
  }

  /// Opacity of the captured source-button snapshot drawn inside the morphing panel.
  ///
  /// On open it fades out across the first 28% so the button yields quickly to the menu rows. On
  /// close it re-emerges smoothly across the first 75% of the dismiss so the glyph is crisp before
  /// handing back to the real button underneath.
  static double sourceOpacityAt(double t, {required bool closing}) {
    final clamped = t.clamp(0.0, 1.0);
    if (!closing) {
      return 1.0 - (clamped / 0.28).clamp(0.0, 1.0);
    }
    final d = 1.0 - clamped;
    return lerpDouble(
      0.0,
      1.0,
      const Cubic(0.25, 0.1, 0.25, 1.0).transform((d / 0.75).clamp(0.0, 1.0)),
    )!;
  }

  /// Blur sigma of the captured source-button snapshot drawn inside the morphing panel.
  static double sourceBlurAt(double t, {required bool closing}) {
    final opacity = sourceOpacityAt(t, closing: closing);
    if (opacity <= 0.001) return 0.0;
    final sigma = (closing ? 3.0 : 4.0) * (1.0 - opacity);
    return sigma < 0.1 ? 0.0 : sigma;
  }

  /// How far through its travel the menu is when it is drawn at [t], for a style that also fades
  /// or blurs: zero where the menu is invisible, one where it rests.
  ///
  /// It reaches full early. Glass draws through a layer of its own, and a partially transparent
  /// `Opacity` above it — which is what a slow fade puts there — reads an empty backdrop, so the
  /// panel comes out as a dark block for as long as the fade lasts. The growth from the widget held
  /// is what shows the menu arriving; the fade only has to keep the first couple of frames from
  /// popping.
  static double presence(double t) {
    final fade = (t / 0.18).clamp(0.0, 1.0);
    return fade * fade * (3 - 2 * fade);
  }
}
