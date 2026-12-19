import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/haptics.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/navigation.dart';
import '../../core/prefs.dart';
import '../../core/widgets/common.dart';

Future<List<RecommendChannel>>? _channels;

/// The list changes rarely, so one fetch serves the app's run; a failed one is tried again.
Future<List<RecommendChannel>> loadRecommendChannels({bool retry = false}) {
  if (retry) _channels = null;
  return _channels ??= WeiboApi.instance.recommendChannels()
    ..catchError((Object _) {
      _channels = null;
      return const <RecommendChannel>[];
    });
}

/// weibo.com's 推荐 channels to pick the 推荐 page's stream from.
Future<void> showRecommendChannels(
  BuildContext context, {
  required RecommendChannel current,
  required ValueChanged<RecommendChannel> onSelect,
}) {
  return showActionSheet<void>(
    context: context,
    isScrollControlled: true,
    frosted: false,
    builder: (sheetContext) => _ChannelSheet(
      current: current,
      onSelect: (channel) {
        Navigator.pop(sheetContext);
        onSelect(channel);
      },
      onManage: () {
        Navigator.pop(sheetContext);
        openCustomizeFeedFilters(context);
      },
    ),
  );
}

class _ChannelSheet extends StatefulWidget {
  const _ChannelSheet({required this.current, required this.onSelect, required this.onManage});

  final RecommendChannel current;
  final ValueChanged<RecommendChannel> onSelect;
  final VoidCallback onManage;

  @override
  State<_ChannelSheet> createState() => _ChannelSheetState();
}

class _ChannelSheetState extends State<_ChannelSheet> {
  late Future<List<RecommendChannel>> _future = loadRecommendChannels();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: FutureBuilder<List<RecommendChannel>>(
          future: _future,
          builder: (context, snapshot) {
            final rawChannels = snapshot.data;
            return AnimatedBuilder(
              animation: Prefs.instance.recommendChannelsPrefsNotifier,
              builder: (context, _) {
                final Widget body;
                if (snapshot.connectionState != ConnectionState.done) {
                  body = const Padding(padding: EdgeInsets.all(36), child: Center(child: CircularProgressIndicator()));
                } else if (snapshot.hasError || rawChannels == null || rawChannels.isEmpty) {
                  body = Padding(
                    padding: const EdgeInsets.all(28),
                    child: Center(
                      child: ErrorRetry(
                        message: '频道加载失败',
                        onRetry: () => setState(() => _future = loadRecommendChannels(retry: true)),
                      ),
                    ),
                  );
                } else {
                  final customOrder = Prefs.instance.recommendChannelOrder;
                  final hidden = Prefs.instance.hiddenRecommendChannels;
                  final visible = applyOrderAndHidden(
                    rawChannels,
                    keyOf: (c) => c.key,
                    order: customOrder,
                    hidden: hidden,
                  );
                  Widget section(String title, Iterable<RecommendChannel> items) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                            child: Text(title, style: text.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                for (final channel in items)
                                  ChoiceChip(
                                    label: Text(channel.title),
                                    selected: channel.key == widget.current.key,
                                    showCheckmark: false,
                                    onSelected: (_) {
                                      Haptic.selection.play();
                                      widget.onSelect(channel);
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                  if (customOrder.isNotEmpty || hidden.isNotEmpty) {
                    body = Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        section('我的排序', visible),
                        const SizedBox(height: 16),
                      ],
                    );
                  } else {
                    final featured = visible.where((channel) => channel.featured);
                    final more = visible.where((channel) => !channel.featured);
                    body = Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (featured.isNotEmpty) section('常用频道', featured),
                        if (more.isNotEmpty) section('更多频道', more),
                        const SizedBox(height: 16),
                      ],
                    );
                  }
                }
                return SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 12, 0),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text('推荐频道', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                            ),
                            TextButton.icon(
                              onPressed: widget.onManage,
                              icon: const Icon(Icons.tune_rounded, size: 17),
                              label: const Text('管理'),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                              ),
                            ),
                          ],
                        ),
                      ),
                      body,
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
