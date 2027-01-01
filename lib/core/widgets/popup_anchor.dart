import 'dart:async';
import 'dart:ui' as ui;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../chrome.dart';
import '../motion.dart';
import 'status_actions.dart';
import 'status_menu_route.dart';

/// Anchor widget that opens a [StatusMenuRoute] on tap or pointer-down, supporting continuous
/// press-drag-release selection into the opened menu and a seamless source-button snapshot morph.
class InfPopupAnchor<T> extends StatefulWidget {
  const InfPopupAnchor({
    super.key,
    required this.targetBuilder,
    required this.actionsBuilder,
    this.placement = StatusMenuPlacement.anchored,
    this.originRadius = 20,
    this.menuWidth,
    this.surface,
    this.enabled = true,
    this.openOnPointerDown = true,
    this.captureSource = true,
    this.onOpened,
    this.onSelected,
  });

  final Widget Function(BuildContext context, VoidCallback open) targetBuilder;
  final List<StatusAction> Function(BuildContext context) actionsBuilder;
  final StatusMenuPlacement placement;
  final double originRadius;
  final double? menuWidth;
  final StatusMenuSurface? surface;
  final bool enabled;
  final bool openOnPointerDown;
  final bool captureSource;
  final VoidCallback? onOpened;
  final ValueChanged<T>? onSelected;

  @override
  State<InfPopupAnchor<T>> createState() => InfPopupAnchorState<T>();
}

class _SourceSnapshot {
  final ValueNotifier<ui.Image?> notifier = ValueNotifier<ui.Image?>(null);
  StatusMenuRoute<dynamic>? route;
  VoidCallback? detachStatusListener;
  bool disposed = false;

  void clearImage() {
    final image = notifier.value;
    if (image == null) return;
    notifier.value = null;
    image.dispose();
  }

  void dispose() {
    detachStatusListener?.call();
    detachStatusListener = null;
    clearImage();
    if (disposed) return;
    disposed = true;
    notifier.dispose();
  }
}

class InfPopupAnchorState<T> extends State<InfPopupAnchor<T>> {
  final GlobalKey _sourceKey = GlobalKey();
  final ValueNotifier<bool> _sourceHidden = ValueNotifier<bool>(false);
  final Set<_SourceSnapshot> _snapshots = {};

  StatusMenuRoute<T>? _route;
  PopupCarriedPress? _carriedPress;
  _SourceSnapshot? _activeSnapshot;
  bool _disposed = false;

  /// Opens the popup menu programmatically from this anchor's current bounding box.
  Future<T?> open() {
    if (!widget.enabled || _route != null) return Future.value();
    return _open(carriedPress: null);
  }

  void _captureSource(_SourceSnapshot snapshot, StatusMenuRoute<T> route) {
    if (!mounted || !route.isActive || !identical(_activeSnapshot, snapshot) || snapshot.disposed) {
      return;
    }
    final boundary = _sourceKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary ||
        !boundary.attached ||
        !boundary.hasSize ||
        boundary.size.isEmpty) {
      return;
    }
    var needsPaint = false;
    assert(() {
      needsPaint = boundary.debugNeedsPaint;
      return true;
    }());
    if (needsPaint) return;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final image = boundary.toImageSync(pixelRatio: pixelRatio);
    snapshot.notifier.value = image;
    _sourceHidden.value = true;
  }

  void _revealIfActive(_SourceSnapshot snapshot) {
    if (_disposed) return;
    if (identical(_activeSnapshot, snapshot)) {
      _sourceHidden.value = false;
    }
  }

  Future<T?> _open({PopupCarriedPress? carriedPress}) async {
    if (!widget.enabled || _route != null || !mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    widget.onOpened?.call();
    final actions = widget.actionsBuilder(context);
    final chrome = InfChrome.of(context);
    final snapshot = widget.captureSource ? _SourceSnapshot() : null;
    final route = StatusMenuRoute<T>(
      origin: origin,
      actions: actions,
      surface: widget.surface ?? chrome.statusMenuSurface,
      radius: chrome.statusMenuRadius,
      originRadius: widget.originRadius,
      placement: widget.placement,
      width: widget.menuWidth ?? StatusMenuRoute.menuWidth,
      carriedPress: carriedPress,
      sourceImage: snapshot?.notifier,
    );
    _route = route;
    _carriedPress = carriedPress;
    if (snapshot != null) {
      snapshot.route = route;
      _activeSnapshot = snapshot;
      _snapshots.add(snapshot);
    }

    final future = Navigator.of(context).push<T>(route);
    if (snapshot != null) {
      final animation = route.animation;
      void onStatus(AnimationStatus status) {
        if (status == AnimationStatus.dismissed) {
          _revealIfActive(snapshot);
        }
      }

      if (animation != null) {
        animation.addStatusListener(onStatus);
        snapshot.detachStatusListener = () => animation.removeStatusListener(onStatus);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _captureSource(snapshot, route));
      route.completed.whenComplete(() {
        _revealIfActive(snapshot);
        if (identical(_activeSnapshot, snapshot)) {
          _activeSnapshot = null;
        }
        snapshot.dispose();
        _snapshots.remove(snapshot);
      });
    }

    final result = await future;
    if (identical(_route, route)) {
      _route = null;
      _carriedPress = null;
    }
    if (result != null && mounted) {
      widget.onSelected?.call(result);
    }
    return result;
  }

  PopupCarriedPress _beginPress(int pointer) {
    // A navigator cancels the presses it tracks as it navigates (flutter#4770).
    final listener = Navigator.maybeOf(context)?.context.findRenderObject();
    if (listener is RenderPointerListener) {
      listener.onPointerCancel?.call(PointerCancelEvent(pointer: pointer));
    }
    final press = PopupCarriedPress();
    _open(carriedPress: press);
    return press;
  }

  @override
  void dispose() {
    _disposed = true;
    _carriedPress?.onCancel?.call();
    _carriedPress = null;
    for (final snapshot in _snapshots.toList()) {
      snapshot.detachStatusListener?.call();
      snapshot.detachStatusListener = null;
      snapshot.clearImage();
      // Keep the notifier alive until an active route completes so it never removes a listener
      // from a disposed ValueNotifier.
      if (snapshot.route?.isActive != true) {
        snapshot.dispose();
        _snapshots.remove(snapshot);
      }
    }
    _activeSnapshot = null;
    _sourceHidden.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.targetBuilder(context, open);
    if (!widget.enabled) return target;
    final wrapped = widget.captureSource
        ? ValueListenableBuilder<bool>(
            valueListenable: _sourceHidden,
            builder: (context, hidden, child) => Opacity(
              opacity: hidden ? 0 : 1,
              child: child,
            ),
            child: RepaintBoundary(
              key: _sourceKey,
              child: target,
            ),
          )
        : target;
    if (!widget.openOnPointerDown) return wrapped;
    final inScrollable = Scrollable.maybeOf(context) != null;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        _InfPopupPressRecognizer: GestureRecognizerFactoryWithHandlers<_InfPopupPressRecognizer>(
          () => _InfPopupPressRecognizer(debugOwner: this),
          (recognizer) {
            recognizer
              ..delayOpen = inScrollable
              ..onOpen = _beginPress
              ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
          },
        ),
      },
      child: wrapped,
    );
  }
}

class _InfPopupPressRecognizer extends OneSequenceGestureRecognizer {
  _InfPopupPressRecognizer({super.debugOwner});

  bool delayOpen = false;
  PopupCarriedPress Function(int pointer)? onOpen;

  int? _pointer;
  Offset _origin = Offset.zero;
  double _slop = kTouchSlop;
  bool _moved = false;
  bool _opened = false;
  PopupCarriedPress? _carriedPress;
  Timer? _delayTimer;

  @override
  String get debugDescription => 'inf popup press';

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _pointer == null &&
      event.buttons == kPrimaryButton &&
      super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _origin = event.position;
    _slop = computeHitSlop(event.kind, gestureSettings);
    _moved = false;
    _opened = false;
    _carriedPress = null;
    startTrackingPointer(event.pointer, event.transform);
    if (delayOpen) {
      _delayTimer = Timer(kPressTimeout, () {
        _delayTimer = null;
        if (_pointer == null) return;
        resolve(GestureDisposition.accepted);
        _openNow();
      });
    } else {
      resolve(GestureDisposition.accepted);
      _openNow();
    }
  }

  void _openNow() {
    final pointer = _pointer;
    if (_opened || pointer == null) return;
    _opened = true;
    _carriedPress = onOpen?.call(pointer);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerMoveEvent) {
      final exceeded = (event.position - _origin).distance > _slop;
      if (!_opened) {
        if (exceeded) {
          _cancelTimer();
          resolve(GestureDisposition.rejected);
          stopTrackingPointer(event.pointer);
          _reset();
        }
        return;
      }
      if (exceeded) _moved = true;
      if (_moved) _carriedPress?.onMove?.call(event.position);
    } else if (event is PointerUpEvent) {
      _cancelTimer();
      if (!_opened) {
        resolve(GestureDisposition.accepted);
        _openNow();
      } else if (_moved) {
        _carriedPress?.onRelease?.call(event.position);
      }
      stopTrackingPointer(event.pointer);
      _reset();
    } else if (event is PointerCancelEvent) {
      _cancelTimer();
      _carriedPress?.onCancel?.call();
      stopTrackingPointer(event.pointer);
      _reset();
    }
  }

  @override
  void acceptGesture(int pointer) {}

  @override
  void rejectGesture(int pointer) {
    if (pointer != _pointer) return;
    _cancelTimer();
    _carriedPress?.onCancel?.call();
    stopTrackingPointer(pointer);
    _reset();
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  void _cancelTimer() {
    _delayTimer?.cancel();
    _delayTimer = null;
  }

  void _reset() {
    _pointer = null;
    _moved = false;
    _opened = false;
    _carriedPress = null;
  }

  @override
  void dispose() {
    _cancelTimer();
    super.dispose();
  }
}

/// Text label for popup anchors whose value swaps with a smooth size morph, cross-fade, and subtle
/// focus blur.
class InfPopupValueText extends StatelessWidget {
  const InfPopupValueText(
    this.text, {
    super.key,
    this.style,
    this.alignment = AlignmentDirectional.center,
    this.textAlign,
    this.duration,
  });

  final String text;
  final TextStyle? style;
  final AlignmentGeometry alignment;
  final TextAlign? textAlign;
  final Duration? duration;

  @override
  Widget build(BuildContext context) {
    final effectiveDuration = duration ?? InfMotion.scale(const Duration(milliseconds: 220));
    return AnimatedSize(
      duration: effectiveDuration,
      curve: Curves.easeOutCubic,
      alignment: alignment,
      clipBehavior: Clip.none,
      child: AnimatedSwitcher(
        duration: effectiveDuration,
        switchInCurve: const Interval(0.3, 1.0, curve: Curves.easeOut),
        switchOutCurve: const Interval(0.6, 1.0, curve: Curves.easeIn),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final sigma = 4.0 * (1 - animation.value);
              return ImageFiltered(
                enabled: sigma > 0.05,
                imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: child,
              );
            },
            child: child,
          ),
        ),
        layoutBuilder: (currentChild, previousChildren) => Stack(
          clipBehavior: Clip.none,
          alignment: alignment,
          children: [
            for (final previous in previousChildren)
              SizedOverflowBox(
                size: Size.zero,
                alignment: alignment,
                child: previous,
              ),
            ?currentChild,
          ],
        ),
        child: Text(
          text,
          key: ValueKey(text),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: style,
        ),
      ),
    );
  }
}
