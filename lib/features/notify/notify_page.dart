import 'package:flutter/material.dart';

import '../../core/error_text.dart';
import '../../core/look.dart';
import '../../core/api.dart';
import '../../core/layout.dart';
import '../../core/models.dart';
import '../../core/navigation.dart';
import '../../core/paging.dart';
import '../../core/pane.dart';
import '../../core/parse.dart';
import '../../core/session.dart';
import '../../core/shell_tabs.dart';
import '../../core/unread_monitor.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/comment_sheet.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/refresh.dart';
import '../../core/widgets/rich_text.dart';
import '../../core/widgets/shell_top_bar.dart';
import '../../core/widgets/smart_image.dart';
import '../../core/widgets/transitions.dart';

class NotifyPage extends StatefulWidget {
  const NotifyPage({super.key, this.standalone = false});

  /// True when pushed as a standalone route (e.g. from a home top-bar shortcut).
  final bool standalone;

  @override
  State<NotifyPage> createState() => _NotifyPageState();
}

class _NotifyPageState extends State<NotifyPage> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: NotificationKind.values.length, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appBar = AppBar(
      title: const Text('通知'),
      flexibleSpace: widget.standalone ? lookBarBackground(context) : null,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(InfChrome.barTabsHeight),
        child: Material(
          color: Colors.transparent,
          child: ContentColumn(child: InfChrome.of(context).barTabs(
            context,
            controller: _tabs,
            labelPadding: const EdgeInsets.symmetric(horizontal: 4),
            labels: [
              for (final kind in NotificationKind.values)
                _NotifyTabLabel(kind: kind),
            ],
          )),
        ),
      ),
    );
    return Scaffold(
      backgroundColor: widget.standalone ? Theme.of(context).colorScheme.surface : Colors.transparent,
      // The bar keeps its height when it leaves; the list is padded by it below instead.
      extendBodyBehindAppBar: true,
      appBar: widget.standalone ? appBar : ShellTopBar(child: appBar),
      body: NotifyTabBody(
        controller: _tabs,
        shellTab: InfNavDest.notify,
        standalone: widget.standalone,
      ),
    );
  }
}

class _NotifyTabLabel extends StatelessWidget {
  const _NotifyTabLabel({required this.kind});

  final NotificationKind kind;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: UnreadMonitor.instance,
      builder: (context, child) {
        final count = UnreadMonitor.instance.counts.of(kind);
        if (count <= 0) return child!;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            child!,
            const SizedBox(width: 4),
            CountBadge(count: count),
          ],
        );
      },
      child: Text(kind.label, style: const TextStyle(fontSize: 13.5)),
    );
  }
}

/// Reusable notification sub-tabs body shared by [NotifyPage] and the merged `InboxPage`.
class NotifyTabBody extends StatelessWidget {
  const NotifyTabBody({
    super.key,
    required this.controller,
    required this.shellTab,
    this.active = true,
    this.standalone = false,
  });

  final TabController controller;
  final InfNavDest shellTab;
  final bool active;
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    return TabBarView(
      controller: controller,
      children: [
        for (final (position, kind) in NotificationKind.values.indexed)
          _NotifyList(
            kind: kind,
            tabs: controller,
            position: position,
            shellTab: shellTab,
            active: active,
            standalone: standalone,
            key: ValueKey(kind),
          ),
      ],
    );
  }
}

class _NotifyList extends StatefulWidget {
  const _NotifyList({
    super.key,
    required this.kind,
    required this.tabs,
    required this.position,
    required this.shellTab,
    required this.active,
    required this.standalone,
  });

  final NotificationKind kind;
  final TabController tabs;
  final int position;
  final InfNavDest shellTab;
  final bool active;
  final bool standalone;

  @override
  State<_NotifyList> createState() => _NotifyListState();
}

class _NotifyListState extends State<_NotifyList> with AutomaticKeepAliveClientMixin, ShellTabAware {
  late final PagingController<NotificationItem> _pager = PagingController<NotificationItem>(
    fetch: (cursor) => WeiboApi.instance.notifications(widget.kind, cursor),
    id: (item) => item.id,
  );
  final ScrollController _scroll = ScrollController();
  String? _accountUid;

  @override
  bool get wantKeepAlive => true;

  @override
  InfNavDest get shellTab => widget.shellTab;

  @override
  void initState() {
    super.initState();
    _accountUid = Session.instance.uid;
    _pager.seed(WeiboApi.instance.cachedNotifications(widget.kind));
    widget.tabs.addListener(_innerTabChanged);
    Session.instance.addListener(_sessionChanged);
    if (widget.standalone && widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) onTabShown(first: true);
      });
    }
  }

  @override
  void didUpdateWidget(_NotifyList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active && (widget.standalone || currentShellTab.value == shellTab)) {
      onTabShown(first: false);
    }
  }

  void _sessionChanged() {
    final nextUid = Session.instance.uid;
    if (Session.instance.state == SessionState.loggedOut) {
      if (_accountUid != null || _pager.items.isNotEmpty) {
        _accountUid = null;
        _pager.clear();
      }
      return;
    }
    if (nextUid != null && nextUid != _accountUid) {
      _accountUid = nextUid;
      _pager.clear();
      _pager.seed(WeiboApi.instance.cachedNotifications(widget.kind));
      if (widget.active && (widget.standalone || currentShellTab.value == shellTab) && widget.tabs.index == widget.position) {
        _refresh();
      }
    }
  }

  void _innerTabChanged() {
    if (!widget.active || widget.tabs.indexIsChanging || (!widget.standalone && currentShellTab.value != shellTab)) return;
    if (widget.tabs.index != widget.position) return;
    // Swiping between sub-tabs is not scrolling a list, so the bar comes back with the page.
    if (!widget.standalone) showShellBars();
    onTabShown(first: false);
  }

  /// Loading a list can mark it read on Weibo's side, so only the sub-tab in view refreshes.
  @override
  void onTabShown({required bool first}) {
    if (!widget.active) return;
    if (!first && widget.tabs.index != widget.position) return;
    final last = _pager.refreshedAt;
    final unread = UnreadMonitor.instance.counts.of(widget.kind) > 0;
    final old = last == null || DateTime.now().difference(last) > const Duration(minutes: 1);
    final atTop = !_scroll.hasClients || _scroll.offset < 40;
    if (first || (atTop && (unread || old))) _refresh();
  }

  Future<bool> _refresh() async {
    final ok = await _pager.refresh(background: _pager.items.isNotEmpty);
    if (mounted) UnreadMonitor.instance.refresh(immediately: true);
    return ok;
  }

  /// Answers a comment from the notification itself.
  ///
  /// The notification carries the post's counts, which is what the store needs to count the comment
  /// that was just sent; and the row says so afterwards, because a reply that leaves no trace on the
  /// screen reads as one that did not go out — the reader tapped it again, and again.
  Future<void> _reply(BuildContext page, BuildContext anchor, NotificationItem item) async {
    final statusId = item.statusId;
    final commentId = item.commentId;
    if (statusId == null || commentId == null) return;
    final status = Status(
      id: statusId,
      author: item.user,
      text: item.targetText ?? '',
      createdAt: item.createdAt,
    );
    final sent = await showCommentSheet(
      page,
      anchor: anchor,
      status: status,
      commentId: commentId,
      replyToName: item.user.screenName,
      replyToText: item.text,
      countOnPost: false,
    );
    if (sent != true || !mounted) return;
    UnreadMonitor.instance.refresh(immediately: true);
  }

  @override
  void dispose() {
    Session.instance.removeListener(_sessionChanged);
    widget.tabs.removeListener(_innerTabChanged);
    _pager.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return AnimatedBuilder(
      animation: _pager,
      builder: (context, _) => RefreshingBar(
        active: _pager.backgroundRefreshing,
        child: StateSwitcher(child: _body(context)),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_pager.items.isEmpty) {
      if (_pager.error != null) {
        return Center(
          key: const ValueKey('error'),
          child: ErrorView(error: _pager.error, onRetry: _refresh),
        );
      }
      if (_pager.loading || _pager.refreshedAt == null) {
        return const RowListSkeleton(key: ValueKey('skeleton'));
      }
      return EmptyHint(
        key: const ValueKey('empty'),
        text: widget.kind.emptyText,
        icon: Icons.notifications_none_rounded,
      );
    }
    return NotificationListener<ScrollNotification>(
      key: const ValueKey('list'),
      onNotification: (notification) {
        _pager.onScroll(notification);
        return false;
      },
      child: InfRefreshIndicator(
        onRefresh: _refresh,
        child: ListView.builder(
          controller: _scroll,
          padding: EdgeInsets.only(
            top: MediaQuery.paddingOf(context).top,
            bottom: ShellLayout.clearance(context, 92) + MediaQuery.paddingOf(context).bottom,
            left: contentGutter(context),
            right: contentGutter(context),
          ),
          itemCount: _pager.items.length + 1,
          findChildIndexCallback: _pager.indexOfKey,
          itemBuilder: (context, index) {
            if (index == _pager.items.length) {
              if (_pager.loadingMore) return const LoadingFooter();
              if (!_pager.hasMore) return const LoadingFooter(text: '没有更多了');
              return const SizedBox(height: 20);
            }
            final item = _pager.items[index];
            return AppearIn(
              key: ValueKey(item.id),
              animate: _pager.fresh.contains(item.id),
              child: PaneSelected(
                ids: [if (item.statusId != null) 'status:${item.statusId}'],
                child: _NotifyItem(
                item: item,
                onOpenStatus: (statusId) {
                  if (item.isFloorReply) {
                    final status = item.targetStatus ??
                        Status(
                          id: statusId,
                          author: item.user,
                          text: item.targetText ?? '',
                          createdAt: item.createdAt,
                        );
                    openCommentFloor(
                      context,
                      status: status,
                      rootId: item.rootCommentId!,
                      highlightCommentId: item.commentId,
                    );
                    return;
                  }
                  openStatus(
                    context,
                    statusId: statusId,
                    seed: item.targetStatus,
                    jumpToComments: item.isCommentNotification,
                    highlightCommentId: item.isCommentNotification ? item.commentId : null,
                  );
                },
                onOpenUser: (uid) => openUser(context, uid),
                onOpenTopic: (name) => openTopic(context, name),
                onOpenUrl: (url) => openLink(context, url),
                onReply: item.commentId == null || item.statusId == null
                    ? null
                    : (anchor) => _reply(context, anchor, item),
              ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _NotifyItem extends StatelessWidget {
  const _NotifyItem({
    required this.item,
    required this.onOpenStatus,
    required this.onOpenUser,
    required this.onOpenTopic,
    required this.onOpenUrl,
    this.onReply,
  });

  final NotificationItem item;
  final ValueChanged<String> onOpenStatus;
  final ValueChanged<String> onOpenUser;
  final ValueChanged<String> onOpenTopic;
  final ValueChanged<String> onOpenUrl;
  final void Function(BuildContext anchor)? onReply;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final time = relativeTime(item.createdAt);
    return InkWell(
      onTap: item.statusId == null ? null : () => onOpenStatus(item.statusId!),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () => onOpenUser(item.user.id),
              child: Avatar(url: item.user.avatarUrl, size: 40, verified: item.user.verified, verifiedBadge: item.user.verifiedBadge),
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
                          onTap: () => onOpenUser(item.user.id),
                          child: Text(
                            item.user.screenName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontSize: 14.5),
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        time,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                      const Spacer(),
                      if (onReply != null)
                        Builder(
                          // The button's own context: the reply panel grows out of it.
                          builder: (buttonContext) => TextButton(
                            onPressed: () => onReply!(buttonContext),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(38, 26),
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('回复', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  RichStatusText(
                    text: item.text,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14.5),
                    onMention: onOpenUser,
                    onTopic: onOpenTopic,
                    onUrl: onOpenUrl,
                  ),
                  if (item.targetText != null || item.targetImage != null) ...[
                    const SizedBox(height: 7),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.62),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Row(
                        children: [
                          if (item.targetImage != null) ...[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: SmartImage(url: item.targetImage, width: 48, height: 48),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: RichStatusText(
                              text: item.targetText ?? '',
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                              maxLines: 2,
                            ),
                          ),
                        ],
                      ),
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
