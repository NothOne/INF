import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

/// Pure-Flutter bridge for HarmonyOS Hybrid Composition++ (`HCPP`) platform views.
///
/// Uses stock Flutter's [PlatformViewLink], [PlatformViewSurface], and the exact
/// `SystemChannels.platform_views` / `SystemChannels.platform_views_2` wire protocol expected by
/// `@ohos/flutter_ohos`'s `ExpensiveOhosViewController` — avoiding any reference to OHOS-only SDK
/// symbols (`OhosView`, `OhosViewSurface`, `initExpensiveOhosView`) so this file compiles and
/// analyzes cleanly on both stock Flutter and the OpenHarmony Flutter fork.
class OhosHcppPlatformView extends StatelessWidget {
  const OhosHcppPlatformView({
    super.key,
    required this.viewType,
    required this.creationParams,
    this.onPlatformViewCreated,
  });

  final String viewType;
  final Object creationParams;
  final PlatformViewCreatedCallback? onPlatformViewCreated;

  @override
  Widget build(BuildContext context) {
    return PlatformViewLink(
      viewType: viewType,
      surfaceFactory: (context, controller) {
        return PlatformViewSurface(
          controller: controller,
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
          hitTestBehavior: PlatformViewHitTestBehavior.transparent,
        );
      },
      onCreatePlatformView: (params) {
        final controller = _OhosHcppViewController(
          viewId: params.id,
          viewType: viewType,
          creationParams: creationParams,
          onCreated: (id) {
            params.onPlatformViewCreated(id);
            onPlatformViewCreated?.call(id);
          },
        );
        controller.create();
        return controller;
      },
    );
  }
}

class _OhosHcppViewController extends PlatformViewController {
  _OhosHcppViewController({
    required this.viewId,
    required this.viewType,
    required this.creationParams,
    required this.onCreated,
  });

  @override
  final int viewId;

  final String viewType;
  final Object creationParams;
  final PlatformViewCreatedCallback onCreated;

  bool _created = false;
  bool _disposed = false;

  @override
  Future<void> create({Size? size, Offset? position}) async {
    if (_created || _disposed) return;
    _created = true;
    final encoded = const StandardMessageCodec().encodeMessage(creationParams);
    final args = <String, dynamic>{
      'id': viewId,
      'viewType': viewType,
      // Direction.Ltr in PlatformViewsChannel.ets.
      'direction': 0,
      'hybrid': true,
      if (encoded != null)
        'params': Uint8List.view(encoded.buffer, encoded.offsetInBytes, encoded.lengthInBytes),
    };
    await SystemChannels.platform_views.invokeMethod<dynamic>('create', args);
    if (!_disposed) {
      onCreated(viewId);
    }
  }

  @override
  Future<void> clearFocus() async {}

  @override
  Future<void> dispatchPointerEvent(PointerEvent event) async {}

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (!_created) return;
    await SystemChannels.platform_views_2.invokeMethod<void>('dispose', <String, dynamic>{
      'id': viewId,
      'hybrid': true,
    });
  }
}

/// Layers a HarmonyOS `XComponent` HDR video surface over [VideoPlayer] by attaching to the
/// underlying `AVPlayer` via its plugin `playerId` (= `textureId`).
class OhosHdrVideoOverlay extends StatelessWidget {
  const OhosHdrVideoOverlay({super.key, required this.controller});

  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    // `video_player` marks `playerId` as @visibleForTesting with no public alternative.
    // ignore: invalid_use_of_visible_for_testing_member
    final playerId = controller.playerId;
    if (playerId < 0) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: OhosHcppPlatformView(
        key: ValueKey('hdr-video-$playerId'),
        viewType: 'app.inf.flutter/hdr_video',
        creationParams: <String, Object>{'playerId': playerId},
      ),
    );
  }
}
