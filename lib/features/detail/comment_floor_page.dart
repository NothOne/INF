import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/comment_store.dart';
import '../../core/error_text.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/motion.dart' show RouteTransitionGate;
import '../../core/navigation.dart';
import '../../core/paging.dart';
import '../../core/parse.dart';
import '../../core/share.dart' show commentRepostText;
import '../../core/status_store.dart';
import '../../core/widgets/comment_sheet.dart';
import '../../core/widgets/comment_tile.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/detail_bottom_bar.dart';
import '../../core/widgets/pager_tail.dart';
import '../../core/widgets/refresh.dart';

/// A comment and every reply under it. The comment heads the page, so a reply that only says
/// 「同意」 still reads against what it agrees with.
///
/// It used to live at the bottom of `status_detail_page.dart`, sharing a file with a page it does
/// not talk to. It is its own page — opened from a comment's reply box — so it is its own file.
class CommentFloorPage extends StatefulWidget {
  const CommentFloorPage({
    super.key,
    required this.status,
    required this.commentId,
    this.root,
    this.highlightCommentId,
  });

  /// The post the thread hangs off. Comments and replies are addressed by it, and a reply sent from
  /// here is a reply on this post.
  final Status status;

  final String commentId;

  /// The comment as the list showed it; the thread's own copy replaces it once loaded.
  final Comment? root;

  /// Optional reply (or root comment) to scroll to and briefly highlight when opened from a
  /// notification.
  final String? highlightCommentId;

  @override
  State<CommentFloorPage> createState() => _CommentFloorPageState();
}

class _CommentFloorPageState extends State<CommentFloorPage> {
  static const int _maxHighlightPages = 5;
  final GlobalKey _commentBarKey = GlobalKey();
  final GlobalKey _highlightKey = GlobalKey();
  bool _highlightScrolled = false;
  int _highlightPagesWalked = 1;
  bool _highlightWalkScheduled = false;
  late Comment? _root = widget.root;
  late final PagingController<Comment> _replies = PagingController<Comment>(
    fetch: _fetch,
    id: (comment) => comment.id,
  );

  void _maybeScrollToHighlight() {
    if (_highlightScrolled || widget.highlightCommentId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _highlightScrolled) return;
      final target = _highlightKey.currentContext;
      if (target == null) return;
      _highlightScrolled = true;
      Scrollable.ensureVisible(
        target,
        alignment: 0.25,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _maybeFetchNextForHighlight(List<Comment> loaded) {
    final targetId = widget.highlightCommentId;
    if (targetId == null || targetId == widget.commentId) return;
    if (loaded.any((r) => r.id == targetId)) {
      _maybeScrollToHighlight();
      return;
    }
    if (_highlightWalkScheduled ||
        _replies.loading ||
        _replies.loadingMore ||
        !_replies.hasMore ||
        _replies.moreError != null ||
        _highlightPagesWalked >= _maxHighlightPages) {
      return;
    }
    _highlightWalkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _highlightWalkScheduled = false;
      if (!mounted) return;
      _highlightPagesWalked++;
      await _replies.loadMore();
    });
  }

  @override
  void initState() {
    super.initState();
    _replies.refresh();
  }

  @override
  void dispose() {
    _replies.dispose();
    super.dispose();
  }

  Future<PageResult<Comment>> _fetch(String? cursor) async {
    final (page, root) = await WeiboApi.instance.replyThread(widget.status.id, widget.commentId, cursor);
    if (cursor == null) CommentStore.instance.settleReplies(widget.commentId, loaded: page.items);
    if (root != null) {
      final settle = RouteTransitionGate.waitUntilIdle();
      if (settle != null) await settle;
      if (!mounted) return page;
      // The thread's copy has no inline replies; keep the count the list knew if it has none.
      final known = _root;
      setState(() => _root = known != null && root.repliesCount == 0 ? root.copyWith(repliesCount: known.repliesCount) : root);
    }
    return page;
  }

  Future<void> _reply(BuildContext anchor, Comment comment) async {
    // The thread is [widget.commentId]; what is being answered is [comment]. They are only the same
    // id for a reply to the top-level comment, which is the common case — passing the answered id as
    // both filed a reply to a reply under the wrong comment. [CommentStore] places the sent reply
    // at the top immediately, so reloading the whole thread is unnecessary.
    final bar = _commentBarKey.currentContext;
    await showCommentSheet(
      context,
      anchor: bar ?? anchor,
      foldToAnchor: bar != null,
      originRadius: InfLook.of(context).liquid ? 23 : 20,
      status: widget.status,
      commentId: comment.id,
      rootId: widget.commentId,
      replyToName: comment.author.screenName,
      replyToText: comment.text,
    );
  }

  Widget _tile(Comment comment, {bool root = false, bool awaitable = false}) {
    return CommentTile(
      comment: comment,
      postAuthorId: widget.status.author.id,
      awaitable: awaitable,
      onOpenUser: (uid) => openUser(context, uid),
      onOpenTopic: (name) => openTopic(context, name),
      onOpenUrl: (url) => openLink(context, url),
      onOpenFloor: () {},
      showReplies: false,
      onReply: awaitable ? (_) {} : (anchor) => _reply(anchor, comment),
      onTap: awaitable ? null : (anchor) => _reply(anchor, comment),
      onLongPress: awaitable
          ? null
          : (anchor, point) => showCommentActions(
                context,
                comment: comment,
                status: widget.status,
                // Forwarding a reply quotes the comment it answers and the comment its thread hangs
                // off; the thread's own comment is that second one on this page already, so it is
                // not repeated there.
                rootComment: root || comment.id == _root?.id ? null : _root,
                rootId: root || comment.id == _root?.id ? null : widget.commentId,
                anchor: anchor,
                pointer: point,
                onReply: () => _reply(anchor, comment),
                onDeleted: (root || comment.id == _root?.id) ? () => Navigator.of(context).maybePop() : null,
              ),
      onOpenImage: (images, imageIndex, tag) {
        openImage(context, media: images, index: imageIndex, heroTag: tag);
      },
    );
  }

  Future<void> _toggleRootLike() async {
    final root = _root;
    if (root == null) return;
    final failure = await StatusStore.instance.toggleCommentLike(root);
    if (failure != null && mounted) showMessage(context, failure);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final behind = InfChrome.of(context).extendsBehindBars;
    final root = _root;
    return Scaffold(
      backgroundColor: scheme.surface,
      extendBodyBehindAppBar: behind,
      extendBody: behind,
      appBar: AppBar(title: const Text('评论详情'), flexibleSpace: lookBarBackground(context)),
      bottomNavigationBar: AnimatedBuilder(
        animation: StatusStore.instance.of([widget.commentId]),
        builder: (context, _) {
          final current = root == null ? null : StatusStore.instance.applyComment(root);
          return DetailBottomBar(
            fieldKey: _commentBarKey,
            hint: '回复评论…',
            liked: current?.liked ?? false,
            enabled: root != null,
            onComment: (anchor) {
              if (root != null) _reply(anchor, root);
            },
            onRepost: () {
              if (root == null) return;
              openCompose(
                context,
                type: DraftType.repost,
                statusId: widget.status.id,
                initialText: commentRepostText(root, widget.status),
              );
            },
            onLike: _toggleRootLike,
          );
        },
      ),
      body: AnimatedBuilder(
        animation: Listenable.merge([_replies, CommentStore.instance]),
        builder: (context, _) {
          final pending = CommentStore.instance.pendingRepliesFor(widget.commentId);
          final pendingIds = {for (final reply in pending) reply.id};
          final loaded = [
            for (final reply in _replies.items)
              if (!pendingIds.contains(reply.id) && !CommentStore.instance.isDeleted(reply.id)) reply,
          ];
          final highlightId = widget.highlightCommentId;
          _maybeFetchNextForHighlight(loaded);
          if (highlightId != null && highlightId == widget.commentId && root != null) {
            _maybeScrollToHighlight();
          }
          final totalLoaded = pending.length + loaded.length;
          final baseCount = root == null ? 0 : root.repliesCount + pending.length;
          final count = baseCount > totalLoaded ? baseCount : totalLoaded;
          final Widget? state;
          if (totalLoaded == 0) {
            if (_replies.loading) {
              state = InfLook.of(context).liquid ? const LoadingFooter(text: '正在加载回复…') : const LoadingFooter();
            } else if (_replies.error != null) {
              state = Padding(
                padding: const EdgeInsets.all(28),
                child: Center(child: ErrorView(error: _replies.error, onRetry: _replies.refresh)),
              );
            } else {
              state = const Padding(padding: EdgeInsets.symmetric(vertical: 40), child: EmptyHint(text: '还没有回复'));
            }
          } else {
            state = null;
          }
          return NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              _replies.onScroll(notification);
              return false;
            },
            child: InfRefreshIndicator(
              onRefresh: _replies.refresh,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(
                  top: MediaQuery.paddingOf(context).top,
                  bottom: (InfLook.of(context).liquid ? 84 : 28) + MediaQuery.paddingOf(context).bottom,
                  left: contentGutter(context),
                  right: contentGutter(context),
                ),
                itemCount: 1 + (state == null ? totalLoaded + 1 : 1),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    final rootTile = root == null ? null : _tile(root, root: true);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (rootTile != null)
                          highlightId != null && highlightId == widget.commentId
                              ? KeyedSubtree(
                                  key: _highlightKey,
                                  child: CommentHighlightFlash(child: rootTile),
                                )
                              : rootTile,
                        Container(height: 8, color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.55)),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(
                            count > 0 ? '全部回复 · ${compactCount(count)}' : '全部回复',
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    );
                  }
                  if (state != null) return state;
                  final itemIndex = index - 1;
                  if (itemIndex == totalLoaded) return PagerTail(_replies);
                  final reply = itemIndex < pending.length
                      ? pending[itemIndex]
                      : loaded[itemIndex - pending.length];
                  final tile = _tile(reply, awaitable: CommentStore.instance.isPending(reply));
                  final isHighlighted = highlightId != null && reply.id == highlightId;
                  return Column(
                    children: [
                      if (itemIndex > 0) const Divider(indent: 64),
                      isHighlighted
                          ? KeyedSubtree(
                              key: _highlightKey,
                              child: CommentHighlightFlash(child: tile),
                            )
                          : tile,
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}
