import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../core/api.dart';
import '../../core/comment_store.dart';
import '../../core/error_text.dart';
import '../../core/haptics.dart';
import '../../core/image_url.dart';
import '../../core/layout.dart';
import '../../core/models.dart';
import '../../core/motion.dart';
import '../../core/native.dart';
import '../../core/navigation.dart';
import '../../core/paging.dart';
import '../../core/playback.dart';
import '../../core/prefs.dart';
import '../../core/relation_store.dart';
import '../../core/share.dart';
import '../../core/status_store.dart';
import '../../core/video_session.dart';
import '../../core/video_surface.dart';
import '../../core/weibo_time.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/cast_sheet.dart';
import '../../core/widgets/comment_sheet.dart';
import '../../core/widgets/comment_tile.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/live_card.dart';
import '../../core/widgets/pager_tail.dart';
import '../../core/widgets/refresh.dart';
import '../../core/widgets/smart_image.dart';

/// Full-featured Weibo Live room:
/// - Vertical streams (`aspectRatio < 1`) on portrait phones open in an immersive full-screen
///   portrait layout; horizontal streams use a natural-ratio top player; wide screens split-pane.
/// - Reuses [VideoSession] for seamless in-app floating mini-window handoff and return.
/// - Gestures: left vertical drag brightness, right vertical drag volume, replay horizontal seek,
///   replay long-press 2× speed, screen lock, mute/unmute, and double-tap play/pause.
/// - Persisted danmaku settings (enabled/opacity/fontSize/speed/area), preferred quality, and
///   video fit (`cover`/`contain`), plus live watch history and replay resume position.
class LiveRoomPage extends StatefulWidget {
  const LiveRoomPage({super.key, required this.liveId, this.seed});

  final String liveId;
  final LiveRoomSummary? seed;

  @override
  State<LiveRoomPage> createState() => _LiveRoomPageState();
}

enum _DragKind { none, brightness, volume, seek }

class _LiveRoomPageState extends State<LiveRoomPage> with WidgetsBindingObserver {
  final math.Random _rng = math.Random();

  LiveRoom? _room;
  bool _loadingRoom = true;
  Object? _roomError;

  // Player state.
  VideoPlayerController? _controller;
  String? _currentUrl;
  String? _selectedQualityLabel = Prefs.instance.livePreferredQuality;
  int _qualityIndex = 0;
  bool _playerReady = false;
  bool _playerBuffering = false;
  bool _playerError = false;
  bool _triedDetailFallback = false;
  bool _handedOff = false;
  final Set<String> _failedUrls = {};
  double _speed = 1.0;
  bool _boosting = false;
  bool _muted = false;

  // Persisted view/danmaku preferences.
  bool _coverVideo = Prefs.instance.liveCoverVideo;
  bool _danmakuEnabled = Prefs.instance.liveDanmakuEnabled;
  double _danmakuOpacity = Prefs.instance.liveDanmakuOpacity;
  double _danmakuFontSize = Prefs.instance.liveDanmakuFontSize;
  double _danmakuSpeed = Prefs.instance.liveDanmakuSpeed;
  double _danmakuArea = Prefs.instance.liveDanmakuArea;

  // Chrome, lock & window state.
  bool _controls = true;
  bool _locked = false;
  bool _lockHint = false;
  bool _fullscreen = false;
  bool _pipAvailable = false;
  bool _inPip = false;
  bool _appResumed = true;
  bool _immersive = false;

  // Gesture HUD state.
  _DragKind _drag = _DragKind.none;
  double _dragDistance = 0;
  double _level = 0;
  double _levelFrom = 0;
  double? _brightness;
  double? _volume;
  bool _brightnessChanged = false;
  Duration _seekFrom = Duration.zero;
  Duration? _seekTarget;

  // Replay resume banner.
  Duration? _resumedFrom;
  Timer? _resumeTimer;

  // Timers.
  Timer? _hideTimer;
  Timer? _lockTimer;
  Timer? _saveTimer;
  Timer? _statusTimer;
  Timer? _commentsTimer;
  Timer? _countdownTimer;

  // Comments & associated post.
  PagingController<Comment>? _comments;
  String? _commentsMid;
  bool _autoRefreshComments = true;

  // Real-time flying danmaku queue controller.
  final GlobalKey<_LiveDanmakuLayerState> _danmakuKey = GlobalKey<_LiveDanmakuLayerState>();
  final Set<String> _seenDanmakuIds = {};
  final Set<String> _seenPendingIds = {};
  bool _seededDanmaku = false;

  String get _replayResumeKey => 'live-replay:${widget.liveId}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Playback.instance.register(this, _pauseForOtherPlayback);
    _adoptFromMiniIfMatching();
    _checkPip();
    _loadDeviceLevels();
    _loadRoom(keepCurrentStream: _controller != null);
  }

  void _adoptFromMiniIfMatching() {
    final adopted = VideoSession.instance.takeLiveForPage(widget.liveId);
    if (adopted == null) return;
    final (controller, url) = adopted;
    _controller = controller..addListener(_onPlayerTick);
    _currentUrl = url;
    _playerReady = controller.value.isInitialized;
    _playerBuffering = controller.value.isBuffering;
    _muted = controller.value.volume == 0;
    if (controller.value.isPlaying) {
      Playback.instance.claim(this);
      Native.keepScreenOn(true);
      _startSaveTimer();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hideTimer?.cancel();
    _lockTimer?.cancel();
    _saveTimer?.cancel();
    _resumeTimer?.cancel();
    _statusTimer?.cancel();
    _commentsTimer?.cancel();
    _countdownTimer?.cancel();
    if (_brightnessChanged) {
      Native.setBrightness(-1);
    }
    CommentStore.instance.revision.removeListener(_onCommentStoreRevision);
    _comments?.removeListener(_onCommentsChanged);
    _comments?.dispose();
    if (!_handedOff) {
      _saveReplayPosition();
      Playback.instance.release(this);
      Native.keepScreenOn(false);
      final controller = _controller;
      _controller = null;
      if (controller != null) {
        controller.removeListener(_onPlayerTick);
        controller.dispose();
      }
    }
    if (_immersive) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const []);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    _appResumed = resumed;
    if (!resumed) {
      _saveReplayPosition();
      _statusTimer?.cancel();
      _commentsTimer?.cancel();
      if (!_inPip) {
        Native.keepScreenOn(false);
      }
    } else {
      _inPip = false;
      _scheduleStatusPoll();
      _scheduleCommentsPoll();
      final controller = _controller;
      if (controller != null && controller.value.isPlaying) {
        Native.keepScreenOn(true);
      }
    }
  }

  Future<void> _loadDeviceLevels() async {
    final results = await Future.wait([Native.brightness(), Native.volume()]);
    if (!mounted) return;
    _brightness = results[0] ?? 0.5;
    _volume = results[1] ?? 0.5;
  }

  double get _effectiveAspectRatio {
    final controller = _controller;
    if (controller != null && _playerReady && controller.value.aspectRatio > 0) {
      return controller.value.aspectRatio;
    }
    return _room?.aspectRatio ?? widget.seed?.aspectRatio ?? 16 / 9;
  }

  bool _isPortraitStream(BuildContext context) {
    final wide = WindowClass.of(context).wide;
    final size = MediaQuery.sizeOf(context);
    final phonePortrait = !wide && size.height > size.width;
    return phonePortrait && _effectiveAspectRatio < 0.92;
  }

  Future<void> _checkPip() async {
    final available = await Native.isPipAvailable();
    if (!mounted) return;
    setState(() => _pipAvailable = available);
  }

  void _pauseForOtherPlayback() {
    final controller = _controller;
    if (controller != null && controller.value.isPlaying) {
      controller.pause();
    }
  }

  void _saveReplayPosition() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (!(_room?.isReplay ?? false)) return;
    Prefs.instance.setVideoPosition(_replayResumeKey, resumePointOf(controller.value));
  }

  void _startSaveTimer() {
    _saveTimer?.cancel();
    if (!(_room?.isReplay ?? false)) return;
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _saveReplayPosition());
  }

  void _minimizeToWindow() {
    final controller = _controller;
    final url = _currentUrl;
    if (controller == null || !_playerReady || url == null || _handedOff) return;
    Haptic.toggleOn.play();
    _handedOff = true;
    _saveReplayPosition();
    Playback.instance.release(this);
    _hideTimer?.cancel();
    _lockTimer?.cancel();
    _saveTimer?.cancel();
    _statusTimer?.cancel();
    _commentsTimer?.cancel();
    _countdownTimer?.cancel();
    controller.removeListener(_onPlayerTick);
    VideoSession.instance.adopt(
      controller,
      VideoClip(
        url: url,
        coverUrl: _displayCover(),
        liveId: widget.liveId,
        liveSeed: _room?.toSummary() ?? widget.seed,
      ),
    );
    Navigator.of(context).pop();
  }

  Future<void> _loadRoom({bool keepCurrentStream = false}) async {
    if (_room == null) {
      setState(() {
        _loadingRoom = true;
        _roomError = null;
      });
    }
    try {
      final room = await WeiboApi.instance.liveRoom(widget.liveId);
      if (!mounted) return;
      final previous = _room;
      setState(() {
        _room = room;
        _loadingRoom = false;
        _roomError = null;
      });

      unawaited(Prefs.instance.recordLiveHistory(room.toSummary()));
      _ensureComments(room.mid);
      _syncCountdown(room);
      _scheduleStatusPoll();
      _scheduleCommentsPoll();

      final urlToPlay = _pickUrlForRoom(room);
      if (keepCurrentStream && _controller != null) {
        if (room.isReplay) _startSaveTimer();
        // Sync quality badge to whatever URL the minimized controller is playing.
        if (_currentUrl != null && room.qualities.isNotEmpty) {
          final idx = room.qualities.indexWhere((q) => q.url == _currentUrl);
          if (idx >= 0) _qualityIndex = idx;
        }
        return;
      }
      if (urlToPlay != null) {
        final switching = _currentUrl != urlToPlay || previous?.status != room.status;
        if (switching) {
          await _startStream(urlToPlay);
        }
      } else if (_controller != null) {
        await _disposeController();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingRoom = false;
        if (_room == null) _roomError = error;
      });
    }
  }

  String? _pickUrlForRoom(LiveRoom room) {
    if (room.isPayRestricted || room.isScheduled) return null;
    if (room.isLive && room.qualities.isNotEmpty) {
      if (_selectedQualityLabel != null) {
        final idx = room.qualities.indexWhere((q) => q.label == _selectedQualityLabel);
        if (idx >= 0) {
          _qualityIndex = idx;
          return room.qualities[idx].url;
        }
      }
      _qualityIndex = 0;
      return room.qualities.first.url;
    }
    return room.playableUrl;
  }

  Future<void> _disposeController() async {
    final old = _controller;
    _controller = null;
    _currentUrl = null;
    _playerReady = false;
    _playerBuffering = false;
    _saveTimer?.cancel();
    Playback.instance.paused(this);
    Native.keepScreenOn(false);
    if (old != null) {
      old.removeListener(_onPlayerTick);
      await old.dispose();
    }
  }

  VideoPlayerController _newController(String url, VideoViewType viewType) {
    final clean = secureUrl(url);
    return VideoPlayerController.networkUrl(
      Uri.parse(clean),
      httpHeaders: weiboImageHeaders(clean),
      viewType: viewType,
      videoPlayerOptions: videoAudioOptions(),
    );
  }

  Future<void> _startStream(String url, {Duration? seekTo}) async {
    final previous = _controller;
    _controller = null;
    if (previous != null) {
      previous.removeListener(_onPlayerTick);
      unawaited(previous.dispose());
    }

    setState(() {
      _currentUrl = url;
      _playerReady = false;
      _playerBuffering = true;
      _playerError = false;
    });

    final first = _newController(url, preferredVideoView());
    try {
      final active = await startVideo(first, (viewType) => _newController(url, viewType));
      if (!mounted || _currentUrl != url) {
        await active.dispose();
        return;
      }
      if (!identical(active, first)) {
        await first.dispose();
      }
      active.addListener(_onPlayerTick);
      _controller = active;

      final isReplay = _room?.isReplay ?? false;
      Duration? target = seekTo;
      var showedResume = false;
      if (isReplay && (target == null || target <= Duration.zero)) {
        final saved = Prefs.instance.videoPosition(_replayResumeKey);
        final duration = active.value.duration;
        if (saved != null &&
            saved > const Duration(seconds: 3) &&
            duration > const Duration(seconds: 15) &&
            saved < duration - const Duration(seconds: 3)) {
          target = saved;
          showedResume = true;
        }
      }
      if (target != null && target > Duration.zero && isReplay) {
        await active.seekTo(target);
      }
      if (_muted) {
        await active.setVolume(0);
      }
      if (isReplay && _speed != 1.0) {
        await active.setPlaybackSpeed(_speed);
      }
      Playback.instance.claim(this);
      await active.play();
      Native.keepScreenOn(true);
      _startSaveTimer();
      if (!mounted) return;
      setState(() {
        _playerReady = true;
        _playerBuffering = false;
        _playerError = false;
        if (showedResume && target != null) {
          _resumedFrom = target;
          _resumeTimer?.cancel();
          _resumeTimer = Timer(const Duration(seconds: 3), () {
            if (mounted) setState(() => _resumedFrom = null);
          });
        }
      });
      _scheduleHideControls();
    } catch (error) {
      if (!identical(_controller, first)) {
        await first.dispose();
      }
      if (!mounted || _currentUrl != url) return;
      debugPrint('INF live: failed to play $url: $error');
      _failedUrls.add(url);
      await _tryFallbackAfterError();
    }
  }

  Future<void> _tryFallbackAfterError() async {
    final room = _room;
    if (room != null && room.isLive && room.qualities.isNotEmpty) {
      for (var i = 0; i < room.qualities.length; i++) {
        final candidate = room.qualities[i].url;
        if (!_failedUrls.contains(candidate)) {
          _qualityIndex = i;
          _selectedQualityLabel = room.qualities[i].label;
          if (mounted) showMessage(context, '已自动切换至 ${room.qualities[i].label}');
          await _startStream(candidate);
          return;
        }
      }
    }
    if (!_triedDetailFallback) {
      _triedDetailFallback = true;
      await _loadRoom(keepCurrentStream: false);
      return;
    }
    Playback.instance.paused(this);
    Native.keepScreenOn(false);
    setState(() {
      _playerReady = false;
      _playerBuffering = false;
      _playerError = true;
      _controls = true;
    });
  }

  void _onPlayerTick() {
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    final value = controller.value;
    final buffering = value.isBuffering;
    if (value.hasError && !_playerError) {
      final url = _currentUrl;
      if (url != null) _failedUrls.add(url);
      unawaited(_tryFallbackAfterError());
      return;
    }
    if (buffering != _playerBuffering) {
      _playerBuffering = buffering;
    }
    setState(() {});
  }

  void _scheduleHideControls() {
    _hideTimer?.cancel();
    if (!_controls || _locked) return;
    if (_isPortraitStream(context) && !_fullscreen) return;
    final playing = _controller?.value.isPlaying ?? false;
    if (!playing) return;
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && !_locked && (_controller?.value.isPlaying ?? false)) {
        setState(() => _controls = false);
      }
    });
  }

  void _toggleControls() {
    if (_locked) {
      _lockTimer?.cancel();
      setState(() => _lockHint = !_lockHint);
      if (_lockHint) {
        _lockTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _lockHint = false);
        });
      }
      return;
    }
    setState(() => _controls = !_controls);
    if (_controls) {
      _scheduleHideControls();
    } else {
      _hideTimer?.cancel();
    }
  }

  void _toggleLock() {
    Haptic.selection.play();
    _lockTimer?.cancel();
    setState(() {
      _locked = !_locked;
      _controls = !_locked;
      _lockHint = _locked;
    });
    if (_locked) {
      _hideTimer?.cancel();
      _lockTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _lockHint = false);
      });
    } else {
      _scheduleHideControls();
    }
  }

  void _toggleMute() {
    final controller = _controller;
    if (controller == null) return;
    Haptic.selection.play();
    final next = !_muted;
    setState(() => _muted = next);
    controller.setVolume(next ? 0 : 1);
  }

  void _togglePlayPause() {
    if (_locked) return;
    final controller = _controller;
    if (controller == null || !_playerReady) return;
    if (controller.value.isPlaying) {
      _saveReplayPosition();
      controller.pause();
      Playback.instance.paused(this);
      Native.keepScreenOn(false);
      _hideTimer?.cancel();
      setState(() => _controls = true);
    } else {
      Playback.instance.claim(this);
      controller.play();
      Native.keepScreenOn(true);
      _scheduleHideControls();
    }
  }

  void _toggleCoverVideo() {
    Haptic.selection.play();
    final next = !_coverVideo;
    setState(() => _coverVideo = next);
    Prefs.instance.setLiveCoverVideo(next);
  }

  void _toggleDanmaku() {
    Haptic.selection.play();
    final next = !_danmakuEnabled;
    setState(() => _danmakuEnabled = next);
    Prefs.instance.setLiveDanmakuEnabled(next);
    if (next) {
      final items = _comments?.items;
      if (items != null && items.isNotEmpty) {
        _enqueueDanmaku(items.take(8).toList().reversed, staggered: true);
      }
    } else {
      _danmakuKey.currentState?.clear();
    }
  }

  Future<void> _showDanmakuSettingsSheet() async {
    await showActionSheet<void>(
      context: context,
      // Solid in every style: frosted sheets over a live video surface re-render the backdrop every frame.
      frosted: false,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          final scheme = Theme.of(context).colorScheme;
          void update(VoidCallback fn) {
            setState(fn);
            setSheet(() {});
          }

          Widget areaChip(String label, double value) {
            final selected = (_danmakuArea - value).abs() < 0.05;
            return Expanded(
              child: ChoiceChip(
                label: Center(child: Text(label)),
                selected: selected,
                onSelected: (_) {
                  update(() => _danmakuArea = value);
                  Prefs.instance.setLiveDanmakuArea(value);
                },
              ),
            );
          }

          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text('弹幕设置', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const Spacer(),
                    TextButton(
                      onPressed: () {
                        update(() {
                          _danmakuEnabled = true;
                          _danmakuOpacity = 0.90;
                          _danmakuFontSize = 14.5;
                          _danmakuSpeed = 1.0;
                          _danmakuArea = 0.5;
                        });
                        Prefs.instance.setLiveDanmakuEnabled(true);
                        Prefs.instance.setLiveDanmakuOpacity(0.90);
                        Prefs.instance.setLiveDanmakuFontSize(14.5);
                        Prefs.instance.setLiveDanmakuSpeed(1.0);
                        Prefs.instance.setLiveDanmakuArea(0.5);
                      },
                      child: const Text('恢复默认'),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('开启滚动弹幕'),
                  value: _danmakuEnabled,
                  onChanged: (v) {
                    update(() => _danmakuEnabled = v);
                    Prefs.instance.setLiveDanmakuEnabled(v);
                    if (!v) _danmakuKey.currentState?.clear();
                  },
                ),
                const SizedBox(height: 4),
                Text('显示区域', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    areaChip('顶部 30%', 0.3),
                    const SizedBox(width: 8),
                    areaChip('半屏 50%', 0.5),
                    const SizedBox(width: 8),
                    areaChip('全屏 85%', 0.85),
                  ],
                ),
                const SizedBox(height: 12),
                _sliderRow(
                  context,
                  label: '透明度',
                  valueText: '${(_danmakuOpacity * 100).round()}%',
                  value: _danmakuOpacity,
                  min: 0.3,
                  max: 1.0,
                  onChanged: (v) {
                    update(() => _danmakuOpacity = v);
                    Prefs.instance.setLiveDanmakuOpacity(v);
                  },
                ),
                _sliderRow(
                  context,
                  label: '字号',
                  valueText: _danmakuFontSize.toStringAsFixed(1),
                  value: _danmakuFontSize,
                  min: 12.0,
                  max: 20.0,
                  onChanged: (v) {
                    update(() => _danmakuFontSize = v);
                    Prefs.instance.setLiveDanmakuFontSize(v);
                  },
                ),
                _sliderRow(
                  context,
                  label: '滚动速度',
                  valueText: '${_danmakuSpeed.toStringAsFixed(1)}×',
                  value: _danmakuSpeed,
                  min: 0.6,
                  max: 1.6,
                  onChanged: (v) {
                    update(() => _danmakuSpeed = v);
                    Prefs.instance.setLiveDanmakuSpeed(v);
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _sliderRow(
    BuildContext context, {
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        SizedBox(width: 66, child: Text(label, style: Theme.of(context).textTheme.bodyMedium)),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            valueText,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  // --- Gestures: brightness (left), volume (right), seek (horizontal on replay), long-press 2× ---

  void _onVerticalDragStart(DragStartDetails details, double width) {
    if (_locked || !_playerReady) return;
    _dragDistance = 0;
    if (details.localPosition.dx < width / 2) {
      _drag = _DragKind.brightness;
      _levelFrom = _brightness ?? 0.5;
      _level = _levelFrom;
    } else {
      _drag = _DragKind.volume;
      _levelFrom = _volume ?? 0.5;
      _level = _levelFrom;
    }
    setState(() {});
  }

  void _onVerticalDragUpdate(DragUpdateDetails details, double height) {
    if (_locked || (_drag != _DragKind.brightness && _drag != _DragKind.volume)) return;
    _dragDistance += details.primaryDelta ?? 0;
    final span = math.max(180.0, height * 0.65);
    final next = (_levelFrom - _dragDistance / span).clamp(0.0, 1.0);
    setState(() => _level = next);
    if (_drag == _DragKind.brightness) {
      _brightness = next;
      _brightnessChanged = true;
      Native.setBrightness(next);
    } else {
      _volume = next;
      _muted = next == 0;
      Native.setVolume(next);
      _controller?.setVolume(next > 0 ? 1 : 0);
    }
  }

  void _onVerticalDragEnd(DragEndDetails _) {
    if (_drag == _DragKind.brightness || _drag == _DragKind.volume) {
      setState(() => _drag = _DragKind.none);
    }
  }

  void _onHorizontalDragStart(DragStartDetails _) {
    if (_locked || !_playerReady || !(_room?.isReplay ?? false)) return;
    final controller = _controller;
    if (controller == null || controller.value.duration <= Duration.zero) return;
    _drag = _DragKind.seek;
    _dragDistance = 0;
    _seekFrom = controller.value.position;
    _seekTarget = _seekFrom;
    setState(() {});
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details, double width) {
    if (_drag != _DragKind.seek) return;
    final controller = _controller;
    if (controller == null) return;
    final duration = controller.value.duration;
    _dragDistance += details.primaryDelta ?? 0;
    final secondsDelta = (_dragDistance / math.max(200.0, width)) * math.min(duration.inSeconds, 300);
    final targetMs = (_seekFrom.inMilliseconds + secondsDelta * 1000)
        .round()
        .clamp(0, duration.inMilliseconds);
    setState(() => _seekTarget = Duration(milliseconds: targetMs));
  }

  void _onHorizontalDragEnd(DragEndDetails _) {
    if (_drag != _DragKind.seek) return;
    final target = _seekTarget;
    setState(() {
      _drag = _DragKind.none;
      _seekTarget = null;
    });
    if (target != null) {
      _controller?.seekTo(target);
      _saveReplayPosition();
    }
  }

  void _onLongPressStart(LongPressStartDetails _) {
    if (_locked || !_playerReady || !(_room?.isReplay ?? false)) return;
    final controller = _controller;
    if (controller == null || !controller.value.isPlaying) return;
    Haptic.longPress.play();
    setState(() => _boosting = true);
    controller.setPlaybackSpeed(2.0);
  }

  void _onLongPressEnd(LongPressEndDetails _) {
    if (!_boosting) return;
    setState(() => _boosting = false);
    _controller?.setPlaybackSpeed(_speed);
  }

  Widget _gestureOverlay(BuildContext context, double width, double height) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _toggleControls,
      onDoubleTap: _togglePlayPause,
      onVerticalDragStart: (d) => _onVerticalDragStart(d, width),
      onVerticalDragUpdate: (d) => _onVerticalDragUpdate(d, height),
      onVerticalDragEnd: _onVerticalDragEnd,
      onHorizontalDragStart: _onHorizontalDragStart,
      onHorizontalDragUpdate: (d) => _onHorizontalDragUpdate(d, width),
      onHorizontalDragEnd: _onHorizontalDragEnd,
      onLongPressStart: _onLongPressStart,
      onLongPressEnd: _onLongPressEnd,
    );
  }

  Widget _buildHudIndicators(BuildContext context) {
    final duration = _controller?.value.duration ?? Duration.zero;
    final topPad = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        if (_drag == _DragKind.brightness || _drag == _DragKind.volume)
          Center(
            child: _HudPill(
              icon: _drag == _DragKind.brightness
                  ? Icons.brightness_6_rounded
                  : (_level <= 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded),
              label: _drag == _DragKind.brightness
                  ? '亮度 ${(_level * 100).round()}%'
                  : '音量 ${(_level * 100).round()}%',
              progress: _level,
            ),
          ),
        if (_drag == _DragKind.seek && _seekTarget != null)
          Center(
            child: _HudPill(
              icon: _seekTarget! >= _seekFrom ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded,
              label: '${_formatClock(_seekTarget!)} / ${_formatClock(duration)}',
            ),
          ),
        if (_boosting)
          Positioned(
            top: topPad + 54,
            left: 0,
            right: 0,
            child: const Center(
              child: _HudBadge(label: '2× 快进中'),
            ),
          ),
        if (_resumedFrom != null)
          Positioned(
            bottom: 84,
            left: 16,
            child: _HudBadge(label: '已续播至 ${_formatClock(_resumedFrom!)}'),
          ),
        if (_locked && _lockHint)
          Center(
            child: Material(
              color: const Color(0x99000000),
              borderRadius: BorderRadius.circular(999),
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: _toggleLock,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_open_rounded, color: Colors.white, size: 19),
                      SizedBox(width: 6),
                      Text('点击解锁', style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _switchQuality(int index) async {
    final room = _room;
    if (room == null || index < 0 || index >= room.qualities.length) return;
    final q = room.qualities[index];
    if (q.url == _currentUrl) return;
    Haptic.selection.play();
    _qualityIndex = index;
    _selectedQualityLabel = q.label;
    await Prefs.instance.setLivePreferredQuality(q.label);
    if (mounted) showMessage(context, '已切换至 ${q.label}');
    await _startStream(q.url);
  }

  Future<void> _showQualitySheet() async {
    final room = _room;
    if (room == null || room.qualities.length <= 1) return;
    await showActionSheet<void>(
      context: context,
      frosted: false,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
            child: Text('清晰度', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
          for (var i = 0; i < room.qualities.length; i++)
            ListTile(
              title: Text(room.qualities[i].label),
              trailing: i == _qualityIndex
                  ? Icon(Icons.check_rounded, color: Theme.of(context).colorScheme.primary)
                  : null,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _switchQuality(i);
              },
            ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  Future<void> _showSpeedSheet() async {
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    await showActionSheet<void>(
      context: context,
      frosted: false,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
            child: Text('倍速播放', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
          for (final speed in speeds)
            ListTile(
              title: Text(speed == 1.0 ? '1.0× 正常' : '$speed×'),
              trailing: (_speed - speed).abs() < 0.01
                  ? Icon(Icons.check_rounded, color: Theme.of(context).colorScheme.primary)
                  : null,
              onTap: () {
                Navigator.of(sheetContext).pop();
                setState(() => _speed = speed);
                _controller?.setPlaybackSpeed(speed);
              },
            ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  void _setFullscreen(bool enter) {
    if (_fullscreen == enter) return;
    setState(() {
      _fullscreen = enter;
      _controls = !_locked;
    });
    _immersive = enter;
    if (enter) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (_effectiveAspectRatio >= 1) {
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const []);
    }
    _scheduleHideControls();
  }

  Future<void> _enterPip() async {
    final ratio = _effectiveAspectRatio.clamp(0.45, 2.35);
    _inPip = true;
    final ok = await Native.enterPip(aspectRatio: ratio);
    if (!ok) _inPip = false;
  }

  void _syncCountdown(LiveRoom room) {
    _countdownTimer?.cancel();
    if (!room.isScheduled || room.startTime == null) return;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final remaining = room.startTime!.difference(DateTime.now());
      if (remaining.isNegative) {
        _countdownTimer?.cancel();
        _loadRoom();
      } else {
        setState(() {});
      }
    });
  }

  void _scheduleStatusPoll() {
    _statusTimer?.cancel();
    final room = _room;
    if (!_appResumed || room == null || !room.isLive) return;
    // Matches Weibo PC live client cadence (12–15s with jitter).
    final delay = Duration(milliseconds: 12000 + _rng.nextInt(3000));
    _statusTimer = Timer(delay, () async {
      if (!mounted || !_appResumed) return;
      final status = await WeiboApi.instance.liveRoomStatus(widget.liveId);
      if (!mounted) return;
      if (status != null && _room != null) {
        final wasLive = _room!.isLive;
        setState(() {
          _room = _room!.copyWith(
            viewerCount: status.viewerCount ?? _room!.viewerCount,
            status: status.status == LiveStatus.unknown ? _room!.status : status.status,
          );
        });
        if (wasLive && status.status != LiveStatus.live && status.status != LiveStatus.unknown) {
          unawaited(_loadRoom(keepCurrentStream: false));
          return;
        }
      }
      _scheduleStatusPoll();
    });
  }

  void _ensureComments(String? mid) {
    if (mid == null || mid.isEmpty || _commentsMid == mid) return;
    _commentsMid = mid;
    _comments?.removeListener(_onCommentsChanged);
    _comments?.dispose();
    final pager = PagingController<Comment>(
      fetch: (cursor) => WeiboApi.instance.comments(mid, cursor, byTime: true),
      id: (comment) => comment.id,
      pageSize: 20,
    );
    pager.addListener(_onCommentsChanged);
    CommentStore.instance.revision.removeListener(_onCommentStoreRevision);
    CommentStore.instance.revision.addListener(_onCommentStoreRevision);
    _comments = pager;
    pager.refresh();
  }

  void _onCommentStoreRevision() {
    if (!mounted) return;
    final mid = _commentsMid;
    if (mid != null && _danmakuEnabled) {
      for (final comment in CommentStore.instance.pendingFor(mid)) {
        if (_seenPendingIds.add(comment.id)) {
          _danmakuKey.currentState?.enqueue(
            _DanmakuSeed(
              text: _cleanDanmakuText(comment.text),
              isSelf: true,
            ),
          );
        }
      }
    }
    setState(() {});
  }

  void _onCommentsChanged() {
    if (!mounted) return;
    final pager = _comments;
    final mid = _commentsMid;
    if (pager != null && mid != null && pager.items.isNotEmpty) {
      CommentStore.instance.settle(mid, loaded: pager.items);
      if (!_seededDanmaku) {
        _seededDanmaku = true;
        final initial = pager.items.take(10).toList().reversed;
        for (final c in initial) {
          _seenDanmakuIds.add(c.id);
        }
        if (_danmakuEnabled) {
          _enqueueDanmaku(initial, staggered: true);
        }
      } else {
        final fresh = <Comment>[];
        for (final c in pager.items.take(10)) {
          if (_seenDanmakuIds.add(c.id)) fresh.add(c);
        }
        if (fresh.isNotEmpty && _danmakuEnabled) {
          _enqueueDanmaku(fresh.reversed, staggered: true);
        }
      }
    }
    setState(() {});
  }

  String _cleanDanmakuText(String raw) => raw.replaceAll(RegExp(r'\s+'), ' ').trim();

  void _enqueueDanmaku(Iterable<Comment> comments, {bool staggered = false}) {
    final layer = _danmakuKey.currentState;
    if (layer == null) return;
    final seeds = <_DanmakuSeed>[
      for (final comment in comments)
        if (_cleanDanmakuText(comment.text).isNotEmpty)
          _DanmakuSeed(
            text: _cleanDanmakuText(comment.text),
            isSelf: false,
          ),
    ];
    if (seeds.isEmpty) return;
    if (!staggered) {
      for (final seed in seeds) {
        layer.enqueue(seed);
      }
    } else {
      layer.enqueueBatch(seeds);
    }
  }

  void _scheduleCommentsPoll() {
    _commentsTimer?.cancel();
    final room = _room;
    if (!_appResumed || !_autoRefreshComments || room == null || !room.isLive || _commentsMid == null) {
      return;
    }
    _commentsTimer = Timer(const Duration(seconds: 15), () async {
      if (!mounted || !_appResumed || !_autoRefreshComments) return;
      final mid = _commentsMid;
      final pager = _comments;
      if (mid != null && pager != null) {
        try {
          final page = await WeiboApi.instance.comments(mid, null, byTime: true);
          if (!mounted) return;
          final existing = pager.items.map((c) => c.id).toSet();
          final fresh = page.items.where((c) => !existing.contains(c.id)).toList();
          if (fresh.isNotEmpty) {
            await pager.refresh();
          }
        } catch (_) {
          // Quiet background poll.
        }
      }
      _scheduleCommentsPoll();
    });
  }

  Status _postStub(LiveRoom room) {
    final mid = room.mid ?? '';
    return Status(
      id: mid,
      author: room.host,
      text: room.title,
      createdAt: room.startTime ?? DateTime.now(),
      repostsCount: room.repostsCount,
      commentsCount: room.commentsCount,
      likesCount: room.attitudesCount,
      liked: room.liked,
    );
  }

  Future<void> _openComposer() async {
    final room = _room;
    final mid = room?.mid;
    if (room == null || mid == null || mid.isEmpty) {
      showMessage(context, '该直播间暂未关联可评论微博');
      return;
    }
    await showCommentSheet(
      context,
      status: _postStub(room),
      countOnPost: true,
    );
  }

  Future<void> _openCommentsSheet() async {
    final room = _room;
    final mid = _commentsMid;
    if (room == null || mid == null || mid.isEmpty) {
      showMessage(context, '该直播间暂未关联可评论微博');
      return;
    }
    await showActionSheet<void>(
      context: context,
      isScrollControlled: true,
      frosted: false,
      builder: (sheetContext) {
        final height = MediaQuery.sizeOf(sheetContext).height * 0.68;
        final scheme = Theme.of(sheetContext).colorScheme;
        return SizedBox(
          height: height,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 2, 8, 6),
                child: Row(
                  children: [
                    Text(
                      '直播评论',
                      style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (room.commentsCount > 0) ...[
                      const SizedBox(width: 8),
                      Text(
                        compactCount(room.commentsCount),
                        style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                      onPressed: () => _comments?.refresh(),
                      tooltip: '刷新评论',
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      tooltip: '关闭',
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(child: _buildCommentsPanel(sheetContext)),
              _buildComposerBar(sheetContext),
            ],
          ),
        );
      },
    );
  }

  Future<void> _toggleLike() async {
    final room = _room;
    final mid = room?.mid;
    if (room == null || mid == null || mid.isEmpty) {
      showMessage(context, '该直播间暂未关联微博');
      return;
    }
    final err = await StatusStore.instance.toggleLike(_postStub(room));
    if (!mounted) return;
    if (err != null) showMessage(context, err);
  }

  Future<void> _toggleFollow() async {
    final room = _room;
    if (room == null || room.host.id.isEmpty) return;
    final err = await RelationStore.instance.toggleFollowing(room.host);
    if (!mounted) return;
    if (err != null) showMessage(context, err);
  }

  Future<void> _showMoreMenu() async {
    final room = _room;
    final webUrl = room?.webUrl ?? 'https://weibo.com/l/wblive/p/show/${widget.liveId}';
    final appUrl = room?.appUrl ?? 'sinaweibo://wblive?live_id=${Uri.encodeQueryComponent(widget.liveId)}';
    final streamUrl = _currentUrl ?? room?.playableUrl;

    await showActionSheet<void>(
      context: context,
      frosted: false,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.tune_rounded),
            title: const Text('弹幕设置'),
            subtitle: Text(_danmakuEnabled ? '已开启 · ${(_danmakuOpacity * 100).round()}% 透明度' : '已关闭'),
            onTap: () {
              Navigator.of(sheetContext).pop();
              _showDanmakuSettingsSheet();
            },
          ),
          ListTile(
            leading: Icon(_coverVideo ? Icons.fit_screen_rounded : Icons.crop_free_rounded),
            title: Text(_coverVideo ? '画面切换为完整显示' : '画面切换为铺满屏幕'),
            onTap: () {
              Navigator.of(sheetContext).pop();
              _toggleCoverVideo();
            },
          ),
          if (_playerReady)
            ListTile(
              leading: const Icon(Icons.close_fullscreen_rounded),
              title: const Text('缩小为悬浮小窗'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _minimizeToWindow();
              },
            ),
          ListTile(
            leading: Icon(_locked ? Icons.lock_open_rounded : Icons.lock_outline_rounded),
            title: Text(_locked ? '解除防误触锁定' : '锁定屏幕防误触'),
            onTap: () {
              Navigator.of(sheetContext).pop();
              _toggleLock();
            },
          ),
          if (room?.mid != null && room!.mid!.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.article_outlined),
              title: const Text('查看关联微博'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                openStatus(context, statusId: room.mid!);
              },
            ),
          if (streamUrl != null && streamUrl.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.cast_rounded),
              title: const Text('投屏到电视'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                showCastSheet(context, streamUrl);
              },
            ),
          ListTile(
            leading: const Icon(Icons.share_outlined),
            title: const Text('分享直播间'),
            onTap: () {
              Navigator.of(sheetContext).pop();
              final title = room?.title ?? widget.seed?.title ?? '微博直播';
              shareText('$title $webUrl');
            },
          ),
          ListTile(
            leading: const Icon(Icons.link_rounded),
            title: const Text('复制直播间链接'),
            onTap: () async {
              Navigator.of(sheetContext).pop();
              await Clipboard.setData(ClipboardData(text: webUrl));
              Haptic.success.play();
              if (mounted) showMessage(context, '直播间链接已复制');
            },
          ),
          ListTile(
            leading: const Icon(Icons.open_in_new_rounded),
            title: const Text('在微博 App 打开'),
            onTap: () async {
              Navigator.of(sheetContext).pop();
              final opened = await Native.openUrl(appUrl);
              if (!opened && mounted) {
                await openWeb(context, webUrl);
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.public_rounded),
            title: const Text('用网页打开'),
            onTap: () {
              Navigator.of(sheetContext).pop();
              openWeb(context, webUrl);
            },
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  String _formatClock(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  String _displayTitle() => _room?.title ?? widget.seed?.title ?? '微博直播';
  String? _displayCover() => _room?.coverUrl ?? widget.seed?.coverUrl;
  LiveStatus _displayStatus() => _room?.status ?? widget.seed?.status ?? LiveStatus.unknown;
  User _displayHost() => _room?.host ?? widget.seed?.host ?? const User(id: '', screenName: '微博主播');

  @override
  Widget build(BuildContext context) {
    final room = _room;
    final mid = room?.mid;
    final wide = WindowClass.of(context).wide && !_fullscreen;
    final portraitImmersive = !_fullscreen && _isPortraitStream(context);

    return PopScope(
      canPop: !_fullscreen && !_locked,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_locked) {
          _toggleControls();
        } else if (_fullscreen) {
          _setFullscreen(false);
        }
      },
      child: Scaffold(
        backgroundColor: (_fullscreen || portraitImmersive) ? Colors.black : Theme.of(context).colorScheme.surface,
        body: _roomError != null && room == null
            ? _buildLoadError(context)
            : _fullscreen
                ? _buildPlayer(context, fullscreen: true)
                : portraitImmersive
                    ? _buildImmersivePortraitLayout(context, mid)
                    : wide
                        ? _buildWideLayout(context, mid)
                        : _buildPortraitHorizontalLayout(context, mid),
      ),
    );
  }

  Widget _buildLoadError(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(4, MediaQuery.paddingOf(context).top + 6, 8, 6),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              const Text('直播间', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ErrorView(error: _roomError, onRetry: _loadRoom),
            ),
          ),
        ),
      ],
    );
  }

  /// Full-screen vertical live experience for 9:16 portrait streams on phones.
  Widget _buildImmersivePortraitLayout(BuildContext context, String? mid) {
    final room = _room;
    final host = _displayHost();
    final status = _displayStatus();
    final cover = _displayCover();
    final controller = _controller;
    final padding = MediaQuery.paddingOf(context);
    final viewers = room?.viewerCount ?? widget.seed?.viewerCount;
    final qualityLabel = (room != null && room.qualities.isNotEmpty && _qualityIndex < room.qualities.length)
        ? room.qualities[_qualityIndex].label
        : null;
    final isReplay = room?.isReplay ?? false;
    final hasMid = mid != null && mid.isNotEmpty;
    final position = controller?.value.position ?? Duration.zero;
    final duration = controller?.value.duration ?? Duration.zero;

    return ColoredBox(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final danmakuHeight = math.max(96.0, (constraints.maxHeight - padding.top - 160) * _danmakuArea);
          return Stack(
            fit: StackFit.expand,
            children: [
              if (!_playerReady && cover != null && cover.isNotEmpty)
                SmartImage(url: cover, fit: BoxFit.cover),
              if (controller != null && _playerReady)
                _LiveVideoSurface(controller: controller, cover: _coverVideo),
              if (_playerBuffering && !_playerError && (room?.isLive == true || room?.isReplay == true || _loadingRoom))
                const Center(
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: CircularProgressIndicator(strokeWidth: 2.8, color: Colors.white),
                  ),
                ),
              Positioned.fill(
                child: _gestureOverlay(context, constraints.maxWidth, constraints.maxHeight),
              ),
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 150,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x9E000000), Color(0x00000000)],
                      ),
                    ),
                  ),
                ),
              ),
              const Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: 290,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xCC000000), Color(0x45000000), Color(0x00000000)],
                        stops: [0.0, 0.55, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
              ..._buildStateOverlays(room),
              Positioned(
                top: padding.top + 88,
                left: 0,
                right: 0,
                height: danmakuHeight,
                child: IgnorePointer(
                  child: _LiveDanmakuLayer(
                    key: _danmakuKey,
                    enabled: _danmakuEnabled,
                    opacity: _danmakuOpacity,
                    fontSize: _danmakuFontSize,
                    speed: _danmakuSpeed,
                    lanes: (_danmakuArea >= 0.75) ? 6 : 4,
                  ),
                ),
              ),
              _buildHudIndicators(context),
              AnimatedOpacity(
                opacity: _controls && !_locked ? 1 : 0,
                duration: InfMotion.scale(const Duration(milliseconds: 180)),
                child: IgnorePointer(
                  ignoring: !_controls || _locked,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned(
                        top: padding.top + 6,
                        left: 6,
                        right: 6,
                        child: Row(
                          children: [
                            _circleIconBtn(
                              icon: Icons.arrow_back_rounded,
                              tooltip: '返回',
                              onTap: () => Navigator.of(context).maybePop(),
                            ),
                            if (_playerReady) ...[
                              const SizedBox(width: 5),
                              _circleIconBtn(
                                icon: Icons.close_fullscreen_rounded,
                                tooltip: '缩小播放',
                                onTap: _minimizeToWindow,
                              ),
                            ],
                            const SizedBox(width: 6),
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
                                decoration: BoxDecoration(
                                  color: const Color(0x66000000),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: const Color(0x26FFFFFF), width: 0.6),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    GestureDetector(
                                      onTap: host.id.isNotEmpty ? () => openUser(context, host.id) : null,
                                      child: Avatar(
                                        url: host.avatarUrl,
                                        size: 32,
                                        verifiedBadge: host.verifiedBadge,
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    Flexible(
                                      child: GestureDetector(
                                        onTap: host.id.isNotEmpty ? () => openUser(context, host.id) : null,
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              host.screenName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w700,
                                                height: 1.15,
                                              ),
                                            ),
                                            Text(
                                              [
                                                status.label,
                                                if (viewers != null && viewers > 0) '${compactCount(viewers)}看过',
                                              ].join(' · '),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(color: Colors.white70, fontSize: 10.5, height: 1.2),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (host.id.isNotEmpty) ...[
                                      const SizedBox(width: 8),
                                      ListenableBuilder(
                                        listenable: RelationStore.instance,
                                        builder: (context, _) {
                                          final following = RelationStore.instance.following(host);
                                          return GestureDetector(
                                            onTap: _toggleFollow,
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                              decoration: BoxDecoration(
                                                color: following
                                                    ? const Color(0x4DFFFFFF)
                                                    : Theme.of(context).colorScheme.primary,
                                                borderRadius: BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                following ? '已关注' : '关注',
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            _circleIconBtn(
                              icon: _danmakuEnabled ? Icons.subtitles_rounded : Icons.subtitles_off_outlined,
                              tooltip: _danmakuEnabled ? '弹幕开（长按设置）' : '弹幕关（长按设置）',
                              active: _danmakuEnabled,
                              onTap: _toggleDanmaku,
                              onLongPress: _showDanmakuSettingsSheet,
                            ),
                            const SizedBox(width: 4),
                            _circleIconBtn(
                              icon: Icons.more_vert_rounded,
                              tooltip: '更多',
                              onTap: _showMoreMenu,
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        top: padding.top + 56,
                        left: 14,
                        right: 76,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              LiveStatusBadge(status: status, compact: true),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  _displayTitle(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        right: 10,
                        bottom: padding.bottom + (isReplay ? 108 : 74),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (hasMid)
                              AnimatedBuilder(
                                animation: StatusStore.instance.of([mid]),
                                builder: (context, _) {
                                  final effective = StatusStore.instance.apply(_postStub(room!));
                                  return _railAction(
                                    icon: effective.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                    color: effective.liked ? const Color(0xFFFF5252) : Colors.white,
                                    label: effective.likesCount > 0 ? compactCount(effective.likesCount) : '赞',
                                    onTap: _toggleLike,
                                  );
                                },
                              ),
                            if (hasMid) ...[
                              const SizedBox(height: 12),
                              _railAction(
                                icon: Icons.chat_bubble_outline_rounded,
                                label: (room?.commentsCount ?? 0) > 0 ? compactCount(room!.commentsCount) : '评论',
                                onTap: _openCommentsSheet,
                              ),
                            ],
                            const SizedBox(height: 12),
                            _railAction(
                              icon: _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                              label: _muted ? '已静音' : '声音',
                              onTap: _toggleMute,
                            ),
                            if (qualityLabel != null && (room?.qualities.length ?? 0) > 1) ...[
                              const SizedBox(height: 12),
                              _railAction(
                                icon: Icons.high_quality_rounded,
                                label: qualityLabel,
                                onTap: _showQualitySheet,
                              ),
                            ],
                            const SizedBox(height: 12),
                            _railAction(
                              icon: _coverVideo ? Icons.fit_screen_rounded : Icons.crop_free_rounded,
                              label: _coverVideo ? '完整' : '铺满',
                              onTap: _toggleCoverVideo,
                            ),
                            const SizedBox(height: 12),
                            _railAction(
                              icon: Icons.lock_outline_rounded,
                              label: '锁屏',
                              onTap: _toggleLock,
                            ),
                            if (_pipAvailable) ...[
                              const SizedBox(height: 12),
                              _railAction(
                                icon: Icons.picture_in_picture_alt_rounded,
                                label: '小窗',
                                onTap: _enterPip,
                              ),
                            ],
                            if (_currentUrl != null) ...[
                              const SizedBox(height: 12),
                              _railAction(
                                icon: Icons.cast_rounded,
                                label: '投屏',
                                onTap: () => showCastSheet(context, _currentUrl!),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Positioned(
                        left: 12,
                        right: 76,
                        bottom: padding.bottom + (isReplay ? 104 : 66),
                        child: _buildFloatingCommentStream(context),
                      ),
                      if (isReplay && duration.inMilliseconds > 0)
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: padding.bottom + 56,
                          child: Row(
                            children: [
                              Text(_formatClock(position), style: const TextStyle(color: Colors.white, fontSize: 11)),
                              Expanded(
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    trackHeight: 2.4,
                                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
                                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
                                  ),
                                  child: Slider(
                                    value: position.inMilliseconds.clamp(0, duration.inMilliseconds).toDouble(),
                                    max: duration.inMilliseconds.toDouble(),
                                    activeColor: Colors.white,
                                    inactiveColor: Colors.white30,
                                    onChanged: (v) => controller?.seekTo(Duration(milliseconds: v.round())),
                                    onChangeEnd: (_) => _saveReplayPosition(),
                                  ),
                                ),
                              ),
                              Text(_formatClock(duration), style: const TextStyle(color: Colors.white, fontSize: 11)),
                              TextButton(
                                onPressed: _showSpeedSheet,
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 6),
                                  minimumSize: Size.zero,
                                ),
                                child: Text(_speed == 1.0 ? '倍速' : '$_speed×', style: const TextStyle(fontSize: 11.5)),
                              ),
                            ],
                          ),
                        ),
                      Positioned(
                        left: 12,
                        right: 10,
                        bottom: padding.bottom + 10,
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: hasMid ? _openComposer : null,
                                borderRadius: BorderRadius.circular(999),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: const Color(0x66000000),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: const Color(0x2EFFFFFF), width: 0.6),
                                  ),
                                  child: Text(
                                    hasMid ? '发一条弹幕或评论…' : '暂无关联评论区',
                                    style: const TextStyle(color: Colors.white70, fontSize: 13.5),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (room?.isLive == true)
                              _circleIconBtn(
                                icon: Icons.refresh_rounded,
                                tooltip: '刷新直播流',
                                onTap: _currentUrl == null ? null : () => _startStream(_currentUrl!),
                              ),
                            const SizedBox(width: 6),
                            _circleIconBtn(
                              icon: Icons.share_outlined,
                              tooltip: '分享与更多',
                              onTap: _showMoreMenu,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFloatingCommentStream(BuildContext context) {
    final mid = _commentsMid;
    if (mid == null || mid.isEmpty) return const SizedBox.shrink();
    final pager = _comments;
    final pending = CommentStore.instance.pendingFor(mid);
    final loaded = (pager?.items ?? const <Comment>[])
        .where((c) => !CommentStore.instance.isDeleted(c.id))
        .take(5)
        .toList();
    final preview = [...pending, ...loaded].take(5).toList().reversed.toList();
    if (preview.isEmpty) return const SizedBox.shrink();

    return GestureDetector(
      onTap: _openCommentsSheet,
      child: ShaderMask(
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.white, Colors.white],
          stops: [0.0, 0.25, 1.0],
        ).createShader(bounds),
        blendMode: BlendMode.dstIn,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 168),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final comment in preview)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                    decoration: BoxDecoration(
                      color: const Color(0x66000000),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: RichText(
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      text: TextSpan(
                        style: const TextStyle(fontSize: 12.5, height: 1.25),
                        children: [
                          TextSpan(
                            text: '${comment.author.screenName}：',
                            style: const TextStyle(
                              color: Color(0xFFFFD54F),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          TextSpan(
                            text: _cleanDanmakuText(comment.text),
                            style: const TextStyle(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _circleIconBtn({
    required IconData icon,
    required String tooltip,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
    bool active = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? const Color(0x66FFFFFF) : const Color(0x52000000),
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(icon, color: Colors.white, size: 19),
          ),
        ),
      ),
    );
  }

  Widget _railAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color color = Colors.white,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: const BoxDecoration(
              color: Color(0x52000000),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 21),
          ),
          const SizedBox(height: 2.5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPortraitHorizontalLayout(BuildContext context, String? mid) {
    final topInset = MediaQuery.paddingOf(context).top;
    final aspect = _effectiveAspectRatio.clamp(1.25, 2.0);
    return Column(
      children: [
        Container(color: Colors.black, height: topInset),
        AspectRatio(
          aspectRatio: aspect,
          child: _buildPlayer(context, fullscreen: false),
        ),
        _buildHostAndActions(context, mid),
        const Divider(height: 1),
        Expanded(child: _buildCommentsPanel(context)),
        _buildComposerBar(context),
      ],
    );
  }

  Widget _buildWideLayout(BuildContext context, String? mid) {
    final topInset = MediaQuery.paddingOf(context).top;
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 3,
          child: Container(
            color: Colors.black,
            padding: EdgeInsets.only(top: topInset),
            child: Column(
              children: [
                Expanded(child: _buildPlayer(context, fullscreen: false)),
                Container(
                  color: scheme.surface,
                  child: _buildHostAndActions(context, mid),
                ),
              ],
            ),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          flex: 2,
          child: Padding(
            padding: EdgeInsets.only(top: topInset),
            child: Column(
              children: [
                Expanded(child: _buildCommentsPanel(context)),
                _buildComposerBar(context),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildStateOverlays(LiveRoom? room) {
    if (room != null && room.isPayRestricted) {
      return [
        _buildOverlayMessage(
          icon: Icons.lock_outline_rounded,
          title: '付费或受限直播',
          subtitle: '该直播需要在微博 App 中购票或验证权限后观看',
          actionLabel: '在微博打开',
          onAction: () => Native.openUrl(room.appUrl),
        ),
      ];
    }
    if (room != null && room.isScheduled) {
      return [_buildScheduledOverlay(room)];
    }
    if (room != null && room.isEnded && !room.hasReplay) {
      return [
        _buildOverlayMessage(
          icon: Icons.videocam_off_outlined,
          title: '直播已结束',
          subtitle: '主播暂未开启回放，仍可浏览下方评论与关联微博',
          actionLabel: room.mid != null && room.mid!.isNotEmpty ? '查看微博' : null,
          onAction: room.mid != null && room.mid!.isNotEmpty ? () => openStatus(context, statusId: room.mid!) : null,
        ),
      ];
    }
    if (_playerError) {
      return [
        _buildOverlayMessage(
          icon: Icons.error_outline_rounded,
          title: '播放失败',
          subtitle: '直播流暂不可用或网络波动',
          actionLabel: '重试',
          onAction: () {
            _failedUrls.clear();
            _triedDetailFallback = false;
            _loadRoom();
          },
        ),
      ];
    }
    return const [];
  }

  Widget _buildPlayer(BuildContext context, {required bool fullscreen}) {
    final room = _room;
    final controller = _controller;
    final status = _displayStatus();
    final cover = _displayCover();

    return ColoredBox(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final danmakuTop = fullscreen ? 48.0 : 34.0;
          final danmakuAvail = math.max(80.0, constraints.maxHeight - danmakuTop - 42);
          final danmakuHeight = danmakuAvail * _danmakuArea;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (!_playerReady && cover != null && cover.isNotEmpty)
                SmartImage(url: cover, fit: BoxFit.cover),
              if (controller != null && _playerReady)
                _LiveVideoSurface(
                  controller: controller,
                  cover: fullscreen ? false : _coverVideo && _effectiveAspectRatio >= 1,
                ),
              if (_playerBuffering && !_playerError && (room?.isLive == true || room?.isReplay == true || _loadingRoom))
                const Center(
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: CircularProgressIndicator(strokeWidth: 2.8, color: Colors.white),
                  ),
                ),
              Positioned.fill(
                child: _gestureOverlay(context, constraints.maxWidth, constraints.maxHeight),
              ),
              ..._buildStateOverlays(room),
              Positioned(
                top: danmakuTop,
                left: 0,
                right: 0,
                height: danmakuHeight,
                child: IgnorePointer(
                  child: _LiveDanmakuLayer(
                    key: _danmakuKey,
                    enabled: _danmakuEnabled,
                    opacity: _danmakuOpacity,
                    fontSize: _danmakuFontSize,
                    speed: _danmakuSpeed,
                    lanes: fullscreen ? (_danmakuArea >= 0.75 ? 8 : 5) : 3,
                  ),
                ),
              ),
              _buildHudIndicators(context),
              AnimatedOpacity(
                opacity: _controls && !_locked ? 1 : 0,
                duration: InfMotion.scale(const Duration(milliseconds: 180)),
                child: IgnorePointer(
                  ignoring: !_controls || _locked,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildTopChrome(context, status, fullscreen),
                      _buildBottomChrome(context, fullscreen),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildScheduledOverlay(LiveRoom room) {
    String countdown = '即将开播';
    if (room.startTime != null) {
      final diff = room.startTime!.difference(DateTime.now());
      if (diff.isNegative) {
        countdown = '正在准备开播…';
      } else {
        final d = diff.inDays;
        final h = diff.inHours % 24;
        final m = diff.inMinutes % 60;
        final s = diff.inSeconds % 60;
        countdown = d > 0 ? '$d天 $h时 $m分 $s秒' : '$h时 $m分 $s秒';
      }
    }
    return _buildOverlayMessage(
      icon: Icons.schedule_rounded,
      title: '尚未开播',
      subtitle: '预计开播倒计时：$countdown',
      actionLabel: '刷新状态',
      onAction: _loadRoom,
    );
  }

  Widget _buildOverlayMessage({
    required IconData icon,
    required String title,
    required String subtitle,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return ColoredBox(
      color: const Color(0xAA000000),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 36),
              const SizedBox(height: 10),
              Text(
                title,
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 14),
                FilledButton.tonal(
                  onPressed: onAction,
                  child: Text(actionLabel),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopChrome(BuildContext context, LiveStatus status, bool fullscreen) {
    final viewers = _room?.viewerCount ?? widget.seed?.viewerCount;
    final topPad = fullscreen ? MediaQuery.paddingOf(context).top : 0.0;
    return Align(
      alignment: Alignment.topCenter,
      child: Container(
        padding: EdgeInsets.fromLTRB(4, topPad + 4, 4, 18),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xB8000000), Color(0x00000000)],
          ),
        ),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
              onPressed: () {
                if (fullscreen) {
                  _setFullscreen(false);
                } else {
                  Navigator.of(context).maybePop();
                }
              },
              tooltip: fullscreen ? '退出全屏' : '返回',
            ),
            if (_playerReady && !fullscreen)
              IconButton(
                icon: const Icon(Icons.close_fullscreen_rounded, color: Colors.white, size: 20),
                onPressed: _minimizeToWindow,
                tooltip: '缩小播放',
              ),
            LiveStatusBadge(status: status, compact: true),
            if (viewers != null && viewers > 0) ...[
              const SizedBox(width: 8),
              Text(
                '${compactCount(viewers)} 人看过',
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
              ),
            ],
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _displayTitle(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.lock_outline_rounded, color: Colors.white, size: 20),
              onPressed: _toggleLock,
              tooltip: '锁定屏幕',
            ),
            if (_pipAvailable)
              IconButton(
                icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white, size: 21),
                onPressed: _enterPip,
                tooltip: '画中画',
              ),
            IconButton(
              icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
              onPressed: _showMoreMenu,
              tooltip: '更多',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomChrome(BuildContext context, bool fullscreen) {
    final room = _room;
    final controller = _controller;
    final playing = controller?.value.isPlaying ?? false;
    final isReplay = room?.isReplay ?? false;
    final position = controller?.value.position ?? Duration.zero;
    final duration = controller?.value.duration ?? Duration.zero;
    final bottomPad = fullscreen ? MediaQuery.paddingOf(context).bottom : 0.0;
    final qualityLabel = (room != null && room.qualities.isNotEmpty && _qualityIndex < room.qualities.length)
        ? room.qualities[_qualityIndex].label
        : null;

    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        padding: EdgeInsets.fromLTRB(6, 18, 6, bottomPad + 4),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xC2000000), Color(0x00000000)],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isReplay && duration.inMilliseconds > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Text(
                      _formatClock(position),
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 2.5,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                        ),
                        child: Slider(
                          value: position.inMilliseconds.clamp(0, duration.inMilliseconds).toDouble(),
                          max: duration.inMilliseconds.toDouble(),
                          activeColor: Colors.white,
                          inactiveColor: Colors.white30,
                          onChanged: (value) {
                            controller?.seekTo(Duration(milliseconds: value.round()));
                          },
                          onChangeEnd: (_) => _saveReplayPosition(),
                        ),
                      ),
                    ),
                    Text(
                      _formatClock(duration),
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ],
                ),
              ),
            Row(
              children: [
                IconButton(
                  icon: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                  onPressed: _playerReady ? _togglePlayPause : null,
                  tooltip: playing ? '暂停' : '播放',
                ),
                IconButton(
                  icon: Icon(
                    _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  onPressed: _playerReady ? _toggleMute : null,
                  tooltip: _muted ? '取消静音' : '静音',
                ),
                if (room?.isLive == true)
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, color: Colors.white, size: 20),
                    onPressed: _currentUrl == null ? null : () => _startStream(_currentUrl!),
                    tooltip: '刷新直播流',
                  ),
                IconButton(
                  icon: Icon(
                    _danmakuEnabled ? Icons.subtitles_rounded : Icons.subtitles_off_outlined,
                    color: _danmakuEnabled ? Colors.white : Colors.white60,
                    size: 20,
                  ),
                  onPressed: _toggleDanmaku,
                  tooltip: _danmakuEnabled ? '关闭弹幕' : '开启弹幕',
                ),
                IconButton(
                  icon: const Icon(Icons.tune_rounded, color: Colors.white70, size: 19),
                  onPressed: _showDanmakuSettingsSheet,
                  tooltip: '弹幕设置',
                ),
                const Spacer(),
                if (isReplay)
                  TextButton(
                    onPressed: _showSpeedSheet,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                    ),
                    child: Text(_speed == 1.0 ? '倍速' : '$_speed×', style: const TextStyle(fontSize: 12.5)),
                  ),
                if (qualityLabel != null && (room?.qualities.length ?? 0) > 1)
                  TextButton(
                    onPressed: _showQualitySheet,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                    ),
                    child: Text(qualityLabel, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ),
                if (_currentUrl != null)
                  IconButton(
                    icon: const Icon(Icons.cast_rounded, color: Colors.white, size: 20),
                    onPressed: () => showCastSheet(context, _currentUrl!),
                    tooltip: '投屏',
                  ),
                IconButton(
                  icon: Icon(
                    fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                    color: Colors.white,
                    size: 23,
                  ),
                  onPressed: () => _setFullscreen(!fullscreen),
                  tooltip: fullscreen ? '退出全屏' : '全屏',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHostAndActions(BuildContext context, String? mid) {
    final scheme = Theme.of(context).colorScheme;
    final host = _displayHost();
    final room = _room;
    final hasMid = mid != null && mid.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: host.id.isNotEmpty ? () => openUser(context, host.id) : null,
                child: Avatar(
                  url: host.avatarUrl,
                  size: 40,
                  verifiedBadge: host.verifiedBadge,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  onTap: host.id.isNotEmpty ? () => openUser(context, host.id) : null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        host.screenName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (room?.verifiedReason != null && room!.verifiedReason!.isNotEmpty)
                            room.verifiedReason!
                          else if (host.followersCount > 0)
                            '${compactCount(host.followersCount)} 粉丝',
                          if ((room?.viewerCount ?? 0) > 0)
                            '${compactCount(room!.viewerCount!)} 看过',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
              if (host.id.isNotEmpty)
                ListenableBuilder(
                  listenable: RelationStore.instance,
                  builder: (context, _) {
                    final following = RelationStore.instance.following(host);
                    return following
                        ? OutlinedButton(
                            onPressed: _toggleFollow,
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                            ),
                            child: const Text('已关注'),
                          )
                        : FilledButton(
                            onPressed: _toggleFollow,
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                            ),
                            child: const Text('关注'),
                          );
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (hasMid)
                AnimatedBuilder(
                  animation: StatusStore.instance.of([mid]),
                  builder: (context, _) {
                    final effective = StatusStore.instance.apply(_postStub(room!));
                    return TextButton.icon(
                      onPressed: _toggleLike,
                      icon: Icon(
                        effective.liked ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
                        size: 18,
                        color: effective.liked ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                      label: Text(
                        effective.likesCount > 0 ? compactCount(effective.likesCount) : '点赞',
                        style: TextStyle(
                          color: effective.liked ? scheme.primary : scheme.onSurfaceVariant,
                        ),
                      ),
                    );
                  },
                ),
              if (hasMid)
                TextButton.icon(
                  onPressed: () => openStatus(context, statusId: mid),
                  icon: Icon(Icons.article_outlined, size: 18, color: scheme.onSurfaceVariant),
                  label: Text('原微博', style: TextStyle(color: scheme.onSurfaceVariant)),
                ),
              const Spacer(),
              if (room != null && room.isLive && hasMid)
                TextButton.icon(
                  onPressed: () {
                    setState(() => _autoRefreshComments = !_autoRefreshComments);
                    _scheduleCommentsPoll();
                  },
                  icon: Icon(
                    _autoRefreshComments ? Icons.sync_rounded : Icons.sync_disabled_rounded,
                    size: 17,
                    color: _autoRefreshComments ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  label: Text(
                    _autoRefreshComments ? '自动刷新' : '已暂停',
                    style: TextStyle(
                      fontSize: 12,
                      color: _autoRefreshComments ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCommentsPanel(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final room = _room;
    final pager = _comments;
    final mid = _commentsMid;

    if (room == null && _loadingRoom) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    if (mid == null || mid.isEmpty || pager == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '该直播间暂未关联可展示的微博评论',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      );
    }

    final pending = CommentStore.instance.pendingFor(mid);
    final loaded = pager.items.where((c) => !CommentStore.instance.isDeleted(c.id)).toList();
    final combined = [...pending, ...loaded];
    final post = _postStub(room!);

    if (pager.error != null && combined.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: ErrorView(error: pager.error, onRetry: pager.refresh),
        ),
      );
    }
    if (pager.loading && combined.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }

    return InfRefreshIndicator(
      onRefresh: pager.refresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.pixels >= notification.metrics.maxScrollExtent - 280) {
            pager.loadMore();
          }
          return false;
        },
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 12),
          itemCount: combined.isEmpty ? 1 : combined.length + 1,
          itemBuilder: (context, index) {
            if (combined.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Center(
                  child: Text(
                    '还没有评论，来说两句吧',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              );
            }
            if (index == combined.length) {
              return PagerTail(pager);
            }
            final isPending = index < pending.length;
            final comment = combined[index];
            return CommentTile(
              comment: comment,
              postAuthorId: room.host.id,
              awaitable: isPending,
              onOpenUser: (uid) => openUser(context, uid),
              onOpenTopic: (topic) => openTopic(context, topic),
              onOpenUrl: (url) => openLink(context, url),
              onOpenFloor: () => openCommentFloor(context, status: post, root: comment),
              onReply: (anchor) => showCommentSheet(
                context,
                anchor: anchor,
                status: post,
                commentId: comment.id,
                replyToName: comment.author.screenName,
                replyToText: comment.text,
              ),
              onOpenImage: (images, i, heroTag) => openImage(
                context,
                media: images,
                index: i,
                heroTag: heroTag,
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildComposerBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final canComment = _room?.mid != null && _room!.mid!.isNotEmpty;
    return Container(
      padding: EdgeInsets.fromLTRB(14, 8, 14, bottomInset + 8),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.35))),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: canComment ? _openComposer : null,
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  canComment ? '发一条弹幕或评论…' : '暂无关联评论区',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            onPressed: _showMoreMenu,
            icon: const Icon(Icons.share_outlined),
            tooltip: '分享与更多',
          ),
        ],
      ),
    );
  }
}

class _HudPill extends StatelessWidget {
  const _HudPill({required this.icon, required this.label, this.progress});

  final IconData icon;
  final String label;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xB8000000),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 19),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          if (progress != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: 112,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress!.clamp(0.0, 1.0),
                  minHeight: 3,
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

class _HudBadge extends StatelessWidget {
  const _HudBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xAA000000),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _LiveVideoSurface extends StatelessWidget {
  const _LiveVideoSurface({required this.controller, required this.cover});

  final VideoPlayerController controller;
  final bool cover;

  @override
  Widget build(BuildContext context) {
    final size = controller.value.size;
    final w = size.width > 0 ? size.width : 16.0;
    final h = size.height > 0 ? size.height : 9.0;
    if (cover) {
      return SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(width: w, height: h, child: VideoPlayer(controller)),
        ),
      );
    }
    return Center(
      child: AspectRatio(
        aspectRatio: controller.value.aspectRatio > 0 ? controller.value.aspectRatio : (w / h),
        child: VideoPlayer(controller),
      ),
    );
  }
}

class _DanmakuSeed {
  const _DanmakuSeed({required this.text, required this.isSelf});

  final String text;
  final bool isSelf;
}

class _FlyingDanmaku {
  _FlyingDanmaku({
    required this.id,
    required this.text,
    required this.isSelf,
    required this.lane,
    required this.startSec,
    required this.durationSec,
    required this.textWidth,
  });

  final int id;
  final String text;
  final bool isSelf;
  final int lane;
  final double startSec;
  final double durationSec;
  final double textWidth;
}

/// Smooth multi-lane right-to-left flying danmaku engine driven by a single [Ticker].
class _LiveDanmakuLayer extends StatefulWidget {
  const _LiveDanmakuLayer({
    super.key,
    required this.enabled,
    this.opacity = 0.9,
    this.fontSize = 14.5,
    this.speed = 1.0,
    this.lanes = 4,
  });

  final bool enabled;
  final double opacity;
  final double fontSize;
  final double speed;
  final int lanes;

  @override
  State<_LiveDanmakuLayer> createState() => _LiveDanmakuLayerState();
}

class _LiveDanmakuLayerState extends State<_LiveDanmakuLayer> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  double _clockSec = 0;
  double _viewportWidth = 360;
  int _nextId = 0;
  int _cursorLane = 0;
  final List<_FlyingDanmaku> _active = [];
  final List<_DanmakuSeed> _pendingQueue = [];
  double _nextDequeueSec = 0;

  TextStyle get _textStyle => TextStyle(
        color: Colors.white.withValues(alpha: widget.opacity.clamp(0.3, 1.0)),
        fontSize: widget.fontSize,
        fontWeight: FontWeight.w600,
        height: 1.2,
        shadows: [
          Shadow(color: Colors.black.withValues(alpha: widget.opacity * 0.85), offset: const Offset(1, 0), blurRadius: 2),
          Shadow(color: Colors.black.withValues(alpha: widget.opacity * 0.85), offset: const Offset(-1, 0), blurRadius: 2),
          Shadow(color: Colors.black.withValues(alpha: widget.opacity * 0.85), offset: const Offset(0, 1), blurRadius: 2),
          Shadow(color: Colors.black.withValues(alpha: widget.opacity * 0.85), offset: const Offset(0, -1), blurRadius: 2),
        ],
      );

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void clear() {
    _active.clear();
    _pendingQueue.clear();
    if (mounted) setState(() {});
  }

  void enqueue(_DanmakuSeed seed) {
    if (!widget.enabled || seed.text.isEmpty) return;
    _spawn(seed);
  }

  void enqueueBatch(List<_DanmakuSeed> seeds) {
    if (!widget.enabled || seeds.isEmpty) return;
    _pendingQueue.addAll(seeds.where((s) => s.text.isNotEmpty));
    while (_pendingQueue.length > 24) {
      _pendingQueue.removeAt(0);
    }
    if (_nextDequeueSec < _clockSec) _nextDequeueSec = _clockSec;
  }

  void _onTick(Duration elapsed) {
    _clockSec = elapsed.inMicroseconds / 1000000.0;
    if (!widget.enabled) {
      if (_active.isNotEmpty || _pendingQueue.isNotEmpty) {
        clear();
      }
      return;
    }
    if (_pendingQueue.isNotEmpty && _clockSec >= _nextDequeueSec) {
      _spawn(_pendingQueue.removeAt(0));
      _nextDequeueSec = _clockSec + (0.95 / widget.speed.clamp(0.6, 1.6));
    }
    if (_active.isEmpty) return;
    _active.removeWhere((item) => _clockSec - item.startSec >= item.durationSec);
    if (mounted) setState(() {});
  }

  double _measureText(String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: _textStyle),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    return painter.width + 18;
  }

  int _pickLane(double textWidth, double durationSec) {
    final lanes = math.max(1, widget.lanes);
    for (var offset = 0; offset < lanes; offset++) {
      final lane = (_cursorLane + offset) % lanes;
      final inLane = _active.where((item) => item.lane == lane);
      var blocked = false;
      for (final item in inLane) {
        final t = (_clockSec - item.startSec) / item.durationSec;
        final totalTravel = _viewportWidth + item.textWidth;
        final rightEdge = _viewportWidth - t * totalTravel + item.textWidth;
        if (rightEdge > _viewportWidth - 28) {
          blocked = true;
          break;
        }
      }
      if (!blocked) {
        _cursorLane = (lane + 1) % lanes;
        return lane;
      }
    }
    final fallback = _cursorLane % lanes;
    _cursorLane = (_cursorLane + 1) % lanes;
    return fallback;
  }

  void _spawn(_DanmakuSeed seed) {
    final width = _measureText(seed.text);
    final baseDuration = 6.2 + math.min(2.8, width / 180.0);
    final duration = baseDuration / widget.speed.clamp(0.6, 1.6);
    final lane = _pickLane(width, duration);
    _active.add(_FlyingDanmaku(
      id: _nextId++,
      text: seed.text,
      isSelf: seed.isSelf,
      lane: lane,
      startSec: _clockSec,
      durationSec: duration,
      textWidth: width,
    ));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox.shrink();
    final style = _textStyle;
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewportWidth = constraints.maxWidth > 0 ? constraints.maxWidth : 360;
        final lanes = math.max(1, widget.lanes);
        final laneHeight = math.min(widget.fontSize * 1.9, math.max(24.0, constraints.maxHeight / lanes));

        return ClipRect(
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              for (final item in _active)
                Builder(
                  key: ValueKey(item.id),
                  builder: (_) {
                    final progress = ((_clockSec - item.startSec) / item.durationSec).clamp(0.0, 1.0);
                    final x = _viewportWidth - progress * (_viewportWidth + item.textWidth);
                    final y = item.lane * laneHeight;
                    return Positioned(
                      left: 0,
                      top: y,
                      child: Transform.translate(
                        offset: Offset(x, 0),
                        child: item.isSelf
                            ? Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: widget.opacity * 0.45),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: Theme.of(context).colorScheme.primary.withValues(alpha: widget.opacity),
                                    width: 1.0,
                                  ),
                                ),
                                child: Text(item.text, maxLines: 1, style: style),
                              )
                            : Text(item.text, maxLines: 1, style: style),
                      ),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}
