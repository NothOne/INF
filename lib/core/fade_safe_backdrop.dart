import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Whether [layer] is drawn through a translucent [OpacityLayer], as a tab or a page is while it
/// fades, or through an [ImageFilterLayer], as a page is while it blurs in. A backdrop filter in
/// there samples that layer's own, still empty contents instead of what is on screen, and the
/// pane turns grey for as long as the fade runs.
bool insideFade(Layer layer) {
  for (Layer? parent = layer.parent; parent != null; parent = parent.parent) {
    if (parent is OpacityLayer && (parent.alpha ?? 255) < 255) return true;
    if (parent is ImageFilterLayer) return true;
  }
  return false;
}

/// A [BackdropFilter] that lets its child through unfiltered while it is [insideFade]. Decided
/// each time the layer is composited, so it needs no word from whatever animation is fading.
class FadeSafeBackdrop extends SingleChildRenderObjectWidget {
  const FadeSafeBackdrop({super.key, required this.filter, this.enabled = true, super.child});

  final ui.ImageFilter filter;
  final bool enabled;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderFadeSafeBackdrop()
    ..filter = filter
    ..enabled = enabled
    ..backdropKey = BackdropGroup.of(context)?.backdropKey;

  @override
  void updateRenderObject(BuildContext context, RenderFadeSafeBackdrop renderObject) {
    renderObject
      ..filter = filter
      ..enabled = enabled
      ..backdropKey = BackdropGroup.of(context)?.backdropKey;
  }
}

class RenderFadeSafeBackdrop extends RenderProxyBox {
  ui.ImageFilter? _filter;
  ui.ImageFilter? get filter => _filter;
  set filter(ui.ImageFilter? value) {
    if (_filter == value) return;
    _filter = value;
    markNeedsPaint();
  }

  bool _enabled = true;
  bool get enabled => _enabled;
  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    markNeedsPaint();
  }

  BackdropKey? _backdropKey;
  BackdropKey? get backdropKey => _backdropKey;
  set backdropKey(BackdropKey? value) {
    if (_backdropKey == value) return;
    _backdropKey = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    final existing = layer;
    final backdrop = existing is _FadeSafeLayer ? existing : _FadeSafeLayer();
    backdrop
      ..source = this
      ..filter = _filter
      ..backdropKey = _backdropKey;
    layer = backdrop;
    context.pushLayer(backdrop, super.paint, offset);
  }
}

class _FadeSafeLayer extends BackdropFilterLayer {
  RenderFadeSafeBackdrop? source;

  @override
  bool get alwaysNeedsAddToScene => true;

  @override
  void markNeedsAddToScene() {
    // BackdropFilterLayer's filter/backdropKey setters call markNeedsAddToScene unconditionally,
    // which asserts !alwaysNeedsAddToScene in Layer.
  }

  @override
  void addToScene(ui.SceneBuilder builder) {
    if (filter == null || source?.enabled != true || insideFade(this)) {
      engineLayer = null;
      addChildrenToScene(builder);
      return;
    }
    if (backdropKey != null && _inNestedRenderPass(this)) {
      // Do not reuse a page BackdropGroup key from inside a nested render pass.
      final old = engineLayer;
      engineLayer = builder.pushBackdropFilter(
        filter!,
        blendMode: blendMode,
        oldLayer: old is ui.BackdropFilterEngineLayer ? old : null,
      );
      addChildrenToScene(builder);
      builder.pop();
      return;
    }
    super.addToScene(builder);
  }
}

bool _inNestedRenderPass(Layer layer) {
  for (Layer? parent = layer.parent; parent != null; parent = parent.parent) {
    if (parent is BackdropFilterLayer || parent is ShaderMaskLayer) return true;
  }
  return false;
}
