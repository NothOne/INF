import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show GrowthDirection, RenderAbstractViewport, RenderSliver;

import '../../core/api.dart';
import '../../core/chrome.dart';
import '../../core/container_route.dart';
import '../../core/error_text.dart';
import '../../core/haptics.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/navigation.dart';
import '../../core/status_store.dart';
import 'audio_card.dart';
import 'common.dart';
import 'image_grid.dart';
import 'live_card.dart';
import 'rich_text.dart';
import 'smart_image.dart';
import 'vote_card.dart';

/// The pieces a post can carry under its words: an article, a link card (or a birthday banner), and
/// — when the post is a repost — the post it quotes.
///
/// They used to live inside `status_card.dart` with the card, its header and its action bar; a file
/// that has to be read whole before changing any one of them. Each is drawn by the card and by
/// nothing else, but each is a different kind of thing, so each is findable by name now.

class ArticleCard extends StatelessWidget {
  const ArticleCard({super.key, required this.article, required this.onOpen});

  final Article article;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.65),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (article.title.isNotEmpty)
                  Text(
                    article.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                if (article.summary != null && article.summary!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    article.summary!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  '文章',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A card without an address asks weibo.com's copy of the post for it; failing that, the post
/// can still be opened outside. Banners ask first even with one: m.weibo.cn's copy drops the
/// `mid` the birthday page needs, and that page is then empty.
Future<void> openStatusCard(BuildContext context, Status status, ValueChanged<String>? open) async {
  final card = status.card;
  if (card == null || open == null) return;
  if (card.url.isNotEmpty && !card.banner) return open(card.url);
  String? url;
  try {
    url = await WeiboApi.instance.cardUrl(status.id);
  } catch (_) {}
  if (!context.mounted) return;
  url ??= card.url.isEmpty ? null : card.url;
  if (url != null) return open(url);
  await openLinkFallback(context, 'https://m.weibo.cn/detail/${status.id}', title: '没有找到这张卡片的链接');
}

/// A vote, a web page, a group and any other card m.weibo.cn attaches: picture, title, a line of
/// description and what kind of thing it is.
class LinkCardView extends StatelessWidget {
  const LinkCardView({super.key, required this.card, required this.onOpen});

  final LinkCard card;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    if (card.banner) return _banner(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Material(
      color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.65),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Row(
          children: [
            if (card.imageUrl != null)
              SizedBox(
                width: 72,
                height: 72,
                child: SmartImage(url: card.imageUrl, fit: BoxFit.cover),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(card.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                    if (card.summary != null && card.summary!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        card.summary!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(linkKindIcon(card.kind), size: 13, color: scheme.onSurfaceVariant),
                        const SizedBox(width: 3),
                        Text(card.typeLabel, style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Both layers are drawn for a white page, so the card stays white in the dark theme too; the
  /// title goes in the blank band the foreground leaves under its picture.
  Widget _banner(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: LayoutBuilder(
            builder: (context, constraints) => Stack(
              fit: StackFit.expand,
              children: [
                if (card.backgroundUrl != null)
                  SmartImage(url: card.backgroundUrl, fit: BoxFit.cover, placeholderColor: Colors.transparent),
                SmartImage(url: card.imageUrl, fit: BoxFit.cover, placeholderColor: Colors.transparent),
                if (card.title.isNotEmpty)
                  Align(
                    alignment: const Alignment(0, 0.42),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        card.title,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: const Color(0xFF333333),
                          fontSize: constraints.maxWidth * 0.042,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Expands long post text downward and collapses it from the top down toward the bottom edge.
///
/// While collapsing, the enclosing scrollable's offset steps back by the exact height shed on each
/// frame so the 收起/全文 toggle and the posts below stay put under the reader's thumb (clamping
/// cleanly at `minScrollExtent`). Slivers growing in reverse — such as the `above` sliver in the
/// feed's centered `CustomScrollView` — already anchor the bottom automatically and are left alone.
class CollapsibleStatusText extends StatefulWidget {
  const CollapsibleStatusText({
    super.key,
    required this.itemId,
    required this.expanded,
    required this.collapsedChild,
    required this.expandedChild,
  });

  final String itemId;
  final bool expanded;
  final Widget collapsedChild;
  final Widget expandedChild;

  @override
  State<CollapsibleStatusText> createState() => _CollapsibleStatusTextState();
}

class _CollapsibleStatusTextState extends State<CollapsibleStatusText> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this, duration: InfMotion.feedback)
    ..addListener(_onAnimTick)
    ..addStatusListener(_onAnimStatus);

  double? _collapsedHeight;
  double? _collapsedWidth;
  bool _collapsing = false;
  bool _expanding = false;
  bool _startingAnim = false;
  double _animFrom = 0;
  double _animTo = 0;
  double _lastAnimHeight = 0;
  Widget? _frozenExpanded;
  final GlobalKey _measureKey = GlobalKey();
  bool _measureScheduled = false;

  ({double height, double maxWidth})? _measureBox() {
    final box = context.findRenderObject();
    return box is RenderBox && box.hasSize
        ? (height: box.size.height, maxWidth: box.constraints.maxWidth)
        : null;
  }

  bool _inReverseSliver() {
    RenderObject? node = context.findRenderObject();
    while (node != null) {
      if (node is RenderSliver) {
        return node.constraints.growthDirection == GrowthDirection.reverse;
      }
      if (node is RenderAbstractViewport) return false;
      node = node.parent;
    }
    return false;
  }

  void _onAnimTick() {
    if (_startingAnim || !mounted) return;
    if (!_collapsing && !_expanding) return;
    final t = InfMotion.emphasized.transform(_controller.value);
    final nextHeight = lerpDouble(_animFrom, _animTo, t)!;
    final scrollable = Scrollable.maybeOf(context);
    if (_collapsing) {
      final delta = _lastAnimHeight - nextHeight;
      _lastAnimHeight = nextHeight;
      if (delta > 0 && !_inReverseSliver() && scrollable != null && scrollable.position.hasPixels) {
        final position = scrollable.position;
        final target = (position.pixels - delta).clamp(position.minScrollExtent, position.maxScrollExtent);
        if ((target - position.pixels).abs() > 0.01) {
          position.jumpTo(target);
        }
      }
    } else if (_expanding) {
      final delta = nextHeight - _lastAnimHeight;
      _lastAnimHeight = nextHeight;
      // Adjusting before setState means Viewport.performLayout reads the shifted offset AND the
      // expanded extent in the very same pass, keeping the top edge pinned with zero frame drift.
      if (delta > 0 && scrollable != null && scrollable.position.hasPixels) {
        scrollable.position.correctBy(-delta);
      }
    }
    setState(() {});
  }

  void _onAnimStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && (_collapsing || _expanding)) {
      setState(() {
        _collapsing = false;
        _expanding = false;
        _frozenExpanded = null;
      });
    }
  }

  void _startReverseExpand(double from) {
    _collapsing = false;
    _expanding = true;
    _animFrom = from;
    _animTo = from;
    _lastAnimHeight = from;
    _frozenExpanded = null;
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted || !_expanding || !widget.expanded) return;
      final measured = _measureKey.currentContext?.findRenderObject();
      if (measured is! RenderBox || !measured.hasSize || measured.size.height <= from + 1) {
        setState(() => _expanding = false);
        return;
      }
      _animTo = measured.size.height;
      _lastAnimHeight = from;
      _startingAnim = true;
      _controller
        ..duration = InfMotion.feedback
        ..forward(from: 0);
      _startingAnim = false;
      setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant CollapsibleStatusText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemId != widget.itemId) {
      _startingAnim = true;
      _controller.stop();
      _startingAnim = false;
      _collapsing = false;
      _expanding = false;
      _frozenExpanded = null;
      _collapsedHeight = null;
      _collapsedWidth = null;
      return;
    }
    if (!oldWidget.expanded && widget.expanded) {
      final metrics = _measureBox();
      if (!_collapsing && !_expanding && metrics != null) {
        _collapsedHeight = metrics.height;
        _collapsedWidth = metrics.maxWidth;
      }
      final from = metrics?.height;
      if (_collapsing || _expanding) {
        _startingAnim = true;
        _controller.stop();
        _startingAnim = false;
        _collapsing = false;
        _expanding = false;
        _frozenExpanded = null;
      }
      if (from != null && _inReverseSliver()) {
        _startReverseExpand(from);
      }
    } else if (oldWidget.expanded && !widget.expanded) {
      final metrics = _measureBox();
      final from = metrics?.height;
      final width = metrics?.maxWidth;
      if (_expanding) {
        _startingAnim = true;
        _controller.stop();
        _startingAnim = false;
        _expanding = false;
      }
      final to = (_collapsedHeight != null && _collapsedWidth == width) ? _collapsedHeight : null;
      if (from != null && to != null && from > to + 1) {
        _collapsing = true;
        _animFrom = from;
        _animTo = to;
        _lastAnimHeight = from;
        _frozenExpanded = oldWidget.expandedChild;
        _startingAnim = true;
        _controller
          ..duration = InfMotion.feedback
          ..forward(from: 0);
        _startingAnim = false;
      } else {
        _collapsing = false;
        _frozenExpanded = null;
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_collapsing) {
      final t = InfMotion.emphasized.transform(_controller.value);
      final height = lerpDouble(_animFrom, _animTo, t)!;
      return ClipRect(
        child: SizedBox(
          height: height,
          child: OverflowBox(
            alignment: Alignment.bottomLeft,
            minHeight: _animFrom,
            maxHeight: _animFrom,
            child: _frozenExpanded,
          ),
        ),
      );
    }
    if (_expanding) {
      final t = InfMotion.emphasized.transform(_controller.value);
      final height = lerpDouble(_animFrom, _animTo, t)!;
      return ClipRect(
        child: SizedBox(
          height: height,
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minHeight: 0,
            maxHeight: double.infinity,
            child: KeyedSubtree(
              key: _measureKey,
              child: widget.expandedChild,
            ),
          ),
        ),
      );
    }
    return AnimatedSize(
      duration: InfMotion.feedback,
      curve: InfMotion.emphasized,
      alignment: widget.expanded ? Alignment.topLeft : Alignment.bottomLeft,
      child: widget.expanded ? widget.expandedChild : widget.collapsedChild,
    );
  }
}

/// Inline 全文 / 收起 toggle used by both [StatusCard] and [StatusRepostBlock].
class StatusExpandToggle extends StatelessWidget {
  const StatusExpandToggle({
    super.key,
    required this.expanded,
    required this.loading,
    this.onTapDown,
    required this.onTap,
  });

  final bool expanded;
  final bool loading;
  final VoidCallback? onTapDown;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.primary);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: onTapDown == null ? null : (_) => onTapDown!(),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(top: 3, right: 16, bottom: 4),
        child: loading
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.6, color: scheme.primary),
                  ),
                  const SizedBox(width: 5),
                  Text('加载中…', style: style),
                ],
              )
            : Text(expanded ? '收起' : '全文', style: style),
      ),
    );
  }
}

class StatusRepostBlock extends StatefulWidget {
  const StatusRepostBlock({
    super.key,
    required this.original,
    this.heroScope,
    required this.detail,
    this.interactive = true,
    required this.onOpen,
    this.onOpenUser,
    this.onOpenTopic,
    this.onOpenUrl,
    this.onOpenMedia,
    this.heroEnabled = true,
  });

  final Status original;
  final String? heroScope;
  final bool detail;
  final bool interactive;
  final VoidCallback onOpen;
  final ValueChanged<String>? onOpenUser;
  final ValueChanged<String>? onOpenTopic;
  final ValueChanged<String>? onOpenUrl;
  final void Function(List<Media> media, int index, String? heroTag)? onOpenMedia;
  final bool heroEnabled;

  @override
  State<StatusRepostBlock> createState() => _StatusRepostBlockState();
}

class _StatusRepostBlockState extends State<StatusRepostBlock> {
  bool _expanded = false;
  bool _loadingLong = false;
  ({String text, Map<String, WeiboLink> links})? _long;
  int _longEdit = 0;

  @override
  void initState() {
    super.initState();
    _syncCached();
  }

  @override
  void didUpdateWidget(covariant StatusRepostBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.original.id != widget.original.id) {
      _expanded = false;
      _loadingLong = false;
      _long = null;
      _longEdit = 0;
      _syncCached();
    }
  }

  void _syncCached() {
    final cached = StatusStore.instance.longTextNow(widget.original.id);
    if (cached != null) {
      _long = cached;
      _longEdit = widget.original.editCount;
      if (widget.detail) _expanded = true;
    }
  }

  void _prefetch(Status original) {
    if (!original.isLongText) return;
    StatusStore.instance.longText(original.id).ignore();
  }

  Future<void> _toggleExpanded(Status original) async {
    if (_expanded) {
      Haptic.selection.play();
      setState(() => _expanded = false);
      return;
    }
    if (_loadingLong) return;
    final cached = (_long != null && _longEdit == original.editCount)
        ? _long
        : StatusStore.instance.longTextNow(original.id);
    if (cached != null) {
      Haptic.selection.play();
      setState(() {
        _long = cached;
        _longEdit = original.editCount;
        _expanded = true;
      });
      return;
    }
    Haptic.selection.play();
    setState(() => _loadingLong = true);
    try {
      final fetched = await StatusStore.instance.longText(original.id);
      if (!mounted || widget.original.id != original.id) return;
      if (fetched != null) {
        final mergedLinks = StatusStore.mergeLongTextLinks(original.links, fetched.links);
        StatusStore.instance.remember(
          original.copyWith(text: fetched.text, links: mergedLinks),
          notify: false,
        );
      }
      setState(() {
        _long = fetched;
        _longEdit = original.editCount;
        _expanded = true;
        _loadingLong = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadingLong = false);
      showMessage(context, friendlyError(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final original = StatusStore.instance.apply(widget.original);
    final long = (_long != null && _longEdit == original.editCount)
        ? _long
        : StatusStore.instance.longTextNow(original.id);
    final showExpanded = _expanded || (!widget.interactive && widget.detail);
    final displayLinks = (showExpanded && long != null)
        ? StatusStore.mergeLongTextLinks(original.links, long.links)
        : original.links;
    final canToggle = widget.interactive && original.isLongText;
    final scheme = Theme.of(context).colorScheme;
    final prefix = original.author.screenName.isEmpty ? '' : '@${original.author.screenName}：';
    void open() {
      ContainerOrigin.capture(context, radius: 12, color: scheme.surfaceContainerHigh);
      widget.onOpen();
    }

    return SizedBox(
      width: double.infinity,
      child: Material(
        color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.62),
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          children: [
            Positioned.fill(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTapDown: widget.detail ? null : (_) => _prefetch(original),
                onTap: open,
                child: const SizedBox.expand(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: widget.detail ? null : (_) => _prefetch(original),
                    onTap: open,
                    child: () {
                      RichStatusText richText(bool isExpanded) => RichStatusText(
                            text: '$prefix${isExpanded && long != null ? long.text : original.text}',
                            links: isExpanded && long != null ? displayLinks : original.links,
                            style: Theme.of(context).textTheme.bodyMedium,
                            maxLines: isExpanded ? 1000 : (original.isLongText ? 6 : 1000),
                            onMention: widget.onOpenUser,
                            onTopic: widget.onOpenTopic,
                            onUrl: widget.onOpenUrl,
                            inlineImages: true,
                            onOpenImages: widget.onOpenMedia == null
                                ? null
                                : (images, index, tag) => widget.onOpenMedia!(images, index, tag),
                          );
                      if (!original.isLongText) return richText(showExpanded);
                      return CollapsibleStatusText(
                        itemId: original.id,
                        expanded: showExpanded,
                        collapsedChild: richText(false),
                        expandedChild: richText(true),
                      );
                    }(),
                  ),
                  if (canToggle)
                    StatusExpandToggle(
                      expanded: _expanded,
                      loading: _loadingLong,
                      onTapDown: _expanded || _loadingLong ? null : () => _prefetch(original),
                      onTap: () => _toggleExpanded(original),
                    ),
                  if (original.live != null) ...[
                    const SizedBox(height: 8),
                    LiveCard(live: original.live!, interactive: widget.interactive),
                  ],
                  if (original.audio != null) ...[
                    const SizedBox(height: 8),
                    AudioCard(audio: original.audio!, statusId: original.id),
                  ],
                  if (original.article != null) ...[
                    const SizedBox(height: 8),
                    ArticleCard(article: original.article!, onOpen: () => widget.onOpenUrl?.call(original.article!.url)),
                  ],
                  if (original.vote != null || original.hasVote) ...[
                    const SizedBox(height: 8),
                    VoteCard(
                      status: original,
                      interactive: widget.interactive,
                      onOpenUrl: widget.onOpenUrl,
                    ),
                  ],
                  if (original.card != null && !(original.vote != null && original.card!.kind == LinkKind.vote)) ...[
                    const SizedBox(height: 8),
                    LinkCardView(card: original.card!, onOpen: () => openStatusCard(context, original, widget.onOpenUrl)),
                  ],
                  if (original.media.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    StatusImageGrid(
                      media: original.media,
                      statusId: '${widget.heroScope ?? original.id}-repost',
                      onOpen: widget.onOpenMedia ?? (a, b, c) {},
                      enabled: widget.onOpenMedia != null,
                      heroEnabled: widget.heroEnabled,
                      maxItems: widget.detail ? null : 9,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
