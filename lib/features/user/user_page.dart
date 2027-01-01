import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/error_text.dart';
import '../../core/look.dart';
import '../../core/api.dart';
import '../../core/haptics.dart';
import '../../core/image_url.dart';
import '../../core/layout.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/navigation.dart';
import '../../core/paging.dart';
import '../../core/prefs.dart';
import '../../core/status_store.dart';
import '../../core/parse.dart';
import '../../core/relation_store.dart';
import '../../core/session.dart';
import '../../core/share.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/paged_status_list.dart';
import '../../core/widgets/pager_tail.dart';
import '../../core/widgets/popup_anchor.dart';
import '../../core/widgets/refresh.dart';
import '../../core/widgets/smart_image.dart';
import '../../core/widgets/status_actions.dart';
import '../../core/widgets/status_menu_route.dart';
import '../../core/widgets/transitions.dart';
import '../../core/widgets/user_marks.dart';
import '../../core/widgets/viewer_hero.dart';

class UserPage extends StatefulWidget {
  const UserPage({super.key, required this.uid, this.seed});

  final String uid;
  final User? seed;

  @override
  State<UserPage> createState() => _UserPageState();
}

class _UserPageState extends State<UserPage> with TickerProviderStateMixin {
  late UserProfile? _profile = (widget.seed == null || widget.seed!.id.isEmpty)
      ? null
      : UserProfile(user: widget.seed!).withFollowing(RelationStore.instance.following(widget.seed!));
  late bool _loading = _profile == null;
  bool _followBusy = false;
  Object? _error;

  /// The page's sections; weibo.com's own list replaces the usual four once it answers.
  List<ProfileTab> _tabs = ProfileTab.fallback;
  late TabController _tabController = _newTabs(0);
  ProfilePostFilter _filter = ProfilePostFilter.all;

  /// Each section's posts, made the first time it is shown; 微博 has one per filter.
  final Map<String, PagingController<Status>> _pagers = {};
  PagingController<ProfilePhoto>? _photos;
  ProfileExtras? _extras;

  /// The header's scroll: 0 open, its max folded away under the bar.
  final ScrollController _outer = ScrollController();

  /// 0 with the header open, 1 once only the bar and the tabs are left.
  final ValueNotifier<double> _folded = ValueNotifier(0);

  /// True while the toolbar sits over the cover image (`folded < 0.6`); notifies once on crossing
  /// instead of rebuilding the whole [SliverAppBar] and its liquid-glass actions on every pixel.
  final ValueNotifier<bool> _overCover = ValueNotifier(true);

  /// Cached local-cover existence check so `build()` never repeats synchronous `stat()` syscalls.
  String? _checkedCoverPath;
  bool _checkedCoverExists = false;

  /// Once folded away the header stays so while the posts scroll back; tapping the bar opens it.
  final ValueNotifier<bool> _locked = ValueNotifier(false);
  late final ScrollPhysics _outerPhysics = _HeaderLockPhysics(locked: () => _locked.value);
  bool _opening = false;

  /// The header's own height, measured; the bar's open height follows it.
  double? _headerHeight;

  @override
  void initState() {
    super.initState();
    _outer.addListener(_outerMoved);
    if (_profile != null) _start(_tabs[_tabController.index], notify: false);
    _load();
  }

  @override
  void dispose() {
    _outer.dispose();
    _folded.dispose();
    _overCover.dispose();
    _locked.dispose();
    _tabController.dispose();
    for (final pager in _pagers.values) {
      pager.dispose();
    }
    _photos?.dispose();
    super.dispose();
  }

  TabController _newTabs(int index) =>
      TabController(length: _tabs.length, initialIndex: index, vsync: this)..addListener(_tabChanged);

  void _tabChanged() {
    if (_tabController.indexIsChanging) Haptic.selection.play();
    _start(_tabs[_tabController.index]);
  }

  String _key(ProfileTab tab) => tab == ProfileTab.posts ? 'posts:${_filter.name}' : tab.name;

  void _start(ProfileTab tab, {bool notify = true}) {
    final profile = _profile;
    if (profile == null) return;
    final uid = profile.user.id;
    final api = WeiboApi.instance;
    if (tab == ProfileTab.photos) {
      if (_photos != null) return;
      _photos = PagingController<ProfilePhoto>(fetch: (cursor) => api.profilePhotos(uid, cursor), id: (photo) => photo.media.url)
        ..refresh();
      if (notify) setState(() {});
      return;
    }
    final key = _key(tab);
    if (_pagers.containsKey(key)) return;
    final filter = _filter;
    _pagers[key] = PagingController<Status>(
      fetch: (cursor) => switch (tab) {
        ProfileTab.posts when filter == ProfilePostFilter.all => api.userTimeline(uid, cursor),
        ProfileTab.posts => api.profilePosts(uid, filter.suffix, cursor),
        ProfileTab.featured => api.profileFeatured(uid, cursor),
        ProfileTab.videos => api.profileVideos(uid, cursor),
        ProfileTab.audio => api.profileAudio(uid, cursor),
        ProfileTab.articles => api.profilePosts(uid, 'ARTICAL', cursor),
        ProfileTab.photos => throw StateError('相册 pages through _photos'),
      },
      id: (status) => status.id,
      remember: StatusStore.instance.remember,
    )..refresh();
    if (notify) setState(() {});
  }

  void _outerMoved() {
    if (!_outer.hasClients) return;
    final position = _outer.position;
    final max = position.maxScrollExtent;
    final next = max <= 0 ? 0.0 : (position.pixels / max).clamp(0.0, 1.0);
    if ((next - _folded.value).abs() > 0.001) {
      _folded.value = next;
      _overCover.value = next < 0.6;
    }
    if (!_opening && !_locked.value && max > 0 && position.pixels >= max - 0.5) _locked.value = true;
  }

  String? _resolvedLocalCover(String? savedCover) {
    if (savedCover == null) return null;
    if (_checkedCoverPath != savedCover) {
      _checkedCoverPath = savedCover;
      _checkedCoverExists = File(savedCover).existsSync();
    }
    return _checkedCoverExists ? savedCover : null;
  }

  Future<void> _openHeader() async {
    if (!_outer.hasClients || _opening) return;
    Haptic.selection.play();
    _opening = true;
    _locked.value = false;
    try {
      await _outer.animateTo(0, duration: InfMotion.push, curve: InfMotion.emphasized);
    } finally {
      _opening = false;
    }
  }

  void _selectFilter(ProfilePostFilter filter) {
    if (filter == _filter) return;
    Haptic.selection.play();
    setState(() => _filter = filter);
    _start(ProfileTab.posts);
  }

  Future<bool> _refresh() async {
    final profile = _profile;
    if (profile == null) {
      await _load();
      return _profile != null;
    }
    WeiboApi.instance.userProfile(profile.user.id).then((fresh) {
      if (fresh != null && mounted) {
        setState(() => _profile = fresh.withFollowing(RelationStore.instance.following(fresh.user)));
      }
    }).catchError((_) {});
    final tab = _tabs[_tabController.index];
    if (tab == ProfileTab.photos) return await _photos?.refresh() ?? true;
    return await _pagers[_key(tab)]?.refresh() ?? true;
  }

  Future<void> _load() async {
    if (_profile == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      _error = null;
    }
    try {
      var uid = widget.uid;
      if (!RegExp(r'^\d+$').hasMatch(uid)) {
        final resolved = await WeiboApi.instance.resolveUid(uid);
        if (resolved == null) throw ApiException('找不到用户 ${widget.uid}');
        uid = resolved;
      }
      final extrasFuture = WeiboApi.instance
          .profileExtras(uid)
          .then<ProfileExtras?>((extras) => extras, onError: (_) => null);
      final results = await Future.wait<Object?>([
        WeiboApi.instance.userProfile(uid),
        extrasFuture,
      ]);
      final profile = results[0] as UserProfile?;
      final extras = results[1] as ProfileExtras?;
      if (profile == null) throw ApiException('找不到用户 ${widget.uid}');
      final settle = RouteTransitionGate.waitUntilIdle();
      if (settle != null) await settle;
      if (!mounted) return;
      TabController? oldController;
      setState(() {
        _profile = profile.withFollowing(RelationStore.instance.following(profile.user));
        _loading = false;
        if (extras != null) {
          _extras = extras;
          final tabs = extras.tabs;
          if (!listEquals(tabs, _tabs)) {
            final index = tabs.indexOf(_tabs[_tabController.index]);
            oldController = _tabController;
            oldController!.removeListener(_tabChanged);
            _tabs = tabs;
            _tabController = _newTabs(index < 0 ? 0 : index);
          }
        }
      });
      if (oldController != null) {
        final disposeMe = oldController!;
        WidgetsBinding.instance.addPostFrameCallback((_) => disposeMe.dispose());
      }
      _start(_tabs[_tabController.index]);
    } catch (error) {
      final settle = RouteTransitionGate.waitUntilIdle();
      if (settle != null) await settle;
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_profile == null) _error = error;
      });
    }
  }

  Future<void> _toggleFollow() async {
    final profile = _profile;
    if (profile == null || _followBusy || profile.user.id == Session.instance.uid) return;
    if (RelationStore.instance.following(profile.user)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text('不再关注 ${profile.user.screenName}？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('不再关注')),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    // The store owns the state, so the same person's row in a search result or a follow list sees
    // this tap without a reload. The page keeps the busy mark and mirrors the store's answer into
    // its own copy of the profile, which the header draws from.
    setState(() => _followBusy = true);
    final failure = await RelationStore.instance.toggleFollowing(profile.user);
    if (!mounted) return;
    setState(() {
      _followBusy = false;
      _profile = profile.withFollowing(RelationStore.instance.following(profile.user));
    });
    showMessage(context, failure ?? (RelationStore.instance.following(profile.user) ? '已关注' : '已取消关注'));
  }

  /// The page's `⋯`: the same menu, in the same place, as the one a post opens, so the app has one
  /// way of offering these rather than one per page.
  List<StatusAction> _menuActions(UserProfile profile, bool isSelf) {
    final user = profile.user;
    final blocked = RelationStore.instance.isBlocked(user.id);
    return [
      StatusAction(
        icon: Icons.ios_share_rounded,
        label: '分享用户',
        run: () async => shareText(userShareText(user)),
      ),
      StatusAction(
        icon: Icons.manage_search_rounded,
        label: '搜索微博',
        run: () async => openUserSearch(context, uid: user.id, name: user.screenName),
      ),
      StatusAction(
        icon: Icons.date_range_rounded,
        label: '按时间查看',
        run: () async => openUserTime(context, uid: user.id, name: user.screenName),
      ),
      if (!isSelf)
        StatusAction(
          icon: Icons.person_off_outlined,
          label: '一键拉黑',
          destructive: true,
          startsGroup: true,
          run: () => _blacklist(profile),
        ),
      if (!isSelf)
        StatusAction(
          icon: Icons.report_outlined,
          label: '举报用户',
          destructive: true,
          run: () async => openWeb(context, userReportLink(user.id)),
        ),
      if (!isSelf)
        StatusAction(
          icon: blocked ? Icons.visibility_outlined : Icons.block_rounded,
          label: blocked ? '取消屏蔽' : '屏蔽此人',
          run: () => blocked ? _unblock(user) : confirmBlockUser(context, user),
        ),
    ];
  }

  Future<void> _unblock(User user) async {
    await RelationStore.instance.setBlocked(user, false);
    Haptic.success.play();
    if (mounted) showMessage(context, '已取消屏蔽 @${user.screenName}');
  }

  Future<void> _blacklist(UserProfile profile) async {
    final user = profile.user;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('将 @${user.screenName} 加入黑名单？'),
        content: const Text('不看 TA 的微博，TA 不能评论、私信、@ 你，也不能关注你；已有的关注会被解除。可在微博的「设置 · 屏蔽设置」里解除。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('拉黑')),
        ],
      ),
    );
    if (ok != true) return;
    final failure = await RelationStore.instance.blacklist(user);
    if (!mounted) return;
    if (failure != null) {
      showMessage(context, failure);
      return;
    }
    setState(() => _profile = _profile?.withFollowing(false));
    showMessage(context, '已将 @${user.screenName} 加入黑名单');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final profile = _profile;
    final isSelf = profile != null && profile.user.id == Session.instance.uid;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: profile != null
          ? null
          : AppBar(
              flexibleSpace: lookBarBackground(context),
              title: Text(widget.uid, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
      body: StateSwitcher(
        child: Builder(
          key: ValueKey(profile != null ? 'profile' : (_loading ? 'loading' : 'error')),
          builder: (context) {
            if (profile == null && !_loading) {
              return Center(child: ErrorView(error: _error, onRetry: _load));
            }
            if (profile == null) return const _ProfileSkeleton();
            return InfRefreshIndicator(
              onRefresh: _refresh,
              notificationPredicate: nestedScrollRefreshPredicate,
              child: NestedScrollView(
                controller: _outer,
                physics: _outerPhysics,
                headerSliverBuilder: (context, _) => [
                  SliverOverlapAbsorber(
                    handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
                    sliver: _headerBar(context, profile, isSelf),
                  ),
                ],
                body: TabBarView(
                  controller: _tabController,
                  children: [
                    for (var i = 0; i < _tabs.length; i++)
                      KeepAlivePage(
                        key: ValueKey(_tabs[i]),
                        child: NestedTabScrollGate(
                          controller: _tabController,
                          index: i,
                          child: Builder(builder: (context) => _section(context, _tabs[i], profile.user.id)),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// The top bar with the whole header inside it, cover up under the status bar, and the tabs as its
  /// bottom; it folds down to the bar and the tabs.
  Widget _headerBar(BuildContext context, UserProfile profile, bool isSelf) {
    final scheme = Theme.of(context).colorScheme;
    final chrome = InfChrome.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final savedCover = isSelf ? Prefs.instance.customCoverFor(profile.user.id) : null;
    final localCover = _resolvedLocalCover(savedCover);
    final bar = lookBarBackground(context) ?? ColoredBox(color: scheme.surface);
    final header = SizeReporter(
      onHeight: (height) {
        if (height != _headerHeight) setState(() => _headerHeight = height);
      },
      child: _ProfileHeader(
        profile: profile,
        extras: _extras,
        localCoverPath: localCover,
        isSelf: isSelf,
        coverHeight: top + kToolbarHeight + 92,
        followBusy: _followBusy,
        onToggleFollow: _toggleFollow,
        onMessage: () => openChat(context, uid: profile.user.id, name: profile.user.screenName, avatar: profile.user.avatarUrl),
        onRelations: (kind) => openRelations(context, uid: profile.user.id, kind: kind),
      ),
    );
    final openHeight = math.max((_headerHeight ?? top + kToolbarHeight + 320) - top, kToolbarHeight) + _stripHeight;
    final hasCover = localCover != null || (_extras?.coverUrl ?? profile.coverUrl) != null;
    final tabs = DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5), width: 0.6)),
      ),
      child: ContentColumn(
        child: TabBar(
          controller: _tabController,
          isScrollable: _tabs.length > 5,
          tabAlignment: _tabs.length > 5 ? TabAlignment.start : null,
          indicatorSize: TabBarIndicatorSize.label,
          dividerHeight: 0,
          tabs: [for (final tab in _tabs) Tab(height: _stripHeight - 1, text: tab.label)],
        ),
      ),
    );
    final title = ValueListenableBuilder<double>(
      valueListenable: _folded,
      builder: (context, folded, child) => Opacity(
        opacity: ((folded - 0.7) / 0.3).clamp(0.0, 1.0),
        child: child,
      ),
      child: GestureDetector(
        onTap: _openHeader,
        child: ValueListenableBuilder<bool>(
          valueListenable: _locked,
          builder: (context, locked, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(profile.user.screenName, maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (locked) Icon(Icons.expand_more_rounded, size: 22, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
    final flexibleSpace = _HeaderSpace(
      header: header,
      folded: _folded,
      bar: bar,
      barCanFade: chrome.panelsCanFade,
      onTapBar: _openHeader,
    );
    return ValueListenableBuilder<bool>(
      valueListenable: _overCover,
      builder: (context, over, _) {
        final overCover = hasCover && over;
        final foreground = overCover ? Colors.white : scheme.onSurface;
        final icons = IconThemeData(color: foreground, shadows: overCover ? const [Shadow(color: Colors.black45, blurRadius: 6)] : null);
        return SliverAppBar(
          pinned: true,
          expandedHeight: openHeight,
          backgroundColor: scheme.surface,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          foregroundColor: foreground,
          iconTheme: icons,
          actionsIconTheme: icons,
          systemOverlayStyle: overCover ? SystemUiOverlayStyle.light : null,
          title: title,
          actions: chrome.barActions(context, [
            InfPopupAnchor<Object?>(
              originRadius: 20,
              // Against the button's own corner: the header is where the finger already is.
              placement: StatusMenuPlacement.anchored,
              actionsBuilder: (_) => _menuActions(profile, isSelf),
              targetBuilder: (_, open) => IconButton(
                onPressed: open,
                tooltip: '更多',
                icon: const Icon(Icons.more_horiz_rounded),
              ),
            ),
          ]),
          flexibleSpace: flexibleSpace,
          bottom: PreferredSize(preferredSize: const Size.fromHeight(_stripHeight), child: tabs),
        );
      },
    );
  }

  Widget _section(BuildContext context, ProfileTab tab, String uid) {
    if (tab == ProfileTab.photos) {
      final photos = _photos;
      if (photos == null) return const _NestedLoading();
      return _PhotoWall(pager: photos, uid: uid);
    }
    final pager = _pagers[_key(tab)];
    if (pager == null) return const _NestedLoading();
    if (tab == ProfileTab.videos) return _VideoWall(pager: pager);
    return PagedStatusList(
      key: PageStorageKey<String>('user-${_key(tab)}'),
      pager: pager,
      nested: true,
      underAppBar: false,
      refreshable: false,
      hideBlocked: false,
      header: tab == ProfileTab.posts ? _FilterRow(selected: _filter, onSelect: _selectFilter) : null,
      emptyText: switch (tab) {
        ProfileTab.featured => '还没有精选内容',
        ProfileTab.audio => '还没有音频',
        ProfileTab.articles => '还没有文章',
        _ => '还没有微博',
      },
    );
  }
}

const _stripHeight = 45.0;

/// The header sliding up under the bar as it folds, and the bar's own background coming in over
/// it at the end. Folded, the bar is what opens it again.
class _HeaderSpace extends StatelessWidget {
  const _HeaderSpace({
    required this.header,
    required this.folded,
    required this.bar,
    required this.barCanFade,
    required this.onTapBar,
  });

  final Widget header;
  final ValueListenable<double> folded;
  final Widget bar;
  final bool barCanFade;
  final VoidCallback onTapBar;

  @override
  Widget build(BuildContext context) {
    final settings = context.dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>()!;
    final shift = settings.maxExtent - settings.currentExtent;
    final barHeight = settings.minExtent - _stripHeight;
    return ValueListenableBuilder<double>(
      valueListenable: folded,
      child: header,
      builder: (context, value, child) {
        final barShown = ((value - 0.75) / 0.25).clamp(0.0, 1.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned(top: -shift, left: 0, right: 0, child: child!),
            if (barShown > 0)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: barHeight,
                child: IgnorePointer(
                  child: barCanFade ? Opacity(opacity: barShown, child: bar) : (barShown == 1 ? bar : const SizedBox()),
                ),
              ),
            if (value > 0.95)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: barHeight,
                child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: onTapBar),
              ),
          ],
        );
      },
    );
  }
}

/// While [locked], the header that has folded away does not come back with the posts scrolled
/// back to their top: the outer scroll stays at its end and the rest goes on as the posts'
/// overscroll, which is the refresh pull.
class _HeaderLockPhysics extends ScrollPhysics {
  const _HeaderLockPhysics({required this.locked, super.parent});

  final ValueGetter<bool> locked;

  @override
  _HeaderLockPhysics applyTo(ScrollPhysics? ancestor) => _HeaderLockPhysics(locked: locked, parent: buildParent(ancestor));

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    final end = position.maxScrollExtent;
    if (locked() && end > 0 && value < position.pixels && position.pixels >= end - 0.5) return value - position.pixels;
    return super.applyBoundaryConditions(position, value);
  }
}

/// A section not loaded yet, below the pinned tabs like the loaded ones.
class _NestedLoading extends StatelessWidget {
  const _NestedLoading();

  @override
  Widget build(BuildContext context) => CustomScrollView(
        slivers: [
          SliverOverlapInjector(handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context)),
          const SliverToBoxAdapter(child: LoadingFooter()),
        ],
      );
}

/// 全部 / 原创 / 图片 / 视频 above the 微博 section.
class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.selected, required this.onSelect});

  final ProfilePostFilter selected;
  final ValueChanged<ProfilePostFilter> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chrome = InfChrome.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          for (final filter in ProfilePostFilter.values) ...[
            Material(
              color: filter == selected
                  ? chrome.fill(scheme, scheme.primaryContainer, 1)
                  : chrome.fill(scheme, scheme.surfaceContainerHigh, 0.6),
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => onSelect(filter),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Text(
                    filter.label,
                    style: Theme.of(context).textTheme.labelLarge!.copyWith(
                          color: filter == selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
                          fontWeight: filter == selected ? FontWeight.w700 : FontWeight.w500,
                        ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}

/// A section drawn as a grid of tiles under the pinned tabs, paged like a list.
class _PagedGrid<T> extends StatelessWidget {
  const _PagedGrid({
    required this.storageKey,
    required this.pager,
    required this.aspectRatio,
    required this.emptyText,
    required this.emptyIcon,
    required this.itemBuilder,
  });

  final String storageKey;
  final PagingController<T> pager;
  final double aspectRatio;
  final String emptyText;
  final IconData emptyIcon;
  final Widget Function(BuildContext context, int index, T item) itemBuilder;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: pager,
      builder: (context, _) {
        final gutter = contentGutter(context);
        final Widget content;
        if (pager.items.isEmpty) {
          final Widget state;
          if (pager.error != null) {
            state = ErrorView(error: pager.error, onRetry: pager.refresh);
          } else if (pager.loading || pager.refreshedAt == null) {
            state = const LoadingFooter();
          } else {
            state = EmptyHint(text: emptyText, icon: emptyIcon);
          }
          content = SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.only(top: 60), child: Center(child: state)));
        } else {
          content = SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter + 3, 3, gutter + 3, 0),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: WindowClass.of(context).wide ? 5 : 3,
                mainAxisSpacing: 3,
                crossAxisSpacing: 3,
                childAspectRatio: aspectRatio,
              ),
              itemCount: pager.items.length,
              itemBuilder: (context, index) => itemBuilder(context, index, pager.items[index]),
            ),
          );
        }
        final Widget footer = pager.items.isEmpty ? const SizedBox.shrink() : PagerTail(pager, gap: 24);
        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            pager.onScroll(notification);
            return false;
          },
          child: CustomScrollView(
            key: PageStorageKey<String>(storageKey),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverOverlapInjector(handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context)),
              content,
              SliverToBoxAdapter(child: footer),
              SliverToBoxAdapter(child: SizedBox(height: 12 + MediaQuery.paddingOf(context).bottom)),
            ],
          ),
        );
      },
    );
  }
}

/// 视频: covers with their length and the post's words; a tap plays, a long press opens the post.
class _VideoWall extends StatelessWidget {
  const _VideoWall({required this.pager});

  final PagingController<Status> pager;

  @override
  Widget build(BuildContext context) {
    return _PagedGrid<Status>(
      storageKey: 'user-videos',
      pager: pager,
      aspectRatio: 3 / 4,
      emptyText: '还没有视频',
      emptyIcon: Icons.smart_display_outlined,
      itemBuilder: (context, index, status) {
        final video = [...status.media, ...?status.repostOf?.media].where((media) => media.kind == MediaKind.video).firstOrNull;
        void openPost() => openStatus(context, statusId: status.id, seed: status);
        return GestureDetector(
          onTap: video == null
              ? openPost
              : () => openVideo(
                    context,
                    video.url,
                    coverUrl: video.previewUrl,
                    statusId: status.id,
                    hdrUrl: video.hdrUrl,
                    isHdr: video.isHdr,
                  ),
          onLongPress: () {
            Haptic.longPress.play();
            openPost();
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Stack(
              fit: StackFit.expand,
              children: [
                SmartImage(url: video?.previewUrl ?? status.images.firstOrNull?.previewUrl, fit: BoxFit.cover),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black54],
                      stops: [0.55, 1],
                    ),
                  ),
                ),
                Positioned(
                  left: 6,
                  right: 6,
                  bottom: 5,
                  child: Text(
                    status.text.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 11, height: 1.3),
                  ),
                ),
                if (video != null && video.durationMs > 0)
                  Positioned(
                    right: 5,
                    top: 5,
                    child: _Badge(text: _duration(video.durationMs)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _duration(int ms) {
    final seconds = ms ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}

/// 相册: every picture the account has posted; a tap opens the viewer on all of them, a long press
/// the post it came from.
class _PhotoWall extends StatelessWidget {
  const _PhotoWall({required this.pager, required this.uid});

  final PagingController<ProfilePhoto> pager;
  final String uid;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _PagedGrid<ProfilePhoto>(
      storageKey: 'user-photos',
      pager: pager,
      aspectRatio: 1,
      emptyText: '相册里还没有图片',
      emptyIcon: Icons.photo_library_outlined,
      itemBuilder: (context, index, photo) {
        final tag = 'wall-$uid-$index';
        return ViewerHero(
          tag: tag,
          transitionOnUserGestures: true,
          child: GestureDetector(
            onTap: () => openImage(context, media: [for (final item in pager.items) item.media], index: index, heroTag: tag),
            onLongPress: photo.statusId == null
                ? null
                : () {
                    Haptic.longPress.play();
                    openStatus(context, statusId: photo.statusId!);
                  },
            child: Stack(
              fit: StackFit.expand,
              children: [
                SmartImage(url: photo.media.previewUrl, fit: BoxFit.cover, placeholderColor: scheme.surfaceContainerHigh),
                if (photo.media.isLive) const Positioned(left: 5, bottom: 5, child: _Badge(text: '实况')),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.56), borderRadius: BorderRadius.circular(4)),
      child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 10, height: 1.2)),
    );
  }
}

/// The profile header's silhouette (cover, avatar, name, counts), so the real one fades in over
/// something of the same shape instead of replacing a spinner.
class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SkeletonPulse(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: 170,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                const Positioned.fill(child: SkeletonBox(radius: 0)),
                Positioned(
                  left: 16,
                  bottom: -30,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
                    child: const SkeletonBox(width: 70, height: 70, radius: 35),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 42),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 140, height: 20),
                SizedBox(height: 12),
                SkeletonBox(width: double.infinity, height: 12),
                SizedBox(height: 12),
                SkeletonBox(width: 200, height: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.profile,
    required this.extras,
    required this.localCoverPath,
    required this.isSelf,
    required this.coverHeight,
    required this.followBusy,
    required this.onToggleFollow,
    required this.onMessage,
    required this.onRelations,
  });

  final UserProfile profile;
  final ProfileExtras? extras;
  final String? localCoverPath;
  final bool isSelf;

  /// From the very top of the screen: the cover runs up under the status bar and the top bar.
  final double coverHeight;
  final bool followBusy;
  final VoidCallback onToggleFollow;
  final VoidCallback onMessage;
  final ValueChanged<RelationKind> onRelations;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final chrome = InfChrome.of(context);
    final user = profile.user;
    final extras = this.extras;
    final interactions = extras?.interactions;
    final facts = extras?.facts ?? const <String>[];
    final cover = extras?.coverUrl ?? profile.coverUrl;
    final hasCover = localCoverPath != null || cover != null;
    final remoteCover = cover == null ? ColoredBox(color: scheme.surfaceContainerHigh) : SmartImage(url: cover, fit: BoxFit.cover);
    final avatarTag = 'avatar-${user.id}';
    return ColoredBox(
      color: scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: coverHeight,
            child: Stack(
              clipBehavior: Clip.none,
              fit: StackFit.expand,
              children: [
                if (localCoverPath != null)
                  Image.file(File(localCoverPath!), fit: BoxFit.cover, errorBuilder: (_, _, _) => remoteCover)
                else
                  remoteCover,
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        hasCover ? Colors.black38 : Colors.transparent,
                        Colors.transparent,
                        Colors.transparent,
                        scheme.surface.withValues(alpha: 0.85),
                      ],
                      stops: const [0, 0.32, 0.55, 1],
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: -30,
                  child: ContentColumn(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          GestureDetector(
                            onTap: user.avatarUrl == null
                                ? null
                                : () => openImage(
                                      context,
                                      media: [Media.image(avatarLarge(user.avatarUrl!), previewUrl: user.avatarUrl)],
                                      heroTag: avatarTag,
                                    ),
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
                              child: ViewerHero(
                                tag: avatarTag,
                                child: Avatar(
                                  url: user.avatarUrl,
                                  size: 70,
                                  verified: user.verified,
                                  verifiedBadge: extras?.verified ?? user.verifiedBadge,
                                ),
                              ),
                            ),
                          ),
                          const Spacer(),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 40),
                            child: _actions(context, scheme, chrome),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 38),
          ContentColumn(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(user.screenName, style: textTheme.titleLarge),
                      if ((extras?.gender ?? user.gender) case final gender?) GenderMark(female: gender == 'f', size: 19),
                      if ((extras?.verified ?? user.verifiedBadge) case final badge?) VerifiedMark(badge: badge, size: 20),
                      if ((extras?.vip ?? user.vip) case final vip?) VipMark(vip: vip, height: 16),
                    ],
                  ),
                  if (profile.verifiedReason != null && profile.verifiedReason!.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(profile.verifiedReason!, style: textTheme.bodySmall?.copyWith(color: scheme.primary)),
                  ],
                  if (user.description.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(user.description, style: textTheme.bodyMedium),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 18,
                    runSpacing: 6,
                    children: [
                      UserCount(label: '关注', value: user.followingCount, onTap: () => onRelations(RelationKind.following)),
                      UserCount(label: '粉丝', value: user.followersCount, onTap: () => onRelations(RelationKind.followers)),
                      UserCount(label: '微博', value: user.statusesCount),
                      if (extras?.likes != null) UserCount(label: '获赞', value: extras!.likes!),
                    ],
                  ),
                  if (interactions != null && interactions > 0) ...[
                    const SizedBox(height: 6),
                    Text(
                      [
                        '转评赞 ${compactCount(interactions)}',
                        if (extras?.comments != null) '评论 ${compactCount(extras!.comments!)}',
                        if (extras?.reposts != null) '转发 ${compactCount(extras!.reposts!)}',
                      ].join(' · '),
                      style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                  if (facts.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final fact in facts)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: chrome.fill(scheme, scheme.surfaceContainerHigh, 0.7),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(fact, style: textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actions(BuildContext context, ColorScheme scheme, InfChrome chrome) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (profile.followsYou && !isSelf)
          Container(
            margin: const EdgeInsets.only(right: 8),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: chrome.fill(scheme, scheme.surface, 0.82),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text('关注了你', style: Theme.of(context).textTheme.labelSmall),
          ),
        if (!isSelf) ...[
          SizedBox(
            height: 34,
            child: OutlinedButton(
              onPressed: onMessage,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 13),
                backgroundColor: chrome.fill(scheme, scheme.surface, 0.72),
              ),
              child: const Text('私信', style: TextStyle(fontSize: 12)),
            ),
          ),
          const SizedBox(width: 7),
          SizedBox(
            height: 34,
            child: profile.following
                ? OutlinedButton(
                    onPressed: followBusy ? null : onToggleFollow,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      backgroundColor: chrome.fill(scheme, scheme.surface, 0.72),
                    ),
                    child: followBusy
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('已关注', style: TextStyle(fontSize: 12)),
                  )
                : FilledButton(
                    onPressed: followBusy ? null : onToggleFollow,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      minimumSize: const Size(0, 34),
                    ),
                    child: followBusy
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(profile.followsYou ? '回关' : '关注', style: const TextStyle(fontSize: 12)),
                  ),
          ),
        ],
      ],
    );
  }
}
