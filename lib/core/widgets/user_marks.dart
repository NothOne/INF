import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';
import '../weibo_time.dart';
import 'inf_icons.dart';

/// The ♂ / ♀ next to a screen name, in Weibo's own colours.
class GenderMark extends StatelessWidget {
  const GenderMark({super.key, required this.female, this.size = 16});

  final bool female;
  final double size;

  @override
  Widget build(BuildContext context) => InfGenderGlyph(female: female, size: size);
}

/// The V next to a screen name, in weibo.com's colour for the kind of verification.
class VerifiedMark extends StatelessWidget {
  const VerifiedMark({super.key, required this.badge, this.size = 17});

  final VerifiedBadge badge;
  final double size;

  @override
  Widget build(BuildContext context) => InfVerifiedGlyph(color: verifiedBadgeColor(badge), size: size);
}

/// Offline vector membership badge (VIP / SVIP / VVIP + level) in the solid-cutout language.
class VipMark extends StatelessWidget {
  const VipMark({super.key, required this.vip, this.height = 14});

  final VipIcon vip;
  final double height;

  @override
  Widget build(BuildContext context) => InfVipGlyph(vip: vip, height: height);
}

/// 关注 / 粉丝 / 微博 / 获赞: a label with its number, so two pages showing one account's counts
/// draw them the same.
class UserCount extends StatelessWidget {
  const UserCount({
    super.key,
    required this.label,
    required this.value,
    this.onTap,
  });

  final String label;
  final int value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 4),
          Text(
            compactCount(value),
            style: infDisplayStyle(
              Theme.of(context).textTheme.titleSmall,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
