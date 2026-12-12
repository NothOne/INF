import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'failure.dart';
import 'links.dart';
import 'models.dart';
import 'session.dart';

/// YYYY-MM-DD in China Standard Time (UTC+8), which is when Weibo resets daily super-topic check-ins.
String beijingDateKey(DateTime instant) {
  final cst = instant.toUtc().add(const Duration(hours: 8));
  final m = cst.month.toString().padLeft(2, '0');
  final d = cst.day.toString().padLeft(2, '0');
  return '${cst.year}-$m-$d';
}

/// Shared, account-scoped check-in, follow, and locally pinned super-topic state (`超话`).
///
/// `m.weibo.cn`'s followed super-topic list (`231093_-_chaohua`) omits daily check-in status, while
/// `weibo.com/ajax_proxy/chaohua/page/extend` and `chaohua/page/checkin` know the real state.
/// Keeping the truth here keeps `SuperTopicsPage` and `SuperTopicDetailPage` in sync, persists
/// today's confirmed check-ins (keyed by Beijing date) and locally pinned frequent super topics
/// across page closes/restarts, and hydrates unknown rows in the background with lightweight
/// `show_recommend=0` extend calls.
class SuperTopicStore extends ChangeNotifier {
  SuperTopicStore._({DateTime Function()? clock}) : _clock = clock ?? DateTime.now {
    Session.instance.registerAccountReset(reset);
  }

  /// Test-only constructor so unit tests can inject a fake clock without touching the singleton.
  @visibleForTesting
  SuperTopicStore.forTest({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static final SuperTopicStore instance = SuperTopicStore._();

  final DateTime Function() _clock;
  final Map<String, bool> _checked = {};
  final Map<String, bool> _followed = {};
  final List<SuperTopic> _pinned = [];
  final Set<String> _hydrating = {};

  String? _dayKey;
  String? _loadedCheckedKey;
  String? _loadedPinnedKey;
  int _generation = 0;

  String _todayKey() => beijingDateKey(_clock());

  String _checkedPrefKey(String today) => 'super_topic_checked_v1:${Session.instance.uid ?? ''}:$today';
  String _pinnedPrefKey() => 'super_topic_pinned_v1:${Session.instance.uid ?? ''}';

  /// Clears stale check-in state whenever the Beijing calendar day rolls over.
  void _ensureToday() {
    final today = _todayKey();
    if (_dayKey == today) return;
    _dayKey = today;
    _loadedCheckedKey = null;
    _generation++;
    _checked.clear();
    _hydrating.clear();
  }

  /// Clears all account-scoped state on sign-out or account switch.
  void reset() {
    _generation++;
    _loadedCheckedKey = null;
    _loadedPinnedKey = null;
    _hydrating.clear();
    final changed = _checked.isNotEmpty || _followed.isNotEmpty || _pinned.isNotEmpty;
    _checked.clear();
    _followed.clear();
    _pinned.clear();
    if (changed) notifyListeners();
  }

  /// Drops cached `false` entries so a manual pull-to-refresh re-checks super topics that may have
  /// been checked in from another device or the official Weibo app.
  void clearUncheckedCache() {
    _ensureToday();
    _checked.removeWhere((_, checked) => !checked);
  }

  /// Today's known check-in state for [rawId], or `null` when not yet known.
  bool? checkedIn(String? rawId) {
    if (rawId == null || rawId.isEmpty) return null;
    _ensureToday();
    return _checked[canonicalSuperTopicId(rawId)];
  }

  /// Effective check-in state for [topic], preferring this store over the list payload.
  bool isCheckedIn(SuperTopic topic) {
    final known = checkedIn(topic.containerId);
    if (known != null) return known;
    return topic.checkedIn == true;
  }

  /// Snapshot of canonical IDs confirmed checked-in today.
  Set<String> checkedIdsSnapshot() {
    _ensureToday();
    return {
      for (final entry in _checked.entries)
        if (entry.value) entry.key,
    };
  }

  /// Session follow state override for [rawId], or `null` when not observed yet.
  bool? followed(String? rawId) {
    if (rawId == null || rawId.isEmpty) return null;
    return _followed[canonicalSuperTopicId(rawId)];
  }

  /// Locally pinned frequent super topics, most recently pinned first.
  List<SuperTopic> get pinnedTopics => List.unmodifiable(_pinned);

  /// Whether [rawId] is locally pinned as a frequent super topic.
  bool isPinned(String? rawId) {
    if (rawId == null || rawId.isEmpty) return false;
    final id = canonicalSuperTopicId(rawId);
    return _pinned.any((item) => item.containerId == id);
  }

  /// Pins or unpins [topic] locally and returns the new pinned state (`true` = pinned).
  bool togglePin(SuperTopic topic) {
    final raw = topic.containerId;
    if (raw == null || raw.isEmpty) return false;
    final id = canonicalSuperTopicId(raw);
    if (id.isEmpty) return false;
    final existing = _pinned.indexWhere((item) => item.containerId == id);
    if (existing >= 0) {
      _pinned.removeAt(existing);
      notifyListeners();
      _persistPinned();
      return false;
    }
    _pinned.insert(0, topic.copyWith(containerId: id));
    notifyListeners();
    _persistPinned();
    return true;
  }

  /// Returns [serverItems] with locally pinned super topics placed at the top in pin order.
  ///
  /// When a pinned super topic is also present in [serverItems], the fresher server entry is shown
  /// in the pinned slot and not duplicated below.
  List<SuperTopic> applyPins(List<SuperTopic> serverItems) {
    if (_pinned.isEmpty) return serverItems;
    final serverById = <String, SuperTopic>{};
    for (final item in serverItems) {
      final raw = item.containerId;
      if (raw == null || raw.isEmpty) continue;
      serverById.putIfAbsent(canonicalSuperTopicId(raw), () => item);
    }
    final pinnedIds = <String>{};
    final result = <SuperTopic>[];
    for (final pinned in _pinned) {
      final id = pinned.containerId;
      if (id == null || id.isEmpty || !pinnedIds.add(id)) continue;
      result.add(serverById[id] ?? pinned);
    }
    for (final item in serverItems) {
      final raw = item.containerId;
      final id = (raw != null && raw.isNotEmpty) ? canonicalSuperTopicId(raw) : null;
      if (id != null && pinnedIds.contains(id)) continue;
      result.add(item);
    }
    return result;
  }

  /// True while background `chaohua/page/extend` status probes are running.
  bool get hydrating => _hydrating.isNotEmpty;

  /// Loads today's persisted checked-in IDs and locally pinned super topics from [SharedPreferences].
  Future<void> ensureLoaded() async {
    _ensureToday();
    final uid = Session.instance.uid;
    if (uid == null || uid.isEmpty) return;
    final checkedKey = _checkedPrefKey(_dayKey!);
    final pinnedKey = _pinnedPrefKey();
    final needChecked = _loadedCheckedKey != checkedKey;
    final needPinned = _loadedPinnedKey != pinnedKey;
    if (!needChecked && !needPinned) return;
    final gen = _generation;
    final prefs = await SharedPreferences.getInstance();
    if (_generation != gen) return;
    var changed = false;

    if (needChecked) {
      _loadedCheckedKey = checkedKey;
      final stored = prefs.getStringList(checkedKey);
      if (stored != null) {
        for (final raw in stored) {
          final id = canonicalSuperTopicId(raw);
          if (id.isEmpty) continue;
          if (_checked[id] != true) {
            _checked[id] = true;
            changed = true;
          }
        }
      }
    }

    if (needPinned) {
      _loadedPinnedKey = pinnedKey;
      final stored = prefs.getStringList(pinnedKey);
      if (stored != null && stored.isNotEmpty) {
        final existingIds = {for (final t in _pinned) if (t.containerId != null) t.containerId!};
        for (final raw in stored) {
          final decoded = _decodePinned(raw);
          if (decoded == null) continue;
          if (existingIds.add(decoded.containerId!)) {
            _pinned.add(decoded);
            changed = true;
          }
        }
      }
    }

    if (changed) notifyListeners();
  }

  /// Records today's check-in state for [rawId] and persists confirmed check-ins.
  void recordCheckIn(String rawId, bool checked) {
    if (rawId.isEmpty) return;
    _ensureToday();
    final id = canonicalSuperTopicId(rawId);
    if (id.isEmpty) return;
    // Once checked in today on Weibo, a topic cannot revert to unchecked until tomorrow.
    if (_checked[id] == true && !checked) return;
    if (_checked[id] == checked) return;
    _checked[id] = checked;
    notifyListeners();
    if (checked) _persistChecked();
  }

  /// Records the follow state for [rawId].
  void recordFollow(String rawId, bool followed) {
    if (rawId.isEmpty) return;
    final id = canonicalSuperTopicId(rawId);
    if (id.isEmpty || _followed[id] == followed) return;
    _followed[id] = followed;
    notifyListeners();
  }

  /// Absorbs check-in and follow state from a `SuperTopicDetail` snapshot (e.g. `page/extend`).
  void recordDetail(SuperTopicDetail detail) {
    if (detail.checkedIn != null) {
      recordCheckIn(detail.containerId, detail.checkedIn!);
    }
    if (detail.followed != null) {
      recordFollow(detail.containerId, detail.followed!);
    }
  }

  void _persistChecked() {
    final uid = Session.instance.uid;
    final day = _dayKey;
    if (uid == null || uid.isEmpty || day == null) return;
    final key = _checkedPrefKey(day);
    final ids = checkedIdsSnapshot().toList(growable: false);
    unawaited(_writeStringList(key, ids));
  }

  void _persistPinned() {
    final uid = Session.instance.uid;
    if (uid == null || uid.isEmpty) return;
    final key = _pinnedPrefKey();
    final encoded = [for (final item in _pinned) _encodePinned(item)];
    unawaited(_writeStringList(key, encoded));
  }

  static String _encodePinned(SuperTopic topic) => jsonEncode({
        'id': topic.containerId,
        'name': topic.name,
        if (topic.iconUrl != null) 'icon': topic.iconUrl,
        if (topic.followersLabel != null) 'followers': topic.followersLabel,
        if (topic.desc != null) 'desc': topic.desc,
        if (topic.level != null) 'level': topic.level,
      });

  static SuperTopic? _decodePinned(String raw) {
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final id = map['id']?.toString();
      final name = map['name']?.toString();
      if (id == null || id.isEmpty || name == null || name.isEmpty) return null;
      return SuperTopic(
        name: name,
        containerId: canonicalSuperTopicId(id),
        iconUrl: map['icon']?.toString(),
        followersLabel: map['followers']?.toString(),
        desc: map['desc']?.toString(),
        level: map['level']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeStringList(String key, List<String> values) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(key, values);
    } catch (_) {}
  }

  /// Probes `chaohua/page/extend?show_recommend=0` (read-only, ~260 B) for super topics whose daily
  /// check-in status is still unknown, using bounded concurrency so lists show the same real
  /// check-in state as the detail page.
  Future<void> hydrateCheckInStates(
    Iterable<SuperTopic> topics, {
    Future<SuperTopicDetail?> Function(String id)? fetchExtend,
    int concurrency = 3,
  }) async {
    _ensureToday();
    if (fetchExtend == null) {
      if (Session.instance.state != SessionState.loggedIn) return;
      await ensureLoaded();
    }
    final gen = _generation;
    final queue = <String>[];
    final seen = <String>{};
    for (final topic in topics) {
      final raw = topic.containerId;
      if (raw == null || raw.isEmpty) continue;
      final id = canonicalSuperTopicId(raw);
      if (id.isEmpty || !seen.add(id)) continue;
      if (topic.checkedIn != null) {
        recordCheckIn(id, topic.checkedIn!);
        continue;
      }
      if (_checked.containsKey(id) || _hydrating.contains(id)) continue;
      queue.add(id);
    }
    if (queue.isEmpty) return;

    _hydrating.addAll(queue);
    notifyListeners();

    final loader = fetchExtend ?? (id) => WeiboApi.instance.superTopicExtend(id, showRecommend: false);
    var cursor = 0;
    var aborted = false;

    Future<void> worker() async {
      while (!aborted && _generation == gen) {
        if (cursor >= queue.length) return;
        final id = queue[cursor++];
        try {
          final detail = await loader(id);
          if (_generation != gen) return;
          if (detail != null) {
            recordDetail(detail);
          }
        } catch (error) {
          final failure = Failure.from(error);
          if (failure is AuthFailure || failure is RiskControlFailure) {
            aborted = true;
            return;
          }
        } finally {
          _hydrating.remove(id);
        }
      }
    }

    final workerCount = queue.length < concurrency ? queue.length : concurrency;
    try {
      await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
    } finally {
      _hydrating.removeAll(queue);
      if (_generation == gen) notifyListeners();
    }
  }
}
