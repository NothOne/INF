import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show
        GlassBackdropGroup,
        GlassQuality,
        GlassQualityCap,
        GlassTab,
        GlassTabBar,
        GlassVerticalBar,
        GlassVerticalBarData,
        GlassVerticalBarEdge,
        GlassVerticalBarMetrics;

import '../../core/container_route.dart';
import '../../core/haptics.dart';
import '../../core/image_cache.dart';
import '../../core/layout.dart';
import '../../core/links.dart';
import '../../core/liquid_glass.dart' show GlassDuring, LiquidGlassTheme, glassQualityOf;
import '../../core/look.dart';
import '../../core/motion.dart';
import '../../core/native.dart';
import '../../core/navigation.dart';
import '../../core/pane.dart';
import '../../core/prefs.dart';
import '../../core/session.dart';
import '../../core/shell_tabs.dart';
import '../../core/unread_monitor.dart';
import '../../core/widgets/inf_icons.dart';
import '../../core/widgets/paper.dart';
import '../feed/feed_page.dart';
import '../history/drafts_page.dart';
import '../history/viewed_page.dart';
import '../live/live_square_page.dart';
import '../message/message_page.dart';
import '../notify/notify_page.dart';
import '../profile/profile_page.dart';
import '../settings/settings_page.dart';
import '../topic/super_topics_page.dart';
import '../topic/topic_page.dart';
import 'inbox_page.dart';

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  List<InfNavDest> _tabs = Prefs.instance.navTabs;
  late InfNavDest _current = Prefs.instance.defaultNavTab;
  InfNavDest? _previous;
  DateTime? _lastHomeAction;

  final GlobalKey<FeedPageState> _feedKey = GlobalKey<FeedPageState>();
  final GlobalKey<SuperTopicsPageState> _superTopicsKey = GlobalKey<SuperTopicsPageState>();
  final ValueNotifier<bool> _superTopicsSearching = ValueNotifier<bool>(false);
  late final Set<InfNavDest> _visited = {_current};
  late final Map<InfNavDest, Widget> _pages = {
    InfNavDest.home: FeedPage(key: _feedKey, onSwitchTab: _select),
    InfNavDest.notify: const NotifyPage(),
    InfNavDest.mail: const MessagePage(),
    InfNavDest.inbox: const InboxPage(),
    InfNavDest.profile: const ProfilePage(),
    InfNavDest.superTopics: SuperTopicsPage(
      key: _superTopicsKey,
      onSearchingChanged: (searching) => _superTopicsSearching.value = searching,
    ),
    InfNavDest.live: const LiveSquarePage(),
    InfNavDest.liked: const LikedTabPage(),
    InfNavDest.viewed: const ViewedPage(),
    InfNavDest.drafts: const DraftsPage(),
    InfNavDest.settings: const SettingsPage(),
  };

  late final AnimationController _tabFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  );

  /// Whether a tab switch is under way, so the glass can stand down to standard while it runs.
  final ValueNotifier<bool> _tabSwitching = ValueNotifier(false);
  late final Animation<double> _leaveFade = CurvedAnimation(
    parent: _tabFade,
    curve: const Interval(0, 0.45, curve: Curves.easeInCubic),
  );
  late final Animation<double> _leaveOpacity = ReverseAnimation(_leaveFade);

  late final Animation<double> _leaveScale = Tween<double>(begin: 1, end: 0.97).animate(
    CurvedAnimation(parent: _tabFade, curve: const Interval(0, 0.45, curve: Curves.easeOutCubic)),
  );

  late final Animation<Offset> _enterOffset = Tween<Offset>(
    begin: const Offset(0, 0.018),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _tabFade, curve: const Interval(0.05, 1, curve: Curves.easeOutCubic)));

  static const Animation<double> _enterScale = kAlwaysCompleteAnimation;
  bool _rail = false;

  /// The bottom bar and each tab's own top bar share this: [shellBarsVisible].
  bool get _barVisible => shellBarsVisible.value;

  /// Expanded windows: tabs with [InfNavDest.hasPane] keep a [DetailPane] beside their list.
  bool _split = false;
  late final Map<InfNavDest, GlobalKey> _pageKeys = {
    for (final dest in InfNavDest.values)
      if (dest.isTab) dest: GlobalKey(),
  };
  late final Map<InfNavDest, GlobalKey<DetailPaneState>> _paneKeys = {
    for (final dest in InfNavDest.values)
      if (dest.hasPane) dest: GlobalKey<DetailPaneState>(),
  };
  late final Map<InfNavDest, ValueNotifier<bool>> _paneOpen = {
    for (final dest in InfNavDest.values)
      if (dest.hasPane) dest: ValueNotifier<bool>(false),
  };

  bool _hasPane(InfNavDest dest) => _split && dest.hasPane;

  bool get _paneCanGoBack => _hasPane(_current) && (_paneOpen[_current]?.value ?? false);

  /// The tabs move between the bar layout and the rail layout without being rebuilt.
  final GlobalKey _tabsKey = GlobalKey();
  Timer? _prebuildTimer;
  double _downAccum = 0;
  double _upAccum = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabFade.addStatusListener(_tabSettled);
    Prefs.instance.navNotifier.addListener(_onNavPrefs);
    Prefs.instance.homeLayoutNotifier.addListener(_onHomeLayoutPrefs);
    shellBarsVisible.value = true;
    currentShellTab.value = _current;
    WidgetsBinding.instance.addPostFrameCallback((_) => _openIncomingLink());
    // Prebuild remaining visible tab pages one at a time offstage to avoid a single-frame spike.
    _scheduleNextPrebuild(const Duration(milliseconds: 1200));
  }

  void _scheduleNextPrebuild(Duration delay) {
    _prebuildTimer?.cancel();
    _prebuildTimer = Timer(delay, () {
      if (!mounted) return;
      InfNavDest? next;
      for (final dest in _tabs) {
        if (dest.isTab && !_visited.contains(dest)) {
          next = dest;
          break;
        }
      }
      if (next == null) return;
      setState(() => _visited.add(next!));
      if (_tabs.any((d) => d.isTab && !_visited.contains(d))) {
        _scheduleNextPrebuild(const Duration(milliseconds: 350));
      }
    });
  }

  void _onNavPrefs() {
    if (!mounted) return;
    final nextTabs = Prefs.instance.navTabs;
    setState(() {
      _tabs = nextTabs;
      if (!_tabs.contains(_current)) {
        _previous = null;
        _current = Prefs.instance.defaultNavTab;
        _visited.add(_current);
        currentShellTab.value = _current;
        _tabFade.value = 1;
        _tabSwitching.value = false;
      }
      if (_previous != null && !_tabs.contains(_previous)) {
        _previous = null;
        _tabFade.value = 1;
        _tabSwitching.value = false;
      }
    });
  }

  void _onHomeLayoutPrefs() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _openIncomingLink();
      InfImageCache.instance.sweep();
    }
  }

  Future<void> _openIncomingLink() async {
    final text = await Native.takeLink();
    final url = text == null ? null : linkInText(text);
    if (url != null && mounted) await openLink(context, url);
  }

  void _selectIndex(int index, {bool tapped = true}) {
    if (index < 0 || index >= _tabs.length) return;
    _select(_tabs[index], tapped: tapped);
  }

  void _select(InfNavDest dest, {bool tapped = true}) {
    if (!dest.isTab) {
      if (tapped) Haptic.selection.play();
      _openShortcut(dest);
      return;
    }
    if (dest == InfNavDest.home && _current == InfNavDest.home) {
      final now = DateTime.now();
      final last = _lastHomeAction;
      _setBarsVisible(true);
      if (last != null && now.difference(last).inMilliseconds < 350) return;
      _lastHomeAction = now;
      Haptic.selection.play();
      _feedKey.currentState?.homeTap();
      return;
    }
    if (dest == _current) {
      _setBarsVisible(true);
      return;
    }
    if (tapped) Haptic.selection.play();
    _lastHomeAction = null;
    setState(() {
      _previous = _current;
      _current = dest;
      _visited.add(dest);
      _downAccum = 0;
      _upAccum = 0;
    });
    _setBarsVisible(true);
    currentShellTab.value = dest;
    _tabSwitching.value = true;
    _tabFade.duration = InfMotion.scale(const Duration(milliseconds: 300));
    _tabFade.forward(from: 0);
    if (dest == InfNavDest.notify || dest == InfNavDest.mail || dest == InfNavDest.inbox) {
      UnreadMonitor.instance.refresh(immediately: true);
    }
  }

  void _openShortcut(InfNavDest dest) {
    switch (dest) {
      case InfNavDest.search:
        openSearch(context);
      case InfNavDest.compose:
        openCompose(context);
      case InfNavDest.superTopics:
        openSuperTopics(context);
      case InfNavDest.live:
        openLiveSquare(context);
      case InfNavDest.liked:
        final uid = Session.instance.uid;
        if (uid == null) {
          openLogin(context);
        } else {
          openLiked(context, uid);
        }
      case InfNavDest.viewed:
        openViewed(context);
      case InfNavDest.drafts:
        openDrafts(context);
      case InfNavDest.settings:
        openSettings(context);
      case InfNavDest.home:
      case InfNavDest.notify:
      case InfNavDest.mail:
      case InfNavDest.inbox:
      case InfNavDest.profile:
        break;
    }
  }

  void _tabSettled(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (_tabSwitching.value) _tabSwitching.value = false;
    if (_previous != null) setState(() => _previous = null);
  }

  Widget _tabSlot(InfNavDest dest) {
    final current = dest == _current;
    final leaving = dest == _previous && !current;
    final opacity = leaving ? _leaveOpacity : kAlwaysCompleteAnimation;
    final scale = leaving ? _leaveScale : _enterScale;
    final offset = current ? _enterOffset : const AlwaysStoppedAnimation<Offset>(Offset.zero);
    return Positioned.fill(
      key: ValueKey<InfNavDest>(dest),
      child: Offstage(
        offstage: !current && !leaving,
        child: IgnorePointer(
          ignoring: !current,
          child: FadeTransition(
            opacity: opacity,
            child: SlideTransition(
              position: offset,
              child: ScaleTransition(
                scale: scale,
                child: TickerMode(
                  enabled: current,
                  child: GlassBackdropGroup(
                    // Enclosing FadeTransition stops enclosingBackdropGroup from reaching the
                    // shell's outer group, so each active tab starts its own boundary.
                    enabled: current && InfLook.of(context).liquid,
                    joinEnclosing: false,
                    child: RepaintBoundary(child: _tabBody(dest)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabBody(InfNavDest dest) {
    final page = KeyedSubtree(key: _pageKeys[dest], child: _pages[dest]!);
    final paper = PaperBackground(child: page);
    if (!_hasPane(dest)) return paper;
    return DetailPane(
      key: _paneKeys[dest],
      list: paper,
      emptyText: dest.paneEmptyText,
      open: _paneOpen[dest]!,
    );
  }

  bool _onScroll(ScrollNotification notification) {
    if (_rail) return false;
    if (notification is! ScrollUpdateNotification && notification is! OverscrollNotification) {
      return false;
    }
    if (notification.metrics.axis != Axis.vertical) return false;
    final metrics = notification.metrics;
    final scrolled = metrics.pixels - metrics.minScrollExtent;
    if (!_barVisible && scrolled <= 40) _setBarsVisible(true);
    if (notification is ScrollUpdateNotification && notification.dragDetails == null) {
      return false;
    }
    final delta = notification is ScrollUpdateNotification ? notification.scrollDelta ?? 0 : 0;
    if (delta > 0) {
      _downAccum += delta;
      _upAccum = 0;
    } else if (delta < 0) {
      _upAccum += -delta;
      _downAccum = 0;
    }
    if (_barVisible && _downAccum > 28 && scrolled > 40) {
      _setBarsVisible(false);
    } else if (!_barVisible && _upAccum > 10) {
      _setBarsVisible(true);
    }
    return false;
  }

  void _setBarsVisible(bool visible) {
    shellBarsVisible.value = visible;
  }

  @override
  void dispose() {
    _prebuildTimer?.cancel();
    Prefs.instance.navNotifier.removeListener(_onNavPrefs);
    Prefs.instance.homeLayoutNotifier.removeListener(_onHomeLayoutPrefs);
    WidgetsBinding.instance.removeObserver(this);
    _tabFade.dispose();
    _tabSwitching.dispose();
    _superTopicsSearching.dispose();
    for (final open in _paneOpen.values) {
      open.dispose();
    }
    super.dispose();
  }

  int _badgeOf(InfNavDest dest) {
    final counts = UnreadMonitor.instance.counts;
    return switch (dest) {
      InfNavDest.notify => counts.notifications,
      InfNavDest.mail => counts.messages,
      InfNavDest.inbox => counts.notifications + counts.messages,
      _ => 0,
    };
  }

  List<int> get _badges => [for (final dest in _tabs) _badgeOf(dest)];

  int get _currentIndex {
    final idx = _tabs.indexOf(_current);
    return idx < 0 ? 0 : idx;
  }

  bool get _fabVisible {
    final scope = Prefs.instance.fabScope;
    return switch (scope) {
      FabScope.hidden => false,
      FabScope.homeOnly => _current == InfNavDest.home,
      FabScope.allTabs => true,
    };
  }

  void _onFabPressed(BuildContext buttonContext) {
    final action = Prefs.instance.fabAction;
    switch (action) {
      case FabAction.compose:
        final chrome = InfChrome.of(buttonContext);
        ContainerOrigin.capture(buttonContext, radius: 16, color: chrome.floatingButtonTint(buttonContext));
        openCompose(context);
      case FabAction.search:
        Haptic.selection.play();
        openSearch(context);
      case FabAction.scrollToTop:
        Haptic.selection.play();
        if (_current != InfNavDest.home) {
          if (_tabs.contains(InfNavDest.home)) _select(InfNavDest.home, tapped: false);
        } else {
          _feedKey.currentState?.scrollToTop();
        }
      case FabAction.switchSource:
        Haptic.selection.play();
        if (!_tabs.contains(InfNavDest.home)) {
          openCustomizeFeedFilters(context);
          return;
        }
        if (_current != InfNavDest.home) {
          _select(InfNavDest.home, tapped: false);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _feedKey.currentState?.openSourcePicker();
          });
        } else {
          _feedKey.currentState?.openSourcePicker();
        }
    }
  }

  Widget _tabsArea({required double width, bool wrapGlassDuring = true}) {
    final content = ShellLayout(
      bottomBar: !_rail,
      child: ContentArea(
        width: width,
        child: Builder(
          builder: (context) => MediaQuery.removePadding(
            context: context,
            removeLeft: _rail,
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: Stack(
                children: [
                  for (final dest in _visited)
                    if (dest.isTab && dest != _current && _tabs.contains(dest)) _tabSlot(dest),
                  _tabSlot(_current),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return KeyedSubtree(
      key: _tabsKey,
      child: wrapGlassDuring
          ? ValueListenableBuilder<bool>(
              valueListenable: _tabSwitching,
              builder: (context, switching, child) => GlassDuring(active: switching, child: child!),
              child: content,
            )
          : content,
    );
  }

  @override
  Widget build(BuildContext context) {
    final window = WindowClass.of(context);
    _rail = window.wide || MediaQuery.orientationOf(context) == Orientation.landscape;
    _split = window == WindowClass.expanded;
    if (_rail && !shellBarsVisible.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _rail) _setBarsVisible(true);
      });
    }
    final defaultDest = Prefs.instance.defaultNavTab;
    return ListenableBuilder(
      listenable: Listenable.merge([..._paneOpen.values, _superTopicsSearching]),
      builder: (context, child) {
        final superSearching = _current == InfNavDest.superTopics && _superTopicsSearching.value;
        return PopScope(
          canPop: _current == defaultDest && !_paneCanGoBack && !superSearching,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (_current == InfNavDest.superTopics && _superTopicsKey.currentState?.handleBack() == true) return;
            if (_hasPane(_current) && _paneKeys[_current]?.currentState?.back() == true) return;
            if (_current != defaultDest && _tabs.contains(defaultDest)) _select(defaultDest, tapped: false);
          },
          child: child!,
        );
      },
      child: PaperBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          extendBody: true,
          body: _rail ? _railLayout(context) : _barLayout(context),
        ),
      ),
    );
  }

  Widget _railLayout(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final railWidth = _NavSpec.railWidth + padding.left;
    final width = size.width - railWidth;
    final fabAction = Prefs.instance.fabAction;
    // The rail sits in its own column over solid PaperBackground — nothing ever scrolls beneath
    // it, so skipping backdrop frost and isolating it in a RepaintBoundary avoids full-screen
    // GPU backdrop copies on every feed scroll frame while keeping the rail's glass shader & rim.
    Widget rail = SizedBox(
      width: railWidth,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: UnreadMonitor.instance,
          builder: (context, _) => _SideRail(
            index: _currentIndex,
            tabs: _tabs,
            badges: _badges,
            onSelect: _selectIndex,
            composeVisible: _fabVisible,
            fabAction: fabAction,
            onCompose: _onFabPressed,
            railAlign: Prefs.instance.railAlign,
            railPositionY: Prefs.instance.railPositionY,
            dragEnabled: Prefs.instance.railDragEnabled,
            composePinnedBottom: Prefs.instance.railComposePinnedBottom,
          ),
        ),
      ),
    );
    if (InfLook.of(context).liquid) {
      rail = LiquidGlassTheme(frosted: false, child: rail);
    }
    return ValueListenableBuilder<bool>(
      valueListenable: _tabSwitching,
      builder: (context, switching, child) => GlassDuring(active: switching, child: child!),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          rail,
          Expanded(
            child: _tabsArea(width: width, wrapGlassDuring: false),
          ),
        ],
      ),
    );
  }

  Widget _barLayout(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final fades = InfChrome.of(context).panelsCanFade;
    final fabAction = Prefs.instance.fabAction;
    return GlassBackdropGroup(
      enabled: InfLook.of(context).liquid,
      child: Stack(
        children: [
          Positioned.fill(child: _tabsArea(width: MediaQuery.sizeOf(context).width)),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ValueListenableBuilder<bool>(
              valueListenable: shellBarsVisible,
              builder: (context, visible, child) => AnimatedSlide(
                offset: visible ? Offset.zero : const Offset(0, 1.25),
                duration: InfMotion.bar,
                curve: InfMotion.barCurve,
                child: fades
                    ? AnimatedOpacity(
                        opacity: visible ? 1 : 0,
                        duration: InfMotion.barFade,
                        child: child,
                      )
                    : child!,
              ),
              child: AnimatedBuilder(
                animation: UnreadMonitor.instance,
                builder: (context, _) => _BottomBar(
                  index: _currentIndex,
                  tabs: _tabs,
                  badges: _badges,
                  onSelect: _selectIndex,
                ),
              ),
            ),
          ),
          Positioned(
            right: 18,
            bottom: 78 + bottomInset,
            child: ValueListenableBuilder<bool>(
              valueListenable: shellBarsVisible,
              builder: (context, visible, _) => _FabButton(
                visible: _fabVisible && visible,
                action: fabAction,
                onPressed: _onFabPressed,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Configurable floating action button (compose / search / scroll to top / switch source).
class _FabButton extends StatelessWidget {
  const _FabButton({
    required this.visible,
    required this.action,
    required this.onPressed,
  });

  final bool visible;
  final FabAction action;
  final ValueChanged<BuildContext> onPressed;

  Widget _iconFor(FabAction action) => switch (action) {
        FabAction.compose => const InfComposeIcon(size: 24),
        FabAction.search => const Icon(Icons.search_rounded, size: 24),
        FabAction.scrollToTop => const Icon(Icons.vertical_align_top_rounded, size: 24),
        FabAction.switchSource => const Icon(Icons.tune_rounded, size: 22),
      };

  @override
  Widget build(BuildContext context) {
    final button = InfChrome.of(context).floatingButton(
      context,
      tooltip: action.label,
      icon: _iconFor(action),
      onPressed: onPressed,
    );
    if (!InfChrome.of(context).panelsCanFade) {
      return IgnorePointer(
        ignoring: !visible,
        child: AnimatedScale(
          scale: visible ? 1 : 0,
          duration: InfMotion.scale(const Duration(milliseconds: 220)),
          curve: visible ? Curves.easeOutBack : Curves.easeInCubic,
          child: button,
        ),
      );
    }
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedScale(
        scale: visible ? 1 : 0.75,
        duration: InfMotion.scale(const Duration(milliseconds: 220)),
        curve: Curves.easeOutBack,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: InfMotion.feedback,
          child: button,
        ),
      ),
    );
  }
}

abstract final class _NavSpec {
  static const railWidth = 88.0;
  static const panelWidth = 64.0;
  static const itemHeight = 62.0;
  static const barHeight = 58.0;
  static const panelRadius = 26.0;
  static const iconSize = 22.0;
  static const indicatorLong = 18.0;
  static const indicatorThick = 3.0;
}

Widget _navBadge(
  BuildContext context,
  int count,
  InfNavDest dest, {
  required bool active,
  Color? color,
  double size = _NavSpec.iconSize,
}) {
  final scheme = Theme.of(context).colorScheme;
  return Badge.count(
    count: count,
    isLabelVisible: count > 0,
    offset: const Offset(8, -3),
    backgroundColor: scheme.error,
    textColor: scheme.onError,
    child: InfNavIcon(dest: dest, active: active, size: size, color: color),
  );
}

/// The tabs down the left edge, for wide windows.
///
/// Supports customizable vertical placement ([railAlign] / [railPositionY]), optional vertical
/// drag sliding along the rail track / drag handle (without interfering with `GlassVerticalBar`'s
/// own tab drag lens), and pinning the FAB at the bottom or grouping it with the tab panel.
class _SideRail extends StatefulWidget {
  const _SideRail({
    required this.index,
    required this.tabs,
    required this.badges,
    required this.onSelect,
    required this.composeVisible,
    required this.fabAction,
    required this.onCompose,
    required this.railAlign,
    required this.railPositionY,
    required this.dragEnabled,
    required this.composePinnedBottom,
  });

  final int index;
  final List<InfNavDest> tabs;
  final List<int> badges;
  final ValueChanged<int> onSelect;
  final bool composeVisible;
  final FabAction fabAction;
  final ValueChanged<BuildContext> onCompose;
  final RailAlign railAlign;
  final double railPositionY;
  final bool dragEnabled;
  final bool composePinnedBottom;

  @override
  State<_SideRail> createState() => _SideRailState();
}

class _SideRailState extends State<_SideRail> {
  double? _draggingY;

  double get _effectiveY {
    if (_draggingY != null) return _draggingY!;
    return switch (widget.railAlign) {
      RailAlign.top => 0.0,
      RailAlign.center => 0.5,
      RailAlign.bottom => 1.0,
      RailAlign.custom => widget.railPositionY,
    };
  }

  void _dragUpdate(double deltaDy, double travel) {
    if (!widget.dragEnabled || travel <= 1) return;
    final current = _draggingY ?? _effectiveY;
    setState(() => _draggingY = (current + deltaDy / travel).clamp(0.0, 1.0));
  }

  void _dragEnd() {
    final finalY = _draggingY;
    if (finalY == null) return;
    setState(() => _draggingY = null);
    Haptic.selection.play();
    Prefs.instance.setRailPositionY(finalY, markCustom: true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final padding = MediaQuery.paddingOf(context);
    final panelHeight = _NavSpec.itemHeight * widget.tabs.length + 12;
    final tabColumn = Column(
      children: [
        for (var i = 0; i < widget.tabs.length; i++)
          SizedBox(
            width: _NavSpec.panelWidth,
            height: _NavSpec.itemHeight,
            child: _BarItem(
              axis: Axis.vertical,
              dest: widget.tabs[i],
              selected: i == widget.index,
              badge: widget.badges[i],
              onTap: () => widget.onSelect(i),
            ),
          ),
      ],
    );
    final panel = InfLook.of(context).liquid
        ? _liquidRail(context, panelHeight)
        : InfChrome.of(context).floatingPanel(
            context,
            radius: BorderRadius.circular(_NavSpec.panelRadius),
            body: 0.16,
            child: SizedBox(
              width: _NavSpec.panelWidth,
              height: panelHeight,
              child: Stack(
                children: [
                  AnimatedPositioned(
                    duration: InfMotion.bar,
                    curve: Curves.easeOutCubic,
                    right: 5,
                    top: 6 + widget.index * _NavSpec.itemHeight + (_NavSpec.itemHeight - _NavSpec.indicatorLong) / 2,
                    width: _NavSpec.indicatorThick,
                    height: _NavSpec.indicatorLong,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: tabColumn,
                  ),
                ],
              ),
            ),
          );
    final compose = GlassQualityCap(
      maxQuality: GlassQuality.standard,
      child: _FabButton(
        visible: widget.composeVisible,
        action: widget.fabAction,
        onPressed: widget.onCompose,
      ),
    );
    final handleHeight = widget.dragEnabled ? 22.0 : 0.0;
    final handle = widget.dragEnabled
        ? Tooltip(
            message: '上下拖动调整侧栏位置',
            child: SizedBox(
              width: _NavSpec.panelWidth,
              height: handleHeight,
              child: Center(
                child: AnimatedContainer(
                  duration: InfMotion.feedback,
                  width: _draggingY != null ? 28 : 22,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.onSurfaceVariant.withValues(alpha: _draggingY != null ? 0.65 : 0.28),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          )
        : const SizedBox.shrink();

    final blockHeight = panelHeight +
        handleHeight +
        (!widget.composePinnedBottom && widget.composeVisible ? 14 + 56 : 0);

    return Padding(
      padding: EdgeInsets.fromLTRB(padding.left, padding.top + 14, 0, padding.bottom + 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final reservedBottom = widget.composePinnedBottom ? (16.0 + 56.0) : 0.0;
          final available = constraints.maxHeight - reservedBottom;
          if (available < blockHeight) {
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  panel,
                  const SizedBox(height: 14),
                  compose,
                ],
              ),
            );
          }
          final travel = math.max(0.0, available - blockHeight);
          final topOffset = travel * _effectiveY;
          final unit = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              panel,
              if (widget.dragEnabled)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragStart: (_) => Haptic.selection.play(),
                  onVerticalDragUpdate: (details) => _dragUpdate(details.delta.dy, travel),
                  onVerticalDragEnd: (_) => _dragEnd(),
                  onVerticalDragCancel: _dragEnd,
                  child: handle,
                ),
              if (!widget.composePinnedBottom) ...[
                const SizedBox(height: 12),
                compose,
              ],
            ],
          );
          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragUpdate: widget.dragEnabled
                ? (details) => _dragUpdate(details.delta.dy, travel)
                : null,
            onVerticalDragEnd: widget.dragEnabled ? (_) => _dragEnd() : null,
            onVerticalDragCancel: widget.dragEnabled ? _dragEnd : null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedPositioned(
                  duration: _draggingY != null ? Duration.zero : InfMotion.bar,
                  curve: Curves.easeOutCubic,
                  top: topOffset,
                  left: 0,
                  right: 0,
                  child: Center(child: unit),
                ),
                if (widget.composePinnedBottom)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Center(child: compose),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _liquidRail(BuildContext context, double panelHeight) {
    final scheme = Theme.of(context).colorScheme;
    const strip = (_NavSpec.railWidth + _NavSpec.panelWidth) / 2 + GlassVerticalBarMetrics.inset;
    return SizedBox(
      width: _NavSpec.railWidth,
      height: panelHeight,
      child: GlassVerticalBar(
        data: const GlassVerticalBarData(
          edge: GlassVerticalBarEdge.leading,
          width: strip,
          top: 0,
          bottom: 0,
          alwaysShowLabels: true,
          capsuleWidth: _NavSpec.panelWidth,
          itemExtent: _NavSpec.itemHeight,
        ),
        child: GlassTabBar.bottom(
          key: ValueKey(widget.tabs.map((t) => t.name).join(',')),
          quality: glassQualityOf(InfLook.of(context)),
          backgroundQuality: GlassQuality.standard,
          selectedIndex: widget.index,
          onTabSelected: widget.onSelect,
          selectedIconColor: scheme.primary,
          unselectedIconColor: scheme.onSurfaceVariant,
          iconSize: _NavSpec.iconSize,
          tabs: [
            for (var i = 0; i < widget.tabs.length; i++)
              GlassTab(
                icon: _navBadge(context, widget.badges[i], widget.tabs[i], active: false, color: scheme.onSurfaceVariant),
                activeIcon: _navBadge(context, widget.badges[i], widget.tabs[i], active: true, color: scheme.primary),
                label: widget.tabs[i].label,
              ),
          ],
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.index,
    required this.tabs,
    required this.badges,
    required this.onSelect,
  });

  final int index;
  final List<InfNavDest> tabs;
  final List<int> badges;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final padding = EdgeInsets.fromLTRB(16, 0, 16, bottom > 0 ? bottom : 10);
    if (InfLook.of(context).liquid) {
      return Padding(
        padding: padding,
        child: _LiquidBottomBar(index: index, tabs: tabs, badges: badges, onSelect: onSelect),
      );
    }
    final radius = BorderRadius.circular(_NavSpec.panelRadius);
    final row = Row(
      children: [
        for (var i = 0; i < tabs.length; i++)
          Expanded(
            child: _BarItem(
              axis: Axis.horizontal,
              dest: tabs[i],
              selected: i == index,
              badge: badges[i],
              onTap: () => onSelect(i),
            ),
          ),
      ],
    );
    final items = SizedBox(
      height: _NavSpec.barHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final itemWidth = constraints.maxWidth / tabs.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: InfMotion.bar,
                curve: Curves.easeOutCubic,
                left: index * itemWidth + (itemWidth - _NavSpec.indicatorLong) / 2,
                bottom: 6,
                width: _NavSpec.indicatorLong,
                height: _NavSpec.indicatorThick,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              row,
            ],
          );
        },
      ),
    );
    return Padding(
      padding: padding,
      child: InfChrome.of(context).floatingPanel(context, radius: radius, body: 0.16, child: items),
    );
  }
}

class _LiquidBottomBar extends StatefulWidget {
  const _LiquidBottomBar({required this.index, required this.tabs, required this.badges, required this.onSelect});

  final int index;
  final List<InfNavDest> tabs;
  final List<int> badges;
  final ValueChanged<int> onSelect;

  @override
  State<_LiquidBottomBar> createState() => _LiquidBottomBarState();
}

class _LiquidBottomBarState extends State<_LiquidBottomBar> {
  bool _down = false;
  int? _pending;
  bool _pendingIsShortcut = false;

  @override
  void didUpdateWidget(_LiquidBottomBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index && !_down) {
      _pending = null;
      _pendingIsShortcut = false;
    }
  }

  void _picked(int index) {
    final isShortcut = !widget.tabs[index].isTab;
    if (_down) {
      if (isShortcut) {
        _pending = index;
        _pendingIsShortcut = true;
      } else {
        setState(() {
          _pending = index;
          _pendingIsShortcut = false;
        });
      }
    } else {
      _pending = null;
      _pendingIsShortcut = false;
      widget.onSelect(index);
    }
  }

  void _lifted() {
    _down = false;
    scheduleMicrotask(() {
      final pending = _pending;
      final shortcut = _pendingIsShortcut;
      if (pending == null || !mounted) return;
      _pending = null;
      _pendingIsShortcut = false;
      widget.onSelect(pending);
      if (!shortcut && mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (_) => _down = true,
      onPointerUp: (_) => _lifted(),
      onPointerCancel: (_) => setState(() {
        _down = false;
        _pending = null;
        _pendingIsShortcut = false;
      }),
      child: GlassTabBar.bottom(
        key: ValueKey(widget.tabs.map((t) => t.name).join(',')),
        barHeight: _NavSpec.barHeight,
        horizontalPadding: 0,
        verticalPadding: 0,
        quality: glassQualityOf(InfLook.of(context)),
        backgroundQuality: GlassQuality.standard,
        selectedIndex: (_pendingIsShortcut ? widget.index : (_pending ?? widget.index))
            .clamp(0, widget.tabs.length - 1),
        onTabSelected: _picked,
        selectedIconColor: scheme.primary,
        selectedLabelColor: scheme.primary,
        iconSize: _NavSpec.iconSize,
        tabs: [
          for (var i = 0; i < widget.tabs.length; i++)
            GlassTab(
              icon: _navBadge(context, widget.badges[i], widget.tabs[i], active: false, color: scheme.onSurfaceVariant),
              activeIcon: _navBadge(context, widget.badges[i], widget.tabs[i], active: true, color: scheme.primary),
              label: widget.tabs[i].label,
            ),
        ],
      ),
    );
  }
}

class _BarItem extends StatelessWidget {
  const _BarItem({
    required this.axis,
    required this.dest,
    required this.selected,
    required this.badge,
    required this.onTap,
  });

  final Axis axis;
  final InfNavDest dest;
  final bool selected;
  final int badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      child: Padding(
        padding: axis == Axis.horizontal
            ? const EdgeInsets.only(bottom: 8)
            : const EdgeInsets.only(right: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _navBadge(
              context,
              badge,
              dest,
              active: selected,
              size: _NavSpec.iconSize,
              color: color,
            ),
            const SizedBox(height: 2),
            AnimatedDefaultTextStyle(
              duration: InfMotion.scale(const Duration(milliseconds: 180)),
              style: TextStyle(
                fontSize: 11,
                height: 1.05,
                color: color,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
              child: Text(dest.label),
            ),
          ],
        ),
      ),
    );
  }
}
