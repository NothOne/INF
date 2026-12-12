import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../layout.dart';
import '../look.dart';

/// The current style's snackbar. Build it while the context is still mounted: a page that closes
/// itself needs the bar in hand before it pops.
SnackBar infSnackBar(BuildContext context, Widget content) => InfChrome.of(context).snackBar(context, content);

void showMessage(BuildContext context, String? message) {
  if (message == null || message.trim().isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(infSnackBar(context, Text(message)));
}

class ErrorRetry extends StatelessWidget {
  const ErrorRetry({super.key, this.message, required this.onRetry});

  final String? message;

  /// Null when trying again cannot help, which leaves the message without a button rather than a
  /// button that fails the same way.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('加载失败', style: Theme.of(context).textTheme.titleSmall),
        if (message != null && message!.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Text(
              message!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
        if (onRetry != null) ...[
          const SizedBox(height: 6),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ],
    );
  }
}

class EmptyHint extends StatelessWidget {
  const EmptyHint({super.key, required this.text, this.icon});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 38, color: scheme.onSurfaceVariant.withValues(alpha: 0.45)),
            const SizedBox(height: 10),
          ],
          Text(
            text,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count, this.large = false});

  final int count;
  final bool large;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    // No alignment: a Container with one expands to the tab's full height and
    // becomes a tall red capsule beside the label.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.error,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: large ? 6 : 5, vertical: 1),
        child: Text(
          count > 99 ? '99+' : '$count',
          style: TextStyle(
            color: scheme.onError,
            fontSize: large ? 11 : 10,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

class SkeletonPulse extends StatefulWidget {
  const SkeletonPulse({super.key, required this.child});

  final Widget child;

  @override
  State<SkeletonPulse> createState() => _SkeletonPulseState();
}

class _SkeletonPulseState extends State<SkeletonPulse> with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _opacity;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // On liquid glass, pulsing the whole skeleton at 120Hz marks Scaffold.body dirty every 8ms
    // behind floating GlassTabBar / AppBar controls, forcing 2-pass frost re-renders on every tick.
    final liquid = InfLook.of(context).liquid;
    if (liquid) {
      _controller?.dispose();
      _controller = null;
      _opacity = null;
    } else if (_controller == null) {
      final controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1250),
      )..repeat(reverse: true);
      _controller = controller;
      _opacity = Tween<double>(begin: 0.45, end: 0.9).animate(
        CurvedAnimation(parent: controller, curve: Curves.easeInOut),
      );
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final opacity = _opacity;
    if (opacity == null) return widget.child;
    return FadeTransition(opacity: opacity, child: widget.child);
  }
}

class SkeletonBox extends StatelessWidget {
  const SkeletonBox({super.key, this.width, this.height = 12, this.radius = 5});

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

class StatusListSkeleton extends StatelessWidget {
  const StatusListSkeleton({super.key, this.count = 3});

  final int count;

  @override
  Widget build(BuildContext context) {
    return SkeletonPulse(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(top: 4 + MediaQuery.paddingOf(context).top)
            .add(EdgeInsets.symmetric(horizontal: contentGutter(context))),
        itemCount: count,
        itemBuilder: (context, index) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: const [
                  SkeletonBox(width: 40, height: 40, radius: 20),
                  SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(width: 110, height: 13),
                      SizedBox(height: 8),
                      SkeletonBox(width: 78, height: 10),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const SkeletonBox(width: double.infinity, height: 13),
              const SizedBox(height: 9),
              const SkeletonBox(width: 280, height: 13),
              if (index.isEven) ...[
                const SizedBox(height: 14),
                const SkeletonBox(width: double.infinity, height: 150, radius: 10),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class LoadingFooter extends StatelessWidget {
  const LoadingFooter({super.key, this.text});

  final String? text;

  @override
  Widget build(BuildContext context) {
    // Under liquid glass, a 120Hz spinning indicator in PagerTail or initial body sits directly
    // behind floating glass bars and forces continuous backdrop copies + 2-pass frost re-renders.
    final label = text ?? (InfLook.of(context).liquid ? '加载中…' : null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: label == null
            ? SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              )
            : Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
      ),
    );
  }
}

/// Keeps a page of a [PageView] or [TabBarView] alive, with its scroll position, while it is
/// swiped out of view.
class KeepAlivePage extends StatefulWidget {
  const KeepAlivePage({super.key, required this.child});

  final Widget child;

  @override
  State<KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<KeepAlivePage> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Tells [onHeight] its child's height after each layout that changes it.
///
/// A header laid out inside a [SliverAppBar]'s flexible space does not get to say how tall the
/// expanded bar should be; this is what lets the page measure it and hand the number over.
class SizeReporter extends SingleChildRenderObjectWidget {
  const SizeReporter({super.key, required this.onHeight, super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderSizeReporter(onHeight);

  @override
  void updateRenderObject(BuildContext context, RenderSizeReporter renderObject) => renderObject.onHeight = onHeight;
}

class RenderSizeReporter extends RenderProxyBox {
  RenderSizeReporter(this.onHeight);

  ValueChanged<double> onHeight;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height == _reported) return;
    _reported = height;
    WidgetsBinding.instance.addPostFrameCallback((_) => onHeight(height));
  }
}
