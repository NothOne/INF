import 'package:flutter/material.dart';

import '../../core/chrome.dart';
import '../../core/container_route.dart';
import '../../core/error_text.dart';
import '../../core/haptics.dart';
import '../../core/layout.dart';
import '../../core/models.dart';
import '../../core/parse.dart';
import '../../core/navigation.dart';
import '../../core/session.dart';
import '../../core/status_store.dart';
import '../../core/theme.dart';
import '../../core/touches.dart';
import 'audio_card.dart';
import 'avatar.dart';
import 'common.dart';
import 'compose_options.dart';
import 'image_grid.dart';
import 'inf_icons.dart';
import 'live_card.dart';
import 'rich_text.dart';
import 'status_actions.dart';
import 'status_card_blocks.dart';
import 'status_menu_route.dart';
import 'user_marks.dart';
import 'vote_card.dart';

/// One post, in a list or at the top of its own page. The card is the shared element between those
/// two places: the same widget grows into the detail page instead of a page sliding over a list.
class StatusCard extends StatefulWidget {
  const StatusCard({
    super.key,
    required this.status,
    this.detail = false,
    this.interactive = true,
    this.heroScope,
    this.enableImageHeroes = true,
    this.onOpenStatus,
    this.onOpenUser,
    this.onOpenTopic,
    this.onOpenUrl,
    this.onOpenMedia,
    this.onToggleLike,
    this.onRepost,
    this.onComment,
    this.onLongImage,
    this.onDeleted,
  });

  final Status status;
  final bool detail;
  final bool interactive;
  final String? heroScope;
  final bool enableImageHeroes;
  final ValueChanged<String>? onOpenStatus;
  final ValueChanged<String>? onOpenUser;
  final ValueChanged<String>? onOpenTopic;
  final ValueChanged<String>? onOpenUrl;
  final void Function(List<Media> media, int index, String? heroTag)? onOpenMedia;
  final VoidCallback? onToggleLike;
  final void Function(BuildContext anchor)? onRepost;
  final void Function(BuildContext anchor)? onComment;
  final VoidCallback? onLongImage;
  final VoidCallback? onDeleted;

  @override
  State<StatusCard> createState() => _StatusCardState();
}

class _StatusCardState extends State<StatusCard> {
  bool _expanded = false;
  bool _loadingLong = false;
  ({String text, Map<String, WeiboLink> links})? _long;
  int _longEdit = 0;

  @override
  void initState() {
    super.initState();
    StatusStore.instance.seedIfAbsent(widget.status);
  }

  @override
  void didUpdateWidget(covariant StatusCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status.id != widget.status.id) {
      _expanded = false;
      _loadingLong = false;
      _long = null;
      _longEdit = 0;
    }
  }

  /// Opens this post's own page, which grows out of the card. On a phone the page's copy of the
  /// card starts exactly over this one, below the status bar and the page's toolbar. Beside the
  /// rail the card is laid out narrower than the full-screen page, so its text wraps differently
  /// and no copy can cover it: the page grows out of the card's shape instead.
  void _openSelf(String id) {
    final open = widget.onOpenStatus;
    if (open == null) return;
    if (WindowClass.of(context).wide) {
      ContainerOrigin.capture(context, radius: 12, color: Theme.of(context).colorScheme.surface);
    } else {
      final view = View.of(context);
      ContainerOrigin.capture(context, alignTop: view.padding.top / view.devicePixelRatio + kToolbarHeight);
    }
    open(id);
  }

  /// The detail page shows the whole of a long post, and the feed only has its first six lines.
  /// Asking on the way down of the finger gives that request the head start of the tap, so the
  /// page can open on the full text instead of growing taller mid-animation as it arrives. Never
  /// on sight or on scroll: a list would send one request per post it passes.
  void _prefetch(Status status) {
    if (widget.detail || !status.isLongText) return;
    StatusStore.instance.longText(status.id).ignore();
  }

  Future<void> _toggleExpanded(Status status) async {
    if (_expanded) {
      Haptic.selection.play();
      setState(() => _expanded = false);
      return;
    }
    if (_loadingLong) return;
    final cached = (_long != null && _longEdit == status.editCount)
        ? _long
        : StatusStore.instance.longTextNow(status.id);
    if (cached != null) {
      Haptic.selection.play();
      setState(() {
        _long = cached;
        _longEdit = status.editCount;
        _expanded = true;
      });
      return;
    }
    Haptic.selection.play();
    setState(() => _loadingLong = true);
    try {
      final fetched = await StatusStore.instance.longText(status.id);
      if (!mounted || widget.status.id != status.id) return;
      if (fetched != null) {
        final mergedLinks = StatusStore.mergeLongTextLinks(status.links, fetched.links);
        StatusStore.instance.remember(
          status.copyWith(text: fetched.text, links: mergedLinks),
          notify: false,
        );
      }
      setState(() {
        _long = fetched;
        _longEdit = status.editCount;
        _expanded = true;
        _loadingLong = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadingLong = false);
      showMessage(context, friendlyError(error));
    }
  }

  /// A 「…的微博视频」 link in the text is the video the post already carries: it plays here
  /// instead of opening the video's web page.
  ValueChanged<String>? _urlHandler(Status status, [Map<String, WeiboLink>? links]) {
    final open = widget.onOpenUrl;
    final openMedia = widget.onOpenMedia;
    if (open == null) return null;
    final activeLinks = links ?? status.links;
    return (url) {
      final index = status.media.indexWhere((media) => media.kind == MediaKind.video);
      final kind = activeLinks[url]?.kind;
      if (openMedia != null && index >= 0 && kind == LinkKind.video) {
        openMedia(status.media, index, null);
      } else if (kind == LinkKind.place && status.place != null) {
        openPlace(context, status.place!);
      } else {
        open(url);
      }
    };
  }

  Future<void> _toggleLike(Status status) async {
    if (widget.onToggleLike != null) {
      widget.onToggleLike!();
      return;
    }
    final message = await StatusStore.instance.toggleLike(status);
    if (mounted) showMessage(context, message);
  }

  Future<void> _toggleFavorite(Status status) async {
    final message = await StatusStore.instance.toggleFavorite(status);
    if (mounted) showMessage(context, message);
  }

  /// Opens the post's menu from where the finger went down. All three styles share this, and each
  /// draws the panel itself.
  ///
  /// The menu grows out of the press point rather than out of the card: a card is as wide as the
  /// screen, so growing out of it read as a slab collapsing into the middle instead of a menu
  /// opening under the finger.
  Future<void> _openMenu(Status status) async {
    if (Touches.multiTouch) return;
    Haptic.longPress.play();
    final point = Touches.lastDown;
    await showStatusMenu(
      context,
      status,
      anchor: context,
      origin: point == null ? null : menuOriginAt(point),
      originRadius: 10,
      onLongImage: widget.onLongImage,
      onDeleted: widget.onDeleted,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      // Only this post: a like anywhere else in the list must not rebuild this card.
      animation: StatusStore.instance.of([widget.status.id, if (widget.status.repostOf != null) widget.status.repostOf!.id]),
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final status = StatusStore.instance.apply(widget.status);
    final long = (_long != null && _longEdit == status.editCount)
        ? _long
        : StatusStore.instance.longTextNow(status.id);
    final expanded = widget.detail || _expanded;
    final displayText = (expanded && long != null) ? long.text : status.text;
    final displayLinks = (expanded && long != null)
        ? StatusStore.mergeLongTextLinks(status.links, long.links)
        : status.links;
    final scheme = Theme.of(context).colorScheme;
    final card = Material(
      color: scheme.surface,
      child: Stack(
        children: [
          Positioned.fill(
            child: InkWell(
              onTapDown: widget.detail ? null : (_) => _prefetch(status),
              onTap: widget.detail ? null : () => _openSelf(status.id),
              onLongPress: () => _openMenu(status),
              enableFeedback: false,
              child: const SizedBox.expand(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Header(
                status: status,
                detail: widget.detail,
                interactive: widget.interactive,
                onOpenUser: widget.onOpenUser,
              ),
              const SizedBox(height: 9),
              // A birthday or medal post is only its card; an empty line would leave a gap.
              if (displayText.trim().isNotEmpty || status.isLongText)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: widget.detail ? null : (_) => _prefetch(status),
                onTap: widget.detail ? null : () => _openSelf(status.id),
                onLongPress: () => _openMenu(status),
                child: () {
                  RichStatusText richText(bool isExpanded) {
                    final links = isExpanded && long != null ? displayLinks : status.links;
                    return RichStatusText(
                      text: isExpanded && long != null ? long.text : status.text,
                      links: links,
                      style: Theme.of(context).textTheme.bodyLarge,
                      maxLines: isExpanded ? 1000 : (status.isLongText ? 6 : 1000),
                      onMention: widget.onOpenUser,
                      onTopic: widget.onOpenTopic,
                      onUrl: _urlHandler(status, links),
                      inlineImages: status.repostOf == null,
                      onOpenImages: widget.onOpenMedia == null
                          ? null
                          : (images, index, tag) => widget.onOpenMedia!(images, index, tag),
                    );
                  }

                  if (!status.isLongText) return richText(expanded);
                  return CollapsibleStatusText(
                    itemId: status.id,
                    expanded: expanded,
                    collapsedChild: richText(false),
                    expandedChild: richText(true),
                  );
                }(),
              ),
              if (status.isLongText && !widget.detail && widget.interactive)
                StatusExpandToggle(
                  expanded: _expanded,
                  loading: _loadingLong,
                  onTapDown: _expanded || _loadingLong ? null : () => _prefetch(status),
                  onTap: () => _toggleExpanded(status),
                ),
              if (status.live != null) ...[
                const SizedBox(height: 9),
                LiveCard(live: status.live!, interactive: widget.interactive),
              ],
              if (status.audio != null) ...[
                const SizedBox(height: 9),
                AudioCard(audio: status.audio!, statusId: status.id),
              ],
              if (status.article != null) ...[
                const SizedBox(height: 9),
                ArticleCard(article: status.article!, onOpen: () => widget.onOpenUrl?.call(status.article!.url)),
              ],
              if (status.vote != null || status.hasVote) ...[
                const SizedBox(height: 9),
                VoteCard(
                  status: status,
                  interactive: widget.interactive,
                  onOpenUrl: widget.onOpenUrl,
                ),
              ],
              if (status.card != null && !(status.vote != null && status.card!.kind == LinkKind.vote)) ...[
                const SizedBox(height: 9),
                LinkCardView(card: status.card!, onOpen: () => openStatusCard(context, status, widget.onOpenUrl)),
              ],
              if (status.media.isNotEmpty) ...[
                const SizedBox(height: 9),
                StatusImageGrid(
                  media: status.media,
                  statusId: widget.heroScope ?? status.id,
                  onOpen: widget.onOpenMedia ?? (a, b, c) {},
                  enabled: widget.onOpenMedia != null,
                  heroEnabled: widget.enableImageHeroes,
                  maxItems: widget.detail ? null : 9,
                ),
              ],
              if (status.repostOf != null) ...[
                const SizedBox(height: 9),
                StatusRepostBlock(
                  original: status.repostOf!,
                  heroScope: widget.heroScope,
                  detail: widget.detail,
                  interactive: widget.interactive,
                  onOpen: () => widget.onOpenStatus?.call(status.repostOf!.id),
                  onOpenUser: widget.onOpenUser,
                  onOpenTopic: widget.onOpenTopic,
                  onOpenUrl: _urlHandler(status.repostOf!),
                  onOpenMedia: widget.onOpenMedia,
                  heroEnabled: widget.enableImageHeroes,
                ),
              ],
              if (status.place != null) ...[
                const SizedBox(height: 7),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onOpenUrl == null ? null : () => openPlace(context, status.place!),
                  child: Row(
                    children: [
                      Icon(Icons.place_outlined, size: 15, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          status.place!.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 2),
              _ActionBar(
                status: status,
                onToggleLike: () => _toggleLike(status),
                onToggleFavorite: widget.interactive ? () => _toggleFavorite(status) : null,
                onRepost: widget.onRepost,
                onComment: widget.onComment,
              ),
            ],
          ),
        ),
        ],
      ),
    );
    return card;
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.status,
    required this.detail,
    required this.interactive,
    this.onOpenUser,
  });

  final Status status;
  final bool detail;
  final bool interactive;
  final ValueChanged<String>? onOpenUser;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final author = status.author;
    final time = relativeTime(status.createdAt);
    final source = (status.source == null || status.source!.isEmpty) ? time : '$time 来自 ${status.source}';
    final region = status.region?.trim() ?? '';
    final own = author.id.isNotEmpty && author.id == Session.instance.uid;
    final visLabel = own ? visibilityLabelOf(status.visibleType) : null;
    final subtitleStyle = Theme.of(context).textTheme.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          fontSize: 11.5,
        );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        GestureDetector(
          onTap: () => onOpenUser?.call(author.id),
          child: Avatar(
            url: author.avatarUrl,
            size: 40,
            verified: author.verified,
            verifiedBadge: author.verifiedBadge,
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: GestureDetector(
                            onTap: () => onOpenUser?.call(author.id),
                            child: Text(
                              author.screenName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall?.copyWith(fontSize: 15.5),
                            ),
                          ),
                        ),
                        if (author.vip != null) ...[
                          const SizedBox(width: 5),
                          VipMark(vip: author.vip!, height: 13.5),
                        ],
                      ],
                    ),
                  ),
                  if (status.pinned) ...[
                    const SizedBox(width: 6),
                    const InfPinBadge(outlined: true),
                  ],
                  if (visLabel != null) ...[
                    const SizedBox(width: 6),
                    _VisibilityPill(
                      status: status,
                      label: visLabel,
                      interactive: interactive,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  // A long client name gives way; the region always shows.
                  Flexible(
                    child: Text(source, maxLines: 1, overflow: TextOverflow.ellipsis, style: subtitleStyle),
                  ),
                  if (region.isNotEmpty) Text(' · $region', maxLines: 1, style: subtitleStyle),
                  // Weibo's own marker: the words have been changed since they went out, and the
                  // post's menu offers 查看编辑记录 from the same count.
                  if (status.editCount > 0) Text(' · 已编辑', maxLines: 1, style: subtitleStyle),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _VisibilityPill extends StatelessWidget {
  const _VisibilityPill({
    required this.status,
    required this.label,
    required this.interactive,
  });

  final Status status;
  final String label;
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final restricted = status.visibleType != 0;
    final fg = restricted ? scheme.primary : scheme.onSurfaceVariant;
    final bg = restricted
        ? InfChrome.of(context).fill(scheme, scheme.primaryContainer, 0.55)
        : InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.65);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: interactive ? () => modifyStatusVisibility(context, status) : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(visibilityIcon(PostVisibility.fromCode(status.visibleType)), size: 13, color: fg),
            const SizedBox(width: 3),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: fg,
                    fontSize: 11,
                    fontWeight: restricted ? FontWeight.w500 : FontWeight.w400,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}


class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.status,
    required this.onToggleLike,
    this.onToggleFavorite,
    this.onRepost,
    this.onComment,
  });

  final Status status;
  final VoidCallback onToggleLike;
  final VoidCallback? onToggleFavorite;
  final void Function(BuildContext anchor)? onRepost;
  final void Function(BuildContext anchor)? onComment;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _ActionItem(
            iconBuilder: (color) => InfRepostIcon(size: 18, color: color),
            label: '转发',
            count: status.repostsCount,
            active: false,
            onTap: onRepost,
          ),
        ),
        Expanded(
          child: _ActionItem(
            iconBuilder: (color) => InfCommentIcon(size: 18, color: color),
            label: '评论',
            count: status.commentsCount,
            active: false,
            onTap: onComment,
          ),
        ),
        Expanded(
          child: _ActionItem(
            iconBuilder: (color) => InfLikeIcon(liked: status.liked, size: 18, color: color),
            label: '赞',
            count: status.likesCount,
            active: status.liked,
            onTap: (_) => onToggleLike(),
          ),
        ),
        Expanded(
          child: _ActionItem(
            iconBuilder: (color) => InfFavoriteIcon(favorited: status.favorited, size: 18, color: color),
            label: '收藏',
            count: 0,
            active: status.favorited,
            onTap: onToggleFavorite == null ? null : (_) => onToggleFavorite!(),
          ),
        ),
      ],
    );
  }
}

class _ActionItem extends StatefulWidget {
  const _ActionItem({
    required this.iconBuilder,
    required this.label,
    required this.count,
    required this.active,
    this.onTap,
  });

  final Widget Function(Color? color) iconBuilder;
  final String label;
  final int count;
  final bool active;

  /// Given the item's own context, so what it opens can grow out of this button rather than out of
  /// the page that holds it.
  final void Function(BuildContext anchor)? onTap;

  @override
  State<_ActionItem> createState() => _ActionItemState();
}

class _ActionItemState extends State<_ActionItem> {
  bool _popped = false;

  Future<void> _tap() async {
    final onTap = widget.onTap;
    if (onTap == null) return;
    setState(() => _popped = true);
    Future<void>.delayed(const Duration(milliseconds: 150), () {
      if (mounted) setState(() => _popped = false);
    });
    onTap(context);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = widget.active ? scheme.primary : scheme.onSurfaceVariant;
    final text = widget.count > 0 ? compactCount(widget.count) : widget.label;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: widget.onTap == null ? null : _tap,
      child: SizedBox(
        height: 36,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              scale: _popped ? 1.28 : 1,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutBack,
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: color),
                duration: const Duration(milliseconds: 160),
                builder: (context, value, child) => widget.iconBuilder(value),
              ),
            ),
            const SizedBox(width: 5),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 170),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(begin: const Offset(0, 0.35), end: Offset.zero).animate(animation),
                  child: child,
                ),
              ),
              child: Text(
                text,
                key: ValueKey(text),
                style: widget.count > 0
                    ? infDisplayStyle(
                        Theme.of(context).textTheme.labelLarge,
                        color: color,
                        fontWeight: FontWeight.w600,
                      )
                    : Theme.of(context).textTheme.labelLarge?.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}