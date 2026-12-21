import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/navigation.dart';
import '../../core/parse.dart';
import '../../core/prefs.dart';
import '../../core/status_store.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/shell_top_bar.dart';

class ViewedPage extends StatelessWidget {
  const ViewedPage({super.key, this.standalone = false});

  /// True when pushed as a standalone route; false when hosted as a root shell tab.
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: Prefs.instance.viewedNotifier,
      builder: (context, _) {
        final entries = Prefs.instance.viewed;
        final appBar = AppBar(
          flexibleSpace: standalone ? lookBarBackground(context) : null,
          title: const Text('浏览记录'),
          actions: [
            if (entries.isNotEmpty)
              TextButton(
                onPressed: () => StatusStore.instance.clearViewed(),
                child: const Text('清空'),
              ),
            const SizedBox(width: 4),
          ],
        );
        return Scaffold(
          backgroundColor: standalone ? scheme.surface : Colors.transparent,
          extendBodyBehindAppBar: standalone ? InfChrome.of(context).extendsBehindBars : true,
          appBar: standalone ? appBar : ShellTopBar(child: appBar),
          body: entries.isEmpty
              ? const EmptyHint(text: '还没有浏览记录', icon: Icons.history_rounded)
              : Builder(
                  builder: (context) => ListView.separated(
                    padding: EdgeInsets.only(
                      top: MediaQuery.paddingOf(context).top,
                      bottom: ShellLayout.clearance(context, standalone ? 24 : 92) + MediaQuery.paddingOf(context).bottom,
                      left: contentGutter(context),
                      right: contentGutter(context),
                    ),
                    itemCount: entries.length,
                    separatorBuilder: (context, index) => const Divider(indent: 64),
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      return InkWell(
                        onTap: () => openStatus(context, statusId: entry.statusId),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Avatar(url: entry.avatarUrl, size: 36),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            entry.authorName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontSize: 14),
                                          ),
                                        ),
                                        Text(
                                          relativeTime(entry.viewedAt),
                                          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      entry.text,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14),
                                    ),
                                  ],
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
      },
    );
  }
}
