import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/temp_files.dart';
import 'package:inf_flutter/core/update_check.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestPaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _TestPaths(this.root);

  final Directory root;

  @override
  Future<String?> getTemporaryPath() async => '${root.path}/cache';

  @override
  Future<String?> getApplicationDocumentsPath() async => '${root.path}/documents';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('version comparison & URL helpers', () {
    test('compareVersions compares numeric segments and breaks ties by build', () {
      expect(compareVersions('1.10.0', '1.9.2'), greaterThan(0));
      expect(compareVersions('v1.9.3', '1.9.2'), greaterThan(0));
      expect(compareVersions('1.9.2', '1.9.2'), 0);
      expect(compareVersions('1.9.2', '1.9.2.0'), 0);
      expect(compareVersions('1.9.0', '1.9.2'), lessThan(0));
      expect(compareVersions('1.9.2', '1.9.2', buildA: 93, buildB: 92), greaterThan(0));
      expect(compareVersions('1.9.2', '1.9.2', buildA: 92, buildB: 92), 0);
      expect(compareVersions('1.9.2', '1.9.2', buildA: 91, buildB: 92), lessThan(0));
    });

    test('apkUrlForTag preserves raw tag in path and strips v prefix from filename', () {
      expect(
        apkUrlForTag('1.9.3'),
        'https://github.com/NothOne/INF/releases/download/1.9.3/INF-1.9.3.apk',
      );
      expect(
        apkUrlForTag('v1.9.3'),
        'https://github.com/NothOne/INF/releases/download/v1.9.3/INF-1.9.3.apk',
      );
    });

    test('tagFromLatestRedirect accepts valid tag URLs and rejects non-tag redirects', () {
      expect(tagFromLatestRedirect('https://github.com/NothOne/INF/releases/tag/1.9.0'), '1.9.0');
      expect(tagFromLatestRedirect('https://github.com/NothOne/INF/releases/tag/v1.9.3'), 'v1.9.3');
      expect(tagFromLatestRedirect('/NothOne/INF/releases/tag/2.0.1'), '2.0.1');
      expect(tagFromLatestRedirect('/https://github.com/NothOne/INF/releases/tag/1.9.4'), '1.9.4');
      expect(
        tagFromLatestRedirect('https://gh-proxy.com/https://github.com/NothOne/INF/releases/tag/1.9.4'),
        '1.9.4',
      );

      expect(tagFromLatestRedirect('https://github.com/NothOne/INF/releases'), isNull);
      expect(tagFromLatestRedirect('/#https://github.com/NothOne/INF/releases/latest'), isNull);
      expect(tagFromLatestRedirect('https://github.com/NothOne/INF/releases/tag/1.9.0-rc1'), isNull);
      expect(tagFromLatestRedirect('https://github.com/NothOne/INF/releases/tag/latest'), isNull);
      expect(tagFromLatestRedirect(''), isNull);
      expect(tagFromLatestRedirect(null), isNull);
    });

    test('mirror prefix helpers normalize, wrap and fall back cleanly', () {
      expect(normalizeMirrorPrefix(''), isNull);
      expect(normalizeMirrorPrefix('   '), isNull);
      expect(normalizeMirrorPrefix('gh-proxy.com'), isNull);
      expect(normalizeMirrorPrefix('https://'), isNull);
      expect(normalizeMirrorPrefix('ftp://example.com'), isNull);
      expect(normalizeMirrorPrefix('https://gh-proxy.com'), 'https://gh-proxy.com/');
      expect(normalizeMirrorPrefix('https://gh-proxy.com///'), 'https://gh-proxy.com/');
      expect(
        normalizeMirrorPrefix('http://127.0.0.1:8080/proxy'),
        'http://127.0.0.1:8080/proxy/',
      );

      expect(
        wrapGithubUrl('https://github.com/NothOne/INF/releases/latest', null),
        'https://github.com/NothOne/INF/releases/latest',
      );
      expect(
        wrapGithubUrl('https://github.com/NothOne/INF/releases/latest', 'https://gh-proxy.com'),
        'https://gh-proxy.com/https://github.com/NothOne/INF/releases/latest',
      );

      expect(mirrorPrefixFor(UpdateChannel.direct, 'https://custom.example/'), isNull);
      expect(mirrorPrefixFor(UpdateChannel.ghProxy, ''), 'https://gh-proxy.com/');
      expect(mirrorPrefixFor(UpdateChannel.custom, 'https://my.proxy'), 'https://my.proxy/');
      expect(mirrorPrefixFor(UpdateChannel.custom, 'invalid'), isNull);

      expect(updateChannelLabel(UpdateChannel.direct, ''), 'GitHub 直连');
      expect(updateChannelLabel(UpdateChannel.ghProxy, ''), 'gh-proxy.com');
      expect(updateChannelLabel(UpdateChannel.custom, 'https://my.proxy/sub'), '自定义（my.proxy）');
      expect(updateChannelLabel(UpdateChannel.custom, ''), 'GitHub 直连（未填自定义）');
    });
  });

  group('parseReleaseFeed', () {
    test('parses live Atom fixture: link tag, APK sha256 (not HAP), build and cleaned notes', () {
      final xml = File('test/fixtures/github_releases.atom').readAsStringSync();
      final entries = parseReleaseFeed(xml);
      expect(entries, hasLength(2));

      final first = entries[0];
      expect(first.tag, '1.9.0');
      expect(first.version, '1.9.0');
      expect(first.build, 90);
      expect(first.publishedAt, DateTime.utc(2026, 12, 6, 13, 25, 25));
      // Must pick the .apk checksum even though the .hap line comes first in the feed.
      expect(first.sha256, '2103268742fb25b138f1ab1036b1eb5fd2e6df17c217f7b5e7b5b2869ac18018');
      expect(first.notes, contains('微博第三方客户端'));
      expect(first.notes, contains('• 首页：关注、推荐、热搜三页左右滑动。'));
      expect(first.notes, isNot(contains('校验值')));
      expect(first.notes, isNot(contains('fe34a3bfca')));
      expect(first.notes, isNot(contains('构建：')));

      // Second entry has a custom display title; tag must still come from <link href=...>.
      final second = entries[1];
      expect(second.tag, '1.8.5');
      expect(second.build, 85);
      expect(second.sha256, '20569d696f36819f995a34d3b3452630aae531024463e352be6caf471888a3fd');
      expect(second.notes, '修复若干问题 & 优化体验。');
    });

    test('returns empty list for unreadable or malformed feed', () {
      expect(parseReleaseFeed('not xml at all'), isEmpty);
      expect(parseReleaseFeed('<feed><entry><title>1.9.9</title></entry></feed>'), isEmpty);
    });
  });

  group('UpdateChecker end-to-end against local HttpServer', () {
    late Directory tempRoot;
    late HttpServer server;
    late Uri base;
    String? redirectLocation;
    bool rejectHead = false;
    String atomBody = '';
    int atomStatus = HttpStatus.ok;
    int atomHits = 0;
    List<int> apkBytes = const [];
    int apkHits = 0;
    final requestedPaths = <String>[];
    Completer<void>? stallApk;

    setUp(() async {
      // TestWidgetsFlutterBinding installs a mock HttpOverrides that answers 400 to every
      // HttpClient request; clearing it lets these tests talk to our loopback HttpServer.
      HttpOverrides.global = null;
      tempRoot = await Directory.systemTemp.createTemp('inf-update-test');
      await Directory('${tempRoot.path}/cache').create(recursive: true);
      await Directory('${tempRoot.path}/documents').create(recursive: true);
      PathProviderPlatform.instance = _TestPaths(tempRoot);

      redirectLocation = null;
      rejectHead = false;
      atomBody = '';
      atomStatus = HttpStatus.ok;
      atomHits = 0;
      apkBytes = const [];
      apkHits = 0;
      requestedPaths.clear();
      stallApk = null;

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = Uri.parse('http://${server.address.host}:${server.port}');
      server.listen((request) async {
        final path = request.uri.path;
        requestedPaths.add(path);
        if (path == '/releases/latest' || path.endsWith('/releases/latest')) {
          if (rejectHead && request.method == 'HEAD') {
            request.response.statusCode = HttpStatus.methodNotAllowed;
            await request.response.close();
            return;
          }
          if (redirectLocation != null) {
            request.response.statusCode = HttpStatus.found;
            request.response.headers.set(HttpHeaders.locationHeader, redirectLocation!);
          } else {
            request.response.statusCode = HttpStatus.notFound;
          }
          await request.response.close();
          return;
        }
        if (path == '/releases.atom' || path.endsWith('/releases.atom')) {
          atomHits++;
          request.response.statusCode = atomStatus;
          request.response.headers.contentType = ContentType('application', 'atom+xml', charset: 'utf-8');
          request.response.write(atomBody);
          await request.response.close();
          return;
        }
        if (path.contains('/download/')) {
          apkHits++;
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType('application', 'vnd.android.package-archive');
          if (stallApk != null) {
            request.response.bufferOutput = false;
            request.response.contentLength = apkBytes.length;
            request.response.add(apkBytes.take(4).toList());
            await request.response.flush();
            await stallApk!.future;
          } else {
            request.response.contentLength = apkBytes.length;
            request.response.add(apkBytes);
          }
          try {
            await request.response.close();
          } catch (_) {}
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    UpdateChecker makeChecker({String currentVersion = '1.9.2', int currentBuild = 92}) {
      return UpdateChecker.forTesting(
        latestUrl: '$base/releases/latest',
        atomUrl: '$base/releases.atom',
        currentVersion: currentVersion,
        currentBuild: currentBuild,
        apkUrlBuilder: (tag) => '$base/download/$tag/INF-${stripTagPrefix(tag)}.apk',
      );
    }

    test('detects available update, loads Atom details, downloads, verifies sha256, and caches', () async {
      apkBytes = utf8.encode('fake-apk-binary-payload-for-1.9.3');
      final digest = sha256.convert(apkBytes).toString();
      redirectLocation = 'https://github.com/NothOne/INF/releases/tag/1.9.3';
      atomBody = '''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <entry>
    <updated>2026-12-12T10:00:00Z</updated>
    <link rel="alternate" href="https://github.com/NothOne/INF/releases/tag/1.9.3"/>
    <title>1.9.3</title>
    <content type="html">&lt;p&gt;新增应用内检查更新。&lt;/p&gt;
&lt;p&gt;版本号 &lt;code&gt;1.9.3+93&lt;/code&gt;。&lt;/p&gt;
&lt;ul&gt;&lt;li&gt;&lt;code&gt;INF-1.9.3.apk&lt;/code&gt; &lt;code&gt;sha256 $digest&lt;/code&gt;&lt;/li&gt;&lt;/ul&gt;</content>
  </entry>
</feed>
''';

      final checker = makeChecker();
      addTearDown(checker.dispose);

      expect(await checker.check(), UpdatePhase.available);
      expect(checker.hasUpdate, isTrue);
      expect(checker.latest?.version, '1.9.3');

      await checker.loadDetails();
      expect(checker.detailsFailed, isFalse);
      expect(checker.latest?.build, 93);
      expect(checker.latest?.sha256, digest);
      expect(checker.latest?.notes, '新增应用内检查更新。');

      final downloaded = await checker.download();
      expect(downloaded, isNotNull);
      expect(checker.downloadPhase, DownloadPhase.ready);
      expect(await File(downloaded!).exists(), isTrue);
      expect(await (await TempFiles.file('INF-1.9.3.apk.part')).exists(), isFalse);
      expect(apkHits, 1);

      // Re-invoking download reuses the verified APK without hitting the server again.
      final reused = await checker.download();
      expect(reused, downloaded);
      expect(apkHits, 1);
    });

    test('reports up-to-date when latest tag is older or equal, and falls back from HEAD 405 to GET', () async {
      rejectHead = true;
      redirectLocation = 'https://github.com/NothOne/INF/releases/tag/1.9.0';

      final checker = makeChecker(currentVersion: '1.9.2', currentBuild: 92);
      addTearDown(checker.dispose);

      expect(await checker.check(), UpdatePhase.upToDate);
      expect(checker.hasUpdate, isFalse);
    });

    test('handles non-tag redirect cleanly (failed on manual, idle on silent)', () async {
      redirectLocation = 'https://github.com/NothOne/INF/releases';

      final checker = makeChecker();
      addTearDown(checker.dispose);

      expect(await checker.check(silent: true), UpdatePhase.idle);
      expect(await checker.check(), UpdatePhase.failed);
    });

    test('handles unreadable Atom feed without discarding latest tag', () async {
      redirectLocation = 'https://github.com/NothOne/INF/releases/tag/1.9.5';
      atomBody = '<html>rate limited or proxy page</html>';

      final checker = makeChecker();
      addTearDown(checker.dispose);

      expect(await checker.check(), UpdatePhase.available);
      await checker.loadDetails();
      expect(checker.detailsFailed, isTrue);
      expect(checker.latest?.tag, '1.9.5');
    });

    test('deletes partial file and fails when APK sha256 does not match', () async {
      apkBytes = utf8.encode('corrupted-half-download');
      redirectLocation = 'https://github.com/NothOne/INF/releases/tag/1.9.4';
      atomBody = '''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <entry>
    <link rel="alternate" href="https://github.com/NothOne/INF/releases/tag/1.9.4"/>
    <content type="html">&lt;ul&gt;&lt;li&gt;&lt;code&gt;INF-1.9.4.apk&lt;/code&gt; &lt;code&gt;sha256 ${'0' * 64}&lt;/code&gt;&lt;/li&gt;&lt;/ul&gt;</content>
  </entry>
</feed>
''';

      final checker = makeChecker();
      addTearDown(checker.dispose);

      expect(await checker.check(), UpdatePhase.available);
      final path = await checker.download();
      expect(path, isNull);
      expect(checker.downloadPhase, DownloadPhase.failed);
      expect(checker.downloadError, contains('校验'));
      expect(await (await TempFiles.file('INF-1.9.4.apk')).exists(), isFalse);
      expect(await (await TempFiles.file('INF-1.9.4.apk.part')).exists(), isFalse);
    });

    test('cancelling an active download aborts promptly and removes .part file', () async {
      apkBytes = List<int>.filled(64, 42);
      stallApk = Completer<void>();
      redirectLocation = 'https://github.com/NothOne/INF/releases/tag/1.9.6';
      atomStatus = HttpStatus.internalServerError;

      final checker = makeChecker();
      addTearDown(checker.dispose);

      expect(await checker.check(), UpdatePhase.available);
      final downloadFuture = checker.download();

      // Wait until the first bytes arrive and downloading is active.
      while (!checker.isDownloading || checker.downloadedBytes == 0) {
        if (checker.downloadPhase == DownloadPhase.failed) {
          fail('download failed unexpectedly: ${checker.downloadError}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      checker.cancelDownload();
      final result = await downloadFuture.timeout(const Duration(seconds: 2));
      stallApk!.complete();

      expect(result, isNull);
      expect(checker.downloadPhase, DownloadPhase.idle);
      expect(await (await TempFiles.file('INF-1.9.6.apk.part')).exists(), isFalse);
    });

    test('falls back to releases.atom when mirror rewrites /releases/latest and reuses details', () async {
      apkBytes = utf8.encode('mirrored-apk-payload');
      final digest = sha256.convert(apkBytes).toString();
      redirectLocation = '/#https://github.com/NothOne/INF/releases/latest';
      atomBody = '''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <entry>
    <updated>2026-12-19T12:00:00Z</updated>
    <link rel="alternate" href="https://github.com/NothOne/INF/releases/tag/1.9.8"/>
    <title>1.9.8</title>
    <content type="html">&lt;p&gt;镜像通道说明。&lt;/p&gt;
&lt;p&gt;版本号 &lt;code&gt;1.9.8+98&lt;/code&gt;。&lt;/p&gt;
&lt;ul&gt;&lt;li&gt;&lt;code&gt;INF-1.9.8.apk&lt;/code&gt; &lt;code&gt;sha256 $digest&lt;/code&gt;&lt;/li&gt;&lt;/ul&gt;</content>
  </entry>
</feed>
''';

      var activeMirror = '$base/mirror';
      final checker = UpdateChecker.forTesting(
        latestUrl: '$base/releases/latest',
        atomUrl: '$base/releases.atom',
        currentVersion: '1.9.5',
        currentBuild: 95,
        apkUrlBuilder: (tag) => '$base/download/$tag/INF-${stripTagPrefix(tag)}.apk',
        mirrorPrefixProvider: () => activeMirror,
      );
      addTearDown(checker.dispose);

      expect(await checker.check(), UpdatePhase.available);
      expect(checker.latest?.tag, '1.9.8');
      expect(checker.latest?.notes, '镜像通道说明。');
      expect(atomHits, 1);
      expect(requestedPaths.any((p) => p.startsWith('/mirror/')), isTrue);

      await checker.loadDetails();
      expect(atomHits, 1);

      activeMirror = '$base/mirror2';
      final downloaded = await checker.download();
      expect(downloaded, isNotNull);
      expect(requestedPaths.any((p) => p.startsWith('/mirror2/')), isTrue);
    });

    test('checkIfDue respects autoCheckEnabledProvider and 24-hour interval', () async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.instance.init();
      redirectLocation = 'https://github.com/NothOne/INF/releases/tag/1.9.9';

      var autoEnabled = false;
      final checker = UpdateChecker.forTesting(
        latestUrl: '$base/releases/latest',
        atomUrl: '$base/releases.atom',
        currentVersion: '1.9.5',
        currentBuild: 95,
        persistCheckTime: true,
        autoCheckEnabledProvider: () => autoEnabled,
      );
      addTearDown(checker.dispose);

      // Disabled: skips network and stays idle.
      expect(await checker.checkIfDue(), UpdatePhase.idle);
      expect(requestedPaths, isEmpty);

      // Enabled and never checked: checks and records timestamp.
      autoEnabled = true;
      expect(await checker.checkIfDue(), UpdatePhase.available);
      expect(Prefs.instance.lastUpdateCheckAt, isNotNull);
      final hitsAfterFirst = requestedPaths.length;

      // Checked less than 24h ago: skips network and returns idle (no repeated popup).
      expect(await checker.checkIfDue(), UpdatePhase.idle);
      expect(requestedPaths.length, hitsAfterFirst);

      // Older than 24h: checks again and returns available.
      await Prefs.instance.setLastUpdateCheckAt(DateTime.now().subtract(const Duration(hours: 25)));
      expect(await checker.checkIfDue(), UpdatePhase.available);
      expect(requestedPaths.length, greaterThan(hitsAfterFirst));
    });
  });
}
