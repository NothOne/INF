import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api.dart';
import '../../core/error_text.dart';
import '../../core/haptics.dart';
import '../../core/layout.dart';
import '../../core/links.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/navigation.dart';
import '../../core/paging.dart';
import '../../core/session.dart';
import '../../core/share.dart';
import '../../core/status_store.dart';
import '../../core/super_topic_store.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/inf_icons.dart';
import '../../core/widgets/paged_status_list.dart';
import '../../core/widgets/popup_anchor.dart';
import '../../core/widgets/refresh.dart';
import '../../core/widgets/smart_image.dart';
import '../../core/widgets/status_actions.dart';
import '../../core/widgets/status_menu_route.dart';

/// A Weibo super topic (`超话`): header metadata, follow & daily check-in, post composer entry,
/// dynamic section channels (`热门 / 最新 / 精华` plus custom boards), sub-sort pills (`最新评论` /
/// `最新发帖`), and related super topics.
class SuperTopicDetailPage extends StatefulWidget {
  const SuperTopicDetailPage({
    super.key,
    required this.containerId,
    this.name,
    this.seed,
  });

  final String containerId;
  final String? name;
  final SuperTopic? seed;

  @override
  State<SuperTopicDetailPage> createState() => _SuperTopicDetailPageState();
}

class _SuperTopicDetailPageState extends State<SuperTopicDetailPage> with TickerProviderStateMixin {
  late final String _id = canonicalSuperTopicId(widget.containerId);
  late List<SuperTopicChannel> _channels = _defaultChannels(_id);
  late TabController _tabController = _createTabController(0);
  final ScrollController _outer = ScrollController();

  /// Tracks `offset > 64` as a bool so the AppBar title rebuilds once when crossing.
  final ValueNotifier<bool> _titleShown = ValueNotifier(false);

  final Map<String, _ChannelState> _channelStates = {};
  final Set<String> _started = {};

  late SuperTopicDetail _detail = SuperTopicDetail(
    containerId: _id,
    oid: '1022:$_id',
    name: _cleanName(widget.name ?? widget.seed?.name ?? ''),
    avatarUrl: widget.seed?.iconUrl,
    desc: widget.seed?.desc,
    followed: SuperTopicStore.instance.followed(_id) ?? (widget.seed?.followed == true ? true : null),
    checkedIn: SuperTopicStore.instance.checkedIn(_id) ?? widget.seed?.checkedIn,
    shareUrl: 'https://m.weibo.cn/p/$_id',
  );

  bool _channelsAdopted = false;
  bool _followBusy = false;
  bool _checkinBusy = false;
  Future<SuperTopicDetail?>? _extendFuture;

  static List<SuperTopicChannel> _defaultChannels(String id) => [
        SuperTopicChannel(title: '热门', flowId: '${id}_-_recommend', channelId: 'recommend'),
        SuperTopicChannel(title: '最新', flowId: '${id}_-_feed', channelId: 'feed'),
        SuperTopicChannel(title: '精华', flowId: '${id}_-_soul', channelId: 'soul'),
      ];

  static String _cleanName(String raw) {
    final trimmed = raw.trim().replaceAll('#', '');
    if (trimmed.endsWith('[超话]')) return trimmed.substring(0, trimmed.length - 4).trim();
    if (trimmed.endsWith('超话') && trimmed.length > 2) return trimmed.substring(0, trimmed.length - 2).trim();
    return trimmed;
  }

  String get _name => _detail.name.isNotEmpty ? _detail.name : '超话';
  String get _title => _name == '超话' ? '超话' : '$_name超话';
  String get _shareUrl => _detail.shareUrl ?? 'https://m.weibo.cn/p/$_id';
  SuperTopicChannel get _activeChannel => _channels[_tabController.index.clamp(0, _channels.length - 1)];

  TabController _createTabController(int initialIndex) {
    final controller = TabController(
      length: _channels.length,
      initialIndex: initialIndex.clamp(0, _channels.length - 1),
      vsync: this,
    );
    controller.addListener(_onTabChanged);
    return controller;
  }

  _ChannelState _stateFor(SuperTopicChannel channel) => _channelStates.putIfAbsent(channel.flowId, () {
        late final _ChannelState state;
        state = _ChannelState(
          activeFlowId: channel.flowId,
          pager: PagingController<Status>(
            fetch: (cursor) => _fetchChannel(channel.flowId, state, cursor),
            id: (status) => status.id,
            remember: StatusStore.instance.remember,
          ),
        );
        return state;
      });

  @override
  void initState() {
    super.initState();
    _outer.addListener(_onOuterScroll);
    _extendFuture = _fetchExtend();
    _startChannel(_channels.first);
  }

  @override
  void dispose() {
    _outer.removeListener(_onOuterScroll);
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _outer.dispose();
    _titleShown.dispose();
    for (final state in _channelStates.values) {
      state.pager.dispose();
    }
    super.dispose();
  }

  void _onOuterScroll() {
    final shown = _outer.hasClients && _outer.offset > 64;
    if (_titleShown.value != shown) _titleShown.value = shown;
  }

  void _onTabChanged() {
    if (_tabController.indexIsChanging) Haptic.selection.play();
    _startChannel(_activeChannel);
  }

  void _startChannel(SuperTopicChannel channel) {
    final state = _stateFor(channel);
    if (_started.add(channel.flowId)) {
      state.pager.refresh();
    }
  }

  Future<PageResult<Status>> _fetchChannel(String baseFlowId, _ChannelState state, String? cursor) async {
    final requestedFlow = state.activeFlowId;
    final SuperTopicPageData page;
    try {
      page = await WeiboApi.instance.superTopicPage(requestedFlow, cursor: cursor);
    } catch (_) {
      if (cursor == null && _extendFuture != null) {
        final pending = _extendFuture!;
        _extendFuture = null;
        unawaited(_applyExtendLater(pending));
      }
      rethrow;
    }
    if (cursor == null) {
      if (page.sortOptions.isNotEmpty) state.sortOptions = page.sortOptions;
      state.pinnedNotice = page.pinnedNotice;
      SuperTopicDetail? combined = page.detail;
      if (!_channelsAdopted) {
        final pending = _extendFuture;
        _extendFuture = null;
        if (pending != null) {
          var timedOut = false;
          final extend = await pending.timeout(
            const Duration(milliseconds: 400),
            onTimeout: () {
              timedOut = true;
              return null;
            },
          );
          if (extend != null) {
            combined = extend.merge(combined);
          } else if (timedOut) {
            unawaited(_applyExtendLater(pending));
          }
        }
      }
      if (combined != null) {
        final settle = RouteTransitionGate.waitUntilIdle();
        if (settle != null) await settle;
        if (mounted) _applyDetail(combined);
      } else if (mounted) {
        setState(() {});
      }
    }
    return page.posts;
  }

  void _applyDetail(SuperTopicDetail incoming) {
    final merged = incoming.merge(_detail);
    final shouldAdoptChannels = !_channelsAdopted && merged.channels.length >= 2;
    if (!shouldAdoptChannels) {
      setState(() => _detail = merged);
      return;
    }
    _channelsAdopted = true;
    final prevFlow = _activeChannel.flowId;
    final nextChannels = merged.channels;
    final nextIndex = nextChannels.indexWhere((c) => c.flowId == prevFlow);
    final targetIndex = nextIndex >= 0 ? nextIndex : 0;
    final oldController = _tabController;
    oldController.removeListener(_onTabChanged);
    setState(() {
      _detail = merged;
      _channels = nextChannels;
      _tabController = _createTabController(targetIndex);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => oldController.dispose());
  }

  Future<SuperTopicDetail?> _fetchExtend() async {
    try {
      final extend = await WeiboApi.instance.superTopicExtend(_id);
      if (extend != null) SuperTopicStore.instance.recordDetail(extend);
      return extend;
    } catch (_) {
      return null;
    }
  }

  Future<void> _applyExtendLater(Future<SuperTopicDetail?> future) async {
    final extend = await future;
    if (extend == null || !mounted) return;
    final settle = RouteTransitionGate.waitUntilIdle();
    if (settle != null) await settle;
    if (!mounted) return;
    setState(() => _detail = extend.merge(_detail));
  }

  Future<void> _loadExtend() async {
    final extend = await _fetchExtend();
    if (extend == null) return;
    final settle = RouteTransitionGate.waitUntilIdle();
    if (settle != null) await settle;
    if (mounted) setState(() => _detail = extend.merge(_detail));
  }

  Future<bool> _refresh() async {
    final results = await Future.wait<bool>([
      _stateFor(_activeChannel).pager.refresh(),
      _loadExtend().then((_) => true, onError: (_) => false),
    ]);
    return results.first;
  }

  void _switchSort(_ChannelState state, SuperTopicSortOption option) {
    if (state.activeFlowId == option.flowId) return;
    Haptic.selection.play();
    setState(() => state.activeFlowId = option.flowId);
    state.pager.refresh();
  }

  Future<void> _toggleFollow() async {
    if (_followBusy) return;
    if (Session.instance.state != SessionState.loggedIn) {
      openLogin(context);
      return;
    }
    final currentlyFollowed = _detail.followed == true;
    if (currentlyFollowed) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('取消关注'),
          content: Text('确定不再关注「$_title」？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('取消关注')),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
    }
    Haptic.selection.play();
    setState(() => _followBusy = true);
    try {
      await WeiboApi.instance.setSuperTopicFollowing(_id, !currentlyFollowed);
      SuperTopicStore.instance.recordFollow(_id, !currentlyFollowed);
      if (!mounted) return;
      Haptic.success.play();
      setState(() {
        _detail = _detail.copyWith(
          followed: !currentlyFollowed,
          followLabel: !currentlyFollowed ? '已关注' : '关注',
        );
      });
      showMessage(context, !currentlyFollowed ? '已关注 $_title' : '已取消关注');
    } catch (error) {
      if (!mounted) return;
      Haptic.error.play();
      showMessage(context, friendlyError(error));
    } finally {
      if (mounted) setState(() => _followBusy = false);
    }
  }

  Future<void> _checkIn() async {
    if (_checkinBusy || _detail.checkedIn == true) return;
    if (Session.instance.state != SessionState.loggedIn) {
      openLogin(context);
      return;
    }
    Haptic.selection.play();
    setState(() => _checkinBusy = true);
    try {
      final res = await WeiboApi.instance.checkInSuperTopic(_id);
      SuperTopicStore.instance.recordCheckIn(_id, true);
      if (!mounted) return;
      Haptic.success.play();
      setState(() => _detail = _detail.copyWith(checkedIn: true));
      final msg = [res.title, if (res.subtitle != null && res.subtitle!.isNotEmpty) res.subtitle!]
          .join(' · ');
      showMessage(context, msg);
    } catch (error) {
      if (!mounted) return;
      Haptic.error.play();
      showMessage(context, friendlyError(error));
    } finally {
      if (mounted) setState(() => _checkinBusy = false);
    }
  }

  void _openCompose() {
    if (Session.instance.state != SessionState.loggedIn) {
      openLogin(context);
      return;
    }
    openCompose(
      context,
      superTopicId: _detail.oid,
      superTopicName: _name,
    );
  }

  List<StatusAction> _moreActions() {
    final pinned = SuperTopicStore.instance.isPinned(_id);
    return [
      StatusAction(
        icon: pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
        label: pinned ? '取消置顶常用' : '置顶为常用超话',
        run: () async {
          Haptic.selection.play();
          final nowPinned = SuperTopicStore.instance.togglePin(
            SuperTopic(
              name: _name,
              containerId: _id,
              iconUrl: _detail.avatarUrl,
              desc: _detail.desc,
              followed: _detail.followed == true,
              checkedIn: _detail.checkedIn,
            ),
          );
          if (mounted) {
            showMessage(context, nowPinned ? '已置顶为常用超话' : '已取消置顶常用');
          }
        },
      ),
      if (_detail.recommendTopics.isNotEmpty)
        StatusAction(
          icon: Icons.explore_outlined,
          label: '相关超话',
          detail: '${_detail.recommendTopics.length} 个推荐',
          startsGroup: true,
          run: () => _showRelatedSheet(),
        ),
      StatusAction(
        icon: Icons.ios_share_rounded,
        label: '分享超话',
        run: () => shareText('【超话】$_title $_shareUrl'),
      ),
      StatusAction(
        icon: Icons.link_rounded,
        label: '复制链接',
        run: () async {
          await Clipboard.setData(ClipboardData(text: _shareUrl));
          if (mounted) showMessage(context, '已复制超话链接');
        },
      ),
      StatusAction(
        icon: Icons.open_in_browser_rounded,
        label: '在网页打开',
        startsGroup: true,
        run: () => openWeb(context, 'https://weibo.com/p/$_id/super_index'),
      ),
    ];
  }

  Future<void> _showRelatedSheet() async {
    final topics = _detail.recommendTopics;
    if (topics.isEmpty) return;
    await showInfSheet<void>(
      context: context,
      builder: (context) => _RelatedSuperTopicsSheet(topics: topics),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        flexibleSpace: lookBarBackground(context),
        title: ValueListenableBuilder<bool>(
          valueListenable: _titleShown,
          builder: (context, shown, child) =>
              AnimatedOpacity(opacity: shown ? 1 : 0, duration: InfMotion.feedback, child: child),
          child: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        actions: [
          IconButton(
            onPressed: () => openSuperTopicSearch(context, containerId: _id, name: _name),
            tooltip: '搜索本超话内容',
            icon: const Icon(Icons.search_rounded),
          ),
          InfPopupAnchor<Object?>(
            originRadius: 20,
            placement: StatusMenuPlacement.anchored,
            actionsBuilder: (_) => _moreActions(),
            targetBuilder: (_, open) => IconButton(
              onPressed: open,
              tooltip: '更多',
              icon: const Icon(Icons.more_horiz_rounded),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: InfRefreshIndicator(
        notificationPredicate: nestedScrollRefreshPredicate,
        onRefresh: _refresh,
        child: NestedScrollView(
          controller: _outer,
          physics: const AlwaysScrollableScrollPhysics(),
          headerSliverBuilder: (context, _) => [
            SliverToBoxAdapter(
              child: ContentColumn(
                child: _SuperTopicHeader(
                  detail: _detail,
                  title: _title,
                  followBusy: _followBusy,
                  checkinBusy: _checkinBusy,
                  onToggleFollow: _toggleFollow,
                  onCheckIn: _checkIn,
                  onCompose: _openCompose,
                  onOpenRelated: _detail.recommendTopics.isNotEmpty ? _showRelatedSheet : null,
                ),
              ),
            ),
            SliverOverlapAbsorber(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
              sliver: SliverPersistentHeader(
                pinned: true,
                delegate: _ChannelStrip(
                  color: scheme.surface,
                  divider: scheme.outlineVariant.withValues(alpha: 0.5),
                  tabBar: TabBar(
                    controller: _tabController,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    indicatorSize: TabBarIndicatorSize.label,
                    dividerHeight: 0,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                    tabs: [for (final channel in _channels) Tab(height: 44, text: channel.title)],
                  ),
                ),
              ),
            ),
          ],
          body: TabBarView(
            controller: _tabController,
            children: [
              for (var i = 0; i < _channels.length; i++)
                KeepAlivePage(
                  key: ValueKey('ch-${_channels[i].flowId}'),
                  child: NestedTabScrollGate(
                    controller: _tabController,
                    index: i,
                    child: Builder(
                      builder: (context) {
                        final channel = _channels[i];
                        final state = _stateFor(channel);
                        final header = _buildChannelHeader(context, state);
                        return PagedStatusList(
                          key: PageStorageKey<String>('super-${channel.flowId}'),
                          pager: state.pager,
                          header: header,
                          nested: true,
                          underAppBar: false,
                          refreshable: false,
                          emptyText: '这个版块还没有帖子',
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget? _buildChannelHeader(BuildContext context, _ChannelState state) {
    final hasSorts = state.sortOptions.length > 1;
    final hasNotice = state.pinnedNotice != null && state.pinnedNotice!.isNotEmpty;
    if (!hasSorts && !hasNotice) return null;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasNotice)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.55),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const InfPinBadge(),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.pinnedNotice!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: scheme.onSurface),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (hasSorts)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final option in state.sortOptions)
                  _SortPill(
                    label: option.label,
                    selected: state.activeFlowId == option.flowId,
                    onTap: () => _switchSort(state, option),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ChannelState {
  _ChannelState({required this.activeFlowId, required this.pager});

  String activeFlowId;
  final PagingController<Status> pager;
  List<SuperTopicSortOption> sortOptions = const [];
  String? pinnedNotice;
}

class _ChannelStrip extends SliverPersistentHeaderDelegate {
  _ChannelStrip({required this.tabBar, required this.color, required this.divider});

  final TabBar tabBar;
  final Color color;
  final Color divider;

  @override
  double get minExtent => 45;

  @override
  double get maxExtent => 45;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        border: Border(bottom: BorderSide(color: divider, width: 0.6)),
      ),
      child: ContentColumn(child: tabBar),
    );
  }

  @override
  bool shouldRebuild(covariant _ChannelStrip oldDelegate) =>
      oldDelegate.tabBar != tabBar || oldDelegate.color != color || oldDelegate.divider != divider;
}

class _SuperTopicHeader extends StatefulWidget {
  const _SuperTopicHeader({
    required this.detail,
    required this.title,
    required this.followBusy,
    required this.checkinBusy,
    required this.onToggleFollow,
    required this.onCheckIn,
    required this.onCompose,
    this.onOpenRelated,
  });

  final SuperTopicDetail detail;
  final String title;
  final bool followBusy;
  final bool checkinBusy;
  final VoidCallback onToggleFollow;
  final VoidCallback onCheckIn;
  final VoidCallback onCompose;
  final VoidCallback? onOpenRelated;

  @override
  State<_SuperTopicHeader> createState() => _SuperTopicHeaderState();
}

class _SuperTopicHeaderState extends State<_SuperTopicHeader> {
  bool _bioExpanded = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final detail = widget.detail;
    final cover = detail.coverUrl;
    final hasCover = cover != null && cover.isNotEmpty;
    final avatar = detail.avatarUrl;
    final followed = detail.followed == true;
    final checkedIn = detail.checkedIn == true;

    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasCover)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  height: 92,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SmartImage(url: cover, fit: BoxFit.cover, placeholderColor: scheme.surfaceContainerHigh),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              scheme.surface.withValues(alpha: 0.45),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, hasCover ? 0 : 6, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    GestureDetector(
                      onTap: (avatar != null && avatar.isNotEmpty)
                          ? () => openImage(context, media: [Media.image(avatar, previewUrl: avatar)])
                          : null,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: SmartImage(
                          url: avatar,
                          width: 60,
                          height: 60,
                          fit: BoxFit.cover,
                          placeholderColor: scheme.surfaceContainerHigh,
                        ),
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
                                child: Text(
                                  widget.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.titleMedium?.copyWith(fontWeight: FontWeight.w800, height: 1.2),
                                ),
                              ),
                              if (detail.isEmcee) ...[
                                const SizedBox(width: 6),
                                _MiniBadge(label: '主持人', color: scheme.primary),
                              ],
                            ],
                          ),
                          if (detail.stats.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Wrap(
                              spacing: 10,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (final stat in detail.stats)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (stat.isRating) ...[
                                        Icon(Icons.star_rounded, size: 14, color: scheme.primary),
                                        const SizedBox(width: 2),
                                      ],
                                      Text(
                                        stat.value,
                                        style: text.bodySmall?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: stat.isRating ? scheme.primary : scheme.onSurface,
                                        ),
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        stat.label,
                                        style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ],
                          if (detail.labels.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                for (final label in detail.labels.take(3))
                                  _MiniBadge(
                                    label: label,
                                    color: scheme.onSurfaceVariant,
                                    surface: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.7),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                if (detail.desc != null && detail.desc!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _bioExpanded = !_bioExpanded),
                    child: Text(
                      detail.desc!,
                      maxLines: _bioExpanded ? 20 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.45),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: followed
                          ? OutlinedButton.icon(
                              style: _actionButtonStyle,
                              onPressed: widget.followBusy ? null : widget.onToggleFollow,
                              icon: widget.followBusy
                                  ? _miniSpinner(scheme.onSurfaceVariant)
                                  : const Icon(Icons.check_rounded, size: 16),
                              label: const Text('已关注'),
                            )
                          : FilledButton.tonalIcon(
                              style: _actionButtonStyle,
                              onPressed: widget.followBusy ? null : widget.onToggleFollow,
                              icon: widget.followBusy
                                  ? _miniSpinner(scheme.onSecondaryContainer)
                                  : const Icon(Icons.add_rounded, size: 17),
                              label: const Text('关注'),
                            ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: checkedIn
                          ? FilledButton.tonalIcon(
                              style: _actionButtonStyle,
                              onPressed: null,
                              icon: const Icon(Icons.event_available_rounded, size: 16),
                              label: const Text('已签到'),
                            )
                          : FilledButton.icon(
                              style: _actionButtonStyle,
                              onPressed: widget.checkinBusy ? null : widget.onCheckIn,
                              icon: widget.checkinBusy
                                  ? _miniSpinner(scheme.onPrimary)
                                  : const Icon(Icons.check_circle_outline_rounded, size: 16),
                              label: const Text('签到'),
                            ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      style: _actionButtonStyle,
                      onPressed: widget.onCompose,
                      icon: const Icon(Icons.edit_rounded, size: 16),
                      label: const Text('发帖'),
                    ),
                  ],
                ),
                if (widget.onOpenRelated != null) ...[
                  const SizedBox(height: 10),
                  _RelatedRow(
                    topics: detail.recommendTopics,
                    onOpenAll: widget.onOpenRelated!,
                  ),
                ],
              ],
            ),
          ),
        ],
    );
  }

  Widget _miniSpinner(Color color) => SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2, color: color),
      );
}

final _actionButtonStyle = ButtonStyle(
  visualDensity: VisualDensity.compact,
  minimumSize: const WidgetStatePropertyAll(Size(0, 38)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
);

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.label, required this.color, this.surface});

  final String label;
  final Color color;
  final Color? surface;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: surface ?? color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: 11,
            ),
      ),
    );
  }
}

class _SortPill extends StatelessWidget {
  const _SortPill({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = selected
        ? scheme.primary.withValues(alpha: 0.14)
        : InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.55);
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
          ),
        ),
      ),
    );
  }
}

class _RelatedRow extends StatelessWidget {
  const _RelatedRow({required this.topics, required this.onOpenAll});

  final List<SuperTopic> topics;
  final VoidCallback onOpenAll;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return SizedBox(
      height: 32,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: topics.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          if (index == 0) {
            return GestureDetector(
              onTap: onOpenAll,
              child: Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '相关超话',
                  style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                ),
              ),
            );
          }
          final topic = topics[index - 1];
          return Material(
            color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.55),
            borderRadius: BorderRadius.circular(999),
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () {
                final cid = topic.containerId;
                if (cid != null && cid.isNotEmpty) {
                  openSuperTopic(context, containerId: cid, name: topic.name, seed: topic);
                }
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 3, 10, 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: SmartImage(
                        url: topic.iconUrl,
                        width: 22,
                        height: 22,
                        fit: BoxFit.cover,
                        placeholderColor: scheme.surfaceContainerHighest,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(topic.name, style: text.labelMedium),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _RelatedSuperTopicsSheet extends StatelessWidget {
  const _RelatedSuperTopicsSheet({required this.topics});

  final List<SuperTopic> topics;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Row(
              children: [
                Text('相关超话', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                Text('${topics.length} 个', style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              itemCount: topics.length,
              separatorBuilder: (_, _) => const SizedBox(height: 2),
              itemBuilder: (context, index) {
                final topic = topics[index];
                return ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SmartImage(
                      url: topic.iconUrl,
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                      placeholderColor: scheme.surfaceContainerHigh,
                    ),
                  ),
                  title: Text('${topic.name}超话', maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: topic.desc != null
                      ? Text(topic.desc!, maxLines: 1, overflow: TextOverflow.ellipsis)
                      : null,
                  trailing: Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
                  onTap: () {
                    Navigator.pop(context);
                    final cid = topic.containerId;
                    if (cid != null && cid.isNotEmpty) {
                      openSuperTopic(context, containerId: cid, name: topic.name, seed: topic);
                    }
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
