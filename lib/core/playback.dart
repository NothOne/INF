import 'package:flutter/foundation.dart';

/// One thing playing at a time, across the whole app.
///
/// A feed holds audio cards and videos; the full-screen video page and the floating window hold
/// more. Two of them making sound together is never what was meant, and none of them can see the
/// others. So each one registers how to make itself quiet, and claims playback when it starts —
/// whichever claimed before is paused.
///
/// This knows nothing about videos or audio clips: an owner is any object, and the registry is by
/// identity, so a widget state can register itself and be released when it goes away.
class Playback {
  Playback._();
  static final Playback instance = Playback._();

  Object? _owner;
  final Map<Object, VoidCallback> _pausers = {};

  /// [owner] starts playing; whatever claimed before is paused.
  void claim(Object owner) {
    final previous = _owner;
    _owner = owner;
    if (previous != null && !identical(previous, owner)) _pausers[previous]?.call();
  }

  /// How [owner] makes itself quiet, for when something else claims.
  void register(Object owner, VoidCallback pause) => _pausers[owner] = pause;

  void release(Object owner) {
    _pausers.remove(owner);
    if (identical(_owner, owner)) _owner = null;
  }

  bool holds(Object owner) => identical(_owner, owner);
}
