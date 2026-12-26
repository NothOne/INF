import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';

export '../models.dart' show InfNavDest;

/// INF's D3 ("实心镂空") vector glyph set drawn directly with [CustomPainter].
///
/// Inactive glyphs use clean rounded outlines; active glyphs switch to solid theme-colored shapes
/// (`colorScheme.primary`) with crisp negative-space cutouts (`colorScheme.surface` / `onPrimary`).
/// No decorative dots or hardcoded secondary accent hues are mixed in, so every [AccentTheme]
/// renders cohesively across Android and HarmonyOS.
class _Glyph extends StatelessWidget {
  const _Glyph({required this.size, required this.painter});

  final double size;
  final CustomPainter painter;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: painter),
    );
  }
}

Color _cutoutOf(BuildContext context, Color fg) {
  final scheme = Theme.of(context).colorScheme;
  return fg.computeLuminance() > 0.55 ? scheme.surface : Colors.white;
}

/// Verified V badge: solid rounded square in Weibo's verification hue with a crisp cutout V.
class InfVerifiedGlyph extends StatelessWidget {
  const InfVerifiedGlyph({super.key, required this.color, this.size = 18});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cutout = color.computeLuminance() > 0.65 ? const Color(0xFF1B1B21) : Colors.white;
    return _Glyph(size: size, painter: _VerifiedPainter(color, cutout));
  }
}

class _VerifiedPainter extends CustomPainter {
  const _VerifiedPainter(this.color, this.cutout);

  final Color color;
  final Color cutout;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final rect = RRect.fromRectAndRadius(const Rect.fromLTWH(1.8, 1.8, 20.4, 20.4), const Radius.circular(6.6));
    canvas.drawRRect(rect, Paint()..color = color);
    final v = Path()
      ..moveTo(7.1, 7.6)
      ..lineTo(9.75, 7.6)
      ..lineTo(12.0, 14.35)
      ..lineTo(14.25, 7.6)
      ..lineTo(16.9, 7.6)
      ..lineTo(13.15, 16.8)
      ..lineTo(10.85, 16.8)
      ..close();
    canvas.drawPath(v, Paint()..color = cutout);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VerifiedPainter oldDelegate) => oldDelegate.color != color || oldDelegate.cutout != cutout;
}

/// Offline D3 solid-cutout membership badge (`VIP` / `SVIP` / `VVIP` + level in `InfDisplay`),
/// avoiding network PNG fetches so feed and profile headers render crisply on frame 1.
class InfVipGlyph extends StatelessWidget {
  const InfVipGlyph({super.key, required this.vip, this.height = 15});

  final VipIcon vip;
  final double height;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final kind = vip.kind.toLowerCase();
    final (bg, fg, rim, label) = switch (kind) {
      'vvip' => (
          dark ? const Color(0xFF2B2418) : const Color(0xFF232028),
          dark ? const Color(0xFFF5CC65) : const Color(0xFFE8B84B),
          dark ? const Color(0xFFF5CC65) : const Color(0xFFE8B84B),
          'VVIP',
        ),
      'svip' => (
          dark ? const Color(0xFFF56572) : const Color(0xFFD93848),
          dark ? const Color(0xFF1A0E10) : Colors.white,
          Colors.transparent,
          'SVIP',
        ),
      _ => (
          dark ? const Color(0xFFFFCC33) : const Color(0xFFFFC21A),
          dark ? const Color(0xFF1F1500) : const Color(0xFF3A2500),
          Colors.transparent,
          'VIP',
        ),
    };
    final levelText = vip.level > 0 ? '${vip.level}' : '';
    final fontSize = (height * 0.62).clamp(8.5, 11.5);
    return Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: height * 0.28),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(height * 0.28),
        border: rim == Colors.transparent ? null : Border.all(color: rim.withValues(alpha: 0.72), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            label,
            style: infDisplayStyle(
              null,
              color: fg,
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
              height: 1.0,
            ),
          ),
          if (levelText.isNotEmpty) ...[
            SizedBox(width: height * 0.14),
            Text(
              levelText,
              style: infDisplayStyle(
                null,
                color: fg.withValues(alpha: 0.92),
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                letterSpacing: 0,
                height: 1.0,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Soft translucent rounded-square gender mark with crisp ♀ / ♂ stroke inside.
class InfGenderGlyph extends StatelessWidget {
  const InfGenderGlyph({super.key, required this.female, this.size = 16});

  final bool female;
  final double size;

  @override
  Widget build(BuildContext context) => _Glyph(size: size, painter: _GenderPainter(female));
}

class _GenderPainter extends CustomPainter {
  const _GenderPainter(this.female);

  final bool female;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final fg = female ? const Color(0xFFE67A9A) : const Color(0xFF4A8FE0);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(2.0, 2.0, 20.0, 20.0), const Radius.circular(6.0)),
      Paint()..color = fg.withValues(alpha: 0.16),
    );
    final stroke = Paint()
      ..color = fg
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (female) {
      canvas.drawCircle(const Offset(12.0, 9.5), 3.9, stroke);
      canvas.drawLine(const Offset(12.0, 13.4), const Offset(12.0, 19.0), stroke);
      canvas.drawLine(const Offset(9.3, 16.6), const Offset(14.7, 16.6), stroke);
    } else {
      canvas.drawCircle(const Offset(10.3, 13.7), 3.9, stroke);
      canvas.drawLine(const Offset(13.2, 10.8), const Offset(17.6, 6.4), stroke);
      final head = Path()
        ..moveTo(14.1, 6.4)
        ..lineTo(17.6, 6.4)
        ..lineTo(17.6, 9.9);
      canvas.drawPath(head, stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GenderPainter oldDelegate) => oldDelegate.female != female;
}

/// Live-photo dual-ring badge glyph (dashed outer ring + solid inner dot).
class InfLiveGlyph extends StatelessWidget {
  const InfLiveGlyph({super.key, this.size = 13, this.color = Colors.white});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => _Glyph(size: size, painter: _LivePainter(color));
}

class _LivePainter extends CustomPainter {
  const _LivePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final outer = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;
    const rect = Rect.fromLTWH(3.2, 3.2, 17.6, 17.6);
    for (var i = 0; i < 8; i++) {
      canvas.drawArc(rect, i * 0.785398 + 0.14, 0.44, false, outer);
    }
    canvas.drawCircle(const Offset(12, 12), 4.9, outer..strokeWidth = 1.65);
    canvas.drawCircle(const Offset(12, 12), 2.15, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LivePainter oldDelegate) => oldDelegate.color != color;
}

/// Hot-search pinned indicator: clean single-tone upward arrow under a top bar.
class InfTopPinGlyph extends StatelessWidget {
  const InfTopPinGlyph({super.key, this.size = 18, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? Theme.of(context).colorScheme.primary;
    return _Glyph(size: size, painter: _TopPinPainter(fg));
  }
}

class _TopPinPainter extends CustomPainter {
  const _TopPinPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawLine(const Offset(5.5, 5.5), const Offset(18.5, 5.5), p);
    final arrow = Path()
      ..moveTo(12, 19.2)
      ..lineTo(12, 9.2)
      ..moveTo(7.4, 13.6)
      ..lineTo(12, 9.0)
      ..lineTo(16.6, 13.6);
    canvas.drawPath(arrow, p);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TopPinPainter oldDelegate) => oldDelegate.color != color;
}

/// Shared pinned indicator pill combining [InfTopPinGlyph] with a crisp label.
///
/// Use [outlined] = `true` for the floating corner capsule on pinned posts (P3) and `false` for
/// inline notices such as the super-topic pinned announcement banner.
class InfPinBadge extends StatelessWidget {
  const InfPinBadge({
    super.key,
    this.label = '置顶',
    this.outlined = false,
  });

  final String label;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.primary;
    return Container(
      padding: EdgeInsets.fromLTRB(
        outlined ? 5.5 : 4.5,
        outlined ? 2 : 1.5,
        outlined ? 7 : 5.5,
        outlined ? 2 : 1.5,
      ),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(outlined ? 999 : 5.5),
        border: outlined ? Border.all(color: fg.withValues(alpha: 0.28), width: 0.8) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InfTopPinGlyph(size: outlined ? 11 : 10.5, color: fg),
          const SizedBox(width: 2.5),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: fg,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                ),
          ),
        ],
      ),
    );
  }
}

/// D3 solid-cutout navigation glyph: clean outline when inactive, solid shape with negative-space
/// inner line when active, with zero decorative dots.
class InfNavIcon extends StatelessWidget {
  const InfNavIcon({
    super.key,
    required this.dest,
    required this.active,
    this.color,
    this.size = 22,
  });

  final InfNavDest dest;
  final bool active;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = color ?? IconTheme.of(context).color ?? (active ? scheme.primary : scheme.onSurfaceVariant);
    if (dest == InfNavDest.superTopics) {
      return InfSuperTopicIcon(size: size, color: fg, solid: active);
    }
    final shortcutIcon = switch (dest) {
      InfNavDest.search => Icons.search_rounded,
      InfNavDest.compose => Icons.edit_square,
      InfNavDest.live => active ? Icons.live_tv_rounded : Icons.live_tv_outlined,
      InfNavDest.liked => active ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      InfNavDest.viewed => Icons.history_rounded,
      InfNavDest.drafts => Icons.edit_note_rounded,
      InfNavDest.settings => active ? Icons.settings_rounded : Icons.settings_outlined,
      _ => null,
    };
    if (shortcutIcon != null) {
      return Icon(shortcutIcon, size: size, color: fg);
    }
    return _Glyph(
      size: size,
      painter: _NavPainter(dest, active, fg, _cutoutOf(context, fg)),
    );
  }
}

class _NavPainter extends CustomPainter {
  const _NavPainter(this.dest, this.active, this.color, this.cutout);

  final InfNavDest dest;
  final bool active;
  final Color color;
  final Color cutout;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final fill = Paint()..color = color;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final cut = Paint()
      ..color = cutout
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (dest) {
      case InfNavDest.home:
        final house = Path()
          ..moveTo(4.0, 10.6)
          ..lineTo(10.8, 4.8)
          ..quadraticBezierTo(12.0, 3.8, 13.2, 4.8)
          ..lineTo(20.0, 10.6)
          ..quadraticBezierTo(20.6, 11.2, 20.6, 12.0)
          ..lineTo(20.6, 17.8)
          ..quadraticBezierTo(20.6, 20.6, 17.8, 20.6)
          ..lineTo(6.2, 20.6)
          ..quadraticBezierTo(3.4, 20.6, 3.4, 17.8)
          ..lineTo(3.4, 12.0)
          ..quadraticBezierTo(3.4, 11.2, 4.0, 10.6)
          ..close();
        if (active) {
          canvas.drawPath(house, fill);
          canvas.drawLine(const Offset(9.4, 16.4), const Offset(14.6, 16.4), cut);
        } else {
          canvas.drawPath(house, stroke);
          canvas.drawLine(const Offset(9.6, 16.4), const Offset(14.4, 16.4), stroke);
        }
      case InfNavDest.notify:
        final bell = Path()
          ..moveTo(18.0, 15.8)
          ..lineTo(18.0, 11.2)
          ..arcToPoint(const Offset(6.0, 11.2), radius: const Radius.circular(6.0), clockwise: false)
          ..lineTo(6.0, 15.8)
          ..lineTo(4.2, 18.0)
          ..lineTo(19.8, 18.0)
          ..close();
        final clapper = Path()
          ..moveTo(9.6, 18.8)
          ..quadraticBezierTo(12.0, 21.5, 14.4, 18.8);
        if (active) {
          canvas.drawPath(bell, fill);
          canvas.drawPath(clapper, stroke..strokeWidth = 2.0);
        } else {
          canvas.drawPath(bell, stroke);
          canvas.drawPath(clapper, stroke);
        }
      case InfNavDest.mail:
        final box = RRect.fromRectAndRadius(const Rect.fromLTWH(3.0, 5.0, 18.0, 14.0), const Radius.circular(4.0));
        final flap = Path()
          ..moveTo(6.0, 8.8)
          ..lineTo(11.3, 12.6)
          ..quadraticBezierTo(12.0, 13.1, 12.7, 12.6)
          ..lineTo(18.0, 8.8);
        if (active) {
          canvas.drawRRect(box, fill);
          canvas.drawPath(flap, cut);
        } else {
          canvas.drawRRect(box, stroke);
          canvas.drawPath(flap, stroke);
        }
      case InfNavDest.inbox:
        // Rounded chat bubble with two clean inner lines representing merged notifications & messages.
        final bubble = Path()
          ..moveTo(6.2, 4.4)
          ..lineTo(17.8, 4.4)
          ..quadraticBezierTo(21.0, 4.4, 21.0, 7.6)
          ..lineTo(21.0, 14.0)
          ..quadraticBezierTo(21.0, 17.2, 17.8, 17.2)
          ..lineTo(11.4, 17.2)
          ..lineTo(6.4, 20.4)
          ..quadraticBezierTo(5.6, 20.9, 5.6, 19.9)
          ..lineTo(5.6, 17.0)
          ..quadraticBezierTo(3.0, 16.5, 3.0, 13.8)
          ..lineTo(3.0, 7.6)
          ..quadraticBezierTo(3.0, 4.4, 6.2, 4.4)
          ..close();
        if (active) {
          canvas.drawPath(bubble, fill);
          canvas.drawLine(const Offset(7.8, 9.2), const Offset(16.2, 9.2), cut);
          canvas.drawLine(const Offset(7.8, 12.8), const Offset(13.2, 12.8), cut);
        } else {
          canvas.drawPath(bubble, stroke);
          canvas.drawLine(const Offset(7.8, 9.2), const Offset(16.2, 9.2), stroke);
          canvas.drawLine(const Offset(7.8, 12.8), const Offset(13.2, 12.8), stroke);
        }
      case InfNavDest.profile:
        if (active) {
          canvas.drawCircle(const Offset(12.0, 8.2), 4.0, fill);
          final body = Path()
            ..moveTo(4.6, 19.8)
            ..cubicTo(5.4, 15.8, 8.4, 13.8, 12.0, 13.8)
            ..cubicTo(15.6, 13.8, 18.6, 15.8, 19.4, 19.8)
            ..quadraticBezierTo(19.5, 20.8, 18.4, 20.8)
            ..lineTo(5.6, 20.8)
            ..quadraticBezierTo(4.5, 20.8, 4.6, 19.8)
            ..close();
          canvas.drawPath(body, fill);
        } else {
          canvas.drawCircle(const Offset(12.0, 8.2), 3.85, stroke);
          final shoulders = Path()
            ..moveTo(4.9, 19.6)
            ..cubicTo(5.7, 15.9, 8.6, 13.9, 12.0, 13.9)
            ..cubicTo(15.4, 13.9, 18.3, 15.9, 19.1, 19.6);
          canvas.drawPath(shoulders, stroke);
        }
      case InfNavDest.search:
      case InfNavDest.compose:
      case InfNavDest.superTopics:
      case InfNavDest.live:
      case InfNavDest.liked:
      case InfNavDest.viewed:
      case InfNavDest.drafts:
      case InfNavDest.settings:
        break;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NavPainter oldDelegate) =>
      oldDelegate.dest != dest || oldDelegate.active != active || oldDelegate.color != color || oldDelegate.cutout != cutout;
}

/// Clean rounded plus icon for the floating compose button (no decorative dot).
class InfComposeIcon extends StatelessWidget {
  const InfComposeIcon({super.key, this.size = 24, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? IconTheme.of(context).color ?? Theme.of(context).colorScheme.primary;
    return _Glyph(size: size, painter: _ComposePainter(fg));
  }
}

class _ComposePainter extends CustomPainter {
  const _ComposePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final p = Paint()
      ..color = color
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(12, 5.0), const Offset(12, 19.0), p);
    canvas.drawLine(const Offset(5.0, 12), const Offset(19.0, 12), p);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ComposePainter oldDelegate) => oldDelegate.color != color;
}

/// Repost cycle icon with clean rounded elbows.
class InfRepostIcon extends StatelessWidget {
  const InfRepostIcon({super.key, this.size = 18, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return _Glyph(size: size, painter: _RepostPainter(fg));
  }
}

class _RepostPainter extends CustomPainter {
  const _RepostPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(4.9, 10.6)
      ..lineTo(4.9, 8.7)
      ..quadraticBezierTo(4.9, 6.0, 7.6, 6.0)
      ..lineTo(18.3, 6.0)
      ..moveTo(15.6, 3.5)
      ..lineTo(18.6, 6.0)
      ..lineTo(15.6, 8.5)
      ..moveTo(19.1, 13.4)
      ..lineTo(19.1, 15.3)
      ..quadraticBezierTo(19.1, 18.0, 16.4, 18.0)
      ..lineTo(5.7, 18.0)
      ..moveTo(8.4, 20.5)
      ..lineTo(5.4, 18.0)
      ..lineTo(8.4, 15.5);
    canvas.drawPath(path, p);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RepostPainter oldDelegate) => oldDelegate.color != color;
}

/// Rounded speech-bubble comment icon.
class InfCommentIcon extends StatelessWidget {
  const InfCommentIcon({super.key, this.size = 18, this.color, this.active = false});

  final double size;
  final Color? color;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return _Glyph(size: size, painter: _CommentPainter(fg, active));
  }
}

class _CommentPainter extends CustomPainter {
  const _CommentPainter(this.color, this.active);

  final Color color;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final bubble = Path()
      ..moveTo(12.0, 4.2)
      ..cubicTo(16.9, 4.2, 20.3, 7.3, 20.3, 11.2)
      ..cubicTo(20.3, 15.1, 16.9, 18.2, 12.0, 18.2)
      ..cubicTo(10.7, 18.2, 9.5, 18.0, 8.5, 17.6)
      ..lineTo(4.7, 19.2)
      ..lineTo(5.7, 15.8)
      ..cubicTo(4.4, 14.5, 3.7, 12.9, 3.7, 11.2)
      ..cubicTo(3.7, 7.3, 7.1, 4.2, 12.0, 4.2)
      ..close();
    if (active) {
      canvas.drawPath(bubble, Paint()..color = color);
    } else {
      canvas.drawPath(
        bubble,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.85
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CommentPainter oldDelegate) => oldDelegate.color != color || oldDelegate.active != active;
}

/// Unified heart like icon following the active [AccentTheme] (`colorScheme.primary`).
class InfLikeIcon extends StatelessWidget {
  const InfLikeIcon({super.key, required this.liked, this.size = 18, this.color, this.activeColor});

  final bool liked;
  final double size;
  final Color? color;
  final Color? activeColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = color ?? (liked ? (activeColor ?? scheme.primary) : scheme.onSurfaceVariant);
    return _Glyph(size: size, painter: _HeartPainter(liked, fg));
  }
}

class _HeartPainter extends CustomPainter {
  const _HeartPainter(this.liked, this.color);

  final bool liked;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final heart = Path()
      ..moveTo(12.0, 19.8)
      ..cubicTo(12.0, 19.8, 4.2, 15.0, 3.5, 10.2)
      ..cubicTo(2.9, 6.7, 5.4, 4.3, 8.2, 4.3)
      ..cubicTo(9.9, 4.3, 11.2, 5.2, 12.0, 6.5)
      ..cubicTo(12.8, 5.2, 14.1, 4.3, 15.8, 4.3)
      ..cubicTo(18.6, 4.3, 21.1, 6.7, 20.5, 10.2)
      ..cubicTo(19.8, 15.0, 12.0, 19.8, 12.0, 19.8)
      ..close();
    if (liked) {
      canvas.drawPath(heart, Paint()..color = color);
    } else {
      canvas.drawPath(
        heart,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.9
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HeartPainter oldDelegate) => oldDelegate.liked != liked || oldDelegate.color != color;
}

/// Unified star favorite icon following the active [AccentTheme] (`colorScheme.primary`).
class InfFavoriteIcon extends StatelessWidget {
  const InfFavoriteIcon({super.key, required this.favorited, this.size = 18, this.color, this.activeColor});

  final bool favorited;
  final double size;
  final Color? color;
  final Color? activeColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = color ?? (favorited ? (activeColor ?? scheme.primary) : scheme.onSurfaceVariant);
    return _Glyph(size: size, painter: _StarPainter(favorited, fg));
  }
}

class _StarPainter extends CustomPainter {
  const _StarPainter(this.favorited, this.color);

  final bool favorited;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final star = Path()
      ..moveTo(12.0, 3.6)
      ..lineTo(14.55, 8.78)
      ..lineTo(20.26, 9.61)
      ..lineTo(16.13, 13.63)
      ..lineTo(17.1, 19.32)
      ..lineTo(12.0, 16.64)
      ..lineTo(6.9, 19.32)
      ..lineTo(7.87, 13.63)
      ..lineTo(3.74, 9.61)
      ..lineTo(9.45, 8.78)
      ..close();
    if (favorited) {
      canvas.drawPath(
        star,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        star,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..strokeJoin = StrokeJoin.round,
      );
    } else {
      canvas.drawPath(
        star,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.85
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StarPainter oldDelegate) => oldDelegate.favorited != favorited || oldDelegate.color != color;
}

/// Super-topic icon: clean slanted `#` (optionally inside a solid rounded square with cutout).
class InfSuperTopicIcon extends StatelessWidget {
  const InfSuperTopicIcon({super.key, this.size = 18, this.color, this.solid = false});

  final double size;
  final Color? color;
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? IconTheme.of(context).color ?? Theme.of(context).colorScheme.primary;
    return _Glyph(size: size, painter: _SuperTopicPainter(fg, _cutoutOf(context, fg), solid));
  }
}

class _SuperTopicPainter extends CustomPainter {
  const _SuperTopicPainter(this.color, this.cutout, this.solid);

  final Color color;
  final Color cutout;
  final bool solid;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    if (solid) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(2.2, 2.2, 19.6, 19.6), const Radius.circular(6.4)),
        Paint()..color = color,
      );
      final cut = Paint()
        ..color = cutout
        ..strokeWidth = 1.85
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(6.4, 9.9), const Offset(17.6, 9.9), cut);
      canvas.drawLine(const Offset(5.8, 14.1), const Offset(17.0, 14.1), cut);
      canvas.drawLine(const Offset(10.7, 6.2), const Offset(8.8, 17.8), cut);
      canvas.drawLine(const Offset(15.1, 6.2), const Offset(13.2, 17.8), cut);
    } else {
      final p = Paint()
        ..color = color
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(4.8, 9.2), const Offset(19.2, 9.2), p);
      canvas.drawLine(const Offset(4.0, 14.8), const Offset(20.0, 14.8), p);
      canvas.drawLine(const Offset(10.5, 4.4), const Offset(8.1, 19.6), p);
      canvas.drawLine(const Offset(16.0, 4.4), const Offset(13.6, 19.6), p);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SuperTopicPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.cutout != cutout || oldDelegate.solid != solid;
}

/// D3 solid-cutout inline link icon for post body links (`InlineLinkLabel`).
class InfLinkIcon extends StatelessWidget {
  const InfLinkIcon({super.key, required this.kind, this.size = 15, this.color});

  final LinkKind kind;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? Theme.of(context).colorScheme.primary;
    if (kind == LinkKind.superTopic) {
      return InfSuperTopicIcon(size: size, color: fg, solid: true);
    }
    return _Glyph(size: size, painter: _LinkKindPainter(kind, fg, _cutoutOf(context, fg)));
  }
}

class _LinkKindPainter extends CustomPainter {
  const _LinkKindPainter(this.kind, this.color, this.cutout);

  final LinkKind kind;
  final Color color;
  final Color cutout;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final fill = Paint()..color = color;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final cut = Paint()
      ..color = cutout
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final cutFill = Paint()..color = cutout;
    switch (kind) {
      case LinkKind.web:
        final left = RRect.fromRectAndRadius(const Rect.fromLTWH(3.4, 9.0, 9.8, 9.8), const Radius.circular(4.9));
        final right = RRect.fromRectAndRadius(const Rect.fromLTWH(10.8, 5.2, 9.8, 9.8), const Radius.circular(4.9));
        canvas.save();
        canvas.translate(12, 12);
        canvas.rotate(-0.785);
        canvas.translate(-12, -12);
        canvas.drawRRect(left, stroke);
        canvas.drawRRect(right, stroke);
        canvas.restore();
      case LinkKind.video:
        final frame = RRect.fromRectAndRadius(const Rect.fromLTWH(2.6, 4.6, 18.8, 14.8), const Radius.circular(4.5));
        canvas.drawRRect(frame, fill);
        final play = Path()
          ..moveTo(10.0, 8.5)
          ..lineTo(15.8, 12.0)
          ..lineTo(10.0, 15.5)
          ..close();
        canvas.drawPath(play, cutFill);
      case LinkKind.audio:
        for (final (x, y1, y2) in [(6.0, 9.4, 14.6), (10.0, 5.2, 18.8), (14.0, 8.0, 16.0), (18.0, 10.2, 13.8)]) {
          canvas.drawLine(Offset(x, y1), Offset(x, y2), stroke..strokeWidth = 2.3);
        }
      case LinkKind.article:
        final doc = RRect.fromRectAndRadius(const Rect.fromLTWH(4.6, 3.0, 14.8, 18.0), const Radius.circular(3.8));
        canvas.drawRRect(doc, fill);
        canvas.drawLine(const Offset(8.4, 8.6), const Offset(15.6, 8.6), cut);
        canvas.drawLine(const Offset(8.4, 12.4), const Offset(15.6, 12.4), cut);
        canvas.drawLine(const Offset(8.4, 16.1), const Offset(12.6, 16.1), cut);
      case LinkKind.place:
        final pin = Path()
          ..moveTo(12.0, 21.2)
          ..cubicTo(12.0, 21.2, 18.6, 15.3, 18.6, 10.3)
          ..arcToPoint(const Offset(5.4, 10.3), radius: const Radius.circular(6.6), clockwise: false)
          ..cubicTo(5.4, 15.3, 12.0, 21.2, 12.0, 21.2)
          ..close();
        canvas.drawPath(pin, fill);
        canvas.drawCircle(const Offset(12.0, 10.2), 2.55, cutFill);
      case LinkKind.superTopic:
        break;
      case LinkKind.vote:
        final card = RRect.fromRectAndRadius(const Rect.fromLTWH(3.6, 3.8, 16.8, 16.4), const Radius.circular(4.2));
        canvas.drawRRect(card, fill);
        canvas.drawLine(const Offset(8.0, 15.8), const Offset(8.0, 12.0), cut..strokeWidth = 2.1);
        canvas.drawLine(const Offset(12.0, 15.8), const Offset(12.0, 8.2), cut..strokeWidth = 2.1);
        canvas.drawLine(const Offset(16.0, 15.8), const Offset(16.0, 10.6), cut..strokeWidth = 2.1);
      case LinkKind.lottery:
        final box = RRect.fromRectAndRadius(const Rect.fromLTWH(4.2, 9.6, 15.6, 10.8), const Radius.circular(2.8));
        canvas.drawRRect(box, fill);
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(3.2, 6.6, 17.6, 3.4), const Radius.circular(1.6)), fill);
        canvas.drawLine(const Offset(12.0, 6.6), const Offset(12.0, 20.4), cut..strokeWidth = 2.0);
        canvas.drawCircle(const Offset(9.5, 4.9), 1.9, stroke..strokeWidth = 1.7);
        canvas.drawCircle(const Offset(14.5, 4.9), 1.9, stroke..strokeWidth = 1.7);
      case LinkKind.group:
        canvas.drawCircle(const Offset(9.4, 8.8), 3.3, fill);
        final a = Path()
          ..moveTo(3.8, 18.8)
          ..cubicTo(4.5, 15.4, 6.8, 13.8, 9.4, 13.8)
          ..cubicTo(12.0, 13.8, 14.3, 15.4, 15.0, 18.8)
          ..close();
        canvas.drawPath(a, fill);
        canvas.drawCircle(const Offset(16.1, 10.0), 2.4, fill);
        final b = Path()
          ..moveTo(15.6, 14.3)
          ..cubicTo(17.9, 14.3, 19.6, 15.6, 20.2, 18.2);
        canvas.drawPath(b, stroke..strokeWidth = 1.9);
      case LinkKind.live:
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(4.0, 7.2, 16.0, 12.2), const Radius.circular(2.8)),
          fill,
        );
        canvas.drawLine(const Offset(9.2, 4.4), const Offset(12.0, 7.2), stroke..strokeWidth = 1.9);
        canvas.drawLine(const Offset(14.8, 4.4), const Offset(12.0, 7.2), stroke..strokeWidth = 1.9);
        canvas.drawCircle(const Offset(12.0, 13.3), 2.3, Paint()..color = cutout);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LinkKindPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.color != color || oldDelegate.cutout != cutout;
}

/// D3 solid-cutout inline image icon for 「查看图片」 links.
class InfImageGlyph extends StatelessWidget {
  const InfImageGlyph({super.key, this.size = 15, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? Theme.of(context).colorScheme.primary;
    return _Glyph(size: size, painter: _ImagePainter(fg, _cutoutOf(context, fg)));
  }
}

class _ImagePainter extends CustomPainter {
  const _ImagePainter(this.color, this.cutout);

  final Color color;
  final Color cutout;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final frame = RRect.fromRectAndRadius(const Rect.fromLTWH(2.8, 3.8, 18.4, 16.4), const Radius.circular(4.2));
    canvas.drawRRect(frame, Paint()..color = color);
    canvas.drawCircle(const Offset(8.6, 9.2), 1.85, Paint()..color = cutout);
    final hill = Path()
      ..moveTo(5.6, 17.6)
      ..lineTo(10.6, 12.6)
      ..lineTo(13.8, 15.6)
      ..lineTo(16.2, 13.0)
      ..lineTo(18.6, 17.6)
      ..close();
    canvas.drawPath(hill, Paint()..color = cutout);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ImagePainter oldDelegate) => oldDelegate.color != color || oldDelegate.cutout != cutout;
}

/// Convenience helper for mapping a [VerifiedBadge] to its Weibo hue.
Color verifiedBadgeColor(VerifiedBadge badge) => switch (badge) {
      VerifiedBadge.gold => const Color(0xFFE8A200),
      VerifiedBadge.orange => const Color(0xFFFF8200),
      VerifiedBadge.yellow => const Color(0xFFFFC21A),
      VerifiedBadge.blue => const Color(0xFF2D8CF0),
      VerifiedBadge.red => const Color(0xFFE6162D),
      VerifiedBadge.grey => const Color(0xFF9E9E9E),
    };
