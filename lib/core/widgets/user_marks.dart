import 'package:flutter/material.dart';

import '../models.dart';
import '../weibo_time.dart';
import 'smart_image.dart';

/// The ♂ / ♀ next to a screen name, in Weibo's own colours.
class GenderMark extends StatelessWidget {
  const GenderMark({super.key, required this.female});

  final bool female;

  @override
  Widget build(BuildContext context) => Icon(
        female ? Icons.female_rounded : Icons.male_rounded,
        size: 18,
        color: female ? const Color(0xFFFF6B9A) : const Color(0xFF3D9BFF),
      );
}

/// The V next to a screen name, in weibo.com's colour for the kind of verification.
class VerifiedMark extends StatelessWidget {
  const VerifiedMark({super.key, required this.badge});

  final VerifiedBadge badge;

  @override
  Widget build(BuildContext context) => Icon(
        Icons.verified_rounded,
        size: 18,
        color: switch (badge) {
          VerifiedBadge.gold => const Color(0xFFE8A200),
          VerifiedBadge.orange => const Color(0xFFFF8200),
          VerifiedBadge.yellow => const Color(0xFFFFC21A),
          VerifiedBadge.blue => const Color(0xFF2D8CF0),
          VerifiedBadge.red => const Color(0xFFE6162D),
          VerifiedBadge.grey => const Color(0xFF9E9E9E),
        },
      );
}

/// The 会员 artwork, its width following whether it is VIP, SVIP or VVIP.
class VipMark extends StatelessWidget {
  const VipMark({super.key, required this.vip, this.height = 16});

  final VipIcon vip;
  final double height;

  @override
  Widget build(BuildContext context) => SmartImage(
        url: vip.url,
        width: height * vip.aspect,
        height: height,
        fit: BoxFit.contain,
        placeholderColor: Colors.transparent,
      );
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
            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
