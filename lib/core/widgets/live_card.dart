import 'package:flutter/material.dart';

import '../container_route.dart';
import '../models.dart';
import '../navigation.dart';
import '../weibo_time.dart';
import 'smart_image.dart';

/// Compact live status pill (`直播中` / `回放` / `未开播` / `已结束`) shared by feed cards, the
/// live square grid, and the live room player.
class LiveStatusBadge extends StatelessWidget {
  const LiveStatusBadge({
    super.key,
    required this.status,
    this.compact = false,
  });

  final LiveStatus status;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final (bg, dotColor) = switch (status) {
      LiveStatus.live => (const Color(0xE6E53935), Colors.white),
      LiveStatus.replay => (const Color(0xCC1E88E5), Colors.white),
      LiveStatus.scheduled => (const Color(0xCCFB8C00), Colors.white),
      LiveStatus.ended || LiveStatus.unknown => (const Color(0xB3000000), Colors.white70),
    };
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: compact ? 2.5 : 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (status == LiveStatus.live) ...[
            _PulsingDot(color: dotColor, size: compact ? 5.5 : 6.5),
            SizedBox(width: compact ? 4 : 5),
          ] else if (status == LiveStatus.replay) ...[
            Icon(Icons.history_rounded, size: compact ? 11 : 12.5, color: dotColor),
            const SizedBox(width: 3),
          ] else if (status == LiveStatus.scheduled) ...[
            Icon(Icons.schedule_rounded, size: compact ? 11 : 12.5, color: dotColor),
            const SizedBox(width: 3),
          ],
          Text(
            status.label,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 10.5 : 11.5,
              fontWeight: FontWeight.w600,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _PulsingDot extends StatefulWidget {
  const _PulsingDot({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 1).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      ),
    );
  }
}

/// Inline card shown inside a feed post or repost block when the post carries a live room.
class LiveCard extends StatelessWidget {
  const LiveCard({
    super.key,
    required this.live,
    this.interactive = true,
  });

  final LiveRoomSummary live;
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rawRatio = live.aspectRatio;
    // Vertical streams stay capped inside a feed card so they don't dominate the whole screen.
    final aspect = rawRatio < 1 ? 4 / 3 : rawRatio.clamp(1.2, 2.0);
    final viewers = live.viewerCount;
    final viewerLabel = viewers != null && viewers > 0
        ? '${compactCount(viewers)}${live.isReplay ? ' 观看' : ' 人看过'}'
        : null;

    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: !interactive
            ? null
            : () {
                ContainerOrigin.capture(context, radius: 14, color: Colors.black);
                openLive(context, live.liveId, seed: live);
              },
        child: AspectRatio(
          aspectRatio: aspect,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (live.coverUrl != null && live.coverUrl!.isNotEmpty)
                SmartImage(url: live.coverUrl, fit: BoxFit.cover)
              else
                Container(color: const Color(0xFF1A1D24)),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x66000000),
                      Color(0x00000000),
                      Color(0x26000000),
                      Color(0xCC000000),
                    ],
                    stops: [0.0, 0.3, 0.55, 1.0],
                  ),
                ),
              ),
              Positioned(
                top: 10,
                left: 10,
                right: 10,
                child: Row(
                  children: [
                    LiveStatusBadge(status: live.status),
                    if (viewerLabel != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0x8A000000),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          viewerLabel,
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Center(
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: const Color(0x80000000),
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0x66FFFFFF), width: 1.2),
                  ),
                  child: Icon(
                    live.status == LiveStatus.scheduled
                        ? Icons.schedule_rounded
                        : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: 10,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      live.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                    if (live.host.screenName.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        live.host.screenName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xD9FFFFFF), fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
