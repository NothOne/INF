import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import 'native.dart';
import 'prefs.dart';

bool get _canFallBack => defaultTargetPlatform == TargetPlatform.android && !Native.isOhos;
bool get _supportsHdrPlatformView => _canFallBack || Native.isIOS;

/// The surface a new player should draw into on this device.
///
/// When [hdr] is requested on Android or iOS, returns `platformView` (`SurfaceView` /
/// `AVPlayerLayer`) so frames go directly to the system HDR compositor instead of Flutter's SDR
/// texture. macOS stays on `textureView` because `video_player_avfoundation` hardcodes `UiKitView`
/// for its platform view path.
VideoViewType preferredVideoView({bool hdr = false}) =>
    (hdr && _supportsHdrPlatformView) || (_canFallBack && Prefs.instance.videoSurfaceView)
        ? VideoViewType.platformView
        : VideoViewType.textureView;

/// Audio-focus policy for every [VideoPlayerController] in INF.
///
/// `video_player` stores `mixWithOthers` in a plugin-wide shared option, so every controller must
/// pass an explicit [VideoPlayerOptions] instead of leaving it null.
///
/// - When [mix] is true (Live Photos, metadata probes): always mix so short clips never pause
///   background music.
/// - On Android normal videos/audio: pass `mixWithOthers: true` so Media3 ExoPlayer does not
///   request permanent `AUDIOFOCUS_GAIN` (which kills background music permanently). [Playback]
///   instead acquires `AUDIOFOCUS_GAIN_TRANSIENT` via [Native.setAudioFocus], allowing music apps
///   to resume automatically once playback pauses or ends.
/// - On HarmonyOS NEXT normal videos/audio: pass `mixWithOthers: false` (`INDEPENDENT_MODE`).
VideoPlayerOptions videoAudioOptions({bool mix = false}) =>
    VideoPlayerOptions(mixWithOthers: mix || !Native.isOhos);

/// Initializes [first]; if it cannot start on the texture path, builds the player again on a
/// SurfaceView with [rebuild] and returns that one instead. Huawei's OMX.hisi decoders fail to
/// allocate buffers on the texture path's ImageReader (`setBufferCount ... Invalid argument`) while
/// playing fine on a SurfaceView. [first] stays owned by the caller either way.
Future<VideoPlayerController> startVideo(
  VideoPlayerController first,
  VideoPlayerController Function(VideoViewType viewType) rebuild,
) async {
  try {
    await first.initialize();
    return first;
  } catch (error) {
    debugPrint('INF video: ${first.viewType.name} failed to start: $error');
    if (!_canFallBack || first.viewType == VideoViewType.platformView) rethrow;
  }
  final second = rebuild(VideoViewType.platformView);
  try {
    await second.initialize();
  } catch (error) {
    debugPrint('INF video: platformView failed to start: $error');
    await second.dispose();
    rethrow;
  }
  Prefs.instance.setVideoSurfaceView();
  return second;
}

/// A video drawn to fill the box it is given, the way the poster it replaces was drawn.
///
/// The picture is cropped rather than letterboxed, so a feed cell that starts playing does not
/// change size under the finger. The box it fills is sized from [VideoPlayerValue.aspectRatio] by
/// the caller, so the crop is only what a mismatch between the poster and the stream needs.
class VideoCover extends StatelessWidget {
  const VideoCover({super.key, required this.controller});

  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final size = controller.value.size;
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: size.width > 0 ? size.width : 16,
          height: size.height > 0 ? size.height : 9,
          child: VideoPlayer(controller),
        ),
      ),
    );
  }
}
