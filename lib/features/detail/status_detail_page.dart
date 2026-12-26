import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/comment_store.dart';
import '../../core/error_text.dart';
import '../../core/haptics.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/navigation.dart';
import '../../core/paging.dart';
import '../../core/prefs.dart';
import '../../core/share.dart' show statusRepostText;
import '../../core/status_store.dart';
import '../../core/widgets/comment_sheet.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/detail_bottom_bar.dart';
import '../../core/widgets/refresh.dart';
import '../../core/widgets/share_sheet.dart';
import '../../core/widgets/status_card_host.dart';
import '../../core/widgets/status_menu_route.dart';
import 'discussion_lists.dart';

/// 按热度 is what the hot flow returns; 按时间 asks the same list newest first.
enum CommentSort { hot, time }

/// A post and the discussion under it.
///
/// The page itself is the shell: it loads the post, owns the two pagers, and decides what the bar
/// does. The lists are [DiscussionLists], the bar is [DetailBottomBar], a comment row is
/// [CommentTile] and a reply thread is [CommentFloorPage] — all in their own files, so adding to the
/// discussion does not mean scrolling past the page's own plumbing.
class StatusDetailPage extends StatefulWidget {
  const StatusDetailPage({
    super.key,
    required this.statusId,
    this.seed,
    this.cachedComments,
    this.jumpToComments = false,
    this.highlightCommentId,
  });

  final String statusId;
  final Status? seed;

  /// The first page of hot comments from last time, read before the push (see `openStatus`) so the
  /// page opens on the discussion without touching the disk or parsing on its first frame.
  final PageResult<Comment>? cachedComments;

  /// When opened from a feed card's comment button on a post that already has comments, scroll
  /// straight to the comment header so the discussion shows first.
  final bool jumpToComments;

  /// Comment to scroll to and briefly highlight (used when jumping from notifications).
  final String? highlightCommentId;

  @override
  State<StatusDetailPage> createState() => _StatusDetailPageState();
}

class _StatusDetailPageState extends State<StatusDetailPage> {
  late Status? _status = widget.seed;
  late bool _loading = widget.seed == null;
  Object? _error;

  /// A long post's whole text once it has arrived, to put on whatever the requests return.
  ({String text, Map<String, WeiboLink> links})? _long;

  /// The edit [_long] belongs to. An edit rewrites the post on Weibo's side, and the whole text
  /// fetched before it must not be laid over the new words when a later answer comes back.
  int _longEdit = -1;

  bool _longIsCurrent(Status status) => _long != null && _longEdit == status.editCount;

  /// The route animations this page is waiting on before changing how tall it is.
  final List<(Animation<double>, AnimationStatusListener)> _waiting = [];

  /// The transition this page is drawn by, read where a lookup is allowed.
  Animation<double>? _routeAnimation;

  late PagingController<Comment> _comments;
  late final PagingController<Status> _reposts;
  final ScrollController _outerScroll = ScrollController();
  final GlobalKey _postKey = GlobalKey();
  final GlobalKey _commentBarKey = GlobalKey();
  bool _jumpScheduled = false;
  bool _jumpedToComments = false;
  bool _discussionReady = false;
  CommentSort _sort = CommentSort.hot;
  bool _showingReposts = false;
  bool _repostsStarted = false;
  Comment? _pinnedComment;
  bool _highlightLookupStarted = false;

  PagingController<Comment> _commentsPager(CommentSort sort) => PagingController<Comment>(
    fetch: (cursor) async {
      final page = await WeiboApi.instance.comments(
        widget.statusId,
        cursor,
        byTime: sort == CommentSort.time,
      );
      // A pending comment that this page contains is now the server's copy; one it does not
      // contain (a hot-ordered first page often omits what was just written) stays on screen.
      if (cursor == null) {
        CommentStore.instance.settle(widget.statusId, loaded: page.items);
        _ensureHighlightedComment(page.items);
      }
      return page;
    },
    id: (comment) => comment.id,
  );

  /// When jumping from a notification to a comment that is not on page 1, fetch it directly via
  /// `replyThread` so it still surfaces at the top of the discussion.
  void _ensureHighlightedComment(List<Comment> items) {
    final targetId = widget.highlightCommentId;
    if (targetId == null || _highlightLookupStarted) return;
    if (items.any((c) => c.id == targetId || c.replies.any((r) => r.id == targetId))) return;
    _highlightLookupStarted = true;
    WeiboApi.instance.replyThread(widget.statusId, targetId, null).then((result) {
      final root = result.$2;
      if (!mounted || root == null) return;
      setState(() => _pinnedComment = root);
    }, onError: (_, _) {});
  }

  @override
  void initState() {
    super.initState();
    final seed = widget.seed;
    if (seed != null) {
      StatusStore.instance.seed(seed);
      // The tap that opened this page asked for the rest of a long post, and by now it may be
      // here: the page then opens already showing what it will show, instead of growing taller
      // while it is still growing out of the card.
      if (seed.isLongText) {
        _long = StatusStore.instance.longTextNow(seed.id, editCount: seed.editCount);
        _longEdit = seed.editCount;
        if (_long != null) _status = _withLongText(seed);
      }
    }
    // Cached comments are loaded asynchronously off the UI isolate, and DiscussionLists itself is
    // mounted two frames after Frame 0 so the first frame only builds the post header and chrome.
    _comments = _commentsPager(_sort)..seed(widget.cachedComments);
    if (widget.cachedComments == null) {
      final initial = _comments;
      WeiboApi.instance.cachedComments(widget.statusId).then((page) {
        if (mounted && identical(_comments, initial)) initial.seed(page);
      }, onError: (_, _) {});
    }
    _reposts = PagingController<Status>(
      fetch: (cursor) => WeiboApi.instance.reposts(widget.statusId, cursor),
      id: (status) => status.id,
      remember: StatusStore.instance.remember,
    );
    _comments.refresh();
    _load();
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted) return;
      binding
        ..addPostFrameCallback((_) {
          if (mounted && !_discussionReady) setState(() => _discussionReady = true);
        })
        ..scheduleFrame();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeAnimation = ModalRoute.of(context)?.animation;
  }

  @override
  void dispose() {
    for (final (animation, listener) in _waiting) {
      animation.removeStatusListener(listener);
    }
    _waiting.clear();
    _outerScroll.dispose();
    _comments.dispose();
    _reposts.dispose();
    super.dispose();
  }

  void _scheduleJumpToComments() {
    if (!widget.jumpToComments || !_discussionReady || _jumpedToComments || _jumpScheduled) return;
    _jumpScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _jumpScheduled = false;
      if (!mounted || _jumpedToComments) return;
      final box = _postKey.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !_outerScroll.hasClients) return;
      _jumpedToComments = true;
      final target = (box.size.height + 8.0).clamp(0.0, _outerScroll.position.maxScrollExtent);
      if (target > 0) _outerScroll.jumpTo(target);
    });
  }

  /// The post with its whole text on it, filed back into [Entities] so the truncated card in the
  /// list behind this page shows the same text on the way back rather than the six-line cut it was
  /// parsed with.
  Status _withLongText(Status status, {bool notify = false}) {
    final long = _long;
    if (long == null || _longEdit != status.editCount) {
      return notify ? StatusStore.instance.remember(status, notify: true) : status;
    }
    final whole = status.copyWith(
      text: long.text,
      links: StatusStore.mergeLongTextLinks(status.links, long.links),
      isLongText: false,
    );
    return StatusStore.instance.remember(whole, notify: notify);
  }

  /// Runs [apply] now, or once the page has finished opening. While it is still growing out of
  /// the card its content is copied and scaled, so more text arriving then is seen as the page
  /// jumping, and the copy that later shrinks back is not the one the card grew from. [immediately]
  /// is for a change that does not alter the shape, such as a skeleton giving way to the post.
  void _whenSettled(VoidCallback apply, {bool immediately = false}) {
    if (!mounted) return;
    final animation = immediately ? null : _routeAnimation;
    if (animation == null || animation.isCompleted) {
      apply();
      return;
    }
    late final AnimationStatusListener listener;
    listener = (status) {
      if (status != AnimationStatus.completed && status != AnimationStatus.dismissed) return;
      animation.removeStatusListener(listener);
      _waiting.removeWhere((entry) => entry.$2 == listener);
      if (mounted && status == AnimationStatus.completed) {
        // The frame the push settles in gives the glass its frost back, and the one after it builds
        // the comments that waited on RouteTransitionGate; the post and its counts go a frame
        // later still, so no two of these share a frame.
        final binding = WidgetsBinding.instance;
        binding.addPostFrameCallback((_) {
          binding
            ..addPostFrameCallback((_) {
              if (mounted) apply();
            })
            ..scheduleFrame();
        });
      }
    };
    animation.addStatusListener(listener);
    _waiting.add((animation, listener));
  }

  /// Another order is another list: the cursor of one means nothing to the other.
  void _setSort(CommentSort sort) {
    if (sort == _sort) return;
    Haptic.selection.play();
    final previous = _comments;
    final next = _commentsPager(sort);
    setState(() {
      _sort = sort;
      _comments = next;
    });
    next.refresh();
    previous.disposeDeferred();
    // Seeding is a no-op once the refresh has landed, and the pager is gone if the order changed
    // again before the cache was read.
    WeiboApi.instance.cachedComments(widget.statusId, byTime: sort == CommentSort.time).then((page) {
      if (mounted && identical(_comments, next)) next.seed(page);
    });
  }

  void _showReposts(bool value) {
    if (value == _showingReposts) return;
    Haptic.selection.play();
    if (value && !_repostsStarted) {
      _repostsStarted = true;
      _reposts.refresh();
    }
    setState(() => _showingReposts = value);
  }

  Future<void> _load() async {
    // A long post's whole text is asked for beside the post itself, not after it: one request
    // after another would still be running when the page has finished opening. The tap usually
    // started it already, and the store shares that request rather than sending another. Without
    // a seed there is nothing to tell it is long until the post arrives.
    final seed = _status;
    final needsLong = seed != null && seed.isLongText && !_longIsCurrent(seed);
    final pendingLong = needsLong ? _pullLongText(seed.id) : null;
    pendingLong?.ignore();
    try {
      final status = await WeiboApi.instance.status(widget.statusId);
      if (status == null) throw ApiException('这条微博不存在或已被删除');
      if (!mounted) return;
      // Hold Entities notification, viewed-history persistence and setState until the push
      // transition settles: waking StatusStore mid-flight rebuilds both this page (including its
      // liquid-glass bottom bar) and the feed card underneath while they are still animating.
      _whenSettled(() {
        final settled = _withLongText(status, notify: true);
        StatusStore.instance.recordViewed(status, enabled: Prefs.instance.recordHistory);
        setState(() {
          _status = settled;
          _loading = false;
          _error = null;
        });
      }, immediately: seed == null);
      if (status.isLongText && !_longIsCurrent(status)) await (pendingLong ?? _pullLongText(status.id));
    } catch (error) {
      if (!mounted) return;
      if (_status != null) {
        setState(() => _loading = false);
        showMessage(context, friendlyError(error));
      } else {
        setState(() {
          _loading = false;
          _error = error;
        });
      }
    }
  }

  /// Holds on to the whole text and puts it on whatever the page shows, once the page has stopped
  /// growing. Throws like the request did, so a failure is reported as before.
  Future<void> _pullLongText(String id) async {
    final long = await StatusStore.instance.longText(id, editCount: _status?.editCount);
    if (long == null || !mounted) return;
    _long = long;
    _longEdit = _status?.editCount ?? 0;
    _whenSettled(() {
      final status = _status;
      if (status != null) setState(() => _status = _withLongText(status, notify: true));
    });
  }

  Future<void> _toggleLike() async {
    final status = _status;
    if (status == null) return;
    final message = await StatusStore.instance.toggleLike(status);
    if (mounted) showMessage(context, message);
  }

  Future<void> _comment(BuildContext anchor) async {
    final status = _status;
    if (status == null) return;
    // Nothing is refreshed here. The comment the reader just sent is drawn from [CommentStore] at
    // the top of the list straight away, and the count went up in [StatusStore]; reloading the
    // whole thread was only ever a way to make the new comment appear, and it cost the reader
    // their place in a long one.
    final bar = _commentBarKey.currentContext;
    await showCommentSheet(
      context,
      anchor: bar ?? anchor,
      foldToAnchor: bar != null,
      originRadius: InfLook.of(context).liquid ? 23 : 20,
      status: status,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      // Only this post's state: comment/repost paging rebuilds [DiscussionLists] alone instead of
      // re-laying out the Scaffold, post card, and liquid glass bottom bar while scrolling.
      animation: StatusStore.instance.of([
        widget.statusId,
        if (widget.seed?.repostOf != null) widget.seed!.repostOf!.id,
      ]),
      builder: (context, _) {
        final status = _status;
        final applied = status == null ? null : StatusStore.instance.apply(status);
        final behind = InfChrome.of(context).extendsBehindBars;
        return Scaffold(
          backgroundColor: scheme.surface,
          extendBodyBehindAppBar: behind,
          extendBody: behind,
          appBar: AppBar(
            flexibleSpace: lookBarBackground(context),
            title: const Text('微博正文'),
            actions: InfChrome.of(context).barActions(context, [
              if (status != null)
                IconButton(
                  icon: const Icon(Icons.ios_share_rounded),
                  tooltip: '分享',
                  onPressed: () => showStatusShare(
                    context,
                    applied ?? status,
                    onLongImage: () => openLongImage(context, status),
                  ),
                ),
              if (status != null)
                Builder(
                  // The menu grows out of this button's own rectangle, so the button's context is
                  // the anchor rather than the page's.
                  builder: (buttonContext) => IconButton(
                    icon: const Icon(Icons.more_horiz_rounded),
                    tooltip: '更多',
                    onPressed: () => showStatusMenu(
                      context,
                      applied ?? status,
                      anchor: buttonContext,
                      onLongImage: () => openLongImage(context, status),
                      onDeleted: () => Navigator.of(context).maybePop(),
                      originRadius: 20,
                      // A bar's `⋯` opens its menu against its own corner, not in the middle of
                      // the page: the button is where the finger is.
                      placement: StatusMenuPlacement.anchored,
                    ),
                  ),
                ),
            ]),
          ),
          bottomNavigationBar: DetailBottomBar(
            fieldKey: _commentBarKey,
            liked: applied?.liked ?? false,
            enabled: status != null,
            onComment: _comment,
            onRepost: () {
              final current = applied ?? status;
              if (current == null) return;
              final long = StatusStore.instance.longTextNow(current.id, editCount: current.editCount);
              openCompose(
                context,
                type: DraftType.repost,
                statusId: current.id,
                initialText: statusRepostText(current, fullText: long?.text),
              );
            },
            onLike: _toggleLike,
          ),
          body: Stack(
            children: [
              if (applied != null) _post(context, applied),
              if (status == null && _loading) const StatusDetailSkeleton(),
              if (status == null && !_loading) Center(child: ErrorView(error: _error, onRetry: _load)),
            ],
          ),
        );
      },
    );
  }

  /// The post is asked for beside the active list, and its answer updates the header in place so
  /// counts and text stay in sync with fresh comments or reposts.
  Future<Object?> _refreshDetail() async {
    final status = _status;
    final listRefresh = _showingReposts ? _reposts.refresh() : _comments.refresh();
    if (status == null) return listRefresh;
    // Fetch the post alongside the list without letting a transient status error fail the pull.
    final statusFetch = WeiboApi.instance.status(status.id).then<Status?>((value) => value, onError: (_, _) => null);
    final results = await Future.wait<Object?>([listRefresh, statusFetch]);
    if (!mounted) return results.first;
    final fresh = results[1] as Status?;
    if (fresh != null) {
      StatusStore.instance.remember(fresh, notify: true);
      // The comments refresh has already settled what its own page contains (see `_commentsPager`);
      // this covers a pull made on the repost tab, where no comment page was fetched at all.
      if (_showingReposts) CommentStore.instance.settle(fresh.id);
      setState(() => _status = _withLongText(fresh, notify: true));
      // An edit made elsewhere rewrites a long post's words; the whole text held here is from
      // before it, so the new one has to be fetched rather than left at the server's truncation.
      if (fresh.isLongText && !_longIsCurrent(fresh)) _pullLongText(fresh.id).ignore();
    }
    return results.first;
  }

  /// The post, then the two tabs, then whichever list is showing.
  ///
  /// One NestedScrollView: the post and the tabs are the header, so they scroll away and the list
  /// underneath is the only thing that pages. The indicator wraps the NestedScrollView so pulling
  /// either the post header or the discussion list past the top refreshes both.
  Widget _post(BuildContext context, Status status) {
    _scheduleJumpToComments();
    final scheme = Theme.of(context).colorScheme;
    final sides = EdgeInsets.symmetric(horizontal: contentGutter(context));
    final divider = InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.55);
    return InfRefreshIndicator(
      notificationPredicate: nestedScrollRefreshPredicate,
      onRefresh: _refreshDetail,
      child: NestedScrollView(
        controller: _outerScroll,
        physics: const AlwaysScrollableScrollPhysics(),
        headerSliverBuilder: (context, _) => [
          SliverPadding(
            padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top).add(sides),
            sliver: SliverToBoxAdapter(
              child: AnimatedSize(
                duration: InfMotion.scale(const Duration(milliseconds: 220)),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: KeyedSubtree(
                  key: _postKey,
                  child: buildStatusCard(
                    context,
                    status,
                    heroScope: status.id,
                    detail: true,
                    detailStatusId: status.id,
                    onToggleLike: _toggleLike,
                    onLongImage: () => openLongImage(context, status),
                    onDeleted: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: sides,
            sliver: SliverToBoxAdapter(child: Container(height: 8, color: divider)),
          ),
          SliverPadding(
            padding: sides,
            sliver: SliverToBoxAdapter(
              child: DiscussionSwitch(
                reposts: status.repostsCount,
                comments: status.commentsCount,
                showingReposts: _showingReposts,
                onShowReposts: () => _showReposts(true),
                onShowComments: () => _showReposts(false),
              ),
            ),
          ),
          SliverPadding(
            padding: sides,
            sliver: SliverToBoxAdapter(
              // Kept in the header while hidden, so the sliver count does not change under a
              // NestedScrollView that is already scrolled into it.
              child: _showingReposts
                  ? const SizedBox.shrink()
                  : CommentSortBar(
                      byTime: _sort == CommentSort.time,
                      onSort: (byTime) => _setSort(byTime ? CommentSort.time : CommentSort.hot),
                    ),
            ),
          ),
        ],
        body: _discussionReady
            ? DiscussionLists(
                status: status,
                comments: _comments,
                reposts: _reposts,
                byTime: _sort == CommentSort.time,
                onSort: (byTime) => _setSort(byTime ? CommentSort.time : CommentSort.hot),
                showingReposts: _showingReposts,
                onShowReposts: () => _showReposts(true),
                onShowComments: () => _showReposts(false),
                onComment: _comment,
                commentBarKey: _commentBarKey,
                highlightCommentId: widget.highlightCommentId,
                pinnedComment: _pinnedComment,
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

class StatusDetailSkeleton extends StatelessWidget {
  const StatusDetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const SkeletonPulse(
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SkeletonBox(width: 40, height: 40, radius: 20),
                SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 110, height: 13),
                    SizedBox(height: 8),
                    SkeletonBox(width: 80, height: 10),
                  ],
                ),
              ],
            ),
            SizedBox(height: 20),
            SkeletonBox(width: double.infinity, height: 14),
            SizedBox(height: 9),
            SkeletonBox(width: 300, height: 14),
            SizedBox(height: 9),
            SkeletonBox(width: 180, height: 14),
            SizedBox(height: 18),
            SkeletonBox(width: double.infinity, height: 190, radius: 10),
          ],
        ),
      ),
    );
  }
}
