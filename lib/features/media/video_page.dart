import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../core/api.dart';
import '../../core/error_text.dart';
import '../../core/haptics.dart';
import '../../core/image_url.dart';
import '../../core/layout.dart';
import '../../core/models.dart';
import '../../core/native.dart';
import '../../core/playback.dart';
import '../../core/prefs.dart';
import '../../core/share.dart';
import '../../core/temp_files.dart';
import '../../core/touches.dart';
import '../../core/video_session.dart';
import '../../core/video_surface.dart';
import '../../core/widgets/cast_sheet.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/covered_snapshot.dart';
import '../../core/widgets/popup_anchor.dart';
import '../../core/widgets/smart_image.dart';
import '../../core/widgets/status_actions.dart';
import 'ohos_hdr_view.dart';

class VideoPage extends StatefulWidget {
  const VideoPage({
    super.key,
    required this.url,
    this.coverUrl,
    this.statusId,
    this.hdrUrl,
    this.isHdr = false,
  });

  final String url;
  final String? coverUrl;
  final String? statusId;
  final String? hdrUrl;
  final bool isHdr;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

/// What a drag on the picture is doing, decided by where it starts and which way it first moves.
enum _Drag { none, seek, brightness, volume, dismiss }

class _VideoPageState extends State<VideoPage> with WidgetsBindingObserver {
  static final ThemeData _speedMenuTheme = ThemeData.dark(useMaterial3: true);

  bool get _wantHdr =>
      Prefs.instance.hdrDisplay && (Native.isAndroid || Native.isOhos || Native.isIOS);
  late bool _playingHdrStream = _wantHdr && widget.hdrUrl != null && widget.hdrUrl!.isNotEmpty;
  late String _url = _playingHdrStream ? widget.hdrUrl! : widget.url;
  bool _hdrHeld = false;
  bool _hdrFallbackTried = false;
  bool _refreshed = false;
  late VideoPlayerController _controller;

  /// The player went to [VideoSession] (the 缩小 button); this page no longer owns it.
  bool _handedOff = false;

  VideoPlayerController _newController(VideoViewType viewType) {
    final clean = secureUrl(_url);
    return VideoPlayerController.networkUrl(
      Uri.parse(clean),
      httpHeaders: weiboImageHeaders(clean),
      viewType: viewType,
      videoPlayerOptions: videoAudioOptions(),
    );
  }
  bool _ready = false;
  bool _error = false;
  bool _controls = true;
  bool _pip = false;
  bool _pipAvailable = false;
  bool _downloading = false;
  CancelToken? _downloadCancel;
  double _downloadProgress = 0;
  double _speed = 1;
  late final VideoSpeedBoostController _boost = VideoSpeedBoostController(onChanged: _refreshBoost);

  void _refreshBoost() {
    if (mounted) setState(() {});
  }

  /// Entered with the button; a phone turned sideways is shown the same way without it.
  bool _fullscreen = false;
  bool? _immersive;
  bool _orientationLocked = false;

  Timer? _hideTimer;
  Timer? _saveTimer;
  bool _wasPlaying = false;

  _Drag _drag = _Drag.none;
  double _dragDistance = 0;
  Duration _seekFrom = Duration.zero;
  Duration? _seekTarget;
  double _level = 0;
  double _levelFrom = 0;
  double? _brightness;
  double? _volume;
  bool _brightnessChanged = false;
  double _dismissDy = 0;

  Offset _doubleTapAt = Offset.zero;
  int _skipSeconds = 0;
  Timer? _skipTimer;

  Duration? _resumedFrom;
  Timer? _resumeTimer;
  ModalRoute<dynamic>? _route;
  bool _occluding = false;
  bool _startedInit = false;
  Future<bool>? _earlyRefresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final adopted = VideoSession.instance.takeForPage(_url);
    if (adopted != null) {
      // Already playing — the feed cell or the floating window had it. Carry on where it is.
      _controller = adopted..addListener(_onTick);
      _refreshed = true;
      _ready = true;
      _startedInit = true;
      _wasPlaying = adopted.value.isPlaying;
      Native.keepScreenOn(_wasPlaying);
      if (_wasPlaying) {
        _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _savePosition());
        _scheduleHide();
      }
      _loadDeviceControls();
      if (_wantHdr && !_playingHdrStream && widget.statusId != null) {
        unawaited(_upgradeAdoptedToHdr());
      }
    } else {
      _controller = _newController(preferredVideoView(hdr: _playingHdrStream))..addListener(_onTick);
      // If a cached URL is already expired, run the pure async HTTP refresh in parallel with the
      // opening fade so it finishes before ExoPlayer initializes.
      if (signedUrlExpired(_url, DateTime.now())) {
        _earlyRefresh = _refreshUrl();
      }
    }
    if (_playingHdrStream) _enableHdrWindow();
    Playback.instance.register(this, _pauseForOthers);
    // `takeForPage` released `VideoSession`'s ownership; claim it here when the adopted clip is
    // already playing, because `_wasPlaying` is already true and `_onTick` will not re-claim.
    if (adopted != null && _wasPlaying) Playback.instance.claim(this);
  }

  Future<void> _enableHdrWindow() async {
    final supported = await Native.isHdrSupported();
    if (!mounted || !supported || _hdrHeld) return;
    _hdrHeld = true;
    await Native.acquireHdr(this);
    if (mounted) setState(() {});
  }

  void _releaseHdrWindow() {
    if (!_hdrHeld) return;
    _hdrHeld = false;
    Native.releaseHdr(this);
  }

  void _loadDeviceControls() {
    Native.isPipAvailable().then((value) {
      if (mounted) setState(() => _pipAvailable = value);
    });
    Native.brightness().then((value) => _brightness = value);
    Native.volume().then((value) => _volume = value);
  }

  void _beginColdStart() {
    if (_startedInit || !mounted) return;
    _startedInit = true;
    _loadDeviceControls();
    _initialize(resume: true);
  }

  void _pauseForOthers() => _controller.pause();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!identical(route, _route)) {
      _route?.animation?.removeStatusListener(_onRouteStatus);
      _clearOcclusion();
      _route = route;
      route?.animation?.addStatusListener(_onRouteStatus);
    }
    _syncOcclusion();
    if (!_startedInit) {
      final anim = route?.animation;
      if (!(route?.offstage ?? false) && (anim == null || anim.isCompleted)) {
        // Defer creating ExoPlayer / MediaCodec until after the first frame draws the cover.
        WidgetsBinding.instance.addPostFrameCallback((_) => _beginColdStart());
      }
    }
  }

  void _onRouteStatus(AnimationStatus status) {
    _syncOcclusion();
    if (!_startedInit && status == AnimationStatus.completed && !(_route?.offstage ?? false)) {
      _beginColdStart();
    }
  }

  void _syncOcclusion() {
    final route = _route;
    final anim = route?.animation;
    final shouldOcclude = route != null &&
        !route.offstage &&
        !_pip &&
        _dismissDy == 0 &&
        (anim == null || anim.isCompleted);
    if (shouldOcclude == _occluding) return;
    _occluding = shouldOcclude;
    if (route != null) CoveredSnapshot.setOccluded(route, shouldOcclude);
  }

  void _clearOcclusion() {
    if (_occluding && _route != null) CoveredSnapshot.setOccluded(_route!, false);
    _occluding = false;
  }

  @override
  void dispose() {
    _route?.animation?.removeStatusListener(_onRouteStatus);
    _clearOcclusion();
    WidgetsBinding.instance.removeObserver(this);
    Playback.instance.release(this);
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    _skipTimer?.cancel();
    _resumeTimer?.cancel();
    _downloadCancel?.cancel();
    _boost.dispose();
    if (!_handedOff) {
      _savePosition();
      _controller.removeListener(_onTick);
      _controller.dispose();
    }
    Native.keepScreenOn(false);
    _releaseHdrWindow();
    if (_brightnessChanged) Native.setBrightness(-1);
    if (_immersive == true) SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (_orientationLocked) SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  void _swapController(VideoPlayerController next) {
    if (next == _controller) return;
    _controller.removeListener(_onTick);
    _controller.dispose();
    _controller = next..addListener(_onTick);
  }

  /// A list restored from disk, or simply left open a while, holds video addresses past their
  /// signature; the post fetched again carries fresh ones. Only once, so a video that fails for
  /// any other reason still ends on the error.
  Future<bool> _refreshUrl() async {
    final id = widget.statusId;
    if (_refreshed || id == null) return false;
    _refreshed = true;
    final status = await WeiboApi.instance.status(id).catchError((Object _) => null);
    final videos = [...?status?.media, ...?status?.repostOf?.media].where((m) => m.kind == MediaKind.video);
    final fresh = videos.where((m) => m.previewUrl == widget.coverUrl).firstOrNull ?? videos.firstOrNull;
    if (!mounted || fresh == null || fresh.url == _url) return false;
    _url = (_wantHdr && fresh.hdrUrl != null && fresh.hdrUrl!.isNotEmpty) ? fresh.hdrUrl! : fresh.url;
    _playingHdrStream = _wantHdr && fresh.hdrUrl != null && fresh.hdrUrl!.isNotEmpty && _url == fresh.hdrUrl;
    if (_playingHdrStream) {
      unawaited(_enableHdrWindow());
    } else {
      _releaseHdrWindow();
    }
    _swapController(_newController(preferredVideoView(hdr: _playingHdrStream)));
    return true;
  }

  Future<void> _checkWeiboComHdr() async {
    final id = widget.statusId;
    if (!_wantHdr || _playingHdrStream || id == null) return;
    final extra = await WeiboApi.instance.weiboComStatus(id).catchError((Object _) => null);
    if (!mounted || extra == null) return;
    final videos = [...extra.media, ...?extra.repostOf?.media].where((m) => m.kind == MediaKind.video);
    final matched = videos.where((m) => m.previewUrl == widget.coverUrl).firstOrNull ?? videos.firstOrNull;
    final hdrUrl = matched?.hdrUrl;
    if (hdrUrl != null && hdrUrl.isNotEmpty) {
      final surface = preferredVideoView(hdr: true);
      final needSwap = hdrUrl != _url || _controller.viewType != surface;
      _url = hdrUrl;
      _playingHdrStream = true;
      if (needSwap) _swapController(_newController(surface));
      unawaited(_enableHdrWindow());
    }
  }

  /// An inline feed player or floating window hands over an SDR controller; check `weibo.com`
  /// without interrupting playback unless a true HDR rendition is actually returned.
  Future<void> _upgradeAdoptedToHdr() async {
    final id = widget.statusId;
    if (!_wantHdr || _playingHdrStream || id == null) return;
    final extra = await WeiboApi.instance.weiboComStatus(id).catchError((Object _) => null);
    if (!mounted || _handedOff || extra == null) return;
    final videos = [...extra.media, ...?extra.repostOf?.media].where((m) => m.kind == MediaKind.video);
    final matched = videos.where((m) => m.previewUrl == widget.coverUrl).firstOrNull ?? videos.firstOrNull;
    final hdrUrl = matched?.hdrUrl;
    if (hdrUrl == null || hdrUrl.isEmpty) return;
    final surface = preferredVideoView(hdr: true);
    if (hdrUrl == _url && _controller.viewType == surface) {
      _playingHdrStream = true;
      unawaited(_enableHdrWindow());
      return;
    }
    final oldPos = _controller.value.position;
    final wasPlaying = _controller.value.isPlaying;
    final prevUrl = _url;
    _url = hdrUrl;
    final candidate = _newController(surface);
    VideoPlayerController started;
    try {
      started = await startVideo(candidate, _newController);
    } catch (_) {
      candidate.dispose();
      _url = prevUrl;
      return;
    }
    if (!mounted || _handedOff) {
      started.dispose();
      return;
    }
    if (oldPos > Duration.zero) await started.seekTo(oldPos);
    await started.setPlaybackSpeed(_speed);
    if (!mounted || _handedOff) {
      started.dispose();
      return;
    }
    _playingHdrStream = true;
    _swapController(started);
    unawaited(_enableHdrWindow());
    if (wasPlaying) await _controller.play();
    if (mounted) setState(() {});
  }

  Future<void> _initialize({bool resume = false}) async {
    final early = _earlyRefresh;
    if (early != null) {
      _earlyRefresh = null;
      await early;
    } else if (signedUrlExpired(_url, DateTime.now())) {
      await _refreshUrl();
    } else if (_wantHdr && !_playingHdrStream && !_hdrFallbackTried) {
      await _checkWeiboComHdr();
    }
    if (!mounted) return;
    final VideoPlayerController started;
    try {
      started = await startVideo(_controller, _newController);
    } catch (_) {
      if (_playingHdrStream && !_hdrFallbackTried) {
        _hdrFallbackTried = true;
        _playingHdrStream = false;
        _releaseHdrWindow();
        _url = widget.url;
        _swapController(_newController(preferredVideoView(hdr: false)));
        if (mounted) setState(() {});
        return _initialize(resume: resume);
      }
      if (await _refreshUrl()) return _initialize(resume: resume);
      if (mounted) setState(() => _error = true);
      return;
    }
    if (!mounted) {
      if (started != _controller) started.dispose();
      return;
    }
    _swapController(started);
    final saved = resume ? Prefs.instance.videoPosition(widget.url) : null;
    final duration = _controller.value.duration;
    if (saved != null && saved > const Duration(seconds: 3) && saved < duration - const Duration(seconds: 3)) {
      await _controller.seekTo(saved);
      if (!mounted) return;
      _resumedFrom = saved;
      _resumeTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _resumedFrom = null);
      });
    }
    setState(() => _ready = true);
    _controller.setLooping(false);
    Playback.instance.claim(this);
    _controller.play();
    _scheduleHide();
  }

  void _onTick() {
    final playing = _controller.value.isPlaying;
    if (playing == _wasPlaying) return;
    _wasPlaying = playing;
    if (playing) {
      Playback.instance.claim(this);
    } else {
      Playback.instance.paused(this);
    }
    Native.keepScreenOn(playing);
    _saveTimer?.cancel();
    if (playing) {
      _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _savePosition());
      _scheduleHide();
    } else {
      _savePosition();
      _hideTimer?.cancel();
      if (mounted && !_controls) setState(() => _controls = true);
    }
  }

  /// Short clips and ones watched to the end are forgotten rather than resumed.
  void _savePosition() {
    if (!_ready) return;
    Prefs.instance.setVideoPosition(_url, resumePointOf(_controller.value));
  }

  /// Hands the player to the floating window and leaves; the video keeps playing over the app.
  void _minimize() {
    if (!_ready || _handedOff) return;
    Haptic.toggleOn.play();
    _handedOff = true;
    // Handing the player over is handing over the sound with it: the page must stop being the
    // one that gets paused when the window claims playback, or it would pause the player it just
    // gave away.
    Playback.instance.release(this);
    _releaseHdrWindow();
    _savePosition();
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    _skipTimer?.cancel();
    _resumeTimer?.cancel();
    _controller.removeListener(_onTick);
    VideoSession.instance.adopt(
      _controller,
      VideoClip(url: _url, coverUrl: widget.coverUrl, statusId: widget.statusId),
    );
    Navigator.of(context).pop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_pip) {
        setState(() {
          _pip = false;
          _controls = true;
        });
        _syncOcclusion();
      }
    } else if (_pip) {
      _controller.play();
    } else if (state == AppLifecycleState.paused) {
      _savePosition();
    }
  }

  void _showControls() {
    if (!_controls) setState(() => _controls = true);
    _scheduleHide();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_controller.value.isPlaying) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _controller.value.isPlaying && _drag == _Drag.none) setState(() => _controls = false);
    });
  }

  void _syncImmersive(bool immersive) {
    if (_immersive == immersive) return;
    final first = _immersive == null;
    _immersive = immersive;
    if (first && !immersive) return;
    SystemChrome.setEnabledSystemUIMode(immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  }

  Future<void> _setFullscreen(bool on) async {
    final landscape = _ready && _controller.value.aspectRatio > 1.05;
    if (on) {
      if (landscape) {
        _orientationLocked = true;
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
    } else if (MediaQuery.sizeOf(context).shortestSide >= WindowClass.mediumWidth) {
      // A tablet is read either way up; leaving full screen hands rotation back to the user.
      if (_orientationLocked) await SystemChrome.setPreferredOrientations(const []);
      _orientationLocked = false;
    } else if (_orientationLocked || MediaQuery.orientationOf(context) == Orientation.landscape) {
      _orientationLocked = true;
      await SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    }
    if (mounted) setState(() => _fullscreen = on);
    _scheduleHide();
  }

  Future<void> _enterPip() async {
    if (!_ready) return;
    final ok = await Native.enterPip(aspectRatio: _controller.value.aspectRatio.clamp(0.42, 2.39));
    if (!mounted) return;
    if (ok) {
      setState(() => _pip = true);
      _syncOcclusion();
      _controller.play();
    } else {
      showMessage(context, '当前设备不支持小窗播放');
    }
  }

  Future<void> _share() async {
    await shareText(_url);
  }

  Future<void> _download() async {
    if (_downloading) return;
    if (_url.contains('.m3u8')) {
      showMessage(context, '流媒体地址暂不支持直接下载');
      return;
    }
    setState(() {
      _downloading = true;
      _downloadProgress = 0;
    });
    File? file;
    final cancel = CancelToken();
    _downloadCancel = cancel;
    try {
      final name = 'INF-video-${DateTime.now().millisecondsSinceEpoch}.mp4';
      file = await TempFiles.file(name);
      await WeiboApi.instance.downloadMedia(
        _url,
        file.path,
        cancelToken: cancel,
        onReceiveProgress: (received, total) {
          if (total > 0 && mounted) {
            setState(() => _downloadProgress = received / total);
          }
        },
      );
      final saved = await Native.saveVideoToGallery(file.path, name);
      if (!mounted) return;
      if (saved != null) {
        Haptic.success.play();
        showMessage(context, '已保存到相册：$saved');
      } else {
        await shareFile(file.path, mime: 'video/mp4');
      }
    } catch (error) {
      if (cancel.isCancelled) return;
      Haptic.error.play();
      if (mounted) showMessage(context, friendlyError(error));
    } finally {
      if (identical(_downloadCancel, cancel)) _downloadCancel = null;
      // The download exists for the gallery or the share sheet: tens of megabytes, and the cache
      // is for pictures.
      if (file != null) await TempFiles.delete(file.path);
      if (mounted) setState(() => _downloading = false);
    }
  }

  void _togglePlay() {
    setState(() {
      if (_controller.value.isPlaying) {
        _controller.pause();
      } else {
        if (_controller.value.isCompleted) _controller.seekTo(Duration.zero);
        _controller.play();
      }
    });
  }

  void _restart() {
    _resumeTimer?.cancel();
    setState(() => _resumedFrom = null);
    _controller.seekTo(Duration.zero);
    _controller.play();
  }

  void _onDoubleTap(Offset position, double width) {
    if (!_ready) return;
    final third = position.dx / width;
    if (third > 1 / 3 && third < 2 / 3) {
      _togglePlay();
      return;
    }
    final step = third <= 1 / 3 ? -10 : 10;
    if (_skipSeconds.sign != step.sign) _skipSeconds = 0;
    _skipSeconds += step;
    final value = _controller.value;
    final target = value.position + Duration(seconds: step);
    _controller.seekTo(target < Duration.zero ? Duration.zero : (target > value.duration ? value.duration : target));
    Haptic.toggleOn.play();
    _skipTimer?.cancel();
    _skipTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _skipSeconds = 0);
    });
    setState(() {});
  }

  void _onHorizontalStart(DragStartDetails details) {
    if (!_ready || Touches.multiTouch) return;
    _drag = _Drag.seek;
    _dragDistance = 0;
    _seekFrom = _controller.value.position;
    _seekTarget = _seekFrom;
    _hideTimer?.cancel();
    setState(() {});
  }

  /// A full swipe across the screen covers the whole clip, up to two minutes of a long one.
  void _onHorizontalUpdate(DragUpdateDetails details, double width) {
    if (_drag != _Drag.seek) return;
    _dragDistance += details.delta.dx;
    final duration = _controller.value.duration;
    final span = duration < const Duration(minutes: 2) ? duration : const Duration(minutes: 2);
    var target = _seekFrom + span * (_dragDistance / width);
    if (target < Duration.zero) target = Duration.zero;
    if (target > duration) target = duration;
    setState(() => _seekTarget = target);
  }

  void _onHorizontalEnd() {
    if (_drag != _Drag.seek) return;
    final target = _seekTarget;
    if (target != null && target != _seekFrom) {
      _controller.seekTo(target);
      if (!_controller.value.isPlaying && !_controller.value.isCompleted) _controller.play();
    }
    setState(() {
      _drag = _Drag.none;
      _seekTarget = null;
    });
    _scheduleHide();
  }

  void _onVerticalStart(DragStartDetails details, Size size) {
    if (Touches.multiTouch) return;
    final x = details.localPosition.dx / size.width;
    final immersive = _immersive ?? false;
    if (x < 1 / 3) {
      _drag = _Drag.brightness;
      _levelFrom = _brightness ?? 0.5;
    } else if (x > 2 / 3) {
      _drag = _Drag.volume;
      _levelFrom = _volume ?? 0.5;
      Native.volume().then((value) {
        if (value != null && _drag == _Drag.volume && _dragDistance == 0) _levelFrom = _level = value;
      });
    } else {
      _drag = immersive ? _Drag.none : _Drag.dismiss;
    }
    _level = _levelFrom;
    _dragDistance = 0;
    _hideTimer?.cancel();
    setState(() {});
  }

  void _onVerticalUpdate(DragUpdateDetails details, double height) {
    switch (_drag) {
      case _Drag.brightness || _Drag.volume:
        _dragDistance -= details.delta.dy;
        final level = (_levelFrom + _dragDistance / (height * 0.6)).clamp(0.0, 1.0);
        if (level == _level) return;
        setState(() => _level = level);
        if (_drag == _Drag.brightness) {
          _brightness = level;
          _brightnessChanged = true;
          Native.setBrightness(level);
        } else {
          _volume = level;
          Native.setVolume(level);
        }
      case _Drag.dismiss:
        setState(() => _dismissDy = (_dismissDy + details.delta.dy).clamp(0.0, double.infinity));
        _syncOcclusion();
      default:
        break;
    }
  }

  void _onVerticalEnd(DragEndDetails details) {
    if (_drag == _Drag.dismiss && (_dismissDy > 140 || (details.primaryVelocity ?? 0) > 900)) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _drag = _Drag.none;
      _dismissDy = 0;
    });
    _syncOcclusion();
    _scheduleHide();
  }

  String _format(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Widget? _hud() {
    if (_pip) return null;
    if (_drag == _Drag.seek && _seekTarget != null) {
      final delta = (_seekTarget! - _seekFrom).inSeconds;
      return _Hud(
        icon: delta < 0 ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded,
        label: '${_format(_seekTarget!)} / ${_format(_controller.value.duration)}',
        detail: '${delta < 0 ? '−' : '+'}${delta.abs()} 秒',
      );
    }
    if (_drag == _Drag.brightness) {
      return _Hud(icon: Icons.brightness_6_rounded, label: '亮度', level: _level);
    }
    if (_drag == _Drag.volume) {
      return _Hud(
        icon: _level == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
        label: '音量',
        level: _level,
      );
    }
    if (_skipSeconds != 0) {
      return _Hud(
        icon: _skipSeconds < 0 ? Icons.replay_10_rounded : Icons.forward_10_rounded,
        label: '${_skipSeconds < 0 ? '−' : '+'}${_skipSeconds.abs()} 秒',
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final immersive = !_pip && (_fullscreen || media.orientation == Orientation.landscape);
    _syncImmersive(immersive);
    final padding = media.padding;
    final barsVisible = !immersive || _controls;
    final dismiss = (_dismissDy / 600).clamp(0.0, 1.0);
    final hud = _hud();

    return PopScope(
      canPop: !_fullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _fullscreen) _setFullscreen(false);
      },
      child: Material(
        color: Colors.black.withValues(alpha: 1 - dismiss),
        child: Stack(
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = constraints.biggest;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (_controls) {
                        _hideTimer?.cancel();
                        setState(() => _controls = false);
                      } else {
                        _showControls();
                      }
                    },
                    onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
                    onDoubleTap: () => _onDoubleTap(_doubleTapAt, size.width),
                    onLongPressStart: (_) {
                      if (Touches.multiTouch || !_ready) return;
                      Haptic.longPress.play();
                      final speed = _boost.start();
                      _controller.setPlaybackSpeed(speed);
                    },
                    onLongPressMoveUpdate: (details) {
                      if (!_boost.holding) return;
                      if (_boost.update(details.offsetFromOrigin.dy)) {
                        Haptic.selection.play();
                      }
                    },
                    onLongPressEnd: (_) {
                      final result = _boost.end(baseSpeed: _speed);
                      if (result == null) return;
                      if (result.toggled) Haptic.selection.play();
                      _controller.setPlaybackSpeed(result.speed);
                    },
                    onLongPressCancel: () {
                      final speed = _boost.cancel(baseSpeed: _speed);
                      if (speed != null) _controller.setPlaybackSpeed(speed);
                    },
                    onHorizontalDragStart: _onHorizontalStart,
                    onHorizontalDragUpdate: (details) => _onHorizontalUpdate(details, size.width),
                    onHorizontalDragEnd: (_) => _onHorizontalEnd(),
                    onHorizontalDragCancel: _onHorizontalEnd,
                    onVerticalDragStart: (details) => _onVerticalStart(details, size),
                    onVerticalDragUpdate: (details) => _onVerticalUpdate(details, size.height),
                    onVerticalDragEnd: _onVerticalEnd,
                    child: Transform.translate(
                      offset: Offset(0, _dismissDy),
                      child: Transform.scale(
                        scale: 1 - dismiss * 0.4,
                        child: Center(
                          child: _ready
                              ? AspectRatio(
                                  aspectRatio: _controller.value.aspectRatio,
                                  child: Native.isOhos && !_pip && _playingHdrStream
                                      ? Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            VideoPlayer(_controller),
                                            OhosHdrVideoOverlay(controller: _controller),
                                          ],
                                        )
                                      : VideoPlayer(_controller),
                                )
                              : (widget.coverUrl != null && widget.coverUrl!.isNotEmpty
                                  ? SmartImage(url: widget.coverUrl, fit: BoxFit.contain, placeholderColor: Colors.black)
                                  : const SizedBox.shrink()),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_ready && !_pip && _dismissDy == 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: _controller,
                    builder: (context, value, child) => value.isBuffering && value.isPlaying && hud == null
                        ? const Center(child: CircularProgressIndicator(color: Colors.white70, strokeWidth: 2.4))
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
            if (hud != null) Positioned.fill(child: IgnorePointer(child: Center(child: hud))),
            if (_boost.pill case final pill? when !_pip && _dismissDy == 0)
              Positioned(
                top: padding.top + (barsVisible ? 52 : 12),
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: VideoSpeedBoostPill(
                      label: pill.label,
                      icon: pill.icon,
                      accent: pill.accent,
                    ),
                  ),
                ),
              ),
            if (!_ready && !_error && !_pip)
              const Center(child: CircularProgressIndicator(color: Colors.white)),
            if (_error && !_pip)
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('视频加载失败', style: TextStyle(color: Colors.white)),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _error = false;
                          _ready = false;
                          _swapController(_newController(preferredVideoView(hdr: _playingHdrStream)));
                        });
                        _initialize();
                      },
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            if (!_pip && _dismissDy == 0)
              Positioned(
                top: padding.top + 4,
                left: padding.left + 4,
                right: padding.right + 4,
                child: _Fade(
                  visible: barsVisible,
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => _fullscreen ? _setFullscreen(false) : Navigator.of(context).maybePop(),
                        icon: Icon(
                          _fullscreen ? Icons.arrow_back_rounded : Icons.close_rounded,
                          color: Colors.white,
                        ),
                      ),
                      if (_ready)
                        IconButton(
                          onPressed: _minimize,
                          icon: const Icon(Icons.close_fullscreen_rounded, color: Colors.white),
                          tooltip: '缩小播放',
                        ),
                      const Spacer(),
                      IconButton(
                        onPressed: () => showCastSheet(context, _url),
                        icon: const Icon(Icons.cast_rounded, color: Colors.white),
                        tooltip: '投屏',
                      ),
                      IconButton(
                        onPressed: _downloading ? null : _download,
                        icon: _downloading
                            ? SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  value: _downloadProgress > 0 ? _downloadProgress : null,
                                  strokeWidth: 2.2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.download_rounded, color: Colors.white),
                        tooltip: '下载',
                      ),
                      if (_pipAvailable)
                        IconButton(
                          onPressed: _enterPip,
                          icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white),
                          tooltip: '小窗播放',
                        ),
                      IconButton(
                        onPressed: _share,
                        icon: const Icon(Icons.ios_share_rounded, color: Colors.white),
                        tooltip: '分享',
                      ),
                    ],
                  ),
                ),
              ),
            if (_resumedFrom != null && !_pip && _dismissDy == 0)
              Positioned(
                left: padding.left + 16,
                bottom: padding.bottom + (_controls ? 92 : 24),
                child: _ResumePill(position: _format(_resumedFrom!), onRestart: _restart),
              ),
            if (_ready && !_pip && _dismissDy == 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _Fade(
                  visible: _controls,
                  child: Container(
                    padding: EdgeInsets.only(
                      left: padding.left + 8,
                      right: padding.right + 12,
                      bottom: padding.bottom + 8,
                      top: 20,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black.withValues(alpha: 0.62)],
                      ),
                    ),
                    child: ValueListenableBuilder<VideoPlayerValue>(
                      valueListenable: _controller,
                      builder: (context, value, child) {
                        final duration = value.duration.inMilliseconds.toDouble();
                        final position = value.position.inMilliseconds.toDouble().clamp(0.0, duration).toDouble();
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 2.5,
                                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                              ),
                              child: Slider(
                                value: duration <= 0 ? 0.0 : position,
                                max: duration <= 0 ? 1.0 : duration,
                                onChangeStart: (_) => _hideTimer?.cancel(),
                                onChanged: (value) {
                                  _controller.seekTo(Duration(milliseconds: value.round()));
                                },
                                onChangeEnd: (_) => _scheduleHide(),
                              ),
                            ),
                            Row(
                              children: [
                                IconButton(
                                  onPressed: _togglePlay,
                                  icon: Icon(
                                    value.isCompleted
                                        ? Icons.replay_rounded
                                        : (value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                                    color: Colors.white,
                                    size: 27,
                                  ),
                                ),
                                Text(
                                  '${_format(value.position)} / ${_format(value.duration)}',
                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                ),
                                if (_hdrHeld && _playingHdrStream) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      border: Border.all(color: Colors.white70, width: 0.9),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      'HDR',
                                      style: TextStyle(
                                        fontFamily: 'InfDisplay',
                                        color: Colors.white,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        height: 1.2,
                                      ),
                                    ),
                                  ),
                                ],
                                const Spacer(),
                                InfPopupAnchor<double>(
                                  originRadius: 14,
                                  menuWidth: 120,
                                  surface: (context, child, radius) => Material(
                                    color: const Color(0xE6202028),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: radius,
                                      side: BorderSide(color: Colors.white.withValues(alpha: 0.14), width: 0.6),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: Theme(
                                      data: _speedMenuTheme,
                                      child: child,
                                    ),
                                  ),
                                  onSelected: (speed) {
                                    _boost.clearLock();
                                    setState(() => _speed = speed);
                                    _controller.setPlaybackSpeed(speed);
                                  },
                                  actionsBuilder: (context) => [
                                    for (final speed in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0])
                                      StatusAction(
                                        label: '$speed×',
                                        checked: speed == (_boost.locked ? 2.0 : _speed),
                                        returns: speed,
                                      ),
                                  ],
                                  targetBuilder: (context, open) => Semantics(
                                    button: true,
                                    onTap: open,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                      child: InfPopupValueText(
                                        '${_boost.locked ? 2.0 : _speed}×',
                                        style: const TextStyle(color: Colors.white, fontSize: 12),
                                      ),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => _setFullscreen(!immersive),
                                  icon: Icon(
                                    immersive ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                                    color: Colors.white,
                                    size: 26,
                                  ),
                                  tooltip: immersive ? '退出全屏' : '全屏',
                                ),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Fade extends StatelessWidget {
  const _Fade({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: child,
      ),
    );
  }
}

/// State machine for long-press 2× speed playback with slide-down lock / unlock.
class VideoSpeedBoostController {
  VideoSpeedBoostController({this.onChanged, this.boostSpeed = 2.0, this.lockDragThreshold = 56.0});

  final VoidCallback? onChanged;
  final double boostSpeed;
  final double lockDragThreshold;

  bool holding = false;
  bool locked = false;
  bool armed = false;
  ({String label, IconData icon, bool accent})? _notice;
  Timer? _noticeTimer;

  ({String label, IconData icon, bool accent})? get pill {
    if (holding) {
      if (locked) {
        return armed
            ? (label: '松手解除锁定', icon: Icons.lock_open_rounded, accent: true)
            : (label: '2× 已锁定 · 下滑解除', icon: Icons.lock_rounded, accent: false);
      }
      return armed
          ? (label: '松手锁定 2×', icon: Icons.lock_rounded, accent: true)
          : (label: '2× · 下滑锁定', icon: Icons.fast_forward_rounded, accent: false);
    }
    if (_notice != null) return _notice;
    if (locked) {
      return (label: '2× 已锁定', icon: Icons.lock_rounded, accent: false);
    }
    return null;
  }

  double start() {
    _noticeTimer?.cancel();
    _notice = null;
    holding = true;
    armed = false;
    onChanged?.call();
    return boostSpeed;
  }

  /// Updates the vertical offset relative to where the long press started. Returns true when
  /// crossing the lock/unlock threshold so the caller can play a selection haptic.
  bool update(double offsetDy) {
    if (!holding) return false;
    final nextArmed = offsetDy >= lockDragThreshold;
    if (nextArmed == armed) return false;
    armed = nextArmed;
    onChanged?.call();
    return true;
  }

  /// Finishes a long press. Returns null if no long press was active.
  ({double speed, bool toggled})? end({required double baseSpeed}) {
    if (!holding) return null;
    final toggled = armed;
    holding = false;
    armed = false;
    if (toggled) {
      locked = !locked;
      _showNotice(
        locked
            ? (label: '已锁定 2×', icon: Icons.lock_rounded, accent: true)
            : (label: '已解除锁定', icon: Icons.lock_open_rounded, accent: false),
      );
    } else {
      onChanged?.call();
    }
    return (speed: locked ? boostSpeed : baseSpeed, toggled: toggled);
  }

  /// Cancels an interrupted long press without toggling the lock.
  double? cancel({required double baseSpeed}) {
    if (!holding) return null;
    holding = false;
    armed = false;
    onChanged?.call();
    return locked ? boostSpeed : baseSpeed;
  }

  void clearLock() {
    _noticeTimer?.cancel();
    _notice = null;
    final changed = holding || locked || armed;
    holding = false;
    locked = false;
    armed = false;
    if (changed) onChanged?.call();
  }

  void _showNotice(({String label, IconData icon, bool accent}) notice) {
    _noticeTimer?.cancel();
    _notice = notice;
    onChanged?.call();
    _noticeTimer = Timer(const Duration(milliseconds: 1400), () {
      _notice = null;
      onChanged?.call();
    });
  }

  void dispose() {
    _noticeTimer?.cancel();
    _notice = null;
  }
}

/// Compact top pill shown while holding down for 2× playback (or when 2× is locked), kept small
/// and away from the centre so the picture stays unobstructed.
class VideoSpeedBoostPill extends StatelessWidget {
  const VideoSpeedBoostPill({
    super.key,
    this.label = '2× 倍速播放中',
    this.icon = Icons.fast_forward_rounded,
    this.accent = false,
  });

  final String label;
  final IconData icon;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final tint = accent ? Colors.amber : Colors.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: accent ? 0.68 : 0.52),
        borderRadius: BorderRadius.circular(14),
        border: accent ? Border.all(color: Colors.amber.withValues(alpha: 0.7), width: 0.8) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: tint, size: 14),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontFamily: 'InfDisplay',
              color: tint,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// The feedback for a gesture on the picture: what it changes and to what.
class _Hud extends StatelessWidget {
  const _Hud({required this.icon, required this.label, this.detail, this.level});

  final IconData icon;
  final String label;
  final String? detail;
  final double? level;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  fontFamily: 'InfDisplay',
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (detail != null) ...[
            const SizedBox(height: 4),
            Text(detail!, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
          if (level != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: 140,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: level,
                  minHeight: 4,
                  color: Colors.white,
                  backgroundColor: Colors.white24,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ResumePill extends StatelessWidget {
  const _ResumePill({required this.position, required this.onRestart});

  final String position;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(left: 14, right: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.66),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('已从 $position 继续播放', style: const TextStyle(color: Colors.white, fontSize: 13)),
          TextButton(
            onPressed: onRestart,
            style: TextButton.styleFrom(foregroundColor: Colors.amber, visualDensity: VisualDensity.compact),
            child: const Text('从头播放'),
          ),
        ],
      ),
    );
  }
}
