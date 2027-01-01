import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/api.dart';
import 'package:inf_flutter/core/cached_page.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/page_cache.dart';
import 'package:inf_flutter/core/parse.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/session.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/fixture.dart';

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.root);

  final Directory root;

  @override
  Future<String?> getApplicationSupportPath() async => '${root.path}/support';

  @override
  Future<String?> getApplicationDocumentsPath() async => '${root.path}/documents';

  @override
  Future<String?> getTemporaryPath() async => '${root.path}/cache';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('inf-profile-cache-test');
    await Directory('${root.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _Paths(root);
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
    await PageCache.instance.init();
    await PageCache.instance.clear();
    Session.instance.uid = 'u-self';
    Session.instance.state = SessionState.loggedIn;
  });

  tearDown(() async {
    await PageCache.instance.clear();
    Session.instance.uid = null;
    Session.instance.state = SessionState.loggedOut;
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  group('ProfileExtras cache', () {
    test('round-trips facts, likes, vip, coverUrl, and tabs through cachedSelfProfileExtras', () {
      final info = Fixture.load('profile_info').payload;
      final detail = Fixture.load('profile_detail').payload;
      final expected = parseProfileExtras(info, detail);

      PageCache.instance.write('u-self', 'profile_extras', {'info': info, 'detail': detail});

      final cached = WeiboApi.instance.cachedSelfProfileExtras();
      expect(cached, isNotNull);
      expect(cached!.facts, expected.facts);
      expect(cached.facts, isNotEmpty);
      expect(cached.likes, expected.likes);
      expect(cached.likes, isNotNull);
      expect(cached.vip?.url, expected.vip?.url);
      expect(cached.vip?.kind, expected.vip?.kind);
      expect(cached.vip?.level, expected.vip?.level);
      expect(cached.coverUrl, expected.coverUrl);
      expect(cached.coverUrl, isNotNull);
      expect(cached.tabs, expected.tabs);
      expect(cached.gender, expected.gender);
      expect(cached.verified, expected.verified);
    });

    test('round-trips through CachedValue with matching wrap and parse', () {
      final info = Fixture.load('profile_info').payload;
      final detail = Fixture.load('profile_detail').payload;
      final entry = CachedValue<ProfileExtras>(
        key: 'profile_extras',
        wrap: (data) {
          final map = asMap(data);
          return {'info': map?['info'], 'detail': map?['detail']};
        },
        parse: (raw) {
          final map = asMap(raw);
          if (map == null) return null;
          return parseProfileExtras(map['info'], map['detail']);
        },
      );
      entry.write({'info': info, 'detail': detail});

      final cached = entry.read();
      expect(cached, isNotNull);
      expect(cached!.facts, contains('2010-04-10 加入微博'));
      expect(cached.facts, contains('阳光信用极好'));
      expect(cached.likes, 1962158);
      expect(cached.vip, isNotNull);
      expect(cached.coverUrl, contains('mw2000'));
      expect(cached.tabs, contains(ProfileTab.posts));
    });

    test('is isolated per account scope', () {
      final info = Fixture.load('profile_info').payload;
      final detail = Fixture.load('profile_detail').payload;
      PageCache.instance.write('u-self', 'profile_extras', {'info': info, 'detail': detail});

      expect(WeiboApi.instance.cachedSelfProfileExtras(), isNotNull);

      Session.instance.uid = 'u-other';
      expect(WeiboApi.instance.cachedSelfProfileExtras(), isNull);
    });

    test('tolerates corrupt or wrong-shaped cache entries', () {
      PageCache.instance.write('u-self', 'profile_extras', 'not-a-map');
      expect(WeiboApi.instance.cachedSelfProfileExtras(), isNull);

      PageCache.instance.write('u-self', 'profile_extras', {'info': 123, 'detail': ['bad']});
      final partial = WeiboApi.instance.cachedSelfProfileExtras();
      expect(partial, isNotNull);
      expect(partial!.facts, isEmpty);
      expect(partial.likes, isNull);
      expect(partial.vip, isNull);
      expect(partial.coverUrl, isNull);
      expect(partial.tabs, ProfileTab.fallback);
    });
  });

  group('self timeline cache', () {
    test('round-trips statuses through cachedSelfTimeline and isolates accounts', () {
      final payload = Fixture.load('profile_feature').payload;
      final expected = parseUserTimeline(payload);
      expect(expected.items, isNotEmpty);

      PageCache.instance.write('u-self', 'self_posts', payload);

      final cached = WeiboApi.instance.cachedSelfTimeline();
      expect(cached, isNotNull);
      expect(
        [for (final s in cached!.items) s.id],
        [for (final s in expected.items) s.id],
      );
      expect(cached.nextCursor, expected.nextCursor);

      Session.instance.uid = 'u-other';
      expect(WeiboApi.instance.cachedSelfTimeline(), isNull);
    });

    test('returns null for empty or corrupt self_posts cache', () {
      PageCache.instance.write('u-self', 'self_posts', {'cards': <Object>[]});
      expect(WeiboApi.instance.cachedSelfTimeline(), isNull);

      PageCache.instance.write('u-self', 'self_posts', 'corrupt');
      expect(WeiboApi.instance.cachedSelfTimeline(), isNull);
    });
  });
}
