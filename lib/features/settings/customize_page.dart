import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/error_text.dart';
import '../../core/haptics.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/navigation.dart';
import '../../core/prefs.dart';
import '../../core/session.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/inf_icons.dart';
import 'settings_widgets.dart';

/// Hub page for customizing navigation bars, home tabs/actions, FAB, and feed filters.
class SettingsCustomizePage extends StatelessWidget {
  const SettingsCustomizePage({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        Prefs.instance.navNotifier,
        Prefs.instance.homeLayoutNotifier,
        Prefs.instance.feedSourcesPrefsNotifier,
        Prefs.instance.recommendChannelsPrefsNotifier,
      ]),
      builder: (context, _) {
        final prefs = Prefs.instance;
        final navSummary = prefs.navTabs.map((t) => t.label).join(' · ');
        final homeTabsSummary = prefs.homeTabs.map((t) => t.label).join(' · ');
        final actionsSummary = prefs.homeTopActions.isEmpty
            ? '右侧无按钮'
            : '右侧：${prefs.homeTopActions.map((a) => a.label).join('、')}';
        final fabSummary = prefs.fabScope == FabScope.hidden
            ? '已隐藏'
            : '${prefs.fabScope.label} · ${prefs.fabAction.label}';
        final hiddenCount = prefs.hiddenFeedSources.length + prefs.hiddenRecommendChannels.length;
        final filtersSummary = hiddenCount > 0
            ? '已隐藏 $hiddenCount 项，支持排序与置顶'
            : '本地排序、置顶与隐藏分组/频道';

        return SettingsScaffold(
          title: '界面与布局自定义',
          children: [
            const SettingsSectionTitle('导航与首页'),
            SettingsNavTile(
              icon: Icons.view_carousel_outlined,
              title: '底部导航栏 / 平板侧边栏',
              subtitle: '$navSummary · 侧栏${prefs.railAlign.label}',
              onTap: () => openCustomizeNav(context),
            ),
            SettingsNavTile(
              icon: Icons.tab_rounded,
              title: '首页顶栏与子页',
              subtitle: '$homeTabsSummary · $actionsSummary',
              onTap: () => openCustomizeHome(context),
            ),
            SettingsNavTile(
              icon: Icons.radio_button_checked_rounded,
              title: '首页悬浮按钮（FAB）',
              subtitle: fabSummary,
              onTap: () => openCustomizeFab(context),
            ),
            const Divider(indent: 68),
            const SettingsSectionTitle('内容筛选'),
            SettingsNavTile(
              icon: Icons.tune_rounded,
              title: '推荐频道与关注分组',
              subtitle: filtersSummary,
              onTap: () => openCustomizeFeedFilters(context),
            ),
          ],
        );
      },
    );
  }
}

/// Customizes bottom navigation / tablet side rail order, visibility, merged inbox mode,
/// default tab, and tablet rail vertical placement & drag behavior.
class NavCustomizePage extends StatelessWidget {
  const NavCustomizePage({super.key});

  bool _isSameOrder(List<InfNavDest> a, List<InfNavDest> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Prefs.instance.navNotifier,
      builder: (context, _) {
        final prefs = Prefs.instance;
        final shown = prefs.navTabs;
        final tabCount = shown.where((d) => d.isTab).length;
        final hidden = InfNavDest.values.where((d) => !shown.contains(d)).toList();
        final defaultTab = prefs.defaultNavTab;
        final scheme = Theme.of(context).colorScheme;
        final chrome = InfChrome.of(context);
        final isStandard = _isSameOrder(shown, kDefaultNavTabs);
        final isInbox = _isSameOrder(shown, kInboxNavTabs);

        return SettingsScaffold(
          title: '底部导航栏 / 平板侧边栏',
          actions: [
            TextButton(
              onPressed: () {
                Haptic.selection.play();
                prefs.resetNavCustomization();
              },
              child: const Text('恢复默认'),
            ),
          ],
          children: [
            const SettingsSectionTitle('快捷预设'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('标准（通知 + 私信）'),
                    selected: isStandard,
                    onSelected: (_) {
                      Haptic.selection.play();
                      prefs.setNavTabs(kDefaultNavTabs);
                    },
                  ),
                  ChoiceChip(
                    label: const Text('简洁（二合一消息页）'),
                    selected: isInbox,
                    onSelected: (_) {
                      Haptic.selection.play();
                      prefs.setNavTabs(kInboxNavTabs);
                    },
                  ),
                ],
              ),
            ),
            const SettingsHint('「消息」页把通知和私信合并到同一个标签页里，顶部一键切换，保留各自未读数与滚动位置'),
            // Live mini preview bar
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              child: Container(
                height: 58,
                decoration: BoxDecoration(
                  color: chrome.fill(scheme, scheme.surfaceContainerLow, 0.9),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    for (final dest in shown)
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            InfNavIcon(
                              dest: dest,
                              active: dest == defaultTab,
                              size: 20,
                              color: dest == defaultTab ? scheme.primary : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              dest.label,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: dest == defaultTab ? FontWeight.w700 : FontWeight.w500,
                                color: dest == defaultTab ? scheme.primary : scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SettingsSectionTitle('已显示（按住右侧拖动排序）'),
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: shown.length,
              onReorderStart: (_) => Haptic.longPress.play(),
              onReorderItem: (from, to) {
                final next = [...shown];
                next.insert(to, next.removeAt(from));
                prefs.setNavTabs(next);
              },
              itemBuilder: (context, index) {
                final dest = shown[index];
                final isDefault = dest == defaultTab;
                final cannotRemove = dest.isTab && tabCount <= 1;
                return ListTile(
                  key: ValueKey(dest),
                  contentPadding: const EdgeInsets.only(left: 8, right: 12),
                  leading: IconButton(
                    tooltip: '隐藏',
                    onPressed: cannotRemove
                        ? null
                        : () {
                            Haptic.selection.play();
                            final next = [...shown]..remove(dest);
                            prefs.setNavTabs(next);
                            if (dest == InfNavDest.profile &&
                                !next.contains(InfNavDest.settings) &&
                                !prefs.homeTopActions.contains(InfNavDest.settings) &&
                                !prefs.homeTopActions.contains(InfNavDest.profile)) {
                              showMessage(context, '已隐藏「我」，已在首页顶栏自动保留设置入口');
                            }
                          },
                    icon: Icon(
                      Icons.remove_circle_outline_rounded,
                      color: cannotRemove ? null : scheme.error,
                    ),
                  ),
                  title: Row(
                    children: [
                      InfNavIcon(dest: dest, active: isDefault, size: 19),
                      const SizedBox(width: 8),
                      Text(dest.label, style: const TextStyle(fontWeight: FontWeight.w500)),
                      if (isDefault) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '默认',
                            style: TextStyle(fontSize: 10.5, color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ] else if (!dest.isTab) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '快捷',
                            style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ],
                  ),
                  subtitle: Text(dest.description, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (dest.isTab && !isDefault)
                        TextButton(
                          onPressed: () {
                            Haptic.selection.play();
                            prefs.setDefaultNavTab(dest);
                          },
                          child: const Text('设为默认'),
                        ),
                      ReorderableDragStartListener(
                        index: index,
                        child: const Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(Icons.drag_handle_rounded),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            if (hidden.isNotEmpty) ...[
              const SettingsSectionTitle('可添加'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final dest in hidden)
                      ActionChip(
                        avatar: InfNavIcon(dest: dest, active: false, size: 16),
                        label: Text(dest.label),
                        onPressed: () {
                          Haptic.selection.play();
                          prefs.setNavTabs([...shown, dest]);
                        },
                      ),
                  ],
                ),
              ),
            ],
            const Divider(),
            const SettingsSectionTitle('平板 / 横屏侧边栏'),
            SettingsChoiceRow<RailAlign>(
              title: '竖直位置',
              options: [for (final align in RailAlign.values) (align, align.label)],
              selected: prefs.railAlign,
              onSelect: prefs.setRailAlign,
            ),
            SettingsHint(prefs.railAlign.description),
            if (prefs.railAlign == RailAlign.custom) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SettingsTunerSlider(
                  title: '纵向偏移',
                  low: '靠上',
                  high: '靠下',
                  value: prefs.railPositionY,
                  onChanged: (v) => prefs.setRailPositionY(v, markCustom: true),
                  onChangeEnd: (v) => prefs.setRailPositionY(v, markCustom: true),
                ),
              ),
            ],
            SwitchListTile(
              value: prefs.railDragEnabled,
              onChanged: (enabled) {
                (enabled ? Haptic.toggleOn : Haptic.toggleOff).play();
                prefs.setRailDragEnabled(enabled);
              },
              title: const Text('允许上下拖动调整位置'),
              subtitle: const Text('在侧边栏面板下方小横条或空白轨道上上下滑动，实时停放到顺手的高度；不影响液态玻璃拖动切页'),
            ),
            SwitchListTile(
              value: prefs.railComposePinnedBottom,
              onChanged: (pinned) {
                (pinned ? Haptic.toggleOn : Haptic.toggleOff).play();
                prefs.setRailComposePinnedBottom(pinned);
              },
              title: const Text('悬浮按钮固定在底部'),
              subtitle: const Text('关闭后，发微博等悬浮按钮会跟着侧边栏一起上下移动'),
            ),
          ],
        );
      },
    );
  }
}

/// Customizes home top bar sub-tabs (order, visibility, default) and right-side action buttons.
class HomeCustomizePage extends StatelessWidget {
  const HomeCustomizePage({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Prefs.instance.homeLayoutNotifier,
      builder: (context, _) {
        final prefs = Prefs.instance;
        final shownTabs = prefs.homeTabs;
        final hiddenTabs = HomeTab.values.where((t) => !shownTabs.contains(t)).toList();
        final defaultTab = prefs.defaultHomeTab;
        final shownActions = prefs.homeTopActions;
        final hiddenActions = InfNavDest.values.where((a) => !shownActions.contains(a)).toList();
        final scheme = Theme.of(context).colorScheme;

        return SettingsScaffold(
          title: '首页顶栏与子页',
          actions: [
            TextButton(
              onPressed: () {
                Haptic.selection.play();
                prefs.resetHomeCustomization();
              },
              child: const Text('恢复默认'),
            ),
          ],
          children: [
            const SettingsSectionTitle('首页子页（按住右侧拖动排序）'),
            const SettingsHint('至少保留 1 个子页；点击「设为默认」决定每次启动首页时先打开哪一栏'),
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: shownTabs.length,
              onReorderStart: (_) => Haptic.longPress.play(),
              onReorderItem: (from, to) {
                final next = [...shownTabs];
                next.insert(to, next.removeAt(from));
                prefs.setHomeTabs(next);
              },
              itemBuilder: (context, index) {
                final tab = shownTabs[index];
                final isDefault = tab == defaultTab;
                return ListTile(
                  key: ValueKey(tab),
                  contentPadding: const EdgeInsets.only(left: 8, right: 12),
                  leading: IconButton(
                    tooltip: '隐藏',
                    onPressed: shownTabs.length <= 1
                        ? null
                        : () {
                            Haptic.selection.play();
                            prefs.setHomeTabs([...shownTabs]..remove(tab));
                          },
                    icon: Icon(
                      Icons.remove_circle_outline_rounded,
                      color: shownTabs.length <= 1 ? null : scheme.error,
                    ),
                  ),
                  title: Row(
                    children: [
                      Text(tab.label, style: const TextStyle(fontWeight: FontWeight.w500)),
                      if (isDefault) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '默认',
                            style: TextStyle(fontSize: 10.5, color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ],
                  ),
                  subtitle: Text(tab.description, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!isDefault)
                        TextButton(
                          onPressed: () {
                            Haptic.selection.play();
                            prefs.setDefaultHomeTab(tab);
                          },
                          child: const Text('设为默认'),
                        ),
                      ReorderableDragStartListener(
                        index: index,
                        child: const Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(Icons.drag_handle_rounded),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            if (hiddenTabs.isNotEmpty) ...[
              const SettingsSectionTitle('可添加子页'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final tab in hiddenTabs)
                      ActionChip(
                        avatar: const Icon(Icons.add_rounded, size: 16),
                        label: Text(tab.label),
                        onPressed: () {
                          Haptic.selection.play();
                          prefs.setHomeTabs([...shownTabs, tab]);
                        },
                      ),
                  ],
                ),
              ),
            ],
            const Divider(),
            const SettingsSectionTitle('顶栏右侧按钮'),
            const SettingsHint('与底部导航栏共享同一套选项；手机屏宽建议保留 1～2 个按钮。页面类入口（如通知、私信、消息、超话、我等）在底栏时会直接切换，不在底栏时以独立页打开'),
            if (shownActions.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text('当前未显示任何右侧按钮'),
              )
            else
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: shownActions.length,
                onReorderStart: (_) => Haptic.longPress.play(),
                onReorderItem: (from, to) {
                  final next = [...shownActions];
                  next.insert(to, next.removeAt(from));
                  prefs.setHomeTopActions(next);
                },
                itemBuilder: (context, index) {
                  final action = shownActions[index];
                  return ListTile(
                    key: ValueKey(action),
                    contentPadding: const EdgeInsets.only(left: 8, right: 12),
                    leading: IconButton(
                      tooltip: '移除',
                      onPressed: () {
                        Haptic.selection.play();
                        prefs.setHomeTopActions([...shownActions]..remove(action));
                      },
                      icon: Icon(Icons.remove_circle_outline_rounded, color: scheme.error),
                    ),
                    title: Row(
                      children: [
                        InfNavIcon(dest: action, active: false, size: 19),
                        const SizedBox(width: 8),
                        Text(action.label),
                      ],
                    ),
                    subtitle: Text(action.description),
                    trailing: ReorderableDragStartListener(
                      index: index,
                      child: const Padding(
                        padding: EdgeInsets.all(8),
                        child: Icon(Icons.drag_handle_rounded),
                      ),
                    ),
                  );
                },
              ),
            if (hiddenActions.isNotEmpty) ...[
              const SettingsSectionTitle('可添加按钮'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final action in hiddenActions)
                      ActionChip(
                        avatar: InfNavIcon(dest: action, active: false, size: 16),
                        label: Text(action.label),
                        onPressed: () {
                          Haptic.selection.play();
                          prefs.setHomeTopActions([...shownActions, action]);
                        },
                      ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Customizes floating action button visibility scope and bound action.
class FabCustomizePage extends StatelessWidget {
  const FabCustomizePage({super.key});

  Widget _iconFor(FabAction action) => switch (action) {
        FabAction.compose => const InfComposeIcon(size: 24),
        FabAction.search => const Icon(Icons.search_rounded, size: 24),
        FabAction.scrollToTop => const Icon(Icons.vertical_align_top_rounded, size: 24),
        FabAction.switchSource => const Icon(Icons.tune_rounded, size: 22),
      };

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Prefs.instance.homeLayoutNotifier,
      builder: (context, _) {
        final prefs = Prefs.instance;
        final scheme = Theme.of(context).colorScheme;
        return SettingsScaffold(
          title: '首页悬浮按钮（FAB）',
          actions: [
            TextButton(
              onPressed: () {
                Haptic.selection.play();
                prefs.resetFabCustomization();
              },
              child: const Text('恢复默认'),
            ),
          ],
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Container(
                height: 92,
                decoration: BoxDecoration(
                  color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerLow, 0.9),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
                ),
                alignment: Alignment.center,
                child: prefs.fabScope == FabScope.hidden
                    ? Text(
                        '悬浮按钮已隐藏',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InfChrome.of(context).floatingButton(
                            context,
                            tooltip: prefs.fabAction.label,
                            icon: _iconFor(prefs.fabAction),
                            onPressed: (_) {},
                          ),
                          const SizedBox(width: 16),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(prefs.fabAction.label, style: Theme.of(context).textTheme.titleMedium),
                              const SizedBox(height: 2),
                              Text(
                                '${prefs.fabScope.label} · ${prefs.fabAction.description}',
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ],
                      ),
              ),
            ),
            const SettingsSectionTitle('显示范围'),
            SettingsChoiceRow<FabScope>(
              title: '显示时机',
              options: [for (final scope in FabScope.values) (scope, scope.label)],
              selected: prefs.fabScope,
              onSelect: prefs.setFabScope,
            ),
            SettingsHint(prefs.fabScope.description),
            if (prefs.fabScope != FabScope.hidden) ...[
              const Divider(),
              const SettingsSectionTitle('点击功能'),
              for (final action in FabAction.values)
                ListTile(
                  leading: SizedBox(width: 28, height: 28, child: Center(child: _iconFor(action))),
                  title: Text(action.label),
                  subtitle: Text(action.description),
                  trailing: action == prefs.fabAction
                      ? Icon(Icons.check_rounded, color: scheme.primary)
                      : null,
                  onTap: () {
                    Haptic.selection.play();
                    prefs.setFabAction(action);
                  },
                ),
            ],
          ],
        );
      },
    );
  }
}

/// Manages local ordering, pinning-to-top, and hiding for both 关注分组 and 推荐频道.
class FeedFiltersCustomizePage extends StatefulWidget {
  const FeedFiltersCustomizePage({super.key});

  @override
  State<FeedFiltersCustomizePage> createState() => _FeedFiltersCustomizePageState();
}

class _FeedFiltersCustomizePageState extends State<FeedFiltersCustomizePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  Future<List<FeedSource>>? _sourcesFuture;
  Future<List<RecommendChannel>>? _channelsFuture;

  @override
  void initState() {
    super.initState();
    _loadSources();
    _loadChannels();
  }

  void _loadSources() {
    if (Session.instance.state != SessionState.loggedIn) {
      _sourcesFuture = null;
      return;
    }
    _sourcesFuture = WeiboApi.instance.feedSources();
  }

  void _loadChannels() {
    _channelsFuture = WeiboApi.instance.recommendChannels();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        title: const Text('推荐频道与关注分组'),
        actions: [
          TextButton(
            onPressed: () {
              Haptic.selection.play();
              if (_tabs.index == 0) {
                Prefs.instance.resetFeedSourcePrefs();
              } else {
                Prefs.instance.resetRecommendChannelPrefs();
              }
              showMessage(context, _tabs.index == 0 ? '已恢复关注分组默认顺序' : '已恢复推荐频道默认顺序');
            },
            child: const Text('恢复默认'),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '关注分组'),
            Tab(text: '推荐频道'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _buildSourcesTab(context),
          _buildChannelsTab(context),
        ],
      ),
    );
  }

  Widget _buildSourcesTab(BuildContext context) {
    if (Session.instance.state != SessionState.loggedIn) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('登录后可读取并排序你的关注分组'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => openLogin(context),
                child: const Text('去登录'),
              ),
            ],
          ),
        ),
      );
    }
    return FutureBuilder<List<FeedSource>>(
      future: _sourcesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: ErrorView(
              error: snapshot.error,
              onRetry: () => setState(_loadSources),
            ),
          );
        }
        final raw = snapshot.data ?? const [];
        return AnimatedBuilder(
          animation: Prefs.instance.feedSourcesPrefsNotifier,
          builder: (context, _) => _OrderHideEditor<FeedSource>(
            items: raw,
            keyOf: (s) => s.key,
            labelOf: (s) => s.name,
            order: Prefs.instance.feedSourceOrder,
            hidden: Prefs.instance.hiddenFeedSources,
            onSaveOrder: Prefs.instance.setFeedSourceOrder,
            onSaveHidden: Prefs.instance.setHiddenFeedSources,
            hint: '按住右侧拖动调整顺序；点置顶按钮移到最前，点移除隐藏（至少保留 1 项）',
          ),
        );
      },
    );
  }

  Widget _buildChannelsTab(BuildContext context) {
    return FutureBuilder<List<RecommendChannel>>(
      future: _channelsFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: ErrorView(
              error: snapshot.error,
              onRetry: () => setState(_loadChannels),
            ),
          );
        }
        final raw = snapshot.data ?? const [];
        return AnimatedBuilder(
          animation: Prefs.instance.recommendChannelsPrefsNotifier,
          builder: (context, _) => _OrderHideEditor<RecommendChannel>(
            items: raw,
            keyOf: (c) => c.key,
            labelOf: (c) => c.title,
            order: Prefs.instance.recommendChannelOrder,
            hidden: Prefs.instance.hiddenRecommendChannels,
            onSaveOrder: Prefs.instance.setRecommendChannelOrder,
            onSaveHidden: Prefs.instance.setHiddenRecommendChannels,
            hint: '按住右侧拖动调整顺序；仅保存在本机，不影响微博账号本身',
          ),
        );
      },
    );
  }
}

class _OrderHideEditor<T> extends StatelessWidget {
  const _OrderHideEditor({
    required this.items,
    required this.keyOf,
    required this.labelOf,
    required this.order,
    required this.hidden,
    required this.onSaveOrder,
    required this.onSaveHidden,
    required this.hint,
  });

  final List<T> items;
  final String Function(T) keyOf;
  final String Function(T) labelOf;
  final List<String> order;
  final Set<String> hidden;
  final Future<void> Function(List<String>) onSaveOrder;
  final Future<void> Function(Set<String>) onSaveHidden;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final orderedAll = applyOrderAndHidden(
      items,
      keyOf: keyOf,
      order: order,
      hidden: const {},
    );
    final visible = [for (final item in orderedAll) if (!hidden.contains(keyOf(item))) item];
    final hiddenItems = [for (final item in orderedAll) if (hidden.contains(keyOf(item))) item];
    final visibleKeys = [for (final item in visible) keyOf(item)];

    if (items.isEmpty) {
      return const Center(child: Text('暂无可管理项'));
    }

    return ListView(
      padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            hint,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        const SettingsSectionTitle('已显示'),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: visible.length,
          onReorderStart: (_) => Haptic.longPress.play(),
          onReorderItem: (from, to) {
            final next = [...visibleKeys];
            next.insert(to, next.removeAt(from));
            onSaveOrder(next);
          },
          itemBuilder: (context, index) {
            final item = visible[index];
            final key = keyOf(item);
            return ListTile(
              key: ValueKey(key),
              contentPadding: const EdgeInsets.only(left: 8, right: 12),
              leading: IconButton(
                tooltip: '隐藏',
                onPressed: visible.length <= 1
                    ? null
                    : () {
                        Haptic.selection.play();
                        onSaveHidden({...hidden, key});
                      },
                icon: Icon(
                  Icons.remove_circle_outline_rounded,
                  color: visible.length <= 1 ? null : scheme.error,
                ),
              ),
              title: Text(labelOf(item)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (index > 0)
                    IconButton(
                      tooltip: '置顶',
                      icon: const Icon(Icons.vertical_align_top_rounded, size: 19),
                      onPressed: () {
                        Haptic.selection.play();
                        final next = [key, ...visibleKeys.where((k) => k != key)];
                        onSaveOrder(next);
                      },
                    ),
                  ReorderableDragStartListener(
                    index: index,
                    child: const Padding(
                      padding: EdgeInsets.all(8),
                      child: Icon(Icons.drag_handle_rounded),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        if (hiddenItems.isNotEmpty) ...[
          const SettingsSectionTitle('已隐藏（点击恢复显示）'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final item in hiddenItems)
                  ActionChip(
                    avatar: const Icon(Icons.add_rounded, size: 16),
                    label: Text(labelOf(item)),
                    onPressed: () {
                      Haptic.selection.play();
                      final key = keyOf(item);
                      onSaveHidden({...hidden}..remove(key));
                    },
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
