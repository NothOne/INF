import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import '../chrome.dart';
import '../haptics.dart';
import '../models.dart';
import '../motion.dart';
import 'elastic_press.dart';
import 'status_actions.dart';
import 'status_menu_geometry.dart';

/// Where a menu rests once it has opened.
enum StatusMenuPlacement {
  /// The middle of the screen. For a card held in a list.
  centred,

  /// Horizontally centred like [centred], vertically centred on the press point. For a long-pressed
  /// comment row so the menu opens right under the finger.
  atPointer,

  /// Beside the widget it came from. For a page bar's `⋯`.
  anchored,
}

/// Handoff channel that lets a press starting on an anchor button continue sliding into the menu
/// and release over a row.
class PopupCarriedPress {
  ValueSetter<Offset>? onMove;
  ValueSetter<Offset>? onRelease;
  VoidCallback? onCancel;
}

/// Opens a menu of [actions] out of [anchor]'s rectangle. The styles draw the panel; the travel, the
/// rows and the dismissal are the same everywhere.
///
/// [origin] overrides the rectangle the menu grows out of, for a menu that should appear to come out
/// of a point rather than out of a whole widget: a long press on a post knows where the finger went
/// down, and the post itself is a screen-sized card — growing out of that reads as a slab collapsing
/// to the middle, not as a menu opening.
///
/// Resolves to the `returns` of the row that was picked, for a menu that asks a question; null when
/// it was dismissed without one.
Future<Object?> showGlassActions(
  BuildContext context, {
  required List<StatusAction> actions,
  required BuildContext anchor,
  Rect? origin,
  double originRadius = 16,
  StatusMenuPlacement placement = StatusMenuPlacement.centred,
  double? width,
  StatusMenuSurface? surface,
  PopupCarriedPress? carriedPress,
  ValueListenable<ui.Image?>? sourceImage,
}) {
  final box = origin == null ? anchor.findRenderObject() : null;
  if (origin == null && (box is! RenderBox || !box.hasSize)) return Future.value();
  final growFrom = origin ?? (box as RenderBox).localToGlobal(Offset.zero) & box.size;
  final chrome = InfChrome.of(context);
  return Navigator.of(anchor).push<Object?>(
    StatusMenuRoute<Object?>(
      origin: growFrom,
      actions: actions,
      surface: surface ?? chrome.statusMenuSurface,
      radius: chrome.statusMenuRadius,
      originRadius: originRadius,
      placement: placement,
      width: width ?? StatusMenuRoute.menuWidth,
      carriedPress: carriedPress,
      sourceImage: sourceImage,
    ),
  );
}

/// [showGlassActions] for a post, whose rows are [statusActions].
Future<void> showStatusMenu(
  BuildContext context,
  Status status, {
  required BuildContext anchor,
  Rect? origin,
  VoidCallback? onLongImage,
  VoidCallback? onDeleted,
  double originRadius = 16,
  StatusMenuPlacement placement = StatusMenuPlacement.centred,
}) {
  return showGlassActions(
    context,
    actions: statusActions(context, status, onLongImage: onLongImage, onDeleted: onDeleted),
    anchor: anchor,
    origin: origin,
    originRadius: originRadius,
    placement: placement,
  );
}

/// The little square a menu grows out of when it is opened from a point, such as the place a
/// long press landed. A zero-size rectangle would make the first frames read as a dot that is not
/// the finger; this is about the size of the touch's own highlight, and the corner radius matches
/// it so the growth starts round.
Rect menuOriginAt(Offset point, {double size = 14}) =>
    Rect.fromCenter(center: point, width: size, height: size);

/// How a style draws the menu's surface for a given size and shape. The route owns the travel and
/// the dismissal; the style owns what the panel is made of, so each of the three looks like itself
/// while all of them open, hold and close the same way.
typedef StatusMenuSurface = Widget Function(
  BuildContext context,
  Widget child,
  BorderRadius radius,
);

/// A popup menu that springs out of the widget that was pressed, supports dragging from an anchor
/// button straight onto a row, unfolds nested [StatusAction.subActions] as stacked cards, and
/// closes back into its origin.
///
/// Three placements, one behaviour:
///
///  * [StatusMenuPlacement.centred] — for a card held in a list. The menu opens in the middle of
///    the screen; the card can be anywhere, so that is the one place it always fits.
///  * [StatusMenuPlacement.atPointer] — for a long-pressed comment row, vertically centred on the
///    finger.
///  * [StatusMenuPlacement.anchored] — for a bar's `⋯` or picker button. The menu hangs beside the
///    button, against the same edge.
///
/// Without a [carriedPress], releasing a long press that opened the menu never activates a row:
/// choosing requires a separate tap.
class StatusMenuRoute<T> extends PopupRoute<T> {
  StatusMenuRoute({
    required this.origin,
    required this.actions,
    required this.surface,
    required this.radius,
    this.originRadius = 16,
    this.placement = StatusMenuPlacement.centred,
    this.width = menuWidth,
    this.carriedPress,
    this.sourceImage,
    this.onOpened,
    this.onDismissed,
  });

  /// The widget that was held, in global coordinates: the menu grows from here and returns to it.
  final Rect origin;

  final List<StatusAction> actions;

  /// The style's own material for the panel.
  final StatusMenuSurface surface;

  /// The corner radius the menu itself is drawn with.
  final double radius;

  /// The corner radius of [origin], so the growth starts from the held widget's own shape.
  final double originRadius;

  /// Where the menu rests: the middle of the screen, at the pointer, or beside [origin].
  final StatusMenuPlacement placement;

  /// Preferred resting width before clamping to the screen width.
  final double width;

  /// Optional drag-to-select handoff from the anchor button that opened this menu.
  final PopupCarriedPress? carriedPress;

  /// Optional snapshot of the source button drawn inside the morphing panel on open and return.
  final ValueListenable<ui.Image?>? sourceImage;

  /// Optional hook invoked when this route is pushed.
  final VoidCallback? onOpened;

  final ValueChanged<bool>? onDismissed;

  /// Wide enough for a long label beside its icon, and never wider than the screen allows.
  static const menuWidth = 268.0;

  /// One row's height, used to size the panel before it is laid out.
  static const rowHeight = 46.0;

  /// The divider's height, where a group starts.
  static const groupGap = 9.0;

  @override
  Color? get barrierColor => Colors.black.withValues(alpha: 0.12);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => '关闭菜单';

  @override
  Duration get transitionDuration => InfMotion.popupOpen;

  @override
  Duration get reverseTransitionDuration => InfMotion.popupDismiss;

  static double _rowHeightOf(StatusAction action) => rowHeight + (action.detail == null ? 0 : 16);

  static double _estimateActionsHeight(List<StatusAction> actions, {double topPadding = 8.0}) {
    var height = topPadding + 8.0;
    for (var i = 0; i < actions.length; i++) {
      final action = actions[i];
      height += _rowHeightOf(action) + (action.startsGroup && i > 0 ? groupGap : 0);
    }
    return height;
  }

  static double _estimateSubHeight(StatusAction owner) =>
      _estimateActionsHeight(owner.subActions, topPadding: 0) + 8 + _rowHeightOf(owner) + groupGap;

  /// The height the panel is expected to take, used to place it and decide whether it needs to
  /// scroll internally on short screens or long menus.
  double get _estimatedHeight => _estimateActionsHeight(actions);

  @override
  TickerFuture didPush() {
    onOpened?.call();
    return super.didPush();
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final media = MediaQuery.of(context);
    final menu = Size(width, _estimatedHeight);
    final geometry = switch (placement) {
      StatusMenuPlacement.centred => StatusMenuGeometry.centred(
          origin: origin,
          screen: media.size,
          safe: media.padding,
          menu: menu,
        ),
      StatusMenuPlacement.atPointer => StatusMenuGeometry.atPointer(
          origin: origin,
          screen: media.size,
          safe: media.padding,
          menu: menu,
        ),
      StatusMenuPlacement.anchored => StatusMenuGeometry.anchored(
          origin: origin,
          screen: media.size,
          safe: media.padding,
          menu: menu,
        ),
    };
    return _StatusMenuPage(
      route: this,
      animation: animation,
      geometry: geometry,
    );
  }

  @override
  bool didPop(T? result) {
    onDismissed?.call(true);
    return super.didPop(result);
  }
}

class _MenuRowHit {
  const _MenuRowHit(this.index, this.action);

  final int index;
  final StatusAction action;
}

class _RowHitResult {
  const _RowHitResult(this.index, this.action, this.itemTop, this.itemHeight);

  final int index;
  final StatusAction action;
  final double itemTop;
  final double itemHeight;
}

class _MenuStep {
  const _MenuStep({
    required this.index,
    required this.owner,
    required this.itemTop,
    required this.itemHeight,
  });

  final int index;
  final StatusAction owner;
  final double itemTop;
  final double itemHeight;
}

class _StatusMenuPage extends StatefulWidget {
  const _StatusMenuPage({
    required this.route,
    required this.animation,
    required this.geometry,
  });

  final StatusMenuRoute<dynamic> route;
  final Animation<double> animation;
  final StatusMenuGeometry geometry;

  @override
  State<_StatusMenuPage> createState() => _StatusMenuPageState();
}

class _StatusMenuPageState extends State<_StatusMenuPage> with TickerProviderStateMixin {
  static const Duration _dwellDuration = Duration(milliseconds: 400);

  final GlobalKey _activePanelKey = GlobalKey();
  final GlobalKey _activeElasticContextKey = GlobalKey();
  final ScrollController _scrollController = ScrollController();
  final List<_MenuStep> _path = [];
  final List<ScrollController> _subScrollControllers = [];

  late final AnimationController _unfold = AnimationController.unbounded(vsync: this, value: 1);
  late Listenable _panelListenable;

  SpringDescription? _unfoldSpring;
  SpringDescription? _foldSpring;
  double _cachedSpeedFactor = -1;

  int? _pressedIndex;
  bool _acted = false;
  bool _folding = false;
  int _unfoldGen = 0;

  Timer? _dwellTimer;
  int? _dwellIndex;
  bool _landedOnHeader = false;

  @override
  void initState() {
    super.initState();
    _panelListenable = _makeListenable();
    _attachCarriedPress(widget.route.carriedPress);
  }

  @override
  void didUpdateWidget(covariant _StatusMenuPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route.carriedPress != widget.route.carriedPress) {
      _detachCarriedPress(oldWidget.route.carriedPress);
      _attachCarriedPress(widget.route.carriedPress);
    }
    if (oldWidget.animation != widget.animation ||
        oldWidget.route.sourceImage != widget.route.sourceImage) {
      _panelListenable = _makeListenable();
    }
  }

  @override
  void dispose() {
    _cancelDwell();
    _detachCarriedPress(widget.route.carriedPress);
    _unfold.dispose();
    _scrollController.dispose();
    for (final controller in _subScrollControllers) {
      controller.dispose();
    }
    _subScrollControllers.clear();
    super.dispose();
  }

  Listenable _makeListenable() =>
      Listenable.merge([widget.animation, _unfold, ?widget.route.sourceImage]);

  void _ensureSprings() {
    final factor = InfMotion.speedFactor;
    if (_cachedSpeedFactor == factor && _unfoldSpring != null) return;
    _cachedSpeedFactor = factor;
    _unfoldSpring = SpringDescription.withDurationAndBounce(
      duration: InfMotion.scale(const Duration(milliseconds: 420)),
      bounce: 0.15,
    );
    _foldSpring = SpringDescription.withDurationAndBounce(
      duration: InfMotion.scale(const Duration(milliseconds: 340)),
    );
  }

  InfElasticPressHandle? get _elasticHandle {
    final ctx = _activeElasticContextKey.currentContext;
    return ctx == null ? null : InfElasticPress.maybeOf(ctx);
  }

  bool get _isSettled {
    final status = widget.animation.status;
    final closing = status == AnimationStatus.reverse || status == AnimationStatus.dismissed;
    return !closing && widget.animation.value >= 0.98;
  }

  void _attachCarriedPress(PopupCarriedPress? press) {
    if (press == null) return;
    press.onMove = _onCarriedMove;
    press.onRelease = _onCarriedRelease;
    press.onCancel = _onCarriedCancel;
  }

  void _detachCarriedPress(PopupCarriedPress? press) {
    if (press == null) return;
    if (press.onMove == _onCarriedMove) press.onMove = null;
    if (press.onRelease == _onCarriedRelease) press.onRelease = null;
    if (press.onCancel == _onCarriedCancel) press.onCancel = null;
  }

  static bool _isEnabled(StatusAction action) =>
      action.enabled && (action.subActions.isNotEmpty || action.run != null || action.returns != null);

  _RowHitResult? _rowAt(Offset globalPosition) {
    final render = _activePanelKey.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return null;
    final local = render.globalToLocal(globalPosition);
    if (!render.paintBounds.contains(local)) return null;
    final result = BoxHitTestResult();
    if (!render.hitTest(result, position: local)) return null;
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && target.metaData is _MenuRowHit) {
        final hit = target.metaData as _MenuRowHit;
        final rowTop = render.globalToLocal(target.localToGlobal(Offset.zero)).dy;
        return _RowHitResult(hit.index, hit.action, rowTop, target.size.height);
      }
    }
    return null;
  }

  void _setPressed(int? index, {bool playHaptic = false}) {
    if (_pressedIndex == index) return;
    if (playHaptic && index != null) Haptic.selection.play();
    setState(() => _pressedIndex = index);
  }

  void _cancelDwell() {
    _dwellTimer?.cancel();
    _dwellTimer = null;
    _dwellIndex = null;
  }

  void _pushSubMenu(int index, StatusAction owner, double itemTop, double itemHeight) {
    if (_acted) return;
    _cancelDwell();
    _elasticHandle?.release();
    _ensureSprings();
    final gen = ++_unfoldGen;
    setState(() {
      _pressedIndex = null;
      _folding = false;
      _path.add(_MenuStep(index: index, owner: owner, itemTop: itemTop, itemHeight: itemHeight));
      _subScrollControllers.add(ScrollController());
      _unfold.value = 0;
    });
    _unfold.animateWith(SpringSimulation(_unfoldSpring!, 0, 1, 0)).whenComplete(() {
      if (mounted && gen == _unfoldGen && !_folding && _path.isNotEmpty) {
        _unfold.value = 1;
      }
    });
    Haptic.selection.play();
  }

  void _popSubMenu() {
    if (_path.isEmpty || _folding) return;
    _cancelDwell();
    _elasticHandle?.release();
    _ensureSprings();
    final gen = ++_unfoldGen;
    setState(() {
      _pressedIndex = null;
      _folding = true;
    });
    _unfold
        .animateWith(SpringSimulation(_foldSpring!, _unfold.value, 0, _unfold.velocity))
        .whenComplete(() {
      if (!mounted || gen != _unfoldGen || !_folding || _path.isEmpty) return;
      final removedController = _subScrollControllers.removeLast();
      setState(() {
        _path.removeLast();
        _folding = false;
        _pressedIndex = null;
        _landedOnHeader = false;
        _unfold.value = 1;
      });
      removedController.dispose();
    });
  }

  void _toggleTopSubMenu() {
    if (_path.isEmpty) return;
    if (_folding) {
      _ensureSprings();
      final gen = ++_unfoldGen;
      setState(() => _folding = false);
      _unfold
          .animateWith(SpringSimulation(_unfoldSpring!, _unfold.value, 1, _unfold.velocity))
          .whenComplete(() {
        if (mounted && gen == _unfoldGen && !_folding && _path.isNotEmpty) {
          _unfold.value = 1;
        }
      });
      Haptic.selection.play();
      return;
    }
    _popSubMenu();
  }

  void _onOpenSubMenu(int index, StatusAction owner, BuildContext rowContext) {
    final panelRender = _activePanelKey.currentContext?.findRenderObject();
    final rowRender = rowContext.findRenderObject();
    var itemTop = 8.0;
    var itemHeight = StatusMenuRoute._rowHeightOf(owner);
    if (panelRender is RenderBox &&
        panelRender.hasSize &&
        rowRender is RenderBox &&
        rowRender.hasSize) {
      itemTop = panelRender.globalToLocal(rowRender.localToGlobal(Offset.zero)).dy;
      itemHeight = rowRender.size.height;
    }
    _pushSubMenu(index, owner, itemTop, itemHeight);
  }

  void _onCarriedMove(Offset globalPosition) {
    if (_isSettled && !_folding) {
      _elasticHandle?.drag(globalPosition);
    }
    final hit = _rowAt(globalPosition);
    if (hit == null || !_isEnabled(hit.action)) {
      _cancelDwell();
      _landedOnHeader = false;
      _setPressed(null);
      return;
    }
    if (hit.index == -1) {
      _cancelDwell();
      _setPressed(-1, playHaptic: !_landedOnHeader);
      return;
    }
    _landedOnHeader = false;
    _setPressed(hit.index, playHaptic: true);
    if (hit.action.subActions.isNotEmpty) {
      if (_dwellIndex != hit.index) {
        _cancelDwell();
        _dwellIndex = hit.index;
        _dwellTimer = Timer(_dwellDuration, () {
          if (!mounted) return;
          _dwellTimer = null;
          _dwellIndex = null;
          _landedOnHeader = true;
          _pushSubMenu(hit.index, hit.action, hit.itemTop, hit.itemHeight);
        });
      }
    } else {
      _cancelDwell();
    }
  }

  void _onCarriedRelease(Offset globalPosition) {
    _elasticHandle?.release();
    _cancelDwell();
    final hit = _rowAt(globalPosition);
    final landedOnHeader = _landedOnHeader;
    _landedOnHeader = false;
    _setPressed(null);
    if (hit == null || !_isEnabled(hit.action)) return;
    if (hit.index == -1) {
      if (!landedOnHeader) _toggleTopSubMenu();
      return;
    }
    if (hit.action.subActions.isNotEmpty) {
      _pushSubMenu(hit.index, hit.action, hit.itemTop, hit.itemHeight);
      return;
    }
    _activate(hit.action);
  }

  void _onCarriedCancel() {
    _elasticHandle?.release();
    _cancelDwell();
    _landedOnHeader = false;
    _setPressed(null);
  }

  void _activate(StatusAction action) {
    if (_acted) return;
    _acted = true;
    _cancelDwell();
    _elasticHandle?.release();
    Haptic.selection.play();
    final route = widget.route;
    // A row that only reports itself hands its value back as the route's result, so the caller
    // decides what happens next; one that does something runs after the dismiss finishes so
    // whatever it opens does not stutter the closing animation.
    if (action.returns != null) {
      route.navigator?.pop(action.returns);
      return;
    }
    final run = action.run;
    route.navigator?.pop();
    if (run != null) {
      route.completed.whenComplete(() => run());
    }
  }

  Rect _subTargetRect(_MenuStep step, Rect parentRect, Size screen, EdgeInsets safe) {
    final width = math.min(parentRect.width, screen.width - 32);
    final rawHeight = StatusMenuRoute._estimateSubHeight(step.owner);
    final maxHeight = screen.height - safe.top - safe.bottom - 24;
    final height = math.min(rawHeight, maxHeight);
    final minTop = safe.top + 12;
    final maxTop = math.max(minTop, screen.height - safe.bottom - 12 - height);
    final top = (parentRect.top + step.itemTop - 8).clamp(minTop, maxTop);
    return Rect.fromLTWH(parentRect.left, top, width, height);
  }

  Rect _subOriginRect(_MenuStep step, Rect parentRect) {
    final headerHeight = step.itemHeight + 16;
    return Rect.fromLTWH(
      parentRect.left,
      parentRect.top + step.itemTop - 8,
      parentRect.width,
      headerHeight,
    );
  }

  Widget _wrapReceding({
    required BuildContext context,
    required Rect rect,
    required double radius,
    required double distance,
    required Widget inner,
  }) {
    final scale = (1.0 - 0.05 * distance).clamp(0.85, 1.0);
    final dimAlpha = math.min(0.32, 0.16 * distance);
    return Positioned.fromRect(
      rect: rect,
      child: Transform.scale(
        scale: scale,
        alignment: Alignment.center,
        child: widget.route.surface(
          context,
          ClipRect(
            child: Builder(
              builder: (surfaceContext) {
                final dimColor = Theme.of(surfaceContext).colorScheme.surface;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    IgnorePointer(child: inner),
                    if (dimAlpha > 0.001) ColoredBox(color: dimColor.withValues(alpha: dimAlpha)),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _popSubMenu,
                    ),
                  ],
                );
              },
            ),
          ),
          BorderRadius.circular(radius),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    final geometry = widget.geometry;
    final media = MediaQuery.of(context);
    final screen = media.size;
    final safe = media.padding;
    final topIndex = _path.length;

    // Cache row trees outside AnimatedBuilder so animation ticks never rebuild menu rows.
    final rootContent = _MenuContent(
      actions: route.actions,
      pressedIndex: topIndex == 0 ? _pressedIndex : null,
      scrollable: route._estimatedHeight > geometry.target.height,
      scrollController: _scrollController,
      onActivate: _activate,
      onOpenSubMenu: _onOpenSubMenu,
    );

    final subTargets = <Rect>[];
    final subOrigins = <Rect>[];
    final subBodies = <Widget>[];
    var parentTarget = geometry.target;
    for (var i = 0; i < _path.length; i++) {
      final step = _path[i];
      final target = _subTargetRect(step, parentTarget, screen, safe);
      final origin = _subOriginRect(step, parentTarget);
      subTargets.add(target);
      subOrigins.add(origin);
      final isTop = i == _path.length - 1;
      final rawRowsHeight = StatusMenuRoute._estimateActionsHeight(step.owner.subActions, topPadding: 0);
      final availableRowsHeight = math.max(
        0.0,
        target.height - 8 - StatusMenuRoute._rowHeightOf(step.owner) - StatusMenuRoute.groupGap,
      );
      subBodies.add(
        _MenuContent(
          actions: step.owner.subActions,
          pressedIndex: isTop ? _pressedIndex : null,
          scrollable: rawRowsHeight > availableRowsHeight,
          scrollController: _subScrollControllers[i],
          topPadding: 0,
          onActivate: _activate,
          onOpenSubMenu: _onOpenSubMenu,
        ),
      );
      parentTarget = target;
    }

    return PopScope(
      canPop: _path.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _popSubMenu();
      },
      child: AnimatedBuilder(
        animation: _panelListenable,
        child: rootContent,
        builder: (context, cachedRoot) {
          final t = widget.animation.value;
          final status = widget.animation.status;
          final closing = status == AnimationStatus.reverse || status == AnimationStatus.dismissed;
          final settled = !closing && t >= 0.98;
          final unfoldRaw = _unfold.value;
          final unfoldClamped = unfoldRaw.clamp(0.0, 1.0);

          final rect = geometry.rectAt(t, closing: closing);
          final maxRadius = math.max(0.0, math.min(rect.width, rect.height) / 2);
          final radius = geometry
              .radiusAt(t, from: route.originRadius, to: route.radius, closing: closing)
              .clamp(0.0, maxRadius);
          final reveal = StatusMenuGeometry.contentRevealAt(t, closing: closing);
          final blur = StatusMenuGeometry.contentBlurAt(t, closing: closing);

          final sourceImage = route.sourceImage?.value;
          final sourceOpacity = sourceImage == null
              ? 0.0
              : StatusMenuGeometry.sourceOpacityAt(t, closing: closing);
          final sourceBlur = sourceOpacity <= 0.001
              ? 0.0
              : StatusMenuGeometry.sourceBlurAt(t, closing: closing);
          final showSource = sourceImage != null && sourceOpacity > 0.001;

          Widget buildSourceOverlay() => IgnorePointer(
                child: CustomPaint(
                  painter: _SourceSnapshotPainter(
                    image: sourceImage!,
                    originSize: geometry.origin.size,
                    opacity: sourceOpacity,
                    blur: sourceBlur,
                  ),
                ),
              );

          final rootInner = Stack(
            fit: StackFit.expand,
            children: [
              OverflowBox(
                alignment: Alignment.center,
                minWidth: geometry.target.width,
                maxWidth: geometry.target.width,
                minHeight: geometry.target.height,
                maxHeight: geometry.target.height,
                child: reveal <= 0.001
                    ? const SizedBox.shrink()
                    : Opacity(
                        opacity: reveal,
                        child: ImageFiltered(
                          enabled: blur >= 0.1,
                          imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                          child: cachedRoot,
                        ),
                      ),
              ),
              if (showSource && topIndex == 0) buildSourceOverlay(),
            ],
          );

          final layers = <Widget>[];
          // No `Opacity` above `route.surface`: in LiquidChrome (`GlassContainer`), an
          // `OpacityLayer` above a glass surface samples an empty backdrop and turns black.
          // Fade, blur, dimming overlays, and source snapshots all stay inside the surface.
          if (topIndex == 0) {
            layers.add(
              Positioned.fromRect(
                rect: rect,
                child: InfElasticPress(
                  enabled: settled,
                  child: KeyedSubtree(
                    key: _activeElasticContextKey,
                    child: route.surface(
                      context,
                      ClipRect(
                        key: _activePanelKey,
                        child: rootInner,
                      ),
                      BorderRadius.circular(radius),
                    ),
                  ),
                ),
              ),
            );
          } else if (!closing) {
            // While dismissing from a nested submenu, only the active top submenu card returns
            // into the anchor (matching iOS / FlClash), preventing double-glass stacking and
            // keeping the returning source snapshot unobstructed.
            final rootDistance = topIndex - 1 + unfoldClamped;
            layers.add(
              _wrapReceding(
                context: context,
                rect: rect,
                radius: radius,
                distance: rootDistance,
                inner: rootInner,
              ),
            );
          }

          final closeCurve = closing ? Curves.easeInOutCubic.transform(t.clamp(0.0, 1.0)) : 1.0;
          final rootStart = geometry.rectAt(0, closing: true);

          for (var i = 0; i < _path.length; i++) {
            final step = _path[i];
            final isTop = i == _path.length - 1;
            if (closing && !isTop) continue;
            final targetRect = subTargets[i];
            final originRect = subOrigins[i];
            var cardRect = isTop
                ? Rect.lerp(originRect, targetRect, unfoldRaw)!
                : targetRect;
            if (cardRect.width < 0 || cardRect.height < 0) {
              cardRect = Rect.fromLTWH(
                cardRect.left,
                cardRect.top,
                math.max(0.0, cardRect.width),
                math.max(0.0, cardRect.height),
              );
            }
            if (closing) {
              cardRect = Rect.lerp(rootStart, cardRect, closeCurve)!;
            }
            final subMaxRadius = math.max(0.0, math.min(cardRect.width, cardRect.height) / 2);
            final subRadius = math.min(route.radius, subMaxRadius);
            final chevronTurns = isTop ? 0.25 * unfoldClamped : 0.25;
            final subReveal = isTop ? ((unfoldClamped - 0.05) / 0.35).clamp(0.0, 1.0) : 1.0;

            final header = MetaData(
              behavior: HitTestBehavior.opaque,
              metaData: _MenuRowHit(-1, step.owner),
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _ActionRow(
                  action: step.owner,
                  enabled: true,
                  pressed: isTop && _pressedIndex == -1,
                  isSubmenuHeader: true,
                  chevronTurns: chevronTurns,
                  onTap: isTop ? _toggleTopSubMenu : _popSubMenu,
                ),
              ),
            );

            final subInner = Stack(
              fit: StackFit.expand,
              children: [
                OverflowBox(
                  alignment: Alignment.topCenter,
                  minWidth: targetRect.width,
                  maxWidth: targetRect.width,
                  minHeight: targetRect.height,
                  maxHeight: targetRect.height,
                  child: reveal <= 0.001
                      ? const SizedBox.shrink()
                      : Opacity(
                          opacity: reveal,
                          child: ImageFiltered(
                            enabled: blur >= 0.1,
                            imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                            child: Builder(
                              builder: (surfaceContext) {
                                final dividerColor =
                                    Theme.of(surfaceContext).colorScheme.outlineVariant.withValues(alpha: 0.45);
                                return Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    header,
                                    Opacity(
                                      opacity: subReveal,
                                      child: Divider(
                                        height: StatusMenuRoute.groupGap,
                                        thickness: 0.6,
                                        indent: 14,
                                        endIndent: 14,
                                        color: dividerColor,
                                      ),
                                    ),
                                    Expanded(
                                      child: Opacity(
                                        opacity: subReveal,
                                        child: subBodies[i],
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                ),
                if (showSource && closing && isTop) buildSourceOverlay(),
              ],
            );

            if (isTop) {
              layers.add(
                Positioned.fromRect(
                  rect: cardRect,
                  child: InfElasticPress(
                    enabled: settled && !_folding,
                    child: KeyedSubtree(
                      key: _activeElasticContextKey,
                      child: route.surface(
                        context,
                        ClipRect(
                          key: _activePanelKey,
                          child: subInner,
                        ),
                        BorderRadius.circular(subRadius),
                      ),
                    ),
                  ),
                ),
              );
            } else {
              final levelIndex = i + 1;
              final distance = topIndex - levelIndex - 1 + unfoldClamped;
              layers.add(
                _wrapReceding(
                  context: context,
                  rect: cardRect,
                  radius: subRadius,
                  distance: distance,
                  inner: subInner,
                ),
              );
            }
          }

          return Stack(children: layers);
        },
      ),
    );
  }
}

class _SourceSnapshotPainter extends CustomPainter {
  const _SourceSnapshotPainter({
    required this.image,
    required this.originSize,
    required this.opacity,
    required this.blur,
  });

  final ui.Image image;
  final Size originSize;
  final double opacity;
  final double blur;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0.001 || size.isEmpty || originSize.isEmpty) return;
    // Scale down only if the morphing box is smaller than the button; never blow up a small
    // icon button snapshot to fill the expanded menu panel.
    final fitted = applyBoxFit(BoxFit.scaleDown, originSize, size);
    final dst = Alignment.center.inscribe(fitted.destination, Offset.zero & size);
    final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(255, 255, 255, opacity);
    if (blur >= 0.1) {
      paint.imageFilter = ImageFilter.blur(sigmaX: blur, sigmaY: blur);
    }
    canvas.drawImageRect(image, src, dst, paint);
  }

  @override
  bool shouldRepaint(_SourceSnapshotPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.originSize != originSize ||
      oldDelegate.opacity != opacity ||
      oldDelegate.blur != blur;
}

class _MenuContent extends StatelessWidget {
  const _MenuContent({
    required this.actions,
    required this.pressedIndex,
    required this.scrollable,
    required this.scrollController,
    this.topPadding = 8.0,
    required this.onActivate,
    required this.onOpenSubMenu,
  });

  final List<StatusAction> actions;
  final int? pressedIndex;
  final bool scrollable;
  final ScrollController scrollController;
  final double topPadding;
  final ValueChanged<StatusAction> onActivate;
  final void Function(int index, StatusAction owner, BuildContext rowContext) onOpenSubMenu;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final children = <Widget>[];
    for (var i = 0; i < actions.length; i++) {
      final action = actions[i];
      if (action.startsGroup && i > 0) {
        children.add(
          Divider(
            height: StatusMenuRoute.groupGap,
            thickness: 0.6,
            indent: 14,
            endIndent: 14,
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        );
      }
      final enabled = _StatusMenuPageState._isEnabled(action);
      final hasSub = action.subActions.isNotEmpty;
      children.add(
        Builder(
          builder: (rowContext) => MetaData(
            behavior: HitTestBehavior.opaque,
            metaData: _MenuRowHit(i, action),
            child: _ActionRow(
              action: action,
              enabled: enabled,
              pressed: pressedIndex == i,
              onTap: !enabled
                  ? null
                  : hasSub
                      ? () => onOpenSubMenu(i, action, rowContext)
                      : () => onActivate(action),
            ),
          ),
        ),
      );
    }
    final column = Padding(
      padding: EdgeInsets.only(top: topPadding, bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    if (scrollable) {
      return SingleChildScrollView(
        controller: scrollController,
        physics: const ClampingScrollPhysics(),
        child: column,
      );
    }
    return column;
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.action,
    required this.enabled,
    required this.pressed,
    required this.onTap,
    this.isSubmenuHeader = false,
    this.chevronTurns = 0,
  });

  final StatusAction action;
  final bool enabled;
  final bool pressed;
  final VoidCallback? onTap;
  final bool isSubmenuHeader;
  final double chevronTurns;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = !enabled
        ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
        : action.destructive
            ? scheme.error
            : scheme.onSurface;
    final detail = action.detail;
    final highlight = pressed ? scheme.onSurface.withValues(alpha: 0.08) : Colors.transparent;
    final showChevron = isSubmenuHeader || (action.subActions.isNotEmpty && !action.checked);
    // Its own `Material`, not the panel's. A row is an `InkWell`, which needs one above it to
    // paint its splash on, and not every style's surface provides one — the glass panel is a
    // `GlassContainer`, so a row on it threw "No Material widget found" the moment it was tapped.
    // Transparent, so the glass underneath still shows through.
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: highlight,
            borderRadius: BorderRadius.circular(10),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: SizedBox(
              height: StatusMenuRoute._rowHeightOf(action),
              child: Row(
                children: [
                  const SizedBox(width: 10),
                  if (action.icon != null) ...[
                    Icon(action.icon, size: 20, color: ink),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: detail == null
                        ? Text(
                            action.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: ink),
                          )
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                action.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: ink),
                              ),
                              Text(
                                detail,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                  ),
                  if (action.checked && !isSubmenuHeader) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.check_rounded, size: 18, color: scheme.primary),
                  ] else if (showChevron) ...[
                    const SizedBox(width: 8),
                    Transform.rotate(
                      angle: chevronTurns * 2 * math.pi,
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: ink.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                  const SizedBox(width: 10),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
