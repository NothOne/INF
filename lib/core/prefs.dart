import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

class FeedPosition {
  final String id;
  final double dy;
  final String? head;
  final DateTime? headAt;
  const FeedPosition({required this.id, required this.dy, this.head, this.headAt});
}

enum AccentTheme {
  brand('默认蓝'),
  orange('微博橙'),
  green('青绿'),
  purple('紫');

  final String label;
  const AccentTheme(this.label);
}

/// The material the app is drawn in; independent of light/dark and the accent colour.
enum VisualStyle {
  classic('经典', '纸感卡片，干净稳定'),
  glass('毛玻璃', '半透明的栏和面板，内容从下方透出'),
  liquid('液态玻璃', 'iOS 26 式的液态玻璃：悬浮的玻璃控件折射下方内容，按下会形变回弹，顶栏不加底色');

  final String label;
  final String description;
  const VisualStyle(this.label, this.description);
}

/// How much of iOS 26's glass [VisualStyle.liquid] draws. Both tiers bend what is behind them and
/// answer a press with the same shape change; apart from [standard], [ultra] adds the full 3D
/// bevel, the merging of neighbouring glass, and the frosted top bar.
enum LiquidTier {
  standard('标准', '轻量的折射与边缘高光，任何设备都跑得满帧'),
  ultra('极致', '完整的 3D 折射、相邻玻璃的融合与顶栏磨砂，最接近 iOS 26');

  final String label;
  final String description;
  const LiquidTier(this.label, this.description);
}

enum HapticLevel {
  off('关闭'),
  subtle('克制'),
  standard('标准');

  final String label;
  const HapticLevel(this.label);
}

enum ImagePreload {
  off('关闭'),
  wifi('仅 Wi‑Fi'),
  always('始终');

  final String label;
  const ImagePreload(this.label);
}

/// How much disk the picture cache may take, trimmed oldest first once it goes over.
enum ImageCacheLimit {
  small('200 MB', 200 << 20),
  medium('500 MB', 500 << 20),
  large('1 GB', 1 << 30),
  huge('2 GB', 2 << 30),
  none('不清理', null);

  final String label;

  /// The budget in bytes, or null when the cache is never trimmed.
  final int? bytes;
  const ImageCacheLimit(this.label, this.bytes);
}

/// Which layout the shell uses; [auto] goes by the width of the window (see `WindowClass`).
enum DeviceLayout {
  auto('自动', '窗口够宽时（平板、横屏、折叠屏展开）换成侧边导航和居中的内容列'),
  phone('手机', '竖屏用底部导航、横屏用侧边导航，内容铺满屏幕'),
  tablet('平板', '始终用侧边导航，内容居中，不随窗口宽度切换');

  final String label;
  final String description;
  const DeviceLayout(this.label, this.description);
}

/// How every page opens over the one it was opened from, and closes back into it.
enum PageMotion {
  expand('展开', '页面从点按的地方放大展开，返回时缩回原处'),
  slide('推入', '页面从右侧推入，返回时向右滑出');

  final String label;
  final String description;
  const PageMotion(this.label, this.description);
}

/// Global multiplier for page transitions, sheets, menus and interactive motion.
enum MotionSpeed {
  slow('舒缓', '更柔和舒展的过渡节奏', 1.45),
  normal('标准', '从容自然的默认过渡节奏', 1.2),
  fast('稍快', '切换更利落跟手', 1.0),
  instant('极速', '最短过渡，几乎即点即达', 0.65);

  final String label;
  final String description;
  final double factor;
  const MotionSpeed(this.label, this.description, this.factor);
}

/// Surface luminance tier used in dark appearance.
enum DarkTone {
  oled('纯黑', '纯黑背景与强化细边，适合 OLED 屏幕'),
  deep('深邃', '默认的深蓝灰背景，层级柔和'),
  slate('柔灰', '偏浅的炭灰背景，夜间阅读对比更温和');

  final String label;
  final String description;
  const DarkTone(this.label, this.description);
}

/// One store for the few settings the app has. It is a ChangeNotifier so the shell can rebuild the
/// theme when the user changes it, instead of restarting the activity like the Compose version did.
///
/// **Every read goes through [_prefs], which asserts that [init] has run.** Most of these reads have
/// a natural default (`getString(...) ?? fallback`), so before this guard a missing `init()` looked
/// exactly like "the user never set this" — a test that forgot to initialise read an empty block
/// list and passed, and the bug surfaced later as a wrong screen rather than a stack trace. In
/// release the assert is compiled out, so this costs nothing.
class Prefs extends ChangeNotifier {
  Prefs._();
  static final Prefs instance = Prefs._();

  SharedPreferences? _store;
  bool _ready = false;
  Set<String>? _blockedIdsCache;

  /// Scoped notifiers for list-level slices so writing viewed history, drafts or search history
  /// never rebuilds unrelated status lists or top bars.
  final ValueNotifier<int> blockedNotifier = ValueNotifier(0);
  final ValueNotifier<int> hotBoardsNotifier = ValueNotifier(0);
  final ValueNotifier<int> cityNotifier = ValueNotifier(0);
  final ValueNotifier<int> draftsNotifier = ValueNotifier(0);
  final ValueNotifier<int> viewedNotifier = ValueNotifier(0);
  final ValueNotifier<int> coverNotifier = ValueNotifier(0);

  SharedPreferences get _prefs {
    assert(_ready, 'Prefs used before Prefs.instance.init(). main() awaits it; a test must '
        '`await Prefs.instance.init()` in setUp.');
    return _store!;
  }

  Future<void> init() async {
    _store = await SharedPreferences.getInstance();
    _blockedIdsCache = null;
    _ready = true;
  }

  ThemeMode get themeMode {
    final value = _prefs.getString('theme_mode');
    return switch (value) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    await _prefs.setString('theme_mode', mode.name);
    notifyListeners();
  }

  /// Dark appearance surface luminance tier; see [DarkTone].
  DarkTone get darkTone {
    final value = _prefs.getString('dark_tone');
    return DarkTone.values.where((t) => t.name == value).firstOrNull ?? DarkTone.deep;
  }

  Future<void> setDarkTone(DarkTone tone) async {
    await _prefs.setString('dark_tone', tone.name);
    notifyListeners();
  }

  AccentTheme get accent {
    final value = _prefs.getString('accent');
    return AccentTheme.values.where((a) => a.name == value).firstOrNull ?? AccentTheme.brand;
  }

  Future<void> setAccent(AccentTheme accent) async {
    await _prefs.setString('accent', accent.name);
    notifyListeners();
  }

  VisualStyle get visualStyle {
    final value = _prefs.getString('visual_style');
    return VisualStyle.values.where((s) => s.name == value).firstOrNull ?? VisualStyle.classic;
  }

  Future<void> setVisualStyle(VisualStyle style) async {
    await _prefs.setString('visual_style', style.name);
    notifyListeners();
  }

  /// How much of the liquid glass to draw; see [LiquidTier].
  LiquidTier get liquidTier {
    final value = _prefs.getString('liquid_tier');
    return LiquidTier.values.where((t) => t.name == value).firstOrNull ?? LiquidTier.standard;
  }

  Future<void> setLiquidTier(LiquidTier tier) async {
    await _prefs.setString('liquid_tier', tier.name);
    // Asking again is part of choosing ultra: a reader who takes it after being told about the
    // cost is choosing it for this device, so the hint is due again next time the choice is made.
    if (tier == LiquidTier.ultra) await _prefs.remove('liquid_ultra_hint');
    notifyListeners();
  }

  /// Whether the「液态玻璃有点吃力」question has already been answered on this device. Kept across
  /// runs so a slow device asks once per choice of ultra rather than once per cold start.
  bool get liquidUltraHinted => _prefs.getBool('liquid_ultra_hint') ?? false;

  Future<void> setLiquidUltraHinted() async {
    await _prefs.setBool('liquid_ultra_hint', true);
  }

  /// Glass blur strength, 0–1 (see `InfLook.blur`); null until the user changes it.
  double? get glassBlur => _prefs.getDouble('glass_blur');

  /// How see-through glass is, 0–1 (see `InfLook.clarity`); null until the user changes it.
  double? get glassClarity => _prefs.getDouble('glass_clarity');

  Future<void> setGlass({double? blur, double? clarity}) async {
    if (blur != null) await _prefs.setDouble('glass_blur', blur);
    if (clarity != null) await _prefs.setDouble('glass_clarity', clarity);
    notifyListeners();
  }

  Future<void> resetGlass() async {
    await _prefs.remove('glass_blur');
    await _prefs.remove('glass_clarity');
    notifyListeners();
  }

  /// How far liquid glass bends what is behind its edges, 0–1 (see `InfLook.refraction`).
  double? get liquidRefraction => _prefs.getDouble('liquid_refraction');

  /// How see-through liquid glass is, 0–1 (see `InfLook.liquidClarity`).
  double? get liquidClarity => _prefs.getDouble('liquid_clarity');

  /// How bright the rim of liquid glass is, 0–1 (see `InfLook.liquidShine`).
  double? get liquidShine => _prefs.getDouble('liquid_shine');

  Future<void> setLiquid({double? refraction, double? clarity, double? shine}) async {
    if (refraction != null) await _prefs.setDouble('liquid_refraction', refraction);
    if (clarity != null) await _prefs.setDouble('liquid_clarity', clarity);
    if (shine != null) await _prefs.setDouble('liquid_shine', shine);
    notifyListeners();
  }

  Future<void> resetLiquid() async {
    await _prefs.remove('liquid_refraction');
    await _prefs.remove('liquid_clarity');
    await _prefs.remove('liquid_shine');
    notifyListeners();
  }

  DeviceLayout get deviceLayout {
    final value = _prefs.getString('device_layout');
    return DeviceLayout.values.where((l) => l.name == value).firstOrNull ?? DeviceLayout.auto;
  }

  Future<void> setDeviceLayout(DeviceLayout layout) async {
    await _prefs.setString('device_layout', layout.name);
    notifyListeners();
  }

  PageMotion get pageMotion {
    final value = _prefs.getString('page_motion');
    return PageMotion.values.where((m) => m.name == value).firstOrNull ?? PageMotion.slide;
  }

  Future<void> setPageMotion(PageMotion motion) async {
    await _prefs.setString('page_motion', motion.name);
    notifyListeners();
  }

  MotionSpeed get motionSpeed {
    final value = _prefs.getString('motion_speed');
    return MotionSpeed.values.where((s) => s.name == value).firstOrNull ?? MotionSpeed.normal;
  }

  Future<void> setMotionSpeed(MotionSpeed speed) async {
    await _prefs.setString('motion_speed', speed.name);
    notifyListeners();
  }

  double get textScale => _prefs.getDouble('text_scale') ?? 1.0;

  Future<void> setTextScale(double scale) async {
    await _prefs.setDouble('text_scale', scale);
    notifyListeners();
  }

  HapticLevel get hapticLevel {
    final value = _prefs.getString('haptic_level');
    return HapticLevel.values.where((l) => l.name == value).firstOrNull ?? HapticLevel.standard;
  }

  Future<void> setHapticLevel(HapticLevel level) async {
    await _prefs.setString('haptic_level', level.name);
    notifyListeners();
  }

  ImagePreload get imagePreload {
    final value = _prefs.getString('image_preload');
    return ImagePreload.values.where((p) => p.name == value).firstOrNull ?? ImagePreload.wifi;
  }

  Future<void> setImagePreload(ImagePreload value) async {
    await _prefs.setString('image_preload', value.name);
    notifyListeners();
  }

  /// The picture cache's byte budget. Defaults to 500 MB: enough that the pictures a session
  /// shows stay, small enough that a month of scrolling does not become a gigabyte.
  ImageCacheLimit get imageCacheLimit {
    final value = _prefs.getString('image_cache_limit');
    return ImageCacheLimit.values.where((limit) => limit.name == value).firstOrNull ?? ImageCacheLimit.medium;
  }

  Future<void> setImageCacheLimit(ImageCacheLimit value) async {
    await _prefs.setString('image_cache_limit', value.name);
    notifyListeners();
  }

  /// The account the on-disk page cache belongs to, known before the session check finishes.
  /// Not a user-facing setting, so it does not notify (that would rebuild the whole app).
  String? get lastUid => _prefs.getString('last_uid');

  Future<void> setLastUid(String? uid) async {
    if (uid == null || uid.isEmpty) {
      await _prefs.remove('last_uid');
    } else if (uid != lastUid) {
      await _prefs.setString('last_uid', uid);
    }
  }

  /// Set once a video failed to start on the texture path on this device (Huawei's OMX.hisi
  /// decoders cannot allocate buffers on its ImageReader); from then on videos use a SurfaceView.
  /// Not a user-facing setting, so it does not notify.
  bool get videoSurfaceView => _prefs.getBool('video_surface_view') ?? false;

  Future<void> setVideoSurfaceView() async {
    if (!videoSurfaceView) await _prefs.setBool('video_surface_view', true);
  }

  /// Play a feed's video where it is instead of opening the full page. Off by default: the page is
  /// what a tap has always done, and a post that starts talking at you while scrolling is a change
  /// the reader asks for.
  bool get inlineVideo => _prefs.getBool('inline_video') ?? false;

  Future<void> setInlineVideo(bool enabled) async {
    await _prefs.setBool('inline_video', enabled);
    notifyListeners();
  }

  /// Where the floating video window sits: [x] below 0.5 is the left edge, [y] is how far down.
  double get videoMiniX => (_prefs.getDouble('video_mini_x') ?? 0).clamp(0.0, 1.0);

  double get videoMiniY => (_prefs.getDouble('video_mini_y') ?? 1).clamp(0.0, 1.0);

  Future<void> setVideoMiniSpot(double x, double y) async {
    await _prefs.setDouble('video_mini_x', x);
    await _prefs.setDouble('video_mini_y', y);
  }

  bool get recordHistory => _prefs.getBool('record_history') ?? true;

  Future<void> setRecordHistory(bool enabled) async {
    await _prefs.setBool('record_history', enabled);
    notifyListeners();
  }

  String? get feedSourceKey => _prefs.getString('feed_source');

  Future<void> setFeedSourceKey(String key) async {
    await _prefs.setString('feed_source', key);
    notifyListeners();
  }

  /// The QR the login page is waiting on, with the moment it was made and the one-shot login URL
  /// once Weibo confirms it. The confirmation arrives while the app sits in the background — often
  /// after the system has killed it — and that URL can be collected exactly once, so the whole state
  /// is kept on disk: the next open of the login page finishes the login instead of asking for a
  /// new code. Not a user-facing setting, so it does not notify.
  ({QrLogin qr, DateTime at, String? url})? get pendingQr {
    final raw = _prefs.getString('pending_qr');
    if (raw == null) return null;
    final json = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    final qrid = json['qrid'] as String?;
    final image = json['image'] as String?;
    final scan = json['scan'] as String?;
    final at = json['at'] as int?;
    if (qrid == null || image == null || scan == null || at == null) return null;
    return (
      qr: QrLogin(qrid: qrid, imageUrl: image, scanUrl: scan),
      at: DateTime.fromMillisecondsSinceEpoch(at),
      url: json['url'] as String?,
    );
  }

  Future<void> setPendingQr(({QrLogin qr, DateTime at, String? url})? pending) async {
    if (pending == null) {
      await _prefs.remove('pending_qr');
      return;
    }
    await _prefs.setString(
      'pending_qr',
      jsonEncode({
        'qrid': pending.qr.qrid,
        'image': pending.qr.imageUrl,
        'scan': pending.qr.scanUrl,
        'at': pending.at.millisecondsSinceEpoch,
        'url': ?pending.url,
      }),
    );
  }

  /// The boards shown under 热搜, in the user's order; never empty.
  List<HotBoard> get hotBoards {
    final names = _prefs.getStringList('hot_boards');
    if (names == null) return HotBoard.values;
    final boards = names.map(HotBoard.named).whereType<HotBoard>().toSet().toList();
    return boards.isEmpty ? HotBoard.values : boards;
  }

  Future<void> setHotBoards(List<HotBoard> boards) async {
    if (boards.isEmpty) return;
    await _prefs.setStringList('hot_boards', [for (final board in boards) board.name]);
    hotBoardsNotifier.value++;
  }

  /// Last opened top-level view under the home 热搜 tab (first launch defaults to 热搜).
  HotSection get hotSection => HotSection.named(_prefs.getString('hot_section'));

  Future<void> setHotSection(HotSection section) async {
    await _prefs.setString('hot_section', section.name);
    notifyListeners();
  }

  /// Last opened sub-board under 微博热搜 (first launch defaults to 我的).
  HotBoard get hotBoard => HotBoard.named(_prefs.getString('hot_board') ?? '') ?? HotBoard.mine;

  Future<void> setHotBoard(HotBoard board) async {
    await _prefs.setString('hot_board', board.name);
    notifyListeners();
  }

  /// Last opened sub-tab under 热门榜单 (first launch defaults to 小时榜).
  HotRankTab get hotRankTab => HotRankTab.byGid(_prefs.getString('hot_rank_tab'));

  Future<void> setHotRankTab(HotRankTab tab) async {
    await _prefs.setString('hot_rank_tab', tab.gid);
    notifyListeners();
  }

  /// City chosen manually or resolved from device coordinates, shared by 同城微博 and 同城热搜.
  CityChoice? get cityChoice {
    try {
      final json = jsonDecode(_prefs.getString('city_choice') ?? 'null');
      return CityChoice.fromJson(json is Map<String, dynamic> ? json : null);
    } catch (_) {
      return null;
    }
  }

  Future<void> setCityChoice(CityChoice? city) async {
    // The city is written from several places (the picker, the reverse geocoding, a 同城 answer
    // naming its own city) and each write drops the 同城 boards so they are asked for again. Writing
    // the city that is already saved would make that a loop.
    final next = city == null ? null : jsonEncode(city.toJson());
    if (next == _prefs.getString('city_choice')) return;
    if (next == null) {
      await _prefs.remove('city_choice');
    } else {
      await _prefs.setString('city_choice', next);
    }
    cityNotifier.value++;
  }

  /// People whose posts lists leave out. Weibo's web API has no block call, so this stays on the
  /// device; their own page still shows everything.
  List<User> get blockedUsers {
    try {
      final raw = jsonDecode(_prefs.getString('blocked_users') ?? '[]');
      return [
        for (final item in raw is List ? raw : const [])
          if (item is Map && item['id'] is String)
            User(id: item['id'] as String, screenName: '${item['name'] ?? ''}', avatarUrl: item['avatar'] as String?),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// The ids of [blockedUsers], cached after the first read so hot list-build loops do an O(1)
  /// set lookup instead of decoding JSON on every row. Still goes through [_prefs] first so the
  /// debug init guard fires if called before [init].
  Set<String> get blockedIds {
    _prefs;
    return _blockedIdsCache ??= Set.unmodifiable({for (final user in blockedUsers) user.id});
  }

  bool isBlocked(String uid) => blockedIds.contains(uid);

  Future<void> setBlocked(User user, bool blocked) async {
    final next = [
      if (blocked) user,
      ...blockedUsers.where((other) => other.id != user.id),
    ];
    await _prefs.setString(
      'blocked_users',
      jsonEncode([for (final u in next) {'id': u.id, 'name': u.screenName, 'avatar': u.avatarUrl}]),
    );
    _blockedIdsCache = Set.unmodifiable({for (final u in next) u.id});
    blockedNotifier.value++;
    notifyListeners();
  }

  RecommendChannel get recommendChannel {
    try {
      final json = jsonDecode(_prefs.getString('recommend_channel') ?? 'null');
      return RecommendChannel.fromJson(json is Map<String, dynamic> ? json : null) ?? RecommendChannel.hot;
    } catch (_) {
      return RecommendChannel.hot;
    }
  }

  Future<void> setRecommendChannel(RecommendChannel channel) async {
    await _prefs.setString('recommend_channel', jsonEncode(channel.toJson()));
    notifyListeners();
  }

  Map<String, dynamic> get _feedPositions {
    try {
      return Map<String, dynamic>.from(jsonDecode(_prefs.getString('feed_positions') ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  /// Where the feed [source] was being read: the post at the top and how far its top sat above
  /// the bar's edge, and the newest post loaded then, so the next visit can tell what is new.
  /// Saved quietly, so it does not rebuild anything listening for settings.
  FeedPosition? feedPosition(String source) {
    final entry = _feedPositions[source];
    if (entry is! Map || entry['id'] is! String) return null;
    final headAt = (entry['headAt'] as num?)?.toInt();
    return FeedPosition(
      id: entry['id'] as String,
      dy: (entry['dy'] as num?)?.toDouble() ?? 0,
      head: entry['head'] as String?,
      headAt: headAt == null ? null : DateTime.fromMillisecondsSinceEpoch(headAt),
    );
  }

  Future<void> setFeedPosition(String source, FeedPosition position) async {
    final positions = _feedPositions
      ..[source] = {
        'id': position.id,
        'dy': position.dy.roundToDouble(),
        if (position.head != null) 'head': position.head,
        if (position.headAt != null) 'headAt': position.headAt!.millisecondsSinceEpoch,
      };
    await _prefs.setString('feed_positions', jsonEncode(positions));
  }

  Map<String, dynamic> get _videoPositions {
    try {
      return Map<String, dynamic>.from(jsonDecode(_prefs.getString('video_positions') ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  /// Signed CDN links change their query string on every load, so a video is known by its path.
  static String videoKey(String url) {
    final uri = Uri.tryParse(url);
    return uri == null || uri.path.isEmpty ? url : uri.path;
  }

  /// Where the video at [url] was left off, if it was stopped partway through.
  Duration? videoPosition(String url) {
    final entry = _videoPositions[videoKey(url)];
    final ms = entry is Map ? (entry['p'] as num?)?.toInt() : null;
    return ms == null ? null : Duration(milliseconds: ms);
  }

  /// A null [position] forgets the video. Only the most recent 200 are kept.
  Future<void> setVideoPosition(String url, Duration? position) async {
    final positions = _videoPositions..remove(videoKey(url));
    if (position != null) {
      positions[videoKey(url)] = {'p': position.inMilliseconds, 't': DateTime.now().millisecondsSinceEpoch};
      if (positions.length > 200) {
        final oldest = positions.entries.toList()
          ..sort((a, b) => (((a.value as Map?)?['t'] as num?) ?? 0).compareTo(((b.value as Map?)?['t'] as num?) ?? 0));
        for (final entry in oldest.take(positions.length - 200)) {
          positions.remove(entry.key);
        }
      }
    }
    await _prefs.setString('video_positions', jsonEncode(positions));
  }

  List<String> get searchHistory {
    final raw = _prefs.getString('search_history');
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List).map((e) => e.toString()).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> addSearch(String query) async {
    final entry = query.trim();
    if (entry.isEmpty) return;
    final next = [entry, ...searchHistory.where((e) => e != entry)].take(20).toList();
    await _prefs.setString('search_history', jsonEncode(next));
  }

  Future<void> removeSearch(String query) async {
    final next = searchHistory.where((e) => e != query).toList();
    await _prefs.setString('search_history', jsonEncode(next));
  }

  Future<void> clearSearchHistory() async {
    await _prefs.remove('search_history');
  }

  Map<String, String> get emojis {
    final raw = _prefs.getString('emojis');
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw) as Map;
      return decoded.map((key, value) => MapEntry(key.toString(), value.toString()));
    } catch (_) {
      return const {};
    }
  }

  Future<void> saveEmojis(Map<String, String> emojis) async {
    await _prefs.setString('emojis', jsonEncode(emojis));
  }

  List<Draft> get drafts {
    final raw = _prefs.getString('drafts');
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => Draft.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveDrafts(List<Draft> drafts) async {
    await _prefs.setString('drafts', jsonEncode(drafts.map((d) => d.toJson()).toList()));
    draftsNotifier.value++;
  }

  int get nextDraftId {
    final value = _prefs.getInt('next_draft_id') ?? 1;
    _prefs.setInt('next_draft_id', value + 1);
    return value;
  }

  List<ViewedStatus> get viewed {
    final raw = _prefs.getString('viewed');
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => ViewedStatus.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveViewed(List<ViewedStatus> entries) async {
    await _prefs.setString('viewed', jsonEncode(entries.map((e) => e.toJson()).toList()));
    viewedNotifier.value++;
  }

  bool get didShowWelcome => _prefs.getBool('welcome') ?? false;

  Future<void> markWelcomeShown() async {
    await _prefs.setBool('welcome', true);
  }

  /// When GitHub Releases was last checked; not a user-facing setting, so it does not notify.
  DateTime? get lastUpdateCheckAt {
    final ms = _prefs.getInt('last_update_check_at');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setLastUpdateCheckAt(DateTime at) async {
    await _prefs.setInt('last_update_check_at', at.millisecondsSinceEpoch);
  }

  /// Local-only custom profile cover paths keyed by uid, so switching accounts keeps each
  /// account's own cover.
  Map<String, String> get customCovers {
    final raw = _prefs.getString('custom_covers');
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw) as Map;
      return decoded.map((key, value) => MapEntry(key.toString(), value.toString()));
    } catch (_) {
      return const {};
    }
  }

  String? customCoverFor(String? uid) {
    if (uid == null || uid.isEmpty) return null;
    final path = customCovers[uid];
    return (path == null || path.isEmpty) ? null : path;
  }

  Future<void> setCustomCover(String uid, String? path) async {
    final map = Map<String, String>.from(customCovers);
    if (path == null || path.isEmpty) {
      if (map.remove(uid) == null) return;
    } else {
      if (map[uid] == path) return;
      map[uid] = path;
    }
    if (map.isEmpty) {
      await _prefs.remove('custom_covers');
    } else {
      await _prefs.setString('custom_covers', jsonEncode(map));
    }
    coverNotifier.value++;
  }
}