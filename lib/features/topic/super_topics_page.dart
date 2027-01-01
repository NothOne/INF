import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/error_text.dart';
import '../../core/failure.dart';
import '../../core/haptics.dart';
import '../../core/layout.dart';
import '../../core/links.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/navigation.dart';
import '../../core/paging.dart';
import '../../core/session.dart';
import '../../core/shell_tabs.dart';
import '../../core/super_topic_store.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/inf_icons.dart';
import '../../core/widgets/pager_tail.dart';
import '../../core/widgets/refresh.dart';
import '../../core/widgets/shell_top_bar.dart';
import '../../core/widgets/smart_image.dart';

/// Super-topic hub: followed super topics (with local pinned frequent topics & one-tap batch
/// check-in), frequently visited super topics (`chaohua/pcmain/objs`), category discovery
/// directory, and instant super-topic search (`weibo.com/ajax/stopic/list`).
class SuperTopicsPage extends StatefulWidget {
  const SuperTopicsPage({
    super.key,
    this.standalone = false,
    this.onSearchingChanged,
  });

  /// True when pushed as a standalone route; false when hosted as a root shell tab.
  final bool standalone;

  /// Notifies `RootShell` when search mode opens/closes so system back exits search first.
  final ValueChanged<bool>? onSearchingChanged;

  @override
  State<SuperTopicsPage> createState() => SuperTopicsPageState();
}

class SuperTopicsPageState extends State<SuperTopicsPage> with TickerProviderStateMixin, ShellTabAware {
  late final TabController _tabs = TabController(
    length: 3,
    initialIndex: Session.instance.state == SessionState.loggedIn ? 0 : 2,
    vsync: this,
  );
  late final AnimationController _searchAnim = AnimationController(
    vsync: this,
    duration: InfMotion.scale(const Duration(milliseconds: 220)),
  );
  late final CurvedAnimation _searchCurve = CurvedAnimation(
    parent: _searchAnim,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  String? _accountUid;
  bool _shown = false;

  @override
  InfNavDest get shellTab => InfNavDest.superTopics;

  /// Closes search mode if open; returns true when handled.
  bool handleBack() {
    if (!_searching) return false;
    _toggleSearch(false);
    return true;
  }

  late final PagingController<SuperTopic> _minePager = PagingController<SuperTopic>(
    fetch: (cursor) => WeiboApi.instance.superTopics(cursor),
    id: (topic) => topic.containerId ?? topic.name,
  );

  late final PagingController<SuperTopic> _visitedPager = PagingController<SuperTopic>(
    fetch: (cursor) => WeiboApi.instance.visitedSuperTopics(cursor: cursor),
    id: (topic) => topic.containerId ?? topic.name,
  );
  bool _visitedStarted = false;

  final Map<int, PagingController<SuperTopic>> _catePagers = {};
  List<SuperTopicCategory> _cates = const [];
  int? _selectedCateId;
  bool _catesLoading = false;
  Object? _catesError;

  final Set<String> _checkingIds = {};

  bool _batchRunning = false;
  bool _batchCancel = false;
  bool _batchLoadingPages = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  String? _batchCurrentName;

  bool _searching = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  Timer? _searchDebounce;
  String _searchQuery = '';
  PagingController<SuperTopic>? _searchPager;

  @override
  void initState() {
    super.initState();
    _accountUid = Session.instance.uid;
    _tabs.addListener(_onTabChanged);
    _minePager.addListener(_onMinePagerChanged);
    _visitedPager.addListener(_onVisitedPagerChanged);
    _searchAnim.addStatusListener(_onSearchAnimStatus);
    Session.instance.addListener(_onSessionChanged);
    if (widget.standalone) {
      _shown = true;
      _ensureInitialLoad();
    }
  }

  void _ensureInitialLoad() {
    if (Session.instance.state == SessionState.loggedIn) {
      unawaited(SuperTopicStore.instance.ensureLoaded().then((_) {
        final pinned = SuperTopicStore.instance.pinnedTopics;
        if (pinned.isNotEmpty) {
          unawaited(SuperTopicStore.instance.hydrateCheckInStates(pinned));
        }
      }));
      if (_minePager.refreshedAt == null && !_minePager.loading) {
        _minePager.refresh();
      }
      if (_tabs.index == 1 && !_visitedStarted) {
        _visitedStarted = true;
        _visitedPager.refresh();
      }
    }
    if (_tabs.index == 2 && _cates.isEmpty && !_catesLoading) {
      _loadCates();
    }
  }

  @override
  void onTabShown({required bool first}) {
    if (widget.standalone) return;
    _shown = true;
    _ensureInitialLoad();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    final nextUid = Session.instance.uid;
    if (Session.instance.state == SessionState.loggedOut) {
      if (_accountUid != null || _minePager.items.isNotEmpty || _visitedPager.items.isNotEmpty) {
        _accountUid = null;
        _visitedStarted = false;
        _minePager.clear();
        _visitedPager.clear();
        setState(() {});
      }
      return;
    }
    if (nextUid != null && nextUid != _accountUid) {
      _accountUid = nextUid;
      _visitedStarted = false;
      _minePager.clear();
      _visitedPager.clear();
      if (_shown) _ensureInitialLoad();
      setState(() {});
    }
  }

  void _onSearchAnimStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_searching && mounted) {
      _searchDebounce?.cancel();
      _searchController.clear();
      if (_searchQuery.isNotEmpty || _searchPager != null) {
        setState(() {
          _searchQuery = '';
          _searchPager?.dispose();
          _searchPager = null;
        });
      }
    }
  }

  @override
  void dispose() {
    _batchCancel = true;
    Session.instance.removeListener(_onSessionChanged);
    _searchAnim.removeStatusListener(_onSearchAnimStatus);
    _searchCurve.dispose();
    _searchAnim.dispose();
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    _minePager.removeListener(_onMinePagerChanged);
    _minePager.dispose();
    _visitedPager.removeListener(_onVisitedPagerChanged);
    _visitedPager.dispose();
    for (final pager in _catePagers.values) {
      pager.dispose();
    }
    _searchDebounce?.cancel();
    _searchPager?.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (_tabs.indexIsChanging) {
      Haptic.selection.play();
      if (!widget.standalone) showShellBars();
    }
    if (!_shown) return;
    if (_tabs.index == 1 && !_visitedStarted && Session.instance.state == SessionState.loggedIn) {
      _visitedStarted = true;
      _visitedPager.refresh();
    }
    if (_tabs.index == 2 && _cates.isEmpty && !_catesLoading) {
      _loadCates();
    }
  }

  void _onMinePagerChanged() {
    final items = SuperTopicStore.instance.applyPins(_minePager.items);
    if (items.isEmpty) return;
    unawaited(SuperTopicStore.instance.hydrateCheckInStates(items));
  }

  void _onVisitedPagerChanged() {
    if (_visitedPager.items.isEmpty) return;
    unawaited(SuperTopicStore.instance.hydrateCheckInStates(_visitedPager.items));
  }

  Future<bool> _refreshMine() async {
    SuperTopicStore.instance.clearUncheckedCache();
    final ok = await _minePager.refresh();
    final items = SuperTopicStore.instance.applyPins(_minePager.items);
    if (items.isNotEmpty) {
      unawaited(SuperTopicStore.instance.hydrateCheckInStates(items));
    }
    return ok;
  }

  Future<bool> _refreshVisited() async {
    SuperTopicStore.instance.clearUncheckedCache();
    final ok = await _visitedPager.refresh();
    if (_visitedPager.items.isNotEmpty) {
      unawaited(SuperTopicStore.instance.hydrateCheckInStates(_visitedPager.items));
    }
    return ok;
  }

  Future<void> _loadCates() async {
    setState(() {
      _catesLoading = true;
      _catesError = null;
    });
    try {
      final all = await WeiboApi.instance.superTopicCates();
      if (!mounted) return;
      // 「最近使用」(id: 123333) now lives in the dedicated 「经常访问」 tab.
      final cates = all.where((c) => c.id != 123333).toList();
      final initial = cates.firstOrNull;
      setState(() {
        _cates = cates;
        _catesLoading = false;
        _selectedCateId = initial?.id;
      });
      if (initial != null) {
        _pagerForCate(initial.id).refresh();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _catesLoading = false;
        _catesError = error;
      });
    }
  }

  PagingController<SuperTopic> _pagerForCate(int cateId) => _catePagers.putIfAbsent(
        cateId,
        () => PagingController<SuperTopic>(
          fetch: (cursor) => WeiboApi.instance.superTopicList(sortId: cateId, cursor: cursor),
          id: (topic) => topic.containerId ?? topic.name,
        ),
      );

  void _selectCate(int cateId) {
    if (_selectedCateId == cateId) return;
    Haptic.selection.play();
    setState(() => _selectedCateId = cateId);
    final pager = _pagerForCate(cateId);
    if (pager.items.isEmpty && !pager.loading) {
      pager.refresh();
    }
  }

  void _toggleSearch(bool active) {
    if (_searching == active) return;
    Haptic.selection.play();
    if (!widget.standalone) showShellBars();
    _searchAnim.duration = InfMotion.scale(const Duration(milliseconds: 220));
    setState(() {
      _searching = active;
      if (!active) {
        _searchDebounce?.cancel();
        _searchFocus.unfocus();
      }
    });
    widget.onSearchingChanged?.call(active);
    if (active) {
      _searchAnim.forward();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searching) _searchFocus.requestFocus();
      });
    } else {
      _searchAnim.reverse();
    }
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final query = raw.trim();
    if (query.isEmpty) {
      setState(() {
        _searchQuery = '';
        _searchPager?.dispose();
        _searchPager = null;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 300), () => _runSearch(query));
  }

  void _runSearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty || trimmed == _searchQuery) return;
    _searchPager?.dispose();
    final pager = PagingController<SuperTopic>(
      fetch: (cursor) => WeiboApi.instance.superTopicList(sortId: 0, keyword: trimmed, cursor: cursor),
      id: (topic) => topic.containerId ?? topic.name,
    );
    setState(() {
      _searchQuery = trimmed;
      _searchPager = pager;
    });
    pager.refresh();
  }

  Future<void> _checkIn(SuperTopic topic) async {
    final rawId = topic.containerId;
    if (rawId == null || rawId.isEmpty) return;
    final id = canonicalSuperTopicId(rawId);
    if (_checkingIds.contains(id) || SuperTopicStore.instance.isCheckedIn(topic)) return;
    Haptic.selection.play();
    setState(() => _checkingIds.add(id));
    try {
      final result = await WeiboApi.instance.checkInSuperTopic(id);
      SuperTopicStore.instance.recordCheckIn(id, true);
      if (!mounted) return;
      Haptic.success.play();
      setState(() => _checkingIds.remove(id));
      final subtitle = result.subtitle;
      final detail = (subtitle != null && subtitle.isNotEmpty) ? ' · $subtitle' : '';
      showMessage(context, '${topic.name}：${result.title}$detail');
    } catch (error) {
      if (!mounted) return;
      Haptic.error.play();
      setState(() => _checkingIds.remove(id));
      showMessage(context, friendlyError(error));
    }
  }

  void _stopBatchCheckIn() {
    if (!_batchRunning) return;
    Haptic.selection.play();
    setState(() => _batchCancel = true);
  }

  Future<void> _startBatchCheckIn() async {
    if (_batchRunning) return;
    Haptic.selection.play();
    setState(() {
      _batchRunning = true;
      _batchCancel = false;
      _batchLoadingPages = _minePager.hasMore;
      _batchDone = 0;
      _batchTotal = 0;
      _batchCurrentName = null;
    });

    // Pull remaining pages of followed super topics first so one-tap check-in covers all of them.
    var safety = 0;
    while (mounted && !_batchCancel && _minePager.hasMore && safety < 20) {
      safety++;
      final before = _minePager.items.length;
      await _minePager.loadMore();
      if (!mounted || _batchCancel) break;
      if (_minePager.items.length <= before || _minePager.error != null) break;
    }

    if (!mounted) return;
    if (_batchCancel) {
      setState(() {
        _batchRunning = false;
        _batchLoadingPages = false;
        _batchCurrentName = null;
      });
      return;
    }

    await SuperTopicStore.instance.ensureLoaded();
    if (!mounted) return;
    final snapshot = SuperTopicStore.instance.applyPins(_minePager.items);
    final knownChecked = SuperTopicStore.instance.checkedIdsSnapshot();
    final pendingCount = countUncheckedSuperTopics(snapshot, knownChecked);
    if (pendingCount == 0) {
      setState(() {
        _batchRunning = false;
        _batchLoadingPages = false;
        _batchCurrentName = null;
      });
      Haptic.success.play();
      showMessage(context, '所有超话今日都已签到');
      return;
    }

    setState(() {
      _batchLoadingPages = false;
      _batchTotal = pendingCount;
      _batchDone = 0;
    });

    final namesById = <String, String>{
      for (final topic in snapshot)
        if (topic.containerId != null && topic.containerId!.isNotEmpty)
          canonicalSuperTopicId(topic.containerId!): topic.name,
    };

    final report = await runBatchSuperTopicCheckIn(
      topics: snapshot,
      alreadyCheckedIds: knownChecked,
      checkIn: (id) => WeiboApi.instance.checkInSuperTopic(id),
      isCancelled: () => !mounted || _batchCancel,
      onStart: (id, index, total) {
        if (!mounted) return;
        setState(() {
          _checkingIds.add(id);
          _batchTotal = total;
          _batchCurrentName = namesById[id];
        });
      },
      onChecked: (id, already) {
        knownChecked.add(id);
        SuperTopicStore.instance.recordCheckIn(id, true);
        if (!mounted) return;
        setState(() {
          _checkingIds.remove(id);
          _batchDone++;
        });
      },
      onError: (id, error) {
        if (!mounted) return;
        setState(() {
          _checkingIds.remove(id);
          _batchDone++;
        });
      },
    );

    if (!mounted) return;
    setState(() {
      _batchRunning = false;
      _batchLoadingPages = false;
      _batchCurrentName = null;
    });

    if (report.abortedReason != null) {
      Haptic.error.play();
    } else if (report.succeeded > 0 || report.alreadyChecked > 0) {
      Haptic.success.play();
    }
    showMessage(context, report.summary());
  }

  void _open(SuperTopic topic) {
    final container = topic.containerId;
    if (container != null && container.isNotEmpty) {
      final checked = SuperTopicStore.instance.isCheckedIn(topic);
      openSuperTopic(
        context,
        containerId: container,
        name: topic.name,
        seed: checked ? topic.copyWith(checkedIn: true) : topic,
      );
    } else {
      openTopic(context, topic.name);
    }
  }

  void _togglePin(SuperTopic topic) {
    final cid = topic.containerId;
    if (cid == null || cid.isEmpty) return;
    Haptic.selection.play();
    final nowPinned = SuperTopicStore.instance.togglePin(topic);
    if (nowPinned && Session.instance.state == SessionState.loggedIn) {
      unawaited(SuperTopicStore.instance.hydrateCheckInStates([topic]));
    }
    showMessage(context, nowPinned ? '已置顶「${topic.name}」为常用超话' : '已取消置顶「${topic.name}」');
  }

  Future<void> _showTopicActions(SuperTopic topic) async {
    final cid = topic.containerId;
    if (cid == null || cid.isEmpty) return;
    Haptic.selection.play();
    final pinned = SuperTopicStore.instance.isPinned(cid);
    final signedIn = Session.instance.state == SessionState.loggedIn;
    final checked = SuperTopicStore.instance.isCheckedIn(topic);
    final scheme = Theme.of(context).colorScheme;
    await showActionSheet<void>(
      context: context,
      frosted: false,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SmartImage(
                        url: topic.iconUrl,
                        width: 30,
                        height: 30,
                        fit: BoxFit.cover,
                        placeholderColor: scheme.surfaceContainerHigh,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        topic.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(sheetContext).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(
                  pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  color: pinned ? scheme.primary : null,
                ),
                title: Text(pinned ? '取消置顶常用' : '置顶为常用超话'),
                subtitle: Text(pinned ? '从「我的超话」顶部移回原位' : '固定在「我的超话」最上方，方便直达'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _togglePin(topic);
                },
              ),
              if (signedIn && !checked)
                ListTile(
                  leading: const Icon(Icons.event_available_rounded),
                  title: const Text('立即签到'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _checkIn(topic);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.open_in_new_rounded),
                title: const Text('进入超话'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _open(topic);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tabBar = ContentColumn(
      child: InfChrome.of(context).barTabs(
        context,
        controller: _tabs,
        labels: const [
          Text('我的超话', style: TextStyle(fontSize: 13.5)),
          Text('经常访问', style: TextStyle(fontSize: 13.5)),
          Text('发现广场', style: TextStyle(fontSize: 13.5)),
        ],
      ),
    );
    final scaffold = AnimatedBuilder(
      animation: _searchCurve,
      builder: (context, body) {
        final searchProgress = _searchCurve.value;
        final appBar = AppBar(
          flexibleSpace: widget.standalone ? lookBarBackground(context) : null,
          title: AnimatedSwitcher(
            duration: InfMotion.feedback,
            switchInCurve: InfMotion.emphasized,
            switchOutCurve: Curves.easeInCubic,
            child: _searching
                ? TextField(
                    key: const ValueKey('super-search-field'),
                    controller: _searchController,
                    focusNode: _searchFocus,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: '搜索超话…',
                      border: InputBorder.none,
                      isDense: true,
                      hintStyle: Theme.of(context).textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    onChanged: _onSearchChanged,
                    onSubmitted: _runSearch,
                  )
                : const Align(
                    key: ValueKey('super-title'),
                    alignment: Alignment.centerLeft,
                    child: Text('超话'),
                  ),
          ),
          actions: [
            AnimatedSwitcher(
              duration: InfMotion.feedback,
              child: _searching
                  ? IconButton(
                      key: const ValueKey('super-search-close'),
                      onPressed: () {
                        if (_searchController.text.isNotEmpty) {
                          _searchController.clear();
                          _onSearchChanged('');
                        } else {
                          _toggleSearch(false);
                        }
                      },
                      tooltip: '关闭搜索',
                      icon: const Icon(Icons.close_rounded),
                    )
                  : IconButton(
                      key: const ValueKey('super-search-open'),
                      onPressed: () => _toggleSearch(true),
                      tooltip: '搜索超话',
                      icon: const Icon(Icons.search_rounded),
                    ),
            ),
            const SizedBox(width: 4),
          ],
          bottom: _AnimatedTabBottom(
            progress: 1 - searchProgress,
            child: Material(color: Colors.transparent, child: tabBar),
          ),
        );
        return Scaffold(
          backgroundColor: widget.standalone ? scheme.surface : Colors.transparent,
          extendBodyBehindAppBar: widget.standalone ? InfChrome.of(context).extendsBehindBars : true,
          appBar: widget.standalone ? appBar : ShellTopBar(child: appBar),
          body: body,
        );
      },
      child: Builder(
        // Builder reads Scaffold's MediaQuery (status bar + AppBar + animated TabBar).
        builder: (context) => Stack(
          children: [
            AnimatedBuilder(
              animation: _searchCurve,
              builder: (context, child) {
                final t = _searchCurve.value;
                return Offstage(
                  offstage: t >= 1 && _searching,
                  child: IgnorePointer(
                    ignoring: _searching,
                    child: Opacity(opacity: (1 - t).clamp(0.0, 1.0), child: child),
                  ),
                );
              },
              child: TabBarView(
                controller: _tabs,
                children: [
                  KeepAlivePage(child: Builder(builder: _buildMineTab)),
                  KeepAlivePage(child: Builder(builder: _buildVisitedTab)),
                  KeepAlivePage(child: Builder(builder: _buildDiscoverTab)),
                ],
              ),
            ),
            AnimatedBuilder(
              animation: _searchCurve,
              builder: (context, _) {
                final t = _searchCurve.value;
                if (!_searching && t <= 0) return const SizedBox.shrink();
                return IgnorePointer(
                  ignoring: !_searching,
                  child: Opacity(
                    opacity: t.clamp(0.0, 1.0),
                    child: _buildSearchBody(context),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
    if (!widget.standalone) return scaffold;
    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searching) _toggleSearch(false);
      },
      child: scaffold,
    );
  }

  Widget _buildSearchBody(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final pager = _searchPager;
    if (pager == null || _searchQuery.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: top),
        child: const EmptyHint(text: '输入超话名称搜索', icon: Icons.manage_search_rounded),
      );
    }
    return _SuperTopicList(
      pager: pager,
      emptyText: '没有找到与「$_searchQuery」相关的超话',
      onTap: _open,
      onLongPress: _showTopicActions,
      standalone: widget.standalone,
    );
  }

  Widget _buildMineTab(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    if (Session.instance.state != SessionState.loggedIn) {
      return Padding(
        padding: EdgeInsets.only(top: top),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const EmptyHint(text: '登录后查看关注的超话', icon: Icons.tag_rounded),
              const SizedBox(height: 8),
              FilledButton.tonal(
                onPressed: () => openLogin(context),
                child: const Text('去登录'),
              ),
            ],
          ),
        ),
      );
    }
    return _SuperTopicList(
      pager: _minePager,
      onRefresh: _refreshMine,
      transform: SuperTopicStore.instance.applyPins,
      emptyText: '还没有关注超话，去发现广场逛逛吧',
      onTap: _open,
      onLongPress: _showTopicActions,
      checkingIds: _checkingIds,
      onCheckIn: _checkIn,
      standalone: widget.standalone,
      headerBuilder: (context, items) {
        final unchecked = countUncheckedSuperTopics(items, SuperTopicStore.instance.checkedIdsSnapshot());
        return _BatchCheckInBar(
          totalLoaded: items.length,
          unchecked: unchecked,
          hasMore: _minePager.hasMore,
          hydrating: SuperTopicStore.instance.hydrating,
          running: _batchRunning,
          loadingPages: _batchLoadingPages,
          done: _batchDone,
          batchTotal: _batchTotal,
          currentName: _batchCurrentName,
          onStart: _startBatchCheckIn,
          onStop: _stopBatchCheckIn,
        );
      },
    );
  }

  Widget _buildVisitedTab(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    if (Session.instance.state != SessionState.loggedIn) {
      return Padding(
        padding: EdgeInsets.only(top: top),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const EmptyHint(text: '登录后查看经常访问的超话', icon: Icons.history_rounded),
              const SizedBox(height: 8),
              FilledButton.tonal(
                onPressed: () => openLogin(context),
                child: const Text('去登录'),
              ),
            ],
          ),
        ),
      );
    }
    return _SuperTopicList(
      pager: _visitedPager,
      onRefresh: _refreshVisited,
      emptyText: '最近还没有常逛的超话',
      onTap: _open,
      onLongPress: _showTopicActions,
      checkingIds: _checkingIds,
      onCheckIn: _checkIn,
      standalone: widget.standalone,
    );
  }

  Widget _buildDiscoverTab(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final scheme = Theme.of(context).colorScheme;
    if (_catesLoading && _cates.isEmpty) {
      return Padding(padding: EdgeInsets.only(top: top), child: const LoadingFooter());
    }
    if (_catesError != null && _cates.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: top),
        child: Center(child: ErrorView(error: _catesError, onRetry: _loadCates)),
      );
    }
    final selectedId = _selectedCateId;
    final pager = selectedId == null ? null : _pagerForCate(selectedId);
    final gutter = contentGutter(context);

    return Column(
      children: [
        SizedBox(height: top),
        if (_cates.isNotEmpty)
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: 14 + gutter, vertical: 8),
              itemCount: _cates.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final cate = _cates[index];
                final active = cate.id == selectedId;
                return Material(
                  color: active
                      ? scheme.primary.withValues(alpha: 0.14)
                      : InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.55),
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => _selectCate(cate.id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                      child: Text(
                        cate.name,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: active ? scheme.primary : scheme.onSurfaceVariant,
                              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: pager == null
                ? const EmptyHint(text: '暂无超话分类', icon: Icons.explore_outlined)
                : _SuperTopicList(
                    key: ValueKey('cate-$selectedId'),
                    pager: pager,
                    emptyText: '这个分类下暂时没有超话',
                    onTap: _open,
                    onLongPress: _showTopicActions,
                    standalone: widget.standalone,
                  ),
          ),
        ),
      ],
    );
  }
}

class _AnimatedTabBottom extends StatelessWidget implements PreferredSizeWidget {
  const _AnimatedTabBottom({
    required this.progress,
    required this.child,
  });

  final double progress;
  final Widget child;

  @override
  Size get preferredSize => Size.fromHeight(InfChrome.barTabsHeight * progress);

  @override
  Widget build(BuildContext context) {
    if (progress <= 0.001) return const SizedBox.shrink();
    final content = SizedBox(height: InfChrome.barTabsHeight, child: child);
    final fades = InfChrome.of(context).panelsCanFade;
    return ClipRect(
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: progress,
        // Keep glass capsules out of an Opacity layer (blur inside a fade layer turns clear).
        child: fades
            ? Opacity(opacity: progress.clamp(0.0, 1.0), child: content)
            : Transform.translate(
                offset: Offset(0, -InfChrome.barTabsHeight * (1 - progress)),
                child: content,
              ),
      ),
    );
  }
}

class _SuperTopicList extends StatelessWidget {
  const _SuperTopicList({
    super.key,
    required this.pager,
    required this.emptyText,
    required this.onTap,
    this.onLongPress,
    this.onRefresh,
    this.transform,
    this.checkingIds = const {},
    this.onCheckIn,
    this.headerBuilder,
    this.standalone = true,
  });

  final PagingController<SuperTopic> pager;
  final String emptyText;
  final ValueChanged<SuperTopic> onTap;
  final ValueChanged<SuperTopic>? onLongPress;
  final Future<Object?> Function()? onRefresh;
  final List<SuperTopic> Function(List<SuperTopic> items)? transform;
  final Set<String> checkingIds;
  final ValueChanged<SuperTopic>? onCheckIn;
  final Widget Function(BuildContext context, List<SuperTopic> items)? headerBuilder;
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final gutter = contentGutter(context);
    final top = MediaQuery.paddingOf(context).top;
    return AnimatedBuilder(
      animation: Listenable.merge([pager, SuperTopicStore.instance]),
      builder: (context, _) {
        final items = transform != null ? transform!(pager.items) : pager.items;
        if (items.isEmpty) {
          if (pager.error != null) {
            return Padding(
              padding: EdgeInsets.only(top: top),
              child: Center(child: ErrorView(error: pager.error, onRetry: pager.refresh)),
            );
          }
          if (pager.loading || pager.refreshedAt == null) {
            return Padding(padding: EdgeInsets.only(top: top), child: const LoadingFooter());
          }
          return Padding(
            padding: EdgeInsets.only(top: top),
            child: EmptyHint(text: emptyText, icon: Icons.tag_rounded),
          );
        }
        final hasHeader = headerBuilder != null;
        final headerOffset = hasHeader ? 1 : 0;
        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            pager.onScroll(notification);
            return false;
          },
          child: InfRefreshIndicator(
            onRefresh: onRefresh ?? pager.refresh,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                14 + gutter,
                8 + top,
                14 + gutter,
                ShellLayout.clearance(context, standalone ? 24 : 92) + MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: items.length + headerOffset + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                if (hasHeader && index == 0) {
                  return headerBuilder!(context, items);
                }
                final itemIndex = index - headerOffset;
                if (itemIndex == items.length) return PagerTail(pager, gap: 16);
                final topic = items[itemIndex];
                final cid = topic.containerId;
                final canonical = cid == null ? null : canonicalSuperTopicId(cid);
                final checked = SuperTopicStore.instance.isCheckedIn(topic);
                final checking = canonical != null && checkingIds.contains(canonical);
                final pinned = SuperTopicStore.instance.isPinned(cid);
                return _SuperTopicRow(
                  topic: topic,
                  checked: checked,
                  checking: checking,
                  pinned: pinned,
                  onTap: () => onTap(topic),
                  onLongPress: onLongPress == null ? null : () => onLongPress!(topic),
                  onCheckIn: (onCheckIn != null && cid != null && cid.isNotEmpty)
                      ? () => onCheckIn!(topic)
                      : null,
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _BatchCheckInBar extends StatelessWidget {
  const _BatchCheckInBar({
    required this.totalLoaded,
    required this.unchecked,
    required this.hasMore,
    required this.hydrating,
    required this.running,
    required this.loadingPages,
    required this.done,
    required this.batchTotal,
    required this.currentName,
    required this.onStart,
    required this.onStop,
  });

  final int totalLoaded;
  final int unchecked;
  final bool hasMore;
  final bool hydrating;
  final bool running;
  final bool loadingPages;
  final int done;
  final int batchTotal;
  final String? currentName;
  final VoidCallback onStart;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final allDone = !running && !hydrating && unchecked == 0 && !hasMore;
    final progress = (running && !loadingPages && batchTotal > 0) ? (done / batchTotal).clamp(0.0, 1.0) : null;

    final String title;
    final String? subtitle;
    if (running) {
      if (loadingPages) {
        title = '正在加载全部超话…';
        subtitle = '已获取 $totalLoaded 个';
      } else {
        title = '正在签到 $done / $batchTotal';
        subtitle = currentName;
      }
    } else if (allDone) {
      title = '今日已全部签到';
      subtitle = '共 $totalLoaded 个超话';
    } else if (unchecked > 0) {
      title = hasMore ? '当前有 $unchecked 个未签到' : '还有 $unchecked 个超话未签到';
      subtitle = hydrating
          ? '正在同步今日签到状态…'
          : (hasMore ? '一键签到将自动加载并逐个完成' : '共 $totalLoaded 个超话，逐个温和签到防风控');
    } else {
      title = '当前 $totalLoaded 个已签到';
      subtitle = hydrating ? '正在同步今日签到状态…' : '还有更多超话，点击一键补签';
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Material(
        color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerLow, 0.78),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: (allDone ? scheme.tertiary : scheme.primary).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: running
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: scheme.primary),
                          )
                        : Icon(
                            allDone ? Icons.check_circle_rounded : Icons.done_all_rounded,
                            size: 18,
                            color: allDone ? scheme.tertiary : scheme.primary,
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        if (subtitle != null && subtitle.isNotEmpty) ...[
                          const SizedBox(height: 1),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant, fontSize: 12),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (running)
                    Material(
                      color: scheme.error.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: onStop,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          child: Text(
                            '停止',
                            style: text.labelMedium?.copyWith(
                              color: scheme.error,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    )
                  else if (allDone)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        '已完成',
                        style: text.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  else
                    Material(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: onStart,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          child: Text(
                            '一键签到',
                            style: text.labelMedium?.copyWith(
                              color: scheme.onPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (running)
              LinearProgressIndicator(
                value: progress,
                minHeight: 2.5,
                backgroundColor: scheme.primary.withValues(alpha: 0.08),
              ),
          ],
        ),
      ),
    );
  }
}

/// Summary of a serial batch super-topic check-in run.
class BatchCheckInReport {
  const BatchCheckInReport({
    required this.succeeded,
    required this.alreadyChecked,
    required this.failed,
    required this.cancelled,
    this.abortedReason,
  });

  final int succeeded;
  final int alreadyChecked;
  final int failed;
  final bool cancelled;
  final String? abortedReason;

  String summary() {
    final parts = <String>[
      if (succeeded > 0) '成功 $succeeded 个',
      if (alreadyChecked > 0) '已签 $alreadyChecked 个',
      if (failed > 0) '失败 $failed 个',
    ];
    if (abortedReason != null && abortedReason!.isNotEmpty) {
      final prefix = parts.isEmpty ? '' : '${parts.join('，')}；';
      return '$prefix已暂停：$abortedReason';
    }
    if (cancelled) {
      return parts.isEmpty ? '已停止签到' : '已停止：${parts.join('，')}';
    }
    if (parts.isEmpty) return '所有超话今日都已签到';
    return '签到完成：${parts.join('，')}';
  }
}

/// Counts followed super topics that carry a usable `containerId` and have not been checked in.
int countUncheckedSuperTopics(Iterable<SuperTopic> topics, Set<String> checkedIds) {
  final seen = <String>{};
  var count = 0;
  for (final topic in topics) {
    final raw = topic.containerId;
    if (raw == null || raw.isEmpty) continue;
    final id = canonicalSuperTopicId(raw);
    if (!seen.add(id)) continue;
    if (topic.checkedIn == true || checkedIds.contains(id)) continue;
    count++;
  }
  return count;
}

/// Returns `true` when an error signals auth expiry or Weibo risk-control / rate limiting and the
/// batch runner must stop immediately instead of hammering remaining super topics.
bool shouldAbortBatchCheckIn(Object error) {
  final failure = Failure.from(error);
  if (failure is AuthFailure || failure is RiskControlFailure) return true;
  final msg = failure.message;
  return msg.contains('频繁') || msg.contains('风控') || msg.contains('验证') || msg.contains('登录态');
}

/// Checks in unchecked super topics serially with [spacing] between requests. Stops immediately
/// when [isCancelled] turns true or [shouldAbortBatchCheckIn] triggers.
Future<BatchCheckInReport> runBatchSuperTopicCheckIn({
  required Iterable<SuperTopic> topics,
  required Set<String> alreadyCheckedIds,
  required Future<SuperTopicCheckinResult> Function(String id) checkIn,
  required bool Function() isCancelled,
  void Function(String id, int index, int total)? onStart,
  void Function(String id, bool alreadyChecked)? onChecked,
  void Function(String id, Object error)? onError,
  Duration spacing = const Duration(milliseconds: 450),
  Future<void> Function(Duration)? wait,
}) async {
  final pending = <String>[];
  final seen = <String>{};
  for (final topic in topics) {
    final raw = topic.containerId;
    if (raw == null || raw.isEmpty) continue;
    final id = canonicalSuperTopicId(raw);
    if (!seen.add(id)) continue;
    if (topic.checkedIn == true || alreadyCheckedIds.contains(id)) continue;
    pending.add(id);
  }

  var succeeded = 0;
  var already = 0;
  var failed = 0;
  var cancelled = false;
  String? abortedReason;
  final sleep = wait ?? Future<void>.delayed;

  for (var i = 0; i < pending.length; i++) {
    if (isCancelled()) {
      cancelled = true;
      break;
    }
    final id = pending[i];
    if (alreadyCheckedIds.contains(id)) continue;
    onStart?.call(id, i, pending.length);
    try {
      final result = await checkIn(id);
      if (result.alreadyChecked) {
        already++;
      } else {
        succeeded++;
      }
      onChecked?.call(id, result.alreadyChecked);
    } catch (error) {
      onError?.call(id, error);
      if (shouldAbortBatchCheckIn(error)) {
        abortedReason = friendlyError(error);
        break;
      }
      failed++;
    }
    if (i + 1 < pending.length && !isCancelled()) {
      await sleep(spacing);
    }
  }

  return BatchCheckInReport(
    succeeded: succeeded,
    alreadyChecked: already,
    failed: failed,
    cancelled: cancelled,
    abortedReason: abortedReason,
  );
}

class _SuperTopicRow extends StatelessWidget {
  const _SuperTopicRow({
    required this.topic,
    required this.checked,
    required this.checking,
    this.pinned = false,
    required this.onTap,
    this.onLongPress,
    this.onCheckIn,
  });

  final SuperTopic topic;
  final bool checked;
  final bool checking;
  final bool pinned;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onCheckIn;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final meta = [
      if (topic.followersLabel != null && topic.followersLabel!.isNotEmpty) topic.followersLabel!,
      if (topic.desc != null && topic.desc!.isNotEmpty) topic.desc!,
    ].join(' · ');

    return Material(
      color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerLow, 0.75),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: SmartImage(
                  url: topic.iconUrl,
                  width: 48,
                  height: 48,
                  fit: BoxFit.cover,
                  placeholderColor: scheme.surfaceContainerHigh,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (pinned) ...[
                          InfTopPinGlyph(size: 13, color: scheme.primary),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            topic.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (topic.level != null && topic.level!.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              topic.level!,
                              style: text.labelSmall?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w700,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
              if (onCheckIn != null) ...[
                const SizedBox(width: 10),
                _CheckInChip(
                  checked: checked,
                  checking: checking,
                  onTap: checked || checking ? null : onCheckIn,
                ),
              ] else ...[
                const SizedBox(width: 6),
                Icon(Icons.chevron_right_rounded, size: 20, color: scheme.onSurfaceVariant),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CheckInChip extends StatelessWidget {
  const _CheckInChip({required this.checked, required this.checking, this.onTap});

  final bool checked;
  final bool checking;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = checked
        ? InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.7)
        : scheme.primary.withValues(alpha: 0.14);
    final fg = checked ? scheme.onSurfaceVariant : scheme.primary;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: checking
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                )
              : Text(
                  checked ? '已签' : '签到',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w700,
                      ),
                ),
        ),
      ),
    );
  }
}
