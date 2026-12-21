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
  late final AnimationController _sectionAnim = AnimationController(
    vsync: this,
    duration: InfMotion.scale(const Duration(milliseconds: 240)),
    value: 0,
  );
  late final CurvedAnimation _sectionCurve = CurvedAnimation(
    parent: _sectionAnim,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeOutCubic,
  );
  int _section = 0; // 0: 通知, 1: 私信

  @override
  void dispose() {
    _sectionCurve.dispose();
    _sectionAnim.dispose();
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
    _sectionAnim.animateTo(
      index.toDouble(),
      duration: InfMotion.scale(const Duration(milliseconds: 240)),
      curve: Curves.easeOutCubic,
    );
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
            position: _sectionCurve,
            notifyUnread: notifyUnread,
            messageUnread: messageUnread,
            onSelect: _selectSection,
          ),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(InfChrome.barTabsHeight),
            child: Material(
              color: Colors.transparent,
              child: ContentColumn(
                child: InfChrome.of(context).barTabsFrame(
                  context,
                  child: ClipRect(
                    child: AnimatedSwitcher(
                      duration: InfMotion.feedback,
                      switchInCurve: InfMotion.emphasized,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) {
                        final targetKey = ValueKey(_section == 0 ? 'inbox-notify-tabs' : 'inbox-message-tabs');
                        final isIncoming = child.key == targetKey;
                        final dir = _section == 1 ? 1.0 : -1.0;
                        final slide = Tween<Offset>(
                          begin: Offset((isIncoming ? 0.08 : -0.08) * dir, 0),
                          end: Offset.zero,
                        ).animate(animation);
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(position: slide, child: child),
                        );
                      },
                      child: _section == 0
                          ? KeyedSubtree(
                              key: const ValueKey('inbox-notify-tabs'),
                              child: InfChrome.of(context).barTabs(
                                context,
                                framed: false,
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
                                framed: false,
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
              ),
            ),
          ),
        );
        return Scaffold(
          backgroundColor: widget.standalone ? Theme.of(context).colorScheme.surface : Colors.transparent,
          extendBodyBehindAppBar: true,
          appBar: widget.standalone ? appBar : ShellTopBar(child: appBar),
          body: Stack(
            children: [
              _InboxSectionLayer(
                position: _sectionCurve,
                index: 0,
                active: _section == 0,
                child: NotifyTabBody(
                  controller: _notifyTabs,
                  shellTab: InfNavDest.inbox,
                  active: _section == 0,
                  standalone: widget.standalone,
                ),
              ),
              _InboxSectionLayer(
                position: _sectionCurve,
                index: 1,
                active: _section == 1,
                child: MessageTabBody(
                  controller: _messageTabs,
                  shellTab: InfNavDest.inbox,
                  active: _section == 1,
                  standalone: widget.standalone,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _InboxSectionLayer extends StatelessWidget {
  const _InboxSectionLayer({
    required this.position,
    required this.index,
    required this.active,
    required this.child,
  });

  final Animation<double> position;
  final int index;
  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: position,
        builder: (context, child) {
          final t = position.value;
          final visibility = index == 0 ? 1 - t : t;
          final dx = index == 0 ? -0.035 * t : 0.035 * (1 - t);
          return Offstage(
            offstage: !active && visibility <= 0.001,
            child: IgnorePointer(
              ignoring: !active,
              child: TickerMode(
                enabled: active,
                child: Opacity(
                  opacity: visibility.clamp(0.0, 1.0),
                  child: FractionalTranslation(
                    translation: Offset(dx, 0),
                    child: child,
                  ),
                ),
              ),
            ),
          );
        },
        child: child,
      ),
    );
  }
}

class _InboxSectionSwitch extends StatelessWidget {
  const _InboxSectionSwitch({
    required this.section,
    required this.position,
    required this.notifyUnread,
    required this.messageUnread,
    required this.onSelect,
  });

  final int section;
  final Animation<double> position;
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
      final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final extraChars = (notifyLabel.length > messageLabel.length ? notifyLabel.length : messageLabel.length) - 2;
      final width = (196.0 + (extraChars > 0 ? extraChars * 11.0 : 0.0)) * textScale.clamp(1.0, 1.25);
      final maxWidth = (MediaQuery.sizeOf(context).width - 48).clamp(196.0, 280.0);
      return SizedBox(
        width: width.clamp(196.0, maxWidth),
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
    return AnimatedBuilder(
      animation: position,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _tab(context, 0, '通知', notifyUnread, position.value),
          const SizedBox(width: 20),
          _tab(context, 1, '私信', messageUnread, position.value),
        ],
      ),
    );
  }

  Widget _tab(BuildContext context, int index, String label, int unread, double pos) {
    final scheme = Theme.of(context).colorScheme;
    final t = (1 - (pos - index).abs()).clamp(0.0, 1.0);
    final color = Color.lerp(scheme.onSurfaceVariant.withValues(alpha: 0.78), scheme.onSurface, t)!;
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
                Text(
                  label,
                  style: (Theme.of(context).textTheme.titleLarge ?? const TextStyle()).copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    color: color,
                  ),
                ),
                if (unread > 0) ...[
                  const SizedBox(width: 4),
                  CountBadge(count: unread),
                ],
              ],
            ),
            const SizedBox(height: 3),
            Opacity(
              opacity: t,
              child: Container(
                height: 3,
                width: 6 + 12 * t,
                decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(2)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
