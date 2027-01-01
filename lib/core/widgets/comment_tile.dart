import 'package:flutter/material.dart';

import '../../core/chrome.dart';
import '../../core/comment_store.dart';
import '../../core/container_route.dart';
import '../../core/haptics.dart';
import '../../core/image_url.dart';
import '../../core/models.dart';
import '../../core/navigation.dart' show openCompose, openCopyText, openWeb;
import '../../core/parse.dart';
import '../../core/session.dart';
import '../../core/share.dart' show commentReportLink, commentRepostText;
import '../../core/status_store.dart';
import '../../core/theme.dart';
import 'avatar.dart';
import 'common.dart';
import 'inf_icons.dart';
import 'rich_text.dart';
import 'smart_image.dart';
import 'status_actions.dart';
import 'status_menu_route.dart';
import 'user_marks.dart';
import 'viewer_hero.dart';

/// Pictures in [comment] that its text does not already link to: those the text links are drawn as
/// 查看图片 next to the text, so listing them again would repeat the same picture twice.
List<(int, Media)> unlinkedPictures(Comment comment) {
  final linked = inlineImageUrls(comment.text).map(sanitizeImageUrl).toSet();
  return [
    for (final (index, image) in comment.images.indexed)
      if (!linked.contains(sanitizeImageUrl(image.url)) && !linked.contains(sanitizeImageUrl(image.previewUrl)))
        (index, image),
  ];
}

/// One comment, wherever it is drawn: the discussion under a post, a reply thread, a notification.
///
/// It knows nothing about which list it is in. Everything that acts on the comment is a callback,
/// so the page decides whether a reply goes to this comment's thread or to the one it is already in.
class CommentTile extends StatelessWidget {
  const CommentTile({
    super.key,
    required this.comment,
    required this.onOpenUser,
    required this.onOpenTopic,
    required this.onOpenUrl,
    required this.onOpenFloor,
    required this.onReply,
    required this.onOpenImage,
    this.postAuthorId,
    this.showReplies = true,
    this.onTap,
    this.onLongPress,
    this.awaitable = false,
  });

  final Comment comment;
  final ValueChanged<String> onOpenUser;
  final ValueChanged<String> onOpenTopic;
  final ValueChanged<String> onOpenUrl;
  final VoidCallback onOpenFloor;
  final void Function(BuildContext anchor) onReply;
  final void Function(List<Media> images, int index, String? heroTag) onOpenImage;
  /// Author id of the post this comment belongs to, used to draw the 「博主」 mark when Weibo's
  /// `comment_badge` omits it (common on top-level comments and locally pending comments).
  final String? postAuthorId;
  /// Off where the replies are listed in full right below, as on the floor page.
  final bool showReplies;
  final void Function(BuildContext anchor)? onTap;
  final void Function(BuildContext anchor, Offset globalPosition)? onLongPress;

  /// One of this device's own comments, shown before the server has returned it: the reply and the
  /// like that would act on an id the server does not know yet are left out, and it says so.
  final bool awaitable;

  static final RegExp _alreadyReplyPrefix = RegExp(r'^回复\s*@?');

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      // Only this comment: liking the post or another comment must not rebuild this row.
      animation: StatusStore.instance.of([comment.id]),
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final time = relativeTime(comment.createdAt);
    final meta = awaitable
        ? '刚刚'
        : (comment.region == null || comment.region!.isEmpty ? time : '$time · ${comment.region}');
    final answered = comment.replyTo?.screenName;
    final hasPrefix = _alreadyReplyPrefix.hasMatch(comment.text.trimLeft());
    final body = (answered == null || answered.isEmpty || hasPrefix)
        ? comment.text
        : '回复 $answered：${comment.text}';
    final pendingReplies = showReplies ? CommentStore.instance.pendingRepliesFor(comment.id) : const <Comment>[];
    final visibleReplies = [
      for (final reply in comment.replies)
        if (!CommentStore.instance.isDeleted(reply.id)) reply,
    ];
    final existingIds = {for (final reply in visibleReplies) reply.id};
    final extraReplies = [for (final reply in pendingReplies) if (!existingIds.contains(reply.id)) reply];
    final hasInlineReplies = showReplies && (extraReplies.isNotEmpty || visibleReplies.isNotEmpty);
    final isPostAuthor = postAuthorId != null && postAuthorId!.isNotEmpty && comment.author.id == postAuthorId;
    final hasBloggerBadge = comment.badges.any((badge) => badge.name == 'blogger');
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // The row's own context is the anchor its card grows out of and returns into.
      onTap: onTap == null ? null : () => onTap!(context),
      onLongPressStart: onLongPress == null
          ? null
          : (details) {
              Haptic.longPress.play();
              onLongPress!(context, details.globalPosition);
            },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: awaitable ? null : () => onOpenUser(comment.author.id),
              child: Avatar(
                url: comment.author.avatarUrl,
                size: 36,
                verified: comment.author.verified,
                verifiedBadge: comment.author.verifiedBadge,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: GestureDetector(
                          onTap: awaitable ? null : () => onOpenUser(comment.author.id),
                          child: Text(
                            comment.author.screenName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontSize: 14),
                          ),
                        ),
                      ),
                      if (comment.author.gender != null) ...[
                        const SizedBox(width: 4),
                        GenderMark(female: comment.author.gender == 'f'),
                      ],
                      // Unify 「博主」 across top-level comments, inline reply previews, and floor
                      // threads using the same local pill instead of mixing Weibo's image badge
                      // with our pill when endpoints omit `comment_badge`.
                      if (isPostAuthor || hasBloggerBadge) ...[
                        const SizedBox(width: 5),
                        const _AuthorBadge(),
                      ],
                      // 金粉 / 铁粉 / 钻粉: Weibo's own pictures, drawn slightly taller than the
                      // name because the PNG assets carry transparent top/bottom padding.
                      for (final badge in comment.badges)
                        if (badge.name != 'blogger') ...[
                          const SizedBox(width: 5),
                          SmartImage(
                            url: badge.url,
                            width: 22 * badge.aspect,
                            height: 22,
                            fit: BoxFit.contain,
                            placeholderColor: Colors.transparent,
                          ),
                        ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  RichStatusText(
                    text: body,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14.5),
                    onMention: onOpenUser,
                    onTopic: onOpenTopic,
                    onUrl: onOpenUrl,
                    inlineImages: comment.images.isEmpty,
                    onOpenImage: (url, tag) => onOpenImage([Media.image(url)], 0, tag),
                  ),
                  if (comment.images.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _CommentImages(
                      images: comment.images,
                      commentId: comment.id,
                      onOpen: onOpenImage,
                    ),
                  ],
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          meta,
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                      if (!awaitable)
                        Builder(
                          builder: (buttonContext) => Tooltip(
                            message: '回复',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(13),
                              onTap: () => onReply(buttonContext),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minWidth: 42, minHeight: 26),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 7),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      InfCommentIcon(
                                        size: 14,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (!awaitable) _CommentLikeButton(comment: comment),
                    ],
                  ),
                  if (hasInlineReplies) ...[
                    const SizedBox(height: 6),
                    _InlineReplies(
                      comment: comment,
                      extraReplies: extraReplies,
                      postAuthorId: postAuthorId,
                      onTap: onOpenFloor,
                      onOpenImage: onOpenImage,
                      onOpenUser: onOpenUser,
                      onOpenTopic: onOpenTopic,
                      onOpenUrl: onOpenUrl,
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

class _CommentLikeButton extends StatelessWidget {
  const _CommentLikeButton({required this.comment});

  final Comment comment;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // No listener of its own: the tile above already listens for this comment's id and rebuilds
    // with it, so a second subscription here would only double the wakeups.
    final current = StatusStore.instance.applyComment(comment);
    final color = current.liked ? scheme.primary : scheme.onSurfaceVariant;
    return InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: () async {
            final failure = await StatusStore.instance.toggleCommentLike(comment);
            if (failure != null && context.mounted) showMessage(context, failure);
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 42, minHeight: 26),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  InfLikeIcon(liked: current.liked, size: 14, color: color),
                  if (current.likesCount > 0) ...[
                    const SizedBox(width: 3),
                    Text(
                      compactCount(current.likesCount),
                      style: infDisplayStyle(
                        Theme.of(context).textTheme.labelSmall,
                        color: color,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
  }
}

class _CommentImages extends StatelessWidget {
  const _CommentImages({required this.images, required this.commentId, required this.onOpen});

  final List<Media> images;
  final String commentId;
  final void Function(List<Media> images, int index, String? heroTag) onOpen;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < images.length && i < 3; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onOpen(images, i, 'comment-$commentId-$i'),
            child: ViewerHero(
              tag: 'comment-$commentId-$i',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 86,
                  height: 86,
                  child: SmartImage(
                    url: images[i].previewUrl,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _AuthorBadge extends StatelessWidget {
  const _AuthorBadge({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 4.5 : 5.5, vertical: compact ? 1 : 1.5),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(compact ? 4.5 : 5.5),
      ),
      child: Text(
        '博主',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onPrimaryContainer,
              fontSize: compact ? 9.5 : 10.5,
              fontWeight: FontWeight.w700,
              height: 1.15,
            ),
      ),
    );
  }
}

class _InlineReplies extends StatelessWidget {
  const _InlineReplies({
    required this.comment,
    required this.extraReplies,
    this.postAuthorId,
    required this.onTap,
    required this.onOpenImage,
    required this.onOpenUser,
    required this.onOpenTopic,
    required this.onOpenUrl,
  });

  final Comment comment;
  final List<Comment> extraReplies;
  final String? postAuthorId;
  final VoidCallback onTap;
  final void Function(List<Media> images, int index, String? heroTag) onOpenImage;
  final ValueChanged<String> onOpenUser;
  final ValueChanged<String> onOpenTopic;
  final ValueChanged<String> onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = [
      for (final reply in comment.replies)
        if (!CommentStore.instance.isDeleted(reply.id)) reply,
    ];
    final deletedInline = comment.replies.length - visible.length;
    final combined = [...extraReplies, ...visible];
    final shown = combined.take(3).toList();
    final total = (comment.repliesCount + extraReplies.length - deletedInline).clamp(shown.length, 1 << 30);
    final fill = InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.58);
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 13.5, height: 1.42);
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            ContainerOrigin.capture(context, radius: 8, color: fill);
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final reply in shown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: _ReplyPreview(
                      reply: reply,
                      isPostAuthor: (postAuthorId != null && postAuthorId!.isNotEmpty && reply.author.id == postAuthorId) ||
                          reply.badges.any((badge) => badge.name == 'blogger'),
                      style: style,
                      onOpenImage: onOpenImage,
                      onOpenUser: onOpenUser,
                      onOpenTopic: onOpenTopic,
                      onOpenUrl: onOpenUrl,
                    ),
                  ),
                if (total > shown.length)
                  Text(
                    '共${compactCount(total)}条回复 >',
                    style: style?.copyWith(color: scheme.primary),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One line of the preview. A link, mention or topic opens what it names, like it does in the
/// comment above; a tap anywhere else still reaches the [InkWell] that opens the floor.
class _ReplyPreview extends StatelessWidget {
  const _ReplyPreview({
    required this.reply,
    required this.isPostAuthor,
    required this.style,
    required this.onOpenImage,
    required this.onOpenUser,
    required this.onOpenTopic,
    required this.onOpenUrl,
  });

  final Comment reply;
  final bool isPostAuthor;
  final TextStyle? style;
  final void Function(List<Media> images, int index, String? heroTag) onOpenImage;
  final ValueChanged<String> onOpenUser;
  final ValueChanged<String> onOpenTopic;
  final ValueChanged<String> onOpenUrl;

  void _open(String url, String? tag) {
    final target = sanitizeImageUrl(url);
    final index = reply.images.indexWhere(
      (image) => sanitizeImageUrl(image.url) == target || sanitizeImageUrl(image.previewUrl) == target,
    );
    if (index < 0) {
      onOpenImage([Media.image(url)], 0, tag);
    } else {
      onOpenImage(reply.images, index, tag);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // A picture the text already links is drawn as 查看图片 there; listing it again would repeat it.
    final extra = unlinkedPictures(reply);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RichStatusText(
          prefix: TextSpan(
            children: [
              TextSpan(text: reply.author.screenName, style: TextStyle(color: scheme.primary)),
              if (isPostAuthor)
                const WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: _AuthorBadge(compact: true),
                  ),
                ),
              TextSpan(text: '：', style: TextStyle(color: scheme.primary)),
            ],
          ),
          text: reply.text,
          style: style,
          maxLines: 2,
          inlineImages: false,
          onMention: onOpenUser,
          onTopic: onOpenTopic,
          onUrl: onOpenUrl,
          onOpenImage: _open,
        ),
        if (extra.isNotEmpty)
          Wrap(
            spacing: 14,
            children: [
              for (final (index, _) in extra)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onOpenImage(reply.images, index, 'link-img-reply-${reply.id}-$index'),
                  child: ViewerHero(
                    tag: 'link-img-reply-${reply.id}-$index',
                    child: InlineLinkLabel(
                      icon: Icons.image_outlined,
                      leading: InfImageGlyph(size: 13, color: scheme.primary),
                      label: '查看图片',
                      style: style?.copyWith(fontSize: 13),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// The card a long press on a comment opens: 复制, 回复, 转发, 点赞 and 投诉, vertically centred on the
/// press point when [pointer] is supplied.
///
/// [status] is the post the comment is under: a repost of a comment forwards the post, and the
/// pre-filled text names the comment, its thread ([rootComment]) and the post.
Future<void> showCommentActions(
  BuildContext context, {
  required Comment comment,
  required Status status,
  Comment? rootComment,
  String? rootId,
  required VoidCallback onReply,
  VoidCallback? onDeleted,
  BuildContext? anchor,
  Offset? pointer,
}) {
  // Read when the menu opens, so the row says what a tap will do from the state on screen.
  final liked = StatusStore.instance.applyComment(comment).liked;
  final uid = Session.instance.uid;
  final own = uid != null && comment.author.id == uid;
  final canDelete =
      !CommentStore.instance.isPending(comment) && (own || (uid != null && status.author.id == uid));
  return showGlassActions(
    context,
    anchor: anchor ?? context,
    origin: pointer == null ? null : menuOriginAt(pointer),
    originRadius: pointer == null ? 14 : 10,
    placement: pointer == null ? StatusMenuPlacement.centred : StatusMenuPlacement.atPointer,
    actions: [
      StatusAction(
        icon: Icons.copy_rounded,
        label: '复制',
        run: () async => openCopyText(
          context,
          text: comment.text,
          title: '复制评论',
        ),
      ),
      StatusAction(
        icon: Icons.chat_bubble_outline_rounded,
        label: '回复',
        run: () async => onReply(),
      ),
      StatusAction(
        icon: Icons.repeat_rounded,
        label: '转发',
        run: () async => openCompose(
          context,
          type: DraftType.repost,
          statusId: status.id,
          initialText: commentRepostText(comment, status, rootComment: rootComment),
        ),
      ),
      StatusAction(
        icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        label: liked ? '取消赞' : '点赞',
        run: () async {
          final failure = await StatusStore.instance.toggleCommentLike(comment);
          if (failure != null && context.mounted) showMessage(context, failure);
        },
      ),
      if (canDelete)
        StatusAction(
          icon: Icons.delete_outline_rounded,
          label: '删除评论',
          destructive: true,
          startsGroup: true,
          run: () => _confirmDeleteComment(
            context,
            comment: comment,
            status: status,
            rootId: rootId,
            onDeleted: onDeleted,
          ),
        ),
      // Nothing to 投诉 on something this device wrote.
      if (!own)
        StatusAction(
          icon: Icons.flag_outlined,
          label: '投诉',
          destructive: true,
          startsGroup: !canDelete,
          run: () async => openWeb(context, commentReportLink(comment.id)),
        ),
    ],
  );
}

Future<void> _confirmDeleteComment(
  BuildContext context, {
  required Comment comment,
  required Status status,
  String? rootId,
  VoidCallback? onDeleted,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('删除这条评论？'),
      content: const Text('删除后不可恢复。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
            foregroundColor: Theme.of(dialogContext).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final failure = await CommentStore.instance.delete(
    comment: comment,
    status: status,
    rootId: rootId,
  );
  if (!context.mounted) return;
  if (failure != null) {
    showMessage(context, failure);
  } else {
    onDeleted?.call();
    showMessage(context, '已删除评论');
  }
}

/// Brief subtle tint drawn behind a comment jumped to from a notification, fading away after a
/// short pause so the target stands out without lingering permanently.
class CommentHighlightFlash extends StatefulWidget {
  const CommentHighlightFlash({super.key, required this.child});

  final Widget child;

  @override
  State<CommentHighlightFlash> createState() => _CommentHighlightFlashState();
}

class _CommentHighlightFlashState extends State<CommentHighlightFlash> {
  bool _lit = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Future<void>.delayed(const Duration(milliseconds: 1400), () {
        if (mounted) setState(() => _lit = false);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final tint = Theme.of(context).colorScheme.primaryContainer;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 650),
      curve: Curves.easeOutCubic,
      color: _lit ? tint.withValues(alpha: 0.45) : tint.withValues(alpha: 0),
      child: widget.child,
    );
  }
}
