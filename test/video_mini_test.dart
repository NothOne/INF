import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/video_session.dart';
import 'package:inf_flutter/core/widgets/video_mini_window.dart';
import 'package:video_player/video_player.dart';

/// The floating video window's place, and what a video remembers of itself. Both are pure, so they
/// are checked here instead of on a device: the player itself cannot run in a test.
void main() {
  group('videoMiniSpot', () {
    const area = Size(400, 800);
    const window = Size(200, 112);
    const padding = EdgeInsets.fromLTRB(0, 40, 0, 24);

    test('sits on the side the fraction asks for', () {
      final left = videoMiniSpot(area: area, window: window, x: 0, y: 1, padding: padding);
      final right = videoMiniSpot(area: area, window: window, x: 1, y: 1, padding: padding);
      expect(left.dx, 12);
      expect(right.dx, 400 - 12 - 200);
    });

    test('fractions below and above the middle pick a side', () {
      Offset at(double x) => videoMiniSpot(area: area, window: window, x: x, y: 0, padding: padding);
      expect(at(0.49).dx, at(0).dx);
      expect(at(0.51).dx, at(1).dx);
    });

    test('stays clear of the system bars and of the shell bar', () {
      final top = videoMiniSpot(area: area, window: window, x: 0, y: 0, padding: padding);
      expect(top.dy, 40 + 12);
      final bottom = videoMiniSpot(area: area, window: window, x: 0, y: 1, padding: padding);
      expect(bottom.dy, 800 - 24 - 12 - 112);
      final docked = videoMiniSpot(area: area, window: window, x: 0, y: 1, padding: padding, dock: 66);
      expect(docked.dy, 800 - 24 - 66 - 12 - 112);
    });

    test('the height fraction places it between the two ends', () {
      final middle = videoMiniSpot(area: area, window: window, x: 0, y: 0.5, padding: padding);
      final top = 40 + 12.0;
      final bottom = 800 - 24 - 12 - 112.0;
      expect(middle.dy, closeTo((top + bottom) / 2, 0.001));
    });

    test('a window too big for its room still starts inside it', () {
      final spot = videoMiniSpot(
        area: const Size(200, 200),
        window: const Size(400, 400),
        x: 1,
        y: 1,
        padding: EdgeInsets.zero,
      );
      expect(spot.dx, 12);
      expect(spot.dy, 12);
    });
  });

  group('resumePointOf', () {
    VideoPlayerValue value(Duration duration, Duration position, {bool completed = false}) =>
        VideoPlayerValue(duration: duration, position: position, isCompleted: completed);

    test('a clip watched partway remembers where', () {
      expect(resumePointOf(value(const Duration(minutes: 4), const Duration(minutes: 1))), const Duration(minutes: 1));
    });

    test('the first seconds start over', () {
      expect(resumePointOf(value(const Duration(minutes: 4), const Duration(seconds: 2))), isNull);
    });

    test('the last seconds start over', () {
      expect(
        resumePointOf(value(const Duration(minutes: 4), const Duration(minutes: 4) - const Duration(seconds: 2))),
        isNull,
      );
    });

    test('a finished clip starts over', () {
      expect(resumePointOf(value(const Duration(minutes: 4), const Duration(minutes: 2), completed: true)), isNull);
    });

    test('short clips are not remembered at all', () {
      expect(resumePointOf(value(const Duration(seconds: 14), const Duration(seconds: 8))), isNull);
      expect(resumePointOf(value(const Duration(seconds: 30), const Duration(seconds: 8))), const Duration(seconds: 8));
    });
  });
}
