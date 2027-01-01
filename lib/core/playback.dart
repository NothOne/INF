import 'dart:async';

import 'package:flutter/foundation.dart';

import 'native.dart';

/// One thing playing at a time, across the whole app.
///
/// A feed holds audio cards and videos; the full-screen video page and the floating window hold
/// more. Two of them making sound together is never what was meant, and none of them can see the
/// others. So each one registers how to make itself quiet, and claims playback when it starts —
/// whichever claimed before is paused.
///
/// Also coordinates Android transient audio focus (`AUDIOFOCUS_GAIN_TRANSIENT`) so background music
/// pauses while a video or audio clip plays and automatically resumes once playback pauses or stops.
///
/// This knows nothing about videos or audio clips: an owner is any object, and the registry is by
/// identity, so a widget state can register itself and be released when it goes away.
class Playback {
  Playback._();
  static final Playback instance = Playback._();

  Object? _owner;
  final Map<Object, VoidCallback> _pausers = {};
  bool _focusHeld = false;
  bool _abandonScheduled = false;

  @visibleForTesting
  void Function(bool active)? onAudioFocus;

  void _setFocus(bool active) {
    final hook = onAudioFocus;
    if (hook != null) {
      hook(active);
    } else if (Native.isAndroid) {
      Native.setAudioFocus(active);
    }
  }

  void _scheduleAbandon() {
    if (_abandonScheduled || !_focusHeld) return;
    _abandonScheduled = true;
    // Defer by a microtask so an immediate handoff (`release(old)` followed synchronously by
    // `claim(new)`, as when minimizing or maximizing a video) never drops focus in between.
    scheduleMicrotask(() {
      _abandonScheduled = false;
      if (_owner == null && _focusHeld) {
        _focusHeld = false;
        _setFocus(false);
      }
    });
  }

  /// [owner] starts playing; whatever claimed before is paused.
  void claim(Object owner) {
    final previous = _owner;
    _owner = owner;
    if (!_focusHeld) {
      _focusHeld = true;
      _setFocus(true);
    }
    if (previous != null && !identical(previous, owner)) _pausers[previous]?.call();
  }

  /// [owner] paused or finished playing, so transient audio focus can return to background music.
  void paused(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _scheduleAbandon();
  }

  /// How [owner] makes itself quiet, for when something else claims.
  void register(Object owner, VoidCallback pause) => _pausers[owner] = pause;

  void release(Object owner) {
    _pausers.remove(owner);
    if (identical(_owner, owner)) {
      _owner = null;
      _scheduleAbandon();
    }
  }

  bool holds(Object owner) => identical(_owner, owner);
}
