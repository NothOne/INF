import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api.dart';
import '../../core/error_text.dart';
import '../../core/haptics.dart';
import '../../core/image_url.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/navigation.dart';
import '../../core/paging.dart';
import '../../core/prefs.dart';
import '../../core/session.dart';
import '../../core/shell_tabs.dart';
import '../../core/status_store.dart';
import '../../core/temp_files.dart';
import '../../core/touches.dart';
import '../../core/widgets/inf_icons.dart';
import '../../core/version.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pager_tail.dart';
import '../../core/widgets/refresh.dart';
import '../../core/widgets/smart_image.dart';
import '../../core/widgets/status_actions.dart';
import '../../core/widgets/status_card_host.dart';
import '../../core/widgets/status_menu_route.dart';
import '../../core/widgets/transitions.dart';
import '../../core/widgets/user_marks.dart';
import '../../core/widgets/viewer_hero.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.standalone = false});

  /// True when pushed as a standalone route (e.g. from a home top-bar shortcut).
  final bool standalone;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> with ShellTabAware {
  UserProfile? _profile = WeiboApi.instance.cachedSelfProfile();
  ProfileExtras? _extras = WeiboApi.instance.cachedSelfProfileExtras();
  PagingController<Status>? _posts;
  String? _postsUid;

  bool _loading = false;

  /// Something was posted or edited elsewhere; the next time this tab is shown the posts follow.
  bool _feedDirty = false;

  Object? _error;
  DateTime? _loadedAt;

  /// Bumped whenever a load is abandoned (logout, an account switch), so its answer cannot land
  /// on the page after the state it was asked for is gone.
  int _generation = 0;

  final ScrollController _scroll = ScrollController();
  final ImagePicker _picker = ImagePicker();

  /// 0 with the header open, 1 once only the bar is left.
  final ValueNotifier<double> _folded = ValueNotifier<double>(0);

  /// True while the toolbar sits over the cover (`folded < 0.6`); notifies once on crossing
  /// instead of rebuilding the whole [SliverAppBar] and its liquid-glass actions on every pixel.
  final ValueNotifier<bool> _overCover = ValueNotifier<bool>(true);

  String? _checkedCoverPath;
  bool _checkedCoverExists = false;

  double? _headerHeight;

  /// How far the header travels before it is under the bar; measured from the header's real height.
  double _collapseExtent = 1;

  @override
  InfNavDest get shellTab => InfNavDest.profile;

  @override
  void initState() {
    super.initState();
    Session.instance.addListener(_sessionChanged);
    StatusStore.instance.feedRevision.addListener(_feedChanged);
    _scroll.addListener(_scrollMoved);
    if (widget.standalone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) onTabShown(first: true);
      });
    }
    // No request here for the tab instance: it is built ahead of time offstage, and `onTabShown`
    // is when the reader actually arrives.
  }

  @override
  void dispose() {
    Session.instance.removeListener(_sessionChanged);
    StatusStore.instance.feedRevision.removeListener(_feedChanged);
    _scroll.dispose();
    _folded.dispose();
    _overCover.dispose();
    _posts?.dispose();
    super.dispose();
  }

  bool get _signedIn {
    final session = Session.instance;
    return session.state == SessionState.loggedIn || (session.state == SessionState.checking && _profile != null);
  }

  @override
  void onTabShown({required bool first}) {
    if (Session.instance.state != SessionState.loggedIn) return;
    final last = _loadedAt;
    final stale = last == null || DateTime.now().difference(last) > const Duration(minutes: 2);
    if (!stale && _feedDirty && _posts != null) {
      _feedDirty = false;
      unawaited(_posts!.refresh(background: true));
      return;
    }
    if (stale || _feedDirty) {
      _feedDirty = false;
      unawaited(_sync(background: true));
    }
  }

  void _sessionChanged() {
    final session = Session.instance;
    if (session.state == SessionState.loggedIn) {
      if (_profile != null && _profile!.user.id != session.uid) _reset();
      if ((widget.standalone || currentShellTab.value == shellTab) && _profile == null && _loadedAt == null) {
        unawaited(_load());
      }
    } else if (session.state == SessionState.loggedOut) {
      if (_profile != null || _extras != null || _posts != null) _reset();
    } else if (session.switchingAccount) {
      if (_profile != null && _profile!.user.id != session.uid) _reset();
    } else if (session.state == SessionState.unreachable) {
      final activeUid = session.activeAccount?.uid;
      if (_profile != null && activeUid != null && _profile!.user.id != activeUid) _reset();
    }
  }

  /// A post or an edit just went through. Refresh now when the reader is here (the composer is a
  /// page on top of this tab), otherwise remember it for [onTabShown].
  void _feedChanged() {
    _feedDirty = true;
    if (currentShellTab.value != shellTab) return;
    _feedDirty = false;
    _posts?.refresh(background: true);
  }

  Future<void> _sync({required bool background}) async {
    final hadPosts = _posts != null;
    await _load();
    if (hadPosts) await _posts?.refresh(background: background);
  }

  static bool _hasProfileExtras(ProfileExtras extras) =>
      extras.facts.isNotEmpty ||
      extras.likes != null ||
      extras.vip != null ||
      extras.coverUrl != null ||
      extras.verified != null ||
      extras.gender != null ||
      extras.interactions != null ||
      extras.comments != null ||
      extras.reposts != null ||
      !identical(extras.tabs, ProfileTab.fallback);

  Future<void> _load() async {
    final uid = Session.instance.uid;
    if (uid == null || _loading) return;
    final generation = ++_generation;
    final hadProfile = _profile != null;
    if (!hadProfile) {
      _profile = WeiboApi.instance.cachedSelfProfile();
      _extras ??= WeiboApi.instance.cachedSelfProfileExtras();
    }
    _loading = true;
    _error = null;
    final postsCreated = _ensurePosts(uid, notify: false);
    if (!hadProfile || postsCreated) setState(() {});
    final profileFuture = WeiboApi.instance.userProfile(uid);
    final extrasFuture = WeiboApi.instance
        .profileExtras(uid)
        .then<ProfileExtras?>((extras) => extras, onError: (_) => null);
    try {
      final results = await Future.wait<Object?>([profileFuture, extrasFuture]);
      final settle = RouteTransitionGate.waitUntilIdle();
      if (settle != null) await settle;
      if (!mounted || generation != _generation) return;
      final profile = results[0] as UserProfile?;
      final extras = results[1] as ProfileExtras?;
      final nextExtras = (extras != null && _hasProfileExtras(extras)) ? extras : _extras;
      if (profile == null) {
        setState(() {
          _loading = false;
          _error = ApiException('个人资料暂时没加载出来');
          _extras = nextExtras;
        });
      } else {
        Session.instance.rememberAccountProfile(
          uid: profile.user.id.isNotEmpty ? profile.user.id : uid,
          screenName: profile.user.screenName,
          avatarUrl: profile.user.avatarUrl,
        );
        setState(() {
          _loading = false;
          _profile = profile;
          _extras = nextExtras;
          _loadedAt = DateTime.now();
        });
      }
    } catch (error) {
      final settle = RouteTransitionGate.waitUntilIdle();
      if (settle != null) await settle;
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    } finally {
      if (generation == _generation) _loading = false;
    }
  }

  bool _ensurePosts(String uid, {bool notify = true}) {
    if (_posts != null && _postsUid == uid) return false;
    _posts?.dispose();
    final cached = uid == Session.instance.uid ? WeiboApi.instance.cachedSelfTimeline() : null;
    final pager = PagingController<Status>(
      fetch: (cursor) => WeiboApi.instance.userTimeline(uid, cursor),
      id: (status) => status.id,
      remember: StatusStore.instance.remember,
    );
    if (cached != null) pager.seed(cached);
    _posts = pager;
    _postsUid = uid;
    if (notify && mounted) setState(() {});
    unawaited(pager.refresh(background: cached != null));
    return true;
  }

  void _reset() {
    _generation++;
    _posts?.dispose();
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    setState(() {
      _profile = null;
      _extras = null;
      _posts = null;
      _postsUid = null;
      _error = null;
      _loadedAt = null;
      _loading = false;
      _feedDirty = false;
    });
  }

  Future<bool> _refresh() async {
    if (Session.instance.uid == null) return true;
    await _load();
    return await _posts?.refresh() ?? _loadedAt != null;
  }

  void _openAvatar(User user) {
    final url = user.avatarUrl;
    if (url == null) return;
    openImage(
      context,
      media: [Media.image(avatarLarge(url), previewUrl: url)],
      heroTag: _avatarTag,
    );
  }

  String? _localCoverOf(String uid) {
    final path = Prefs.instance.customCoverFor(uid);
    if (path == null) {
      _checkedCoverPath = null;
      _checkedCoverExists = false;
      return null;
    }
    if (_checkedCoverPath != path) {
      _checkedCoverPath = path;
      _checkedCoverExists = File(path).existsSync();
    }
    return _checkedCoverExists ? path : null;
  }

  Future<void> _pickCustomCover(String uid) async {
    try {
      final picked = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 92);
      if (picked == null) return;
      final previous = Prefs.instance.customCoverFor(uid);
      final saved = await CoverFiles.save(uid, File(picked.path), replacing: previous);
      await Prefs.instance.setCustomCover(uid, saved);
      Haptic.success.play();
      if (mounted) showMessage(context, '已更换封面（仅自己可见）');
    } catch (_) {
      Haptic.error.play();
      if (mounted) showMessage(context, '封面图片读取失败');
    }
  }

  Future<void> _resetCustomCover(String uid) async {
    final previous = Prefs.instance.customCoverFor(uid);
    await Prefs.instance.setCustomCover(uid, null);
    await CoverFiles.delete(previous);
    Haptic.toggleOff.play();
    if (mounted) showMessage(context, '已恢复默认封面');
  }

  void _showCoverMenu(String uid, {BuildContext? anchor}) {
    final hasCustom = _localCoverOf(uid) != null;
    final actions = [
      StatusAction(
        icon: Icons.photo_library_outlined,
        label: '更换封面',
        detail: '仅自己可见',
        run: () => _pickCustomCover(uid),
      ),
      if (hasCustom)
        StatusAction(
          icon: Icons.restore_rounded,
          label: '恢复默认封面',
          destructive: true,
          run: () => _resetCustomCover(uid),
        ),
    ];
    if (anchor != null) {
      showGlassActions(
        context,
        anchor: anchor,
        originRadius: 20,
        placement: StatusMenuPlacement.anchored,
        actions: actions,
      );
      return;
    }
    final point = Touches.lastDown;
    showGlassActions(
      context,
      anchor: context,
      origin: point == null ? null : menuOriginAt(point),
      originRadius: 12,
      placement: point == null ? StatusMenuPlacement.centred : StatusMenuPlacement.atPointer,
      actions: actions,
    );
  }

  void _scrollMoved() {
    if (!_scroll.hasClients) return;
    final next = (_scroll.position.pixels / _collapseExtent).clamp(0.0, 1.0);
    if ((next - _folded.value).abs() > 0.001) {
      _folded.value = next;
      _overCover.value = next < 0.6;
    }
  }

  Future<void> _openHeader() async {
    if (!_scroll.hasClients) return;
    Haptic.selection.play();
    await _scroll.animateTo(
      0,
      duration: InfMotion.push,
      curve: InfMotion.emphasized,
    );
  }

  void _headerMeasured(double height) {
    if (!mounted || height == _headerHeight) return;
    final top = MediaQuery.paddingOf(context).top;
    setState(() {
      _headerHeight = height;
      _collapseExtent = math.max(height - top - kToolbarHeight, 1);
    });
  }

  List<_QuickAction> _actions(BuildContext context) {
    final uid = _profile?.user.id ?? Session.instance.uid;
    void needsLogin(VoidCallback run) {
      if (uid == null) {
        openLogin(context);
        return;
      }
      run();
    }

    return [
      _QuickAction(
        icon: Icons.edit_note_rounded,
        label: '草稿箱',
        onTap: () => openDrafts(context),
      ),
      _QuickAction(
        icon: Icons.history_rounded,
        label: '浏览记录',
        onTap: () => openViewed(context),
      ),
      _QuickAction(
        icon: Icons.favorite_border_rounded,
        glyph: (color) => InfLikeIcon(liked: false, size: 20, color: color),
        label: '赞过',
        onTap: () => needsLogin(() => openLiked(context, uid!)),
      ),
      _QuickAction(
        icon: Icons.people_outline_rounded,
        label: '我的好友',
        onTap: () => needsLogin(() => openFriends(context)),
      ),
      _QuickAction(
        icon: Icons.tag_rounded,
        glyph: (color) => InfSuperTopicIcon(size: 20, color: color),
        label: '超话',
        onTap: () => openSuperTopics(context),
      ),
      _QuickAction(
        icon: Icons.live_tv_rounded,
        label: '直播',
        onTap: () => openLiveSquare(context),
      ),
      _QuickAction(
        icon: Icons.settings_outlined,
        label: '设置',
        onTap: () => openSettings(context),
      ),
      if (_signedIn || Session.instance.accounts.isNotEmpty)
        _QuickAction(
          icon: Icons.manage_accounts_outlined,
          label: '账号管理',
          onTap: () => openAccounts(context),
        )
      else
        _QuickAction(
          icon: Icons.login_rounded,
          label: '登录',
          onTap: () => openLogin(context),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Session.instance,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: widget.standalone ? Theme.of(context).colorScheme.surface : Colors.transparent,
          body: InfRefreshIndicator(
            onRefresh: _refresh,
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                _posts?.onScroll(notification);
                return false;
              },
              child: CustomScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  _headerSliver(context),
                  SliverToBoxAdapter(
                    child: _QuickGrid(actions: _actions(context)),
                  ),
                  SliverToBoxAdapter(child: _sectionHeader(context)),
                  _postsSliver(context),
                  SliverToBoxAdapter(child: _footer(context)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _headerSliver(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final profile = _profile;
    final Widget content;
    if (profile != null) {
      content = AnimatedBuilder(
        animation: Prefs.instance.coverNotifier,
        builder: (context, _) => _ProfileHeader(
          profile: profile,
          extras: _extras,
          localCoverPath: _localCoverOf(profile.user.id),
          topInset: top,
          onAvatar: () => _openAvatar(profile.user),
          onCover: () => _showCoverMenu(profile.user.id),
          onRelations: (kind) => openRelations(context, uid: profile.user.id, kind: kind),
        ),
      );
    } else if (Session.instance.state == SessionState.loggedOut) {
      content = _LoggedOutHeader(
        topInset: top,
        onLogin: () => openLogin(context),
      );
    } else if (!_loading && _error != null) {
      content = _FailedHeader(topInset: top, error: _error, onRetry: _load);
    } else {
      content = _HeaderSkeleton(topInset: top);
    }
    final header = SizeReporter(onHeight: _headerMeasured, child: content);
    final openHeight = math.max(
      (_headerHeight ?? top + kToolbarHeight + 240) - top,
      kToolbarHeight,
    );
    final scheme = Theme.of(context).colorScheme;
    final chrome = InfChrome.of(context);
    final bar = lookBarBackground(context) ?? ColoredBox(color: scheme.surface);
    final title = ValueListenableBuilder<double>(
      valueListenable: _folded,
      builder: (context, folded, child) => Opacity(
        opacity: ((folded - 0.7) / 0.3).clamp(0.0, 1.0),
        child: child,
      ),
      child: Text(
        profile?.user.screenName ?? '我',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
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
      builder: (context, overCover, _) {
        final foreground = overCover ? Colors.white : scheme.onSurface;
        final icons = IconThemeData(
          color: foreground,
          shadows: overCover ? const [Shadow(color: Colors.black45, blurRadius: 6)] : null,
        );
        final systemOverlayStyle = overCover
            ? SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent,
              )
            : Theme.of(context).brightness == Brightness.dark
                ? SystemUiOverlayStyle.light.copyWith(
                    statusBarColor: Colors.transparent,
                  )
                : SystemUiOverlayStyle.dark.copyWith(
                    statusBarColor: Colors.transparent,
                  );
        return SliverAppBar(
          pinned: true,
          expandedHeight: openHeight,
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          foregroundColor: foreground,
          iconTheme: icons,
          actionsIconTheme: icons,
          systemOverlayStyle: systemOverlayStyle,
          title: title,
          actions: profile == null
              ? null
              : chrome.barActions(context, [
                  Builder(
                    builder: (buttonContext) => IconButton(
                      onPressed: () => _showCoverMenu(profile.user.id, anchor: buttonContext),
                      tooltip: '自定义封面',
                      icon: const Icon(Icons.wallpaper_rounded),
                    ),
                  ),
                ]),
          flexibleSpace: flexibleSpace,
        );
      },
    );
  }

  Widget _sectionHeader(BuildContext context) {
    final user = _profile?.user;
    return ContentColumn(
      child: SectionHeader(
        title: '我的微博',
        action: user == null
            ? null
            : TextButton(
                onPressed: () => openUser(context, user.id, seed: user),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('进入主页'),
                    Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _postsSliver(BuildContext context) {
    if (!_signedIn) {
      return SliverToBoxAdapter(
        child: _LoginPrompt(onLogin: () => openLogin(context)),
      );
    }
    final pager = _posts;
    if (pager == null) return const SliverToBoxAdapter(child: LoadingFooter());
    return AnimatedBuilder(
      animation: Listenable.merge([pager, StatusStore.instance.deletedRevision]),
      builder: (context, _) {
        if (pager.items.isEmpty) {
          final Widget state;
          if (pager.error != null) {
            state = Padding(
              padding: const EdgeInsets.fromLTRB(24, 36, 24, 36),
              child: ErrorView(error: pager.error, onRetry: pager.refresh),
            );
          } else if (pager.loading || pager.refreshedAt == null) {
            state = const LoadingFooter();
          } else {
            state = const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: EmptyHint(text: '还没有发过微博', icon: Icons.edit_note_rounded),
            );
          }
          return SliverToBoxAdapter(child: state);
        }
        final gutter = contentGutter(context);
        return SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate((context, index) {
              if (index == pager.items.length) return PagerTail(pager, gap: 24);
              final status = pager.items[index];
              if (StatusStore.instance.isDeleted(status.id)) {
                return SizedBox.shrink(key: ValueKey(status.id));
              }
              return AppearIn(
                key: ValueKey(status.id),
                animate: pager.fresh.contains(status.id),
                child: Column(
                  children: [
                    buildStatusCard(
                      context,
                      status,
                      heroScope: 'me-${status.id}-$index',
                    ),
                    const Divider(),
                  ],
                ),
              );
            }, childCount: pager.items.length + 1),
          ),
        );
      },
    );
  }

  Widget _footer(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final gutter = contentGutter(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        gutter + 20,
        18,
        gutter + 20,
        ShellLayout.clearance(context, 126) + MediaQuery.paddingOf(context).bottom,
      ),
      child: Text(
        'INF $appVersion · 个人学习用的微博第三方客户端，通过网页版接口访问你自己的账号，与新浪微博官方无关。',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.6),
      ),
    );
  }
}

const _avatarTag = 'self-avatar';

/// The two-row menu. Four cells to a row leaves one row for the ways into the account and one for
/// its tools, and no cell changes width when another one's label wraps: it cannot, at one line.
class _QuickGrid extends StatelessWidget {
  const _QuickGrid({required this.actions});

  final List<_QuickAction> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chrome = InfChrome.of(context);
    Widget row(List<_QuickAction?> items) => Row(
          children: [
            for (final action in items)
              Expanded(child: action == null ? const SizedBox.shrink() : _QuickTile(action: action)),
          ],
        );
    return ContentColumn(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
        child: Material(
          color: chrome.fill(scheme, scheme.surfaceContainerLow, 0.9),
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < actions.length; i += 4) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 0.6,
                    indent: 14,
                    endIndent: 14,
                    color: scheme.outlineVariant.withValues(alpha: 0.35),
                  ),
                row([
                  ...actions.sublist(i, (i + 4) > actions.length ? actions.length : i + 4),
                  for (var pad = actions.length - i; pad < 4; pad++) null,
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickAction {
  const _QuickAction({
    required this.icon,
    this.glyph,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Widget Function(Color color)? glyph;
  final String label;
  final VoidCallback onTap;
}

class _QuickTile extends StatelessWidget {
  const _QuickTile({required this.action});

  final _QuickAction action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chrome = InfChrome.of(context);
    final color = scheme.primary;
    return InkWell(
      onTap: () {
        Haptic.selection.play();
        action.onTap();
      },
      child: SizedBox(
        height: 82,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: chrome.fill(scheme, color, 0.1),
                borderRadius: BorderRadius.circular(13),
              ),
              child: action.glyph?.call(color) ?? Icon(action.icon, size: 21, color: color),
            ),
            const SizedBox(height: 7),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The header sliding up under the bar as it folds, and the bar's own background coming in over it
/// at the end. Folded, the bar is what opens it again.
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
    final barHeight = settings.minExtent;
    // The header's own lower half reaches the bar well before the flexible space has finished
    // folding, so the bar's fill has to start before that; otherwise the account facts and the
    // counts show through the transparent toolbar while the page is still collapsing.
    return ValueListenableBuilder<double>(
      valueListenable: folded,
      child: header,
      builder: (context, value, child) {
        final barShown = ((value - 0.45) / 0.25).clamp(0.0, 1.0);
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
                  child: barCanFade
                      ? Opacity(opacity: barShown, child: bar)
                      : Stack(
                          fit: StackFit.expand,
                          children: [
                            // Glass cannot be faded (it would sample an empty layer and turn grey), so
                            // a flat page-colour backing carries the fade and the glass arrives whole
                            // once the bar is the only thing left.
                            Opacity(
                              opacity: barShown,
                              child: ColoredBox(color: Theme.of(context).colorScheme.surface),
                            ),
                            if (barShown == 1) bar,
                          ],
                        ),
                ),
              ),
            if (value > 0.95)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: barHeight,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: onTapBar,
                ),
              ),
          ],
        );
      },
    );
  }
}

const _coverScrim = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Colors.black45, Colors.transparent, Colors.black38, Color(0xA8000000)],
  stops: [0, 0.35, 0.7, 1],
);

class _CoverFallback extends StatelessWidget {
  const _CoverFallback();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primary,
            Color.lerp(scheme.primary, scheme.tertiary, 0.55)!,
            scheme.tertiary,
          ],
        ),
      ),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.profile,
    required this.extras,
    required this.localCoverPath,
    required this.topInset,
    required this.onAvatar,
    required this.onCover,
    required this.onRelations,
  });

  final UserProfile profile;
  final ProfileExtras? extras;
  final String? localCoverPath;
  final double topInset;
  final VoidCallback onAvatar;
  final VoidCallback onCover;
  final ValueChanged<RelationKind> onRelations;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final user = profile.user;
    final cover = extras?.coverUrl ?? profile.coverUrl;
    final coverHeight = topInset + kToolbarHeight + 128;
    final vip = extras?.vip ?? user.vip;
    final facts = extras?.facts ?? const <String>[];
    final verifiedReason = profile.verifiedReason;
    final gender = extras?.gender ?? user.gender;
    final badge = extras?.verified ?? user.verifiedBadge;
    final bio = user.description.trim();
    final remoteCover = cover == null ? const _CoverFallback() : SmartImage(url: cover, fit: BoxFit.cover);
    final nameRow = Row(
      children: [
        Flexible(
          child: Text(
            user.screenName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.titleLarge?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              shadows: const [
                Shadow(
                  color: Colors.black54,
                  blurRadius: 8,
                ),
              ],
            ),
          ),
        ),
        if (gender != null) ...[
          const SizedBox(width: 5),
          GenderMark(female: gender == 'f', size: 19),
        ],
        if (badge != null) ...[
          const SizedBox(width: 4),
          VerifiedMark(badge: badge, size: 20),
        ],
        if (vip != null) ...[
          const SizedBox(width: 4),
          VipMark(vip: vip, height: 16),
        ],
      ],
    );
    final bioWidget = bio.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              bio,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                color: Colors.white.withValues(alpha: 0.88),
                height: 1.4,
                shadows: const [
                  Shadow(
                    color: Colors.black45,
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: coverHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onCover,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (localCoverPath != null)
                      Image.file(
                        File(localCoverPath!),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => remoteCover,
                      )
                    else
                      remoteCover,
                    const DecoratedBox(
                      decoration: BoxDecoration(gradient: _coverScrim),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 14,
                child: ContentColumn(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        _CoverAvatar(user: user, verifiedBadge: badge, onTap: onAvatar),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Mirror the bio's height above the nickname so the nickname's vertical
                              // centerline always aligns with the avatar's center regardless of bio length.
                              if (bioWidget != null)
                                IgnorePointer(
                                  child: ExcludeSemantics(
                                    child: Visibility.maintain(visible: false, child: bioWidget),
                                  ),
                                ),
                              nameRow,
                              ?bioWidget,
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        ColoredBox(
          color: scheme.surface,
          child: ContentColumn(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (verifiedReason != null) ...[
                    Text(
                      verifiedReason,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (vip != null || facts.isNotEmpty) ...[
                    Row(
                      children: [
                        if (vip != null) _MemberChip(vip: vip),
                        if (vip != null && facts.isNotEmpty) const SizedBox(width: 10),
                        if (facts.isNotEmpty)
                          Expanded(
                            child: Text(
                              facts.join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  Wrap(
                    spacing: 18,
                    runSpacing: 6,
                    children: [
                      UserCount(
                        label: '关注',
                        value: user.followingCount,
                        onTap: () => onRelations(RelationKind.following),
                      ),
                      UserCount(
                        label: '粉丝',
                        value: user.followersCount,
                        onTap: () => onRelations(RelationKind.followers),
                      ),
                      UserCount(label: '微博', value: user.statusesCount),
                      if (extras?.likes != null) UserCount(label: '获赞', value: extras!.likes!),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CoverAvatar extends StatelessWidget {
  const _CoverAvatar({required this.user, this.verifiedBadge, required this.onTap});

  final User user;
  final VerifiedBadge? verifiedBadge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: user.avatarUrl == null ? null : onTap,
      child: ViewerHero(
        tag: _avatarTag,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: scheme.surface,
            shape: BoxShape.circle,
            boxShadow: const [
              BoxShadow(
                color: Colors.black26,
                blurRadius: 12,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Avatar(
            url: user.avatarUrl,
            size: 72,
            verified: user.verified,
            verifiedBadge: verifiedBadge,
          ),
        ),
      ),
    );
  }
}

class _MemberChip extends StatelessWidget {
  const _MemberChip({required this.vip});

  final VipIcon vip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chrome = InfChrome.of(context);
    final kindLabel = switch (vip.kind.toLowerCase()) {
      'vvip' => 'VVIP 会员',
      'svip' => '超级会员',
      _ => '微博会员',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: chrome.fill(scheme, scheme.primary, 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          VipMark(vip: vip, height: 13),
          const SizedBox(width: 5),
          Text(
            kindLabel,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _HeaderSkeleton extends StatelessWidget {
  const _HeaderSkeleton({required this.topInset});

  final double topInset;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final coverHeight = topInset + kToolbarHeight + 128;
    return SkeletonPulse(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: coverHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const SkeletonBox(radius: 0),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 14,
                  child: ContentColumn(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          const SkeletonBox(width: 78, height: 78, radius: 39),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: const [
                                SizedBox(height: 18),
                                SkeletonBox(width: 150, height: 22),
                                SizedBox(height: 6),
                                SkeletonBox(width: 190, height: 12),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          ColoredBox(
            color: scheme.surface,
            child: ContentColumn(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    SkeletonBox(width: 210, height: 12),
                    SizedBox(height: 12),
                    SkeletonBox(width: 250, height: 12),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LoggedOutHeader extends StatelessWidget {
  const _LoggedOutHeader({required this.topInset, required this.onLogin});

  final double topInset;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final coverHeight = topInset + kToolbarHeight + 128;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: coverHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const _CoverFallback(),
              const DecoratedBox(
                decoration: BoxDecoration(gradient: _coverScrim),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 18,
                child: ContentColumn(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Container(
                          width: 76,
                          height: 76,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white54),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.person_rounded,
                            size: 40,
                            color: Colors.white70,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '未登录',
                                style: textTheme.titleLarge?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  shadows: const [
                                    Shadow(
                                      color: Colors.black54,
                                      blurRadius: 8,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '登录后，这里会显示你的主页背景、简介和会员信息',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: Colors.white.withValues(alpha: 0.88),
                                  height: 1.4,
                                  shadows: const [
                                    Shadow(
                                      color: Colors.black45,
                                      blurRadius: 6,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        ColoredBox(
          color: scheme.surface,
          child: ContentColumn(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '登录微博，在这里看到你的主页和微博',
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(onPressed: onLogin, child: const Text('登录')),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _FailedHeader extends StatelessWidget {
  const _FailedHeader({
    required this.topInset,
    required this.error,
    required this.onRetry,
  });

  final double topInset;
  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final coverHeight = topInset + kToolbarHeight + 128;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: coverHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const _CoverFallback(),
              const DecoratedBox(
                decoration: BoxDecoration(gradient: _coverScrim),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 18,
                child: ContentColumn(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Container(
                          width: 76,
                          height: 76,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white54),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.person_off_outlined,
                            size: 38,
                            color: Colors.white70,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            '个人资料暂时没有加载出来',
                            style: textTheme.titleMedium?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              shadows: const [
                                Shadow(color: Colors.black54, blurRadius: 8),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        ColoredBox(
          color: scheme.surface,
          child: ContentColumn(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              child: ErrorView(error: error, onRetry: onRetry, compact: true),
            ),
          ),
        ),
      ],
    );
  }
}

class _LoginPrompt extends StatelessWidget {
  const _LoginPrompt({required this.onLogin});

  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 26, 24, 30),
      child: Column(
        children: [
          Icon(
            Icons.lock_outline_rounded,
            size: 34,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
          ),
          const SizedBox(height: 10),
          Text(
            '登录后在这里看到你发过的微博',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          FilledButton(onPressed: onLogin, child: const Text('登录微博')),
        ],
      ),
    );
  }
}
