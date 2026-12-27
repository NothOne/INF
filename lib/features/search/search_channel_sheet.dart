import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/prefs.dart';

/// Applies the reader's custom order and hidden set to a search's available channels.
List<SearchChannel> resolveSearchChannels(
  List<SearchChannel> all, {
  required List<String> order,
  required Set<String> hidden,
}) {
  return applyOrderAndHidden(
    all,
    keyOf: (channel) => '${channel.type}',
    order: order,
    hidden: hidden,
  );
}

/// Which channel index should open first for a fresh search under [channels].
int initialSearchChannelIndex(List<SearchChannel> channels, int? defaultType) {
  if (channels.isEmpty || defaultType == null) return 0;
  final index = channels.indexWhere((channel) => channel.type == defaultType);
  return index < 0 ? 0 : index;
}

/// Opens the customization sheet for search result sub-tabs (order, hide/restore, pin, default).
Future<void> showSearchChannelEditor(
  BuildContext context, {
  required List<SearchChannel> allChannels,
  SearchChannel? current,
  ValueChanged<SearchChannel>? onSelect,
}) {
  return showActionSheet<void>(
    context: context,
    isScrollControlled: true,
    // Solid in every style: dragging rows over a frosted sheet re-renders the backdrop every frame.
    frosted: false,
    builder: (sheetContext) => _SearchChannelEditor(
      allChannels: allChannels,
      current: current,
      onSelect: onSelect == null
          ? null
          : (channel) {
              Navigator.pop(sheetContext);
              onSelect(channel);
            },
    ),
  );
}

class _SearchChannelEditor extends StatelessWidget {
  const _SearchChannelEditor({
    required this.allChannels,
    this.current,
    this.onSelect,
  });

  final List<SearchChannel> allChannels;
  final SearchChannel? current;
  final ValueChanged<SearchChannel>? onSelect;

  void _saveOrder(List<String> nextVisible, List<String> previousOrder) {
    final visibleSet = nextVisible.toSet();
    final nextOrder = [
      ...nextVisible,
      for (final key in previousOrder)
        if (!visibleSet.contains(key)) key,
    ];
    Prefs.instance.setSearchChannelOrder(nextOrder);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return AnimatedBuilder(
      animation: Prefs.instance.searchChannelsPrefsNotifier,
      builder: (context, _) {
        final prefs = Prefs.instance;
        final order = prefs.searchChannelOrder;
        final hidden = prefs.hiddenSearchChannels;
        final defaultType = prefs.defaultSearchChannel;
        final customized = order.isNotEmpty || hidden.isNotEmpty || defaultType != null;

        final orderedAll = applyOrderAndHidden(
          allChannels,
          keyOf: (channel) => '${channel.type}',
          order: order,
          hidden: const {},
        );
        final visible = [
          for (final channel in orderedAll)
            if (!hidden.contains('${channel.type}')) channel,
        ];
        final effectiveVisible = visible.isEmpty ? orderedAll : visible;
        final visibleKeys = [for (final channel in effectiveVisible) '${channel.type}'];
        final visibleKeySet = visibleKeys.toSet();
        final hiddenChannels = [
          for (final channel in orderedAll)
            if (!visibleKeySet.contains('${channel.type}')) channel,
        ];
        final effectiveDefaultIndex = initialSearchChannelIndex(effectiveVisible, defaultType);

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.78),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 12, 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '搜索子栏',
                            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (customized)
                          TextButton(
                            onPressed: () {
                              Haptic.selection.play();
                              prefs.resetSearchChannelPrefs();
                            },
                            child: const Text('恢复默认'),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                    child: Text(
                      '按住右侧拖动排序，点星标设为新搜索默认打开的子栏，点置顶移到最前，点移除隐藏（至少保留 1 项）',
                      style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                  ReorderableListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    itemCount: effectiveVisible.length,
                    onReorderStart: (_) => Haptic.longPress.play(),
                    onReorderItem: (from, to) {
                      final next = [...visibleKeys];
                      next.insert(to, next.removeAt(from));
                      _saveOrder(next, order);
                    },
                    itemBuilder: (context, index) {
                      final channel = effectiveVisible[index];
                      final key = '${channel.type}';
                      final isSelected = current?.type == channel.type;
                      final isExplicitDefault = defaultType == channel.type;
                      final isEffectiveDefault = index == effectiveDefaultIndex;
                      final canHide = effectiveVisible.length > 1;
                      return ListTile(
                        key: ValueKey(channel.type),
                        contentPadding: const EdgeInsets.only(left: 8, right: 8),
                        leading: IconButton(
                          tooltip: '隐藏',
                          onPressed: !canHide
                              ? null
                              : () {
                                  Haptic.selection.play();
                                  final nextHidden = {...hidden, key};
                                  prefs.setHiddenSearchChannels(nextHidden);
                                  if (isExplicitDefault) prefs.setDefaultSearchChannel(null);
                                },
                          icon: Icon(
                            Icons.remove_circle_outline_rounded,
                            color: canHide ? scheme.error : null,
                          ),
                        ),
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                channel.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500),
                              ),
                            ),
                            if (isEffectiveDefault) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: scheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '默认',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: scheme.onPrimaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        selected: isSelected,
                        onTap: onSelect == null ? null : () => onSelect!(channel),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: isExplicitDefault ? '取消默认' : '设为默认',
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                Haptic.selection.play();
                                prefs.setDefaultSearchChannel(isExplicitDefault ? null : channel.type);
                              },
                              icon: Icon(
                                isExplicitDefault ? Icons.star_rounded : Icons.star_outline_rounded,
                                size: 20,
                                color: isExplicitDefault ? scheme.primary : scheme.onSurfaceVariant,
                              ),
                            ),
                            if (index > 0)
                              IconButton(
                                tooltip: '置顶',
                                visualDensity: VisualDensity.compact,
                                onPressed: () {
                                  Haptic.selection.play();
                                  final next = [key, ...visibleKeys.where((k) => k != key)];
                                  _saveOrder(next, order);
                                },
                                icon: const Icon(Icons.vertical_align_top_rounded, size: 19),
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
                  if (hiddenChannels.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                      child: Text(
                        '已隐藏（点击恢复显示）',
                        style: text.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final channel in hiddenChannels)
                            ActionChip(
                              avatar: const Icon(Icons.add_rounded, size: 16),
                              label: Text(channel.name),
                              onPressed: () {
                                Haptic.selection.play();
                                prefs.setHiddenSearchChannels({...hidden}..remove('${channel.type}'));
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
