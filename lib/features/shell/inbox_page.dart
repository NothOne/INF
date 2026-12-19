import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassSegment, GlassSegmentedControl;

import '../../core/haptics.dart';
import '../../core/layout.dart';
import '../../core/liquid_glass.dart' show glassQualityOf;
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/shell_tabs.dart';
import '../../core/unread_monitor.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/shell_top_bar.dart';
import '../message/message_page.dart';
import '../notify/notify_page.dart';

/// Combined 通知 + 私信 page for the optional merged `InfNavDest.inbox` tab.
class InboxPage extends StatefulWidget {
  const InboxPage({super.key, this.standalone = false});

  /// True when pushed as a standalone route (e.g. from a home top-bar shortcut).
  final bool standalone;

  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> with TickerProviderStateMixin {
  late final TabController _notifyTabs = TabController(length: NotificationKind.values.length, vsync: this);
  late final TabController _messageTabs = TabController(length: 2, vsync: this);
  int _section = 0; // 0: 通知, 1: 私信

  @override
  void dispose() {
    _notifyTabs.dispose();
    _messageTabs.dispose();
    super.dispose();
  }

  void _selectSection(int index) {
    if (index == _section) {
      if (!widget.standalone) showShellBars();
      return;
    }
    Haptic.selection.play();
    if (!widget.standalone) showShellBars();
    setState(() => _section = index);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: UnreadMonitor.instance,
      builder: (context, _) {
        final counts = UnreadMonitor.instance.counts;
        final notifyUnread = counts.notifications;
        final messageUnread = counts.messages;
        final appBar = AppBar(
          centerTitle: true,
          flexibleSpace: widget.standalone ? lookBarBackground(context) : null,
          title: _InboxSectionSwitch(
            section: _section,
            notifyUnread: notifyUnread,
            messageUnread: messageUnread,
            onSelect: _selectSection,
          ),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(InfChrome.barTabsHeight),
            child: Material(
              color: Colors.transparent,
              child: ContentColumn(
                child: _section == 0
                    ? KeyedSubtree(
                        key: const ValueKey('inbox-notify-tabs'),
                        child: InfChrome.of(context).barTabs(
                          context,
                          controller: _notifyTabs,
                          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                          labels: [
                            for (final kind in NotificationKind.values)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(kind.label, style: const TextStyle(fontSize: 13.5)),
                                  if (counts.of(kind) > 0) ...[
                                    const SizedBox(width: 4),
                                    CountBadge(count: counts.of(kind)),
                                  ],
                                ],
                              ),
                          ],
                        ),
                      )
                    : KeyedSubtree(
                        key: const ValueKey('inbox-message-tabs'),
                        child: InfChrome.of(context).barTabs(
                          context,
                          controller: _messageTabs,
                          labels: const [
                            Text('关注的人', style: TextStyle(fontSize: 13.5)),
                            Text('未关注人', style: TextStyle(fontSize: 13.5)),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        );
        return Scaffold(
          backgroundColor: widget.standalone ? Theme.of(context).colorScheme.surface : Colors.transparent,
          extendBodyBehindAppBar: true,
          appBar: widget.standalone ? appBar : ShellTopBar(child: appBar),
          body: IndexedStack(
            index: _section,
            children: [
              NotifyTabBody(
                controller: _notifyTabs,
                shellTab: InfNavDest.inbox,
                active: _section == 0,
                standalone: widget.standalone,
              ),
              MessageTabBody(
                controller: _messageTabs,
                shellTab: InfNavDest.inbox,
                active: _section == 1,
                standalone: widget.standalone,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _InboxSectionSwitch extends StatelessWidget {
  const _InboxSectionSwitch({
    required this.section,
    required this.notifyUnread,
    required this.messageUnread,
    required this.onSelect,
  });

  final int section;
  final int notifyUnread;
  final int messageUnread;
  final ValueChanged<int> onSelect;

  static String _label(String name, int unread) => unread > 0 ? '$name ${unread > 99 ? '99+' : unread}' : name;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final labelStyle = Theme.of(context).textTheme.titleSmall ?? const TextStyle(fontSize: 14);
    final notifyLabel = _label('通知', notifyUnread);
    final messageLabel = _label('私信', messageUnread);
    if (InfLook.of(context).liquid) {
      return SizedBox(
        width: 196,
        child: GlassSegmentedControl(
          quality: glassQualityOf(InfLook.of(context)),
          height: 36,
          segments: [
            GlassSegment(label: notifyLabel),
            GlassSegment(label: messageLabel),
          ],
          selectedIndex: section,
          onSegmentSelected: onSelect,
          selectedTextStyle: labelStyle.copyWith(color: scheme.primary, fontWeight: FontWeight.w700),
          unselectedTextStyle: labelStyle.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w500),
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _tab(context, 0, '通知', notifyUnread),
        const SizedBox(width: 20),
        _tab(context, 1, '私信', messageUnread),
      ],
    );
  }

  Widget _tab(BuildContext context, int index, String label, int unread) {
    final scheme = Theme.of(context).colorScheme;
    final selected = section == index;
    final color = selected ? scheme.onSurface : scheme.onSurfaceVariant.withValues(alpha: 0.78);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onSelect(index),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 52, minHeight: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedDefaultTextStyle(
                  duration: InfMotion.feedback,
                  style: (Theme.of(context).textTheme.titleLarge ?? const TextStyle()).copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    color: color,
                  ),
                  child: Text(label),
                ),
                if (unread > 0) ...[
                  const SizedBox(width: 4),
                  CountBadge(count: unread),
                ],
              ],
            ),
            const SizedBox(height: 3),
            AnimatedOpacity(
              opacity: selected ? 1 : 0,
              duration: InfMotion.feedback,
              child: Container(
                height: 3,
                width: 18,
                decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(2)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
