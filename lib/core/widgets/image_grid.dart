import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/image_prefetch.dart';
import '../../core/image_url.dart';
import '../../core/models.dart';
import '../../core/native.dart';
import '../../core/prefs.dart';
import '../../core/video_session.dart';
import '../../core/video_surface.dart';
import 'smart_image.dart';
import 'viewer_hero.dart';

/// What a grid cell shows. A lone picture is drawn several times larger than a grid cell, so it
/// asks sinaimg for the 690px rendition instead of the 360px thumbnail — except for GIFs (other
/// sizes may be stills) and very long pictures (decoding them taller costs far more memory).
String thumbnailUrl(Media media, {required bool single}) {
  if (media.kind != MediaKind.image) return media.previewUrl.isEmpty ? media.url : media.previewUrl;
  if (!single || media.isLong) return media.previewUrl;
  final path = Uri.tryParse(media.url)?.path.toLowerCase() ?? '';
  if (path.endsWith('.gif')) return media.previewUrl;
  final sized = sinaimgSized(media.previewUrl, 'mw690');
  return sized == sanitizeImageUrl(media.previewUrl) ? media.previewUrl : sized;
}

/// The post's pictures. One picture is drawn at its own aspect ratio (bounded), two and four use two
/// columns, everything else three. Each cell carries a Hero tag so the viewer can grow out of it.
class StatusImageGrid extends StatelessWidget {
  const StatusImageGrid({
    super.key,
    required this.media,
    required this.statusId,
    required this.onOpen,
    this.enabled = true,
    this.heroEnabled = true,
    this.maxItems = 9,
  });

  final List<Media> media;
  final String statusId;
  final void Function(List<Media> media, int index, String? heroTag) onOpen;
  final bool enabled;
  final bool heroEnabled;

  /// Cap on cells drawn in the grid (`null` shows every item, used on the post detail page).
  /// Tapping any cell still hands the full [media] list to [onOpen] so swiping reaches the rest.
  final int? maxItems;

  String _tag(int index) => 'img-$statusId-$index';

  @override
  Widget build(BuildContext context) {
    final items = (maxItems == null || media.length <= maxItems!) ? media : media.take(maxItems!).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final overflow = media.length - items.length;
    final lone = items.length == 1;
    // A grid is built a little before it scrolls into view; that is the cue to fetch what it will
    // draw — the same rendition as the cell, never the original (see [ImagePrefetcher]).
    if (enabled) {
      ImagePrefetcher.instance.request([
        for (final item in items)
          if (item.kind == MediaKind.image) thumbnailUrl(item, single: lone),
      ]);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (items.length == 1) {
          final single = items.first;
          final ratio = single.kind == MediaKind.image && single.width > 0 && single.height > 0
              ? single.width / single.height
              : 1.4;
          final bounded = ratio.clamp(0.6, 1.78);
          final longest = constraints.maxWidth * 0.72;
          final width = ratio >= 1 ? longest : longest * bounded;
          final height = ratio >= 1 ? longest / bounded : longest;
          return Align(
            alignment: Alignment.centerLeft,
            child: single.kind == MediaKind.video
                ? _InlineVideoCell(
                    media: single,
                    statusId: statusId,
                    width: width,
                    height: height,
                    onOpen: enabled ? () => onOpen(media, 0, _tag(0)) : null,
                  )
                : _Cell(
                    media: single,
                    single: true,
                    width: width,
                    height: height,
                    heroTag: (enabled && heroEnabled) ? _tag(0) : null,
                    onTap: enabled ? () => onOpen(media, 0, _tag(0)) : null,
                  ),
          );
        }
        final columns = items.length == 2 || items.length == 4 ? 2 : 3;
        const gap = 5.0;
        final cell = (constraints.maxWidth - gap * (columns - 1)) / columns;
        final rows = <Widget>[];
        for (var start = 0; start < items.length; start += columns) {
          final rowItems = items.sublist(start, start + columns > items.length ? items.length : start + columns);
          rows.add(Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var offset = 0; offset < rowItems.length; offset++) ...[
                if (offset > 0) const SizedBox(width: gap),
                Builder(
                  builder: (_) {
                    final item = rowItems[offset];
                    final index = start + offset;
                    final more = overflow > 0 && index == items.length - 1 ? overflow : 0;
                    if (item.kind == MediaKind.video && more == 0) {
                      return _InlineVideoCell(
                        media: item,
                        statusId: statusId,
                        single: false,
                        width: cell,
                        height: cell,
                        heroTag: (enabled && heroEnabled) ? _tag(index) : null,
                        onOpen: enabled ? () => onOpen(media, index, _tag(index)) : null,
                      );
                    }
                    return _Cell(
                      media: item,
                      width: cell,
                      height: cell,
                      heroTag: (enabled && heroEnabled) ? _tag(index) : null,
                      moreCount: more,
                      onTap: enabled ? () => onOpen(media, index, _tag(index)) : null,
                    );
                  },
                ),
              ],
            ],
          ));
          if (start + columns < items.length) rows.add(const SizedBox(height: gap));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
      },
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.media,
    required this.width,
    required this.height,
    required this.heroTag,
    required this.onTap,
    this.single = false,
    this.moreCount = 0,
  });

  final Media media;
  final bool single;
  final double width;
  final double height;
  final String? heroTag;
  final VoidCallback? onTap;
  final int moreCount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final image = SmartImage(
      url: thumbnailUrl(media, single: single),
      placeholderUrl: single && media.kind == MediaKind.image ? media.previewUrl : null,
      width: width,
      height: height,
      fit: BoxFit.cover,
      alignment: Alignment.topCenter,
      placeholderColor: scheme.surfaceContainerHigh,
    );
    Widget cell = ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          image,
          if (media.kind == MediaKind.image && media.isLong)
            const Positioned(right: 5, bottom: 5, child: _Badge(text: '长图')),
          if (media.isLive)
            const Positioned(left: 5, bottom: 5, child: _Badge(text: '实况', icon: Icons.motion_photos_on_rounded)),
          if (media.kind == MediaKind.video) ...[
            Positioned.fill(
              child: Center(
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 28),
                ),
              ),
            ),
            if (media.durationMs > 0)
              Positioned(right: 5, bottom: 5, child: _Badge(text: _duration(media.durationMs))),
          ],
          if (moreCount > 0)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.48),
                child: Center(
                  child: Text(
                    '+$moreCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (onTap != null) {
      cell = GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Starts decoding the full picture ~100ms before the tap is even recognised, using the
        // exact display cacheWidth so ImageViewerPage hits the decoded cache without double-decoding.
        onTapDown: media.kind == MediaKind.image
            ? (_) => precacheImage(
                  weiboImageProvider(
                    media.url,
                    cacheWidth: viewerDecodeWidth(
                      width: media.width,
                      height: media.height,
                      original: false,
                      maxTexture: Native.isOhos ? 8192 : 16384,
                    ),
                  ),
                  context,
                  onError: (_, _) {},
                )
            : null,
        onTap: onTap,
        child: cell,
      );
    }
    if (heroTag != null) {
      cell = ViewerHero(tag: heroTag!, transitionOnUserGestures: true, child: cell);
    }
    return cell;
  }

  String _duration(int ms) {
    final seconds = ms ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, this.icon});
  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Colors.white, fontSize: 10, height: 1.2);
    return Container(
      padding: EdgeInsets.fromLTRB(icon == null ? 6 : 4, 2, 6, 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.56),
        borderRadius: BorderRadius.circular(4),
      ),
      child: icon == null
          ? Text(text, style: style)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: Colors.white, size: 11),
                const SizedBox(width: 2),
                Text(text, style: style),
              ],
            ),
    );
  }
}

/// A video cell played where it is once 信息流内联播放 is on (both single-video posts and video
/// cells inside mixed photo/video or multi-video grids).
///
/// It is a mount point of [VideoSession] like the floating window is: the player belongs to the
/// session, so tapping the playing picture opens the full page with the same player instead of
/// starting over, and only one video plays at a time across the feed. Scrolling the card away stops
/// it — the state is disposed with the cell.
class _InlineVideoCell extends StatefulWidget {
  const _InlineVideoCell({
    required this.media,
    required this.statusId,
    required this.width,
    required this.height,
    required this.onOpen,
    this.single = true,
    this.heroTag,
  });

  final Media media;
  final String statusId;
  final bool single;
  final double width;
  final double height;
  final String? heroTag;

  /// The full page; null when this grid is a preview and nothing may be opened.
  final VoidCallback? onOpen;

  @override
  State<_InlineVideoCell> createState() => _InlineVideoCellState();
}

class _InlineVideoCellState extends State<_InlineVideoCell> {
  final Object _cell = Object();

  @override
  void dispose() {
    VideoSession.instance.stopInline(_cell);
    super.dispose();
  }

  void _tap() {
    final open = widget.onOpen;
    if (open == null) return;
    if (Prefs.instance.inlineVideo) {
      _play();
    } else {
      open();
    }
  }

  Future<void> _play() async {
    final result = await VideoSession.instance.playInline(
      VideoClip(url: widget.media.url, coverUrl: widget.media.previewUrl, statusId: widget.statusId),
      _cell,
    );
    // Only fall back to the full page on an actual playback failure; cancellation means the reader
    // already moved to another clip or opened the page themselves.
    if (result == InlineStartResult.failed && mounted) widget.onOpen?.call();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: VideoSession.instance,
      builder: (context, _) {
        final controller = VideoSession.instance.controller;
        if (controller == null || !VideoSession.instance.playingIn(_cell)) {
          return _Cell(
            media: widget.media,
            single: widget.single,
            width: widget.width,
            height: widget.height,
            heroTag: widget.heroTag,
            onTap: widget.onOpen == null ? null : _tap,
          );
        }
        return SizedBox(
          width: widget.width,
          height: widget.height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: _InlineVideo(controller: controller, onOpen: widget.onOpen),
          ),
        );
      },
    );
  }
}

class _InlineVideo extends StatelessWidget {
  const _InlineVideo({required this.controller, required this.onOpen});

  final VideoPlayerController controller;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) => Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          if (value.isInitialized) VideoCover(controller: controller),
          if (!value.isInitialized)
            const Center(child: CircularProgressIndicator(color: Colors.white70, strokeWidth: 2.2)),
          Positioned.fill(
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onOpen),
          ),
          Positioned(
            left: 5,
            bottom: 5,
            child: GestureDetector(
              onTap: () {
                if (value.isPlaying) {
                  VideoSession.instance.pause();
                } else {
                  VideoSession.instance.play();
                }
              },
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Icon(
                  value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
