import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/container_route.dart';
import '../../core/error_text.dart';
import '../../core/haptics.dart';
import '../../core/layout.dart';
import '../../core/links.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/navigation.dart';
import '../../core/prefs.dart';
import '../../core/shell_tabs.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/live_card.dart';
import '../../core/widgets/refresh.dart';
import '../../core/widgets/smart_image.dart';

/// Directory of currently featured Weibo live rooms (`l/!/2/wblive/pc_recommend/list.json`),
/// with local filtering and direct room-ID / URL lookup.
class LiveSquarePage extends StatefulWidget {
  const LiveSquarePage({super.key, this.standalone = false});

  final bool standalone;

  @override
  State<LiveSquarePage> createState() => _LiveSquarePageState();
}

class _LiveSquarePageState extends State<LiveSquarePage> with ShellTabAware {
  @override
  InfNavDest get shellTab => InfNavDest.live;

  List<LiveRoomSummary> _rooms = const [];
  bool _loading = true;
  Object? _error;

  bool _searchOpen = false;
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _search.addListener(_onQueryChanged);
    if (widget.standalone) _load();
  }

  @override
  void onTabShown({required bool first}) {
    if (!widget.standalone && first) _load();
  }

  @override
  void dispose() {
    _search.removeListener(_onQueryChanged);
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    final next = _search.text.trim();
    if (next == _query) return;
    setState(() => _query = next);
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final rooms = await WeiboApi.instance.liveRecommend(count: 100);
      if (!mounted) return;
      setState(() {
        _rooms = rooms;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_rooms.isEmpty) _error = error;
      });
      if (_rooms.isNotEmpty) rethrow;
    }
  }

  List<LiveRoomSummary> get _filtered {
    if (_query.isEmpty) return _rooms;
    final needle = _query.toLowerCase();
    return _rooms.where((room) {
      return room.host.screenName.toLowerCase().contains(needle) ||
          room.title.toLowerCase().contains(needle) ||
          room.liveId.toLowerCase().contains(needle) ||
          room.host.id.contains(needle);
    }).toList();
  }

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _search.clear();
        _searchFocus.unfocus();
      }
    });
    if (_searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _searchFocus.requestFocus());
    }
  }

  /// Resolves a pasted live URL or raw room id (`1022:232132...` / `232132...`).
  String? _resolveDirectLiveId(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final extracted = extractLiveId(trimmed);
    if (extracted != null) return extracted;
    if (RegExp(r'^1022:\d{8,}$').hasMatch(trimmed)) return trimmed;
    if (RegExp(r'^232132\d{6,}$').hasMatch(trimmed)) return '1022:$trimmed';
    return null;
  }

  Future<void> _openDirectLookup() async {
    final controller = TextEditingController();
    String? errorText;
    final resolved = await showActionSheet<String>(
      context: context,
      isScrollControlled: true,
      // Solid in every style: keyboard input inside a frosted sheet re-renders the backdrop.
      frosted: false,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          final scheme = Theme.of(context).colorScheme;
          void submit() {
            final id = _resolveDirectLiveId(controller.text);
            if (id == null) {
              setSheet(() => errorText = '请输入有效的微博直播间链接或 1022:... 房间 ID');
              return;
            }
            Navigator.of(sheetContext).pop(id);
          }

          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              6,
              20,
              MediaQuery.viewInsetsOf(context).bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('直达直播间', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                  '粘贴微博直播链接（weibo.com/l/wblive/p/show/...）或输入直播间 ID（如 1022:232132...）',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: controller,
                  autofocus: true,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => submit(),
                  onChanged: (_) {
                    if (errorText != null) setSheet(() => errorText = null);
                  },
                  decoration: InputDecoration(
                    hintText: 'https://weibo.com/l/wblive/p/show/1022:...',
                    errorText: errorText,
                    prefixIcon: const Icon(Icons.live_tv_rounded),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: submit,
                  child: const Text('进入直播间'),
                ),
              ],
            ),
          );
        },
      ),
    );
    controller.dispose();
    if (!mounted || resolved == null) return;
    Haptic.selection.play();
    openLive(context, resolved);
  }

  int _columnsFor(BuildContext context) => switch (WindowClass.of(context)) {
        WindowClass.expanded => 4,
        WindowClass.medium => 3,
        WindowClass.compact => 2,
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomPad = widget.standalone
        ? MediaQuery.paddingOf(context).bottom + 24
        : ShellLayout.clearance(context, 108);
    final gutter = contentGutter(context, maxWidth: 1120);
    final columns = _columnsFor(context);

    return Scaffold(
      body: Column(
        children: [
          Container(
            padding: EdgeInsets.fromLTRB(
              widget.standalone ? 4 : 16,
              topInset + 8,
              8,
              8,
            ),
            decoration: BoxDecoration(
              color: scheme.surface,
              border: Border(
                bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.25)),
              ),
            ),
            child: Row(
              children: [
                if (widget.standalone)
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).maybePop(),
                    tooltip: '返回',
                  ),
                if (_searchOpen)
                  Expanded(
                    child: TextField(
                      controller: _search,
                      focusNode: _searchFocus,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (value) {
                        final id = _resolveDirectLiveId(value);
                        if (id != null) openLive(context, id);
                      },
                      decoration: InputDecoration(
                        hintText: '搜索主播、标题或粘贴房间 ID',
                        isDense: true,
                        filled: true,
                        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      ),
                    ),
                  )
                else ...[
                  Text(
                    '直播',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  if (_rooms.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0x1AE53935),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${_rooms.length} 场',
                        style: const TextStyle(
                          color: Color(0xFFD32F2F),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                ],
                IconButton(
                  onPressed: _toggleSearch,
                  icon: Icon(_searchOpen ? Icons.close_rounded : Icons.search_rounded),
                  tooltip: _searchOpen ? '取消搜索' : '搜索直播',
                ),
                IconButton(
                  onPressed: _openDirectLookup,
                  icon: const Icon(Icons.link_rounded),
                  tooltip: '直达直播间',
                ),
              ],
            ),
          ),
          Expanded(
            child: _buildBody(context, scheme, gutter, columns, bottomPad),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ColorScheme scheme,
    double gutter,
    int columns,
    double bottomPad,
  ) {
    if (_loading && _rooms.isEmpty) {
      return _LiveGridSkeleton(columns: columns, gutter: gutter, bottomPad: bottomPad);
    }
    if (_error != null && _rooms.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ErrorView(error: _error, onRetry: _load),
        ),
      );
    }

    final filtered = _filtered;
    final directId = _resolveDirectLiveId(_query);

    return InfRefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_query.isEmpty)
            SliverToBoxAdapter(
              child: _RecentLiveHistoryStrip(gutter: gutter),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter + 12, 10, gutter + 12, 8),
            sliver: SliverToBoxAdapter(
              child: Text(
                _query.isEmpty
                    ? '微博网页端精选正在直播 · 下拉刷新，或点右上角输入链接直达'
                    : '筛选结果：${filtered.length} 场',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
          if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.live_tv_outlined, size: 42, color: scheme.onSurfaceVariant),
                      const SizedBox(height: 12),
                      Text(
                        _query.isEmpty ? '当前没有精选直播' : '没有找到匹配的直播间',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      if (directId != null) ...[
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: () => openLive(context, directId),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text('打开直播间 $directId'),
                        ),
                      ] else if (_query.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _openDirectLookup,
                          child: const Text('输入直播间 ID 或链接直达'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(gutter + 12, 2, gutter + 12, bottomPad),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.92,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _LiveDirectoryTile(room: filtered[index]),
                  childCount: filtered.length,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LiveDirectoryTile extends StatelessWidget {
  const _LiveDirectoryTile({required this.room});

  final LiveRoomSummary room;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hostName = room.host.screenName.isNotEmpty ? room.host.screenName : '微博主播';
    final headline = room.title.isNotEmpty && room.title != hostName ? room.title : '$hostName 的直播';

    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          ContainerOrigin.capture(context, radius: 14, color: Colors.black);
          openLive(context, room.liveId, seed: room);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (room.coverUrl != null && room.coverUrl!.isNotEmpty)
                    SmartImage(url: room.coverUrl, fit: BoxFit.cover, cacheWidth: 540)
                  else
                    Container(
                      color: const Color(0xFF1F242D),
                      child: const Icon(Icons.live_tv_rounded, color: Colors.white38, size: 32),
                    ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x55000000),
                          Color(0x00000000),
                          Color(0x99000000),
                        ],
                        stops: [0.0, 0.45, 1.0],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: LiveStatusBadge(status: room.status, compact: true),
                  ),
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 7,
                    child: Row(
                      children: [
                        if (room.host.avatarUrl != null && room.host.avatarUrl!.isNotEmpty) ...[
                          Avatar(
                            url: room.host.avatarUrl,
                            size: 20,
                            verifiedBadge: room.host.verifiedBadge,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            hostName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(9, 8, 9, 9),
              child: Text(
                headline,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 12.5,
                      height: 1.3,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurface,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveGridSkeleton extends StatelessWidget {
  const _LiveGridSkeleton({
    required this.columns,
    required this.gutter,
    required this.bottomPad,
  });

  final int columns;
  final double gutter;
  final double bottomPad;

  @override
  Widget build(BuildContext context) {
    return SkeletonPulse(
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(gutter + 12, 16, gutter + 12, bottomPad),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.92,
        ),
        itemCount: columns * 4,
        itemBuilder: (_, _) => const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: SkeletonBox(radius: 14)),
            SizedBox(height: 8),
            SkeletonBox(width: 110, height: 12),
            SizedBox(height: 5),
            SkeletonBox(width: 72, height: 10),
          ],
        ),
      ),
    );
  }
}

class _RecentLiveHistoryStrip extends StatelessWidget {
  const _RecentLiveHistoryStrip({required this.gutter});

  final double gutter;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: Prefs.instance.liveHistoryNotifier,
      builder: (context, _, _) {
        final history = Prefs.instance.liveHistory;
        if (history.isEmpty) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(gutter + 12, 12, gutter + 6, 6),
              child: Row(
                children: [
                  Icon(Icons.history_rounded, size: 17, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 5),
                  Text(
                    '最近看过',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      Haptic.selection.play();
                      Prefs.instance.clearLiveHistory();
                    },
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: scheme.onSurfaceVariant,
                    ),
                    child: const Text('清空', style: TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 116,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: gutter + 12),
                itemCount: history.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final room = history[index];
                  final hostName = room.host.screenName.isNotEmpty ? room.host.screenName : '微博主播';
                  return SizedBox(
                    width: 126,
                    child: Material(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          ContainerOrigin.capture(context, radius: 12, color: Colors.black);
                          openLive(context, room.liveId, seed: room);
                        },
                        onLongPress: () async {
                          Haptic.longPress.play();
                          await Prefs.instance.removeLiveHistory(room.liveId);
                          if (context.mounted) showMessage(context, '已从历史记录移除');
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (room.coverUrl != null && room.coverUrl!.isNotEmpty)
                                    SmartImage(url: room.coverUrl, fit: BoxFit.cover, cacheWidth: 320)
                                  else
                                    Container(
                                      color: const Color(0xFF1F242D),
                                      child: const Icon(Icons.live_tv_rounded, color: Colors.white38, size: 22),
                                    ),
                                  Positioned(
                                    top: 5,
                                    left: 5,
                                    child: LiveStatusBadge(status: room.status, compact: true),
                                  ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(7, 5, 7, 6),
                              child: Text(
                                room.title.isNotEmpty ? room.title : hostName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
            const Divider(height: 1),
          ],
        );
      },
    );
  }
}
