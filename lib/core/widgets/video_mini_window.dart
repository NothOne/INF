import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../haptics.dart';
import '../layout.dart';
import '../motion.dart';
import '../navigation.dart';
import '../prefs.dart';
import '../video_session.dart';
import '../video_surface.dart';

/// How far above the bottom edge the shell's bar reaches; the window starts above it.
const double _dockClearance = 66;

const double _gap = 12;

/// The room the floating window may use: [padding] keeps it clear of the system bars, [dock]
/// of the shell's bottom bar.
class _Room {
  const _Room(this.area, this.left, this.right, this.top, this.bottom);

  final Size area;
  final double left;
  final double right;
  final double top;
  final double bottom;

  double get spanY => math.max(0, bottom - top);

  /// The top-left corner for a snap side ([x] below 0.5 is the left one) and a height fraction.
  Offset at(double x, double y) => Offset(x < 0.5 ? left : right, top + spanY * y.clamp(0.0, 1.0));
}

_Room _roomFor(Size area, Size window, EdgeInsets padding, double dock) {
  final left = padding.left + _gap;
  final top = padding.top + _gap;
  return _Room(
    area,
    left,
    math.max(left, area.width - padding.right - _gap - window.width),
    top,
    math.max(top, area.height - padding.bottom - dock - _gap - window.height),
  );
}

/// Where the floating window's top-left corner goes, in the space it has.
///
/// [x] and [y] are fractions: below 0.5 snaps to the left edge, above it to the right one, and
/// [y] places the window between the top and the bottom of the room it has. Pure, so the drag and
/// snap can be tested without a player.
Offset videoMiniSpot({
  required Size area,
  required Size window,
  required double x,
  required double y,
  required EdgeInsets padding,
  double dock = 0,
}) => _roomFor(area, window, padding, dock).at(x, y);

/// The video the reader minimised, floating over the app while they keep reading.
///
/// It lives above the navigator (see `app.dart`), so it stays put as pages open and close; the
/// player belongs to [VideoSession]. Drag it anywhere, let go and it snaps to the nearer side;
/// tapping the picture goes back to the full page.
class VideoMiniWindow extends StatefulWidget {
  const VideoMiniWindow({super.key});

  @override
  State<VideoMiniWindow> createState() => _VideoMiniWindowState();
}

class _VideoMiniWindowState extends State<VideoMiniWindow> with WidgetsBindingObserver {
  /// Which side it is on and how far down, as fractions; kept on disk across runs.
  late double _x = Prefs.instance.videoMiniX;
  late double _y = Prefs.instance.videoMiniY;

  /// Top-left while a finger is on it; null when it is sitting at its snapped place.
  Offset? _drag;
  _Room? _room;
  Size _window = Size.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// There is no window on screen to control once the app is in the background, so it stops
  /// instead of talking to a home screen it is not part of (system PiP is what plays there).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) VideoSession.instance.pause();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: VideoSession.instance,
      builder: (context, _) {
        final session = VideoSession.instance;
        final controller = session.controller;
        final clip = session.clip;
        if (session.stage != VideoStage.mini || controller == null || clip == null) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final aspect = controller.value.aspectRatio.clamp(0.56, 2.4);
            final width = math.min(aspect < 1 ? 132.0 : 208.0, constraints.maxWidth * 0.5);
            final size = Size(width, width / aspect);
            final room = _roomFor(
              constraints.biggest,
              size,
              MediaQuery.paddingOf(context),
              WindowClass.of(context).wide ? 0 : _dockClearance,
            );
            _room = room;
            _window = size;
            final spot = _drag ?? room.at(_x, _y);
            return Stack(
              children: [
                AnimatedPositioned(
                  left: spot.dx,
                  top: spot.dy,
                  width: size.width,
                  height: size.height,
                  duration: _drag == null ? InfMotion.feedback : Duration.zero,
                  curve: InfMotion.emphasized,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0.88, end: 1),
                    duration: InfMotion.content,
                    curve: InfMotion.enter,
                    builder: (context, value, child) => Opacity(
                      opacity: ((value - 0.88) / 0.12).clamp(0.0, 1.0),
                      child: Transform.scale(scale: value, alignment: Alignment.bottomCenter, child: child),
                    ),
                    child: _windowSurface(context, controller, clip),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _windowSurface(BuildContext context, VideoPlayerController controller, VideoClip clip) {
    final value = controller.value;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Haptic.selection.play();
        // This widget sits above the navigator, so its own context cannot find it.
        final navigator = rootNavigatorKey.currentContext;
        if (navigator != null) {
          if (clip.liveId != null) {
            openLive(navigator, clip.liveId!, seed: clip.liveSeed);
          } else {
            openVideo(navigator, clip.url, coverUrl: clip.coverUrl, statusId: clip.statusId);
          }
        }
      },
      onPanStart: (_) => setState(() => _drag = _room?.at(_x, _y)),
      onPanUpdate: (details) {
        final drag = _drag;
        if (drag != null) setState(() => _drag = drag + details.delta);
      },
      onPanEnd: (_) => _drop(),
      child: Material(
        elevation: 12,
        color: Colors.black,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            VideoCover(controller: controller),
            if (!value.isInitialized)
              const Center(child: CircularProgressIndicator(color: Colors.white70, strokeWidth: 2.2)),
            if (clip.isLiveStream)
              Positioned(
                top: 6,
                left: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xE6E53935),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    '直播中',
                    style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            Positioned(
              top: 2,
              right: 2,
              child: _MiniControl(icon: Icons.close_rounded, onTap: _close),
            ),
            Positioned(
              left: 2,
              bottom: 8,
              child: ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: controller,
                builder: (context, value, _) => _MiniControl(
                  icon: value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  onTap: _toggle,
                ),
              ),
            ),
            if (!clip.isLiveStream)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: controller,
                    builder: (context, value, _) {
                      final total = value.duration.inMilliseconds;
                      return LinearProgressIndicator(
                        value: total <= 0 ? 0 : (value.position.inMilliseconds / total).clamp(0.0, 1.0),
                        minHeight: 2,
                        color: Colors.white,
                        backgroundColor: Colors.white24,
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _drop() {
    final room = _room;
    final drag = _drag;
    if (room == null || drag == null) return;
    final x = drag.dx + _window.width / 2 < room.area.width / 2 ? 0.0 : 1.0;
    final y = room.spanY <= 0 ? 0.0 : ((drag.dy - room.top) / room.spanY).clamp(0.0, 1.0);
    Prefs.instance.setVideoMiniSpot(x, y);
    setState(() {
      _x = x;
      _y = y;
      _drag = null;
    });
  }

  void _toggle() {
    final session = VideoSession.instance;
    Haptic.selection.play();
    if (session.controller?.value.isPlaying ?? false) {
      session.pause();
    } else {
      session.play();
    }
  }

  void _close() {
    Haptic.toggleOff.play();
    VideoSession.instance.close();
  }
}

/// One round control on the picture: translucent, small, and never in the way of the drag.
class _MiniControl extends StatelessWidget {
  const _MiniControl({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Icon(icon, color: Colors.white, size: 17),
      ),
    );
  }
}
