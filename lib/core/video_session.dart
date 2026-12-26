import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import 'image_url.dart';
import 'models.dart';
import 'playback.dart';
import 'prefs.dart';
import 'video_surface.dart';

/// One video (or live stream) as the feed or the floating window knows it: enough to open it full
/// screen later, and to recognise the same clip again — [Prefs.videoKey] drops the signature that
/// changes each load.
@immutable
class VideoClip {
  const VideoClip({
    required this.url,
    this.coverUrl,
    this.statusId,
    this.liveId,
    this.liveSeed,
  });

  final String url;
  final String? coverUrl;
  final String? statusId;
  final String? liveId;
  final LiveRoomSummary? liveSeed;

  bool get isLiveStream => liveId != null && (liveSeed?.isReplay != true);

  String get key => liveId != null ? 'live:$liveId' : Prefs.videoKey(url);
}

/// Where the video that is not in the full-screen page is being shown.
enum VideoStage {
  /// Nothing is playing outside a page.
  none,

  /// Playing where it is in the feed, inside its own card.
  inline,

  /// Playing in the floating window over the app.
  mini,
}

/// Outcome of [VideoSession.playInline]: distinguishes an actual playback failure (where the cell
/// should fall back to opening the full-screen page) from cancellation (the reader tapped another
/// clip, opened the page themselves, or scrolled the card away).
enum InlineStartResult { started, cancelled, failed }

/// Where a video was left off, or null to start over: short clips and ones watched to the end are
/// forgotten rather than resumed. The page and the floating window both use this.
Duration? resumePointOf(VideoPlayerValue value) {
  final duration = value.duration;
  if (duration < const Duration(seconds: 15)) return null;
  final position = value.position;
  if (value.isCompleted || duration - position < const Duration(seconds: 3)) return null;
  return position < const Duration(seconds: 3) ? null : position;
}

/// The one player that lives outside a page.
///
/// The full-screen page owns its player while it is up. It can hand the player over — the 缩小
/// button — and then [VideoStage.mini] shows it floating over the app; a feed cell can also start
/// one right there, which is [VideoStage.inline]. In both cases the player, what it is playing and
/// the saving of its position belong here, so a cell that scrolls away or a window that is closed
/// has one owner to talk to.
///
/// Playback is claimed through [Playback] whether it is the page, a cell or the window, so an audio
/// card stops when a video starts and the other way round.
class VideoSession extends ChangeNotifier {
  VideoSession._() {
    Playback.instance.register(this, _pauseForOthers);
  }

  static final VideoSession instance = VideoSession._();

  VideoPlayerController? _controller;
  VideoClip? _clip;
  VideoStage _stage = VideoStage.none;
  Object? _cell;
  Timer? _saveTimer;

  /// Bumped by every start and every stop: an initialize that finishes after the reader moved on
  /// finds a different number and drops its player instead of showing up over something else.
  int _generation = 0;

  VideoPlayerController? get controller => _controller;
  VideoClip? get clip => _clip;
  VideoStage get stage => _stage;

  /// Whether the feed cell [cell] is the one playing here.
  bool playingIn(Object cell) => _stage == VideoStage.inline && identical(_cell, cell);

  VideoPlayerController _make(VideoClip clip, VideoViewType viewType) {
    final url = secureUrl(clip.url);
    return VideoPlayerController.networkUrl(
      Uri.parse(url),
      httpHeaders: weiboImageHeaders(url),
      viewType: viewType,
      videoPlayerOptions: videoAudioOptions(),
    );
  }

  /// Plays [clip] inside the feed cell [cell].
  Future<InlineStartResult> playInline(VideoClip clip, Object cell) async {
    if (playingIn(cell) && _controller != null) return InlineStartResult.started;
    close();
    final generation = ++_generation;
    final first = _make(clip, preferredVideoView());
    _controller = first;
    _clip = clip;
    _cell = cell;
    _stage = VideoStage.inline;
    _playbackClaimed();
    try {
      final started = await startVideo(first, (viewType) => _make(clip, viewType));
      if (generation != _generation) {
        if (!identical(started, first)) await started.dispose();
        return InlineStartResult.cancelled;
      }
      if (!identical(started, first)) {
        await first.dispose();
        _controller = started;
      }
      await _begin(started, clip);
      return InlineStartResult.started;
    } catch (error) {
      debugPrint('INF video: inline start failed: $error');
      if (generation != _generation) return InlineStartResult.cancelled;
      close();
      return InlineStartResult.failed;
    }
  }

  /// The feed cell went away; stop, if it is still the one playing here.
  void stopInline(Object cell) {
    if (playingIn(cell)) close();
  }

  /// The full page hands its player over (the 缩小 button): the floating window takes it from here.
  void adopt(VideoPlayerController controller, VideoClip clip) {
    close();
    _controller = controller..addListener(_onControllerTick);
    _clip = clip;
    _stage = VideoStage.mini;
    if (controller.value.isPlaying) {
      _playbackClaimed();
    } else {
      _changed();
    }
    _startSaving();
  }

  /// The full page takes the player back, or null when it is another video — that one is dropped.
  VideoPlayerController? takeForPage(String url) {
    final controller = _controller;
    final clip = _clip;
    if (controller == null || clip == null) return null;
    if (clip.liveId != null || clip.key != Prefs.videoKey(url)) {
      close();
      return null;
    }
    savePosition();
    _release();
    _changed();
    return controller;
  }

  /// Takes back a minimized live room controller matching [liveId] (regardless of selected quality).
  (VideoPlayerController, String)? takeLiveForPage(String liveId) {
    final controller = _controller;
    final clip = _clip;
    if (controller == null || clip == null) return null;
    if (clip.liveId != liveId) {
      close();
      return null;
    }
    final url = clip.url;
    savePosition();
    _release();
    _changed();
    return (controller, url);
  }

  /// Stops and lets the player go.
  void close() {
    final controller = _controller;
    if (controller != null) savePosition();
    _release();
    if (controller != null) {
      controller.dispose();
    }
    _changed();
  }

  /// Picks the video up again — from the feed cell or the floating window, after something else
  /// paused it.
  void play() {
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.isCompleted) controller.seekTo(Duration.zero);
    Playback.instance.claim(this);
    controller.play();
  }

  void pause() {
    _controller?.pause();
    Playback.instance.paused(this);
  }

  void _onControllerTick() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      if (!Playback.instance.holds(this)) Playback.instance.claim(this);
    } else if (Playback.instance.holds(this)) {
      Playback.instance.paused(this);
    }
  }

  /// What to remember of the video now playing, if anything.
  void savePosition() {
    final controller = _controller;
    final clip = _clip;
    if (controller == null || clip == null || !controller.value.isInitialized) return;
    if (clip.isLiveStream) return;
    final key = clip.liveId != null ? 'live-replay:${clip.liveId}' : clip.url;
    Prefs.instance.setVideoPosition(key, resumePointOf(controller.value));
  }

  Future<void> _begin(VideoPlayerController controller, VideoClip clip) async {
    controller.addListener(_onControllerTick);
    final saved = Prefs.instance.videoPosition(clip.url);
    final duration = controller.value.duration;
    if (saved != null && saved > const Duration(seconds: 3) && saved < duration - const Duration(seconds: 3)) {
      await controller.seekTo(saved);
    }
    await controller.setLooping(false);
    await controller.play();
    _startSaving();
    _changed();
  }

  void _startSaving() {
    _saveTimer?.cancel();
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => savePosition());
  }

  void _pauseForOthers() => _controller?.pause();

  void _playbackClaimed() {
    Playback.instance.claim(this);
    _changed();
  }

  /// Forgets the player and leaves whoever it belonged to to dispose it.
  void _release() {
    _generation++;
    _saveTimer?.cancel();
    _saveTimer = null;
    _controller?.removeListener(_onControllerTick);
    _controller = null;
    _clip = null;
    _cell = null;
    _stage = VideoStage.none;
    Playback.instance.release(this);
  }

  /// Listeners can be built in the middle of a frame — a page's `initState` takes the player back,
  /// a feed cell is being unmounted — and rebuilding them right then is a setState during build.
  void _changed() {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => notifyListeners());
    } else {
      notifyListeners();
    }
  }
}
