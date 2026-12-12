import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/playback.dart';

void main() {
  final events = <bool>[];
  final ownerA = Object();
  final ownerB = Object();

  setUp(() {
    events.clear();
    Playback.instance.onAudioFocus = events.add;
  });

  tearDown(() async {
    Playback.instance.release(ownerA);
    Playback.instance.release(ownerB);
    await Future<void>.delayed(Duration.zero);
    Playback.instance.onAudioFocus = null;
  });

  test('acquires transient focus on claim and releases on pause', () async {
    Playback.instance.register(ownerA, () {});
    Playback.instance.claim(ownerA);
    expect(events, [true]);

    Playback.instance.paused(ownerA);
    await Future<void>.delayed(Duration.zero);
    expect(events, [true, false]);
  });

  test('synchronous handoff between owners keeps audio focus without flicker', () async {
    var aPaused = 0;
    Playback.instance.register(ownerA, () => aPaused++);
    Playback.instance.register(ownerB, () {});

    Playback.instance.claim(ownerA);
    expect(events, [true]);

    // Simulate VideoPage._minimize -> Playback.release(page) + VideoSession.adopt -> Playback.claim(session).
    Playback.instance.release(ownerA);
    Playback.instance.claim(ownerB);
    await Future<void>.delayed(Duration.zero);

    expect(aPaused, 0);
    expect(events, [true]);
    expect(Playback.instance.holds(ownerB), isTrue);

    Playback.instance.release(ownerB);
    await Future<void>.delayed(Duration.zero);
    expect(events, [true, false]);
  });

  test('claiming a second owner pauses the first and retains audio focus', () async {
    var aPaused = 0;
    Playback.instance.register(ownerA, () => aPaused++);
    Playback.instance.register(ownerB, () {});

    Playback.instance.claim(ownerA);
    Playback.instance.claim(ownerB);
    await Future<void>.delayed(Duration.zero);

    expect(aPaused, 1);
    expect(events, [true]);
    expect(Playback.instance.holds(ownerB), isTrue);
  });
}
