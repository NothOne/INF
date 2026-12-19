import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'prefs.dart';
import 'temp_files.dart';
import 'version.dart';
import 'weibo_html.dart';

const updateRepo = 'NothOne/INF';
const latestReleaseUrl = 'https://github.com/$updateRepo/releases/latest';
const releasesAtomUrl = 'https://github.com/$updateRepo/releases.atom';

/// Strips a leading `v` / `V` from a release tag (`v1.9.3` → `1.9.3`).
String stripTagPrefix(String tag) =>
    tag.startsWith('v') || tag.startsWith('V') ? tag.substring(1) : tag;

/// Web page for a GitHub release tag.
String releasePageUrl(String tag) => 'https://github.com/$updateRepo/releases/tag/$tag';

/// Direct APK asset URL matching `.github/workflows/release.yml` (`INF-<version>.apk`).
String apkUrlForTag(String tag) =>
    'https://github.com/$updateRepo/releases/download/$tag/INF-${stripTagPrefix(tag)}.apk';

/// Normalizes a user- or preset-supplied GitHub proxy prefix to `http(s)://.../`.
/// Returns null for blank or invalid values so callers fall back cleanly to direct GitHub.
String? normalizeMirrorPrefix(String? raw) {
  final trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
    return null;
  }
  final withoutTrailing = trimmed.replaceFirst(RegExp(r'/+$'), '');
  return '$withoutTrailing/';
}

/// Returns the active normalized mirror prefix for [channel], or null for direct GitHub.
String? mirrorPrefixFor(UpdateChannel channel, String customMirror) {
  return switch (channel) {
    UpdateChannel.direct => null,
    UpdateChannel.custom => normalizeMirrorPrefix(customMirror),
    _ => normalizeMirrorPrefix(channel.prefix),
  };
}

/// Wraps an official GitHub URL with [mirrorPrefix] when present (`<prefix>https://github.com/...`).
String wrapGithubUrl(String githubUrl, String? mirrorPrefix) {
  final normalized = normalizeMirrorPrefix(mirrorPrefix);
  return normalized == null ? githubUrl : '$normalized$githubUrl';
}

/// Short human-readable label for the active update channel.
String updateChannelLabel(UpdateChannel channel, String customMirror) {
  if (channel != UpdateChannel.custom) return channel.label;
  final normalized = normalizeMirrorPrefix(customMirror);
  if (normalized == null) return 'GitHub 直连（未填自定义）';
  return '自定义（${Uri.parse(normalized).host}）';
}

/// A GitHub Release of INF.
class AppRelease {
  const AppRelease({
    required this.tag,
    required this.version,
    required this.pageUrl,
    required this.apkUrl,
    this.build,
    this.publishedAt,
    this.notes,
    this.sha256,
  });

  factory AppRelease.fromTag(
    String tag, {
    int? build,
    DateTime? publishedAt,
    String? notes,
    String? sha256,
    String? pageUrl,
    String? apkUrl,
  }) {
    final version = stripTagPrefix(tag);
    return AppRelease(
      tag: tag,
      version: version,
      pageUrl: pageUrl ?? releasePageUrl(tag),
      apkUrl: apkUrl ?? apkUrlForTag(tag),
      build: build,
      publishedAt: publishedAt,
      notes: notes,
      sha256: sha256,
    );
  }

  /// Raw GitHub tag (e.g. `1.9.3` or `v1.9.3`).
  final String tag;

  /// Plain semantic version without leading `v` (e.g. `1.9.3`).
  final String version;

  /// Build number (`versionCode`) extracted from the release notes, when available.
  final int? build;

  /// Release timestamp from the Atom feed, when available.
  final DateTime? publishedAt;

  /// Plain-text release notes with boilerplate install/checksum footer stripped.
  final String? notes;

  /// GitHub Release page URL (used for「在浏览器打开」and HarmonyOS).
  final String pageUrl;

  /// Direct APK download URL.
  final String apkUrl;

  /// Lowercase 64-char SHA-256 hex digest of the APK asset, when available.
  final String? sha256;

  bool get hasDetails => notes != null || sha256 != null || build != null || publishedAt != null;

  AppRelease copyWith({
    int? build,
    DateTime? publishedAt,
    String? notes,
    String? sha256,
    String? pageUrl,
    String? apkUrl,
  }) {
    return AppRelease(
      tag: tag,
      version: version,
      pageUrl: pageUrl ?? this.pageUrl,
      apkUrl: apkUrl ?? this.apkUrl,
      build: build ?? this.build,
      publishedAt: publishedAt ?? this.publishedAt,
      notes: notes ?? this.notes,
      sha256: sha256 ?? this.sha256,
    );
  }
}

final _plainTagRegex = RegExp(r'^v?\d+\.\d+(?:\.\d+)*$', caseSensitive: false);

/// Compares two dot-separated numeric versions (with optional leading `v`).
/// Returns positive if [a] > [b], negative if [a] < [b], zero if equal.
/// When version segments tie and both [buildA] and [buildB] are provided, breaks ties by build.
int compareVersions(String a, String b, {int? buildA, int? buildB}) {
  final partsA = _versionParts(a);
  final partsB = _versionParts(b);
  final len = partsA.length > partsB.length ? partsA.length : partsB.length;
  for (var i = 0; i < len; i++) {
    final va = i < partsA.length ? partsA[i] : 0;
    final vb = i < partsB.length ? partsB[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  if (buildA != null && buildB != null) {
    return buildA.compareTo(buildB);
  }
  return 0;
}

List<int> _versionParts(String raw) {
  final clean = stripTagPrefix(raw.trim()).split('+').first;
  return [for (final part in clean.split('.')) int.tryParse(part) ?? 0];
}

/// Whether [release] is strictly newer than the running app.
bool isNewerRelease(
  AppRelease release, {
  String currentVersion = appVersion,
  int currentBuild = appBuild,
}) {
  return compareVersions(
        release.version,
        currentVersion,
        buildA: release.build,
        buildB: currentBuild,
      ) >
      0;
}

/// Extracts a plain version tag from a `/releases/latest` `Location` header or an Atom `<link>`.
///
/// Accepts full URLs (`https://github.com/NothOne/INF/releases/tag/1.9.0`) and relative paths
/// (`/NothOne/INF/releases/tag/v1.9.0`). Rejects non-tag redirects (such as `/releases`) and
/// pre-release suffixes (`1.9.0-rc1`).
String? tagFromLatestRedirect(String? location) {
  if (location == null || location.trim().isEmpty) return null;
  final uri = Uri.tryParse(location.trim());
  if (uri == null) return null;
  final segments = [for (final seg in uri.pathSegments) if (seg.isNotEmpty) seg];
  final tagIndex = segments.indexOf('tag');
  if (tagIndex < 1 || segments[tagIndex - 1] != 'releases' || tagIndex != segments.length - 2) {
    return null;
  }
  final tag = Uri.decodeComponent(segments[tagIndex + 1]).trim();
  return _plainTagRegex.hasMatch(tag) ? tag : null;
}

final _entryRegex = RegExp(r'<entry\b[^>]*>([\s\S]*?)</entry>', caseSensitive: false);
final _linkTagRegex = RegExp(r'<link\b([^>]*)/?>', caseSensitive: false);
final _hrefAttrRegex = RegExp(r'''\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')''', caseSensitive: false);
final _updatedRegex = RegExp(r'<updated\b[^>]*>([^<]+)</updated>', caseSensitive: false);
final _contentRegex = RegExp(r'<content\b[^>]*>([\s\S]*?)</content>', caseSensitive: false);
final _buildInVersionRegex = RegExp(r'版本号\s*(?:<code\b[^>]*>)?\s*\d+(?:\.\d+)*\+(\d+)');
final _versionCodeRegex = RegExp(r'versionCode(?:</code\s*>)?\s*(\d+)', caseSensitive: false);
final _apkSha256Regex = RegExp(
  r'\.apk\b(?:</?code\b[^>]*>|\s)*sha256\s+([0-9a-f]{64})\b',
  caseSensitive: false,
);
final _footerBoundaryRegex = RegExp(
  r'<p\b[^>]*>\s*版本号\s*(?:<code\b|\d)|<h[1-6]\b[^>]*>\s*安装\s*</h[1-6]>|<p\b[^>]*>\s*校验值|<p\b[^>]*>\s*构建[：:]',
  caseSensitive: false,
);

/// Parses GitHub's `releases.atom` feed into [AppRelease] entries.
///
/// Tags are read from `<entry><link href="…/releases/tag/<tag>">` (guaranteed by GitHub) rather
/// than `<title>` (which is editable display text). APK SHA-256 is matched specifically against a
/// `.apk` filename so a preceding `.hap` checksum in the same list is never picked up.
List<AppRelease> parseReleaseFeed(String xml) {
  final releases = <AppRelease>[];
  for (final entryMatch in _entryRegex.allMatches(xml)) {
    final block = entryMatch.group(1) ?? '';
    String? tag;
    for (final linkMatch in _linkTagRegex.allMatches(block)) {
      final attrs = linkMatch.group(1) ?? '';
      final hrefMatch = _hrefAttrRegex.firstMatch(attrs);
      final rawHref = hrefMatch?.group(1) ?? hrefMatch?.group(2);
      final candidate = tagFromLatestRedirect(rawHref == null ? null : decodeHtmlEntities(rawHref));
      if (candidate != null) {
        tag = candidate;
        break;
      }
    }
    if (tag == null) continue;

    final updatedRaw = _updatedRegex.firstMatch(block)?.group(1)?.trim();
    final publishedAt = updatedRaw == null ? null : DateTime.tryParse(updatedRaw);

    final rawContent = _contentRegex.firstMatch(block)?.group(1);
    final html = rawContent == null ? '' : decodeHtmlEntities(rawContent);

    final buildStr =
        _buildInVersionRegex.firstMatch(html)?.group(1) ?? _versionCodeRegex.firstMatch(html)?.group(1);
    final build = buildStr == null ? null : int.tryParse(buildStr);
    final sha256 = _apkSha256Regex.firstMatch(html)?.group(1)?.toLowerCase();
    final notes = _releaseHtmlToNotes(html);

    releases.add(
      AppRelease.fromTag(
        tag,
        build: build,
        publishedAt: publishedAt,
        notes: notes.isEmpty ? null : notes,
        sha256: sha256,
      ),
    );
  }
  return releases;
}

/// Selects the matching release from parsed feed entries, preferring [preferredTag] when known.
AppRelease? pickReleaseFromFeed(List<AppRelease> entries, {String? preferredTag}) {
  if (entries.isEmpty) return null;
  if (preferredTag != null) {
    final normalized = stripTagPrefix(preferredTag);
    for (final entry in entries) {
      if (entry.tag == preferredTag || entry.version == normalized) return entry;
    }
  }
  return entries.first;
}

/// Converts GitHub Release HTML into clean plain-text paragraphs and bullet lines, dropping the
/// automated install/checksum/run footer that `release.yml` appends.
String _releaseHtmlToNotes(String html) {
  if (html.trim().isEmpty) return '';
  final footerMatch = _footerBoundaryRegex.firstMatch(html);
  final body = footerMatch == null ? html : html.substring(0, footerMatch.start);

  final structured = body
      .replaceAll(RegExp(r'<br\s*/?\s*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<li\b[^>]*>\s*(?:<p\b[^>]*>)?', caseSensitive: false), '\n• ')
      .replaceAll(RegExp(r'</(?:p|li|ul|ol|div|h[1-6])\s*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<h[1-6]\b[^>]*>', caseSensitive: false), '\n');

  final plain = decodeHtmlEntities(structured.replaceAll(RegExp(r'<[^>]*>', dotAll: true), ''));
  final lines = <String>[];
  for (final raw in plain.split('\n')) {
    final line = raw.replaceAll(RegExp(r'[ \t\r\f]+'), ' ').trim();
    if (line.isEmpty) {
      if (lines.isNotEmpty && lines.last.isNotEmpty) lines.add('');
    } else {
      lines.add(line);
    }
  }
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  return lines.join('\n');
}

/// Computes the lowercase SHA-256 hex digest of [file] by streaming chunks (O(1) memory).
Future<String> sha256OfFile(File file) async {
  final sink = _DigestSink();
  final input = sha256.startChunkedConversion(sink);
  await for (final chunk in file.openRead()) {
    input.add(chunk);
  }
  input.close();
  return sink.digest.toString().toLowerCase();
}

class _DigestSink implements Sink<Digest> {
  Digest? _value;
  Digest get digest => _value!;

  @override
  void add(Digest data) => _value = data;

  @override
  void close() {}
}

enum UpdatePhase { idle, checking, upToDate, available, failed }

enum DownloadPhase { idle, downloading, verifying, ready, failed }

/// Checks GitHub Releases for a newer INF build and streams + verifies APK downloads on Android.
///
/// Prefers `HEAD /releases/latest` (0-byte 302 redirect) for lightweight checks and falls back to
/// `releases.atom` when a mirror proxy rewrites `/releases/latest` instead of forwarding the 302.
/// `releases.atom` also supplies release notes, build number and APK SHA-256 without hitting the
/// rate-limited REST API.
class UpdateChecker extends ChangeNotifier {
  UpdateChecker._({
    this.latestUrl = latestReleaseUrl,
    this.atomUrl = releasesAtomUrl,
    this.currentVersion = appVersion,
    this.currentBuild = appBuild,
    this.apkUrlBuilder,
    this.persistCheckTime = true,
    this.mirrorPrefixProvider,
    this.autoCheckEnabledProvider,
  });

  static final UpdateChecker instance = UpdateChecker._(
    mirrorPrefixProvider: () =>
        mirrorPrefixFor(Prefs.instance.updateChannel, Prefs.instance.customUpdateMirror),
    autoCheckEnabledProvider: () => Prefs.instance.autoCheckUpdate,
  );

  @visibleForTesting
  factory UpdateChecker.forTesting({
    required String latestUrl,
    required String atomUrl,
    String currentVersion = appVersion,
    int currentBuild = appBuild,
    String Function(String tag)? apkUrlBuilder,
    bool persistCheckTime = false,
    String? Function()? mirrorPrefixProvider,
    bool Function()? autoCheckEnabledProvider,
  }) {
    return UpdateChecker._(
      latestUrl: latestUrl,
      atomUrl: atomUrl,
      currentVersion: currentVersion,
      currentBuild: currentBuild,
      apkUrlBuilder: apkUrlBuilder,
      persistCheckTime: persistCheckTime,
      mirrorPrefixProvider: mirrorPrefixProvider,
      autoCheckEnabledProvider: autoCheckEnabledProvider,
    );
  }

  static const Duration _metaTimeout = Duration(seconds: 8);
  static const Duration _chunkTimeout = Duration(seconds: 20);
  static const int _maxFeedBytes = 512 * 1024;
  static const Duration _progressInterval = Duration(milliseconds: 100);

  final String latestUrl;
  final String atomUrl;
  final String currentVersion;
  final int currentBuild;
  final String Function(String tag)? apkUrlBuilder;
  final bool persistCheckTime;
  final String? Function()? mirrorPrefixProvider;
  final bool Function()? autoCheckEnabledProvider;

  String? get _activeMirrorPrefix => normalizeMirrorPrefix(mirrorPrefixProvider?.call());

  String _resolveLatestUrl() => wrapGithubUrl(latestUrl, _activeMirrorPrefix);

  String _resolveAtomUrl() => wrapGithubUrl(atomUrl, _activeMirrorPrefix);

  String _resolveApkUrl(String tag) {
    final custom = apkUrlBuilder?.call(tag);
    if (custom != null) return wrapGithubUrl(custom, _activeMirrorPrefix);
    return wrapGithubUrl(apkUrlForTag(tag), _activeMirrorPrefix);
  }

  UpdatePhase _phase = UpdatePhase.idle;
  AppRelease? _latest;
  bool _loadingDetails = false;
  bool _detailsFailed = false;

  DownloadPhase _downloadPhase = DownloadPhase.idle;
  int _downloadedBytes = 0;
  int? _totalBytes;
  String? _downloadedApkPath;
  String? _downloadError;

  HttpClient? _metaClient;
  HttpClient? _downloadClient;
  StreamSubscription<List<int>>? _downloadSub;
  Completer<void>? _downloadCompleter;
  Future<UpdatePhase>? _inFlightCheck;
  Future<void>? _inFlightDetails;
  Future<String?>? _inFlightDownload;
  bool _cancelled = false;

  UpdatePhase get phase => _phase;
  AppRelease? get latest => _latest;
  bool get loadingDetails => _loadingDetails;
  bool get detailsFailed => _detailsFailed;

  DownloadPhase get downloadPhase => _downloadPhase;
  int get downloadedBytes => _downloadedBytes;
  int? get totalBytes => _totalBytes;
  String? get downloadedApkPath => _downloadedApkPath;
  String? get downloadError => _downloadError;

  bool get hasUpdate =>
      _latest != null &&
      isNewerRelease(_latest!, currentVersion: currentVersion, currentBuild: currentBuild);

  bool get isDownloading =>
      _downloadPhase == DownloadPhase.downloading || _downloadPhase == DownloadPhase.verifying;

  double? get downloadProgress {
    final total = _totalBytes;
    if (total == null || total <= 0) return null;
    return (_downloadedBytes / total).clamp(0.0, 1.0);
  }

  HttpClient get _http {
    return _metaClient ??= HttpClient()
      ..connectionTimeout = _metaTimeout
      ..userAgent = 'INF/$currentVersion';
  }

  /// Checks once per [interval] after startup when enabled, silently ignoring network failures.
  /// Returns [UpdatePhase.available] when a due check succeeds and finds a newer release;
  /// returns [UpdatePhase.idle] when skipped (disabled or checked within [interval]).
  Future<UpdatePhase> checkIfDue({Duration interval = const Duration(hours: 24)}) async {
    final autoEnabled = autoCheckEnabledProvider?.call() ?? true;
    if (!autoEnabled) return UpdatePhase.idle;
    if (persistCheckTime) {
      final last = Prefs.instance.lastUpdateCheckAt;
      if (last != null && DateTime.now().difference(last) < interval) return UpdatePhase.idle;
    }
    return check(silent: true);
  }

  /// Queries `/releases/latest` without following redirects (falling back to `releases.atom`
  /// when a mirror proxy does not forward the tag redirect).
  Future<UpdatePhase> check({bool silent = false}) {
    final existing = _inFlightCheck;
    if (existing != null) return existing;
    final future = _runCheck(silent: silent);
    _inFlightCheck = future;
    future.whenComplete(() {
      if (identical(_inFlightCheck, future)) _inFlightCheck = null;
    });
    return future;
  }

  Future<UpdatePhase> _runCheck({required bool silent}) async {
    final previousPhase = _phase;
    if (!silent) {
      _phase = UpdatePhase.checking;
      notifyListeners();
    }
    try {
      final fetched = await _fetchLatestRelease();
      if (fetched == null) {
        return _finishCheckFailure(silent: silent, previousPhase: previousPhase);
      }

      if (persistCheckTime) {
        await Prefs.instance.setLastUpdateCheckAt(DateTime.now());
      }

      final previous = _latest;
      if (previous != null && previous.tag == fetched.tag) {
        _latest = fetched.hasDetails ? fetched : previous;
      } else {
        _latest = fetched;
        _detailsFailed = false;
        if (!isDownloading) {
          _downloadPhase = DownloadPhase.idle;
          _downloadedApkPath = null;
          _downloadError = null;
          _downloadedBytes = 0;
          _totalBytes = null;
        }
      }

      _phase = hasUpdate ? UpdatePhase.available : UpdatePhase.upToDate;
      notifyListeners();
      return _phase;
    } catch (_) {
      return _finishCheckFailure(silent: silent, previousPhase: previousPhase);
    }
  }

  Future<AppRelease?> _fetchLatestRelease() async {
    final location = await _fetchLatestRedirectLocation();
    final tag = tagFromLatestRedirect(location);
    if (tag != null) {
      return AppRelease.fromTag(tag, apkUrl: _resolveApkUrl(tag));
    }
    // Some mirrors (e.g. gh-proxy.com) rewrite /releases/latest to their landing page instead of
    // returning GitHub's 302 to /releases/tag/<tag>, while still serving releases.atom.
    final entries = await _fetchReleaseFeed();
    if (entries == null || entries.isEmpty) return null;
    final newest = entries.first;
    return newest.copyWith(apkUrl: _resolveApkUrl(newest.tag));
  }

  UpdatePhase _finishCheckFailure({required bool silent, required UpdatePhase previousPhase}) {
    if (silent) {
      _phase = previousPhase == UpdatePhase.checking ? UpdatePhase.idle : previousPhase;
      return _phase;
    }
    _phase = UpdatePhase.failed;
    notifyListeners();
    return _phase;
  }

  Future<String?> _fetchLatestRedirectLocation() async {
    final uri = Uri.parse(_resolveLatestUrl());
    for (final method in const ['HEAD', 'GET']) {
      final request = await _http.openUrl(method, uri).timeout(_metaTimeout);
      request.followRedirects = false;
      final response = await request.close().timeout(_metaTimeout);
      final location = response.headers.value(HttpHeaders.locationHeader);
      final status = response.statusCode;
      await response.drain<void>().timeout(_metaTimeout, onTimeout: () {});
      if (status >= 300 && status < 400 && location != null) {
        return location;
      }
      if (method == 'HEAD' && status == HttpStatus.methodNotAllowed) {
        continue;
      }
      return null;
    }
    return null;
  }

  Future<List<AppRelease>?> _fetchReleaseFeed() async {
    final request = await _http.getUrl(Uri.parse(_resolveAtomUrl())).timeout(_metaTimeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/atom+xml,application/xml;q=0.9,*/*;q=0.8');
    final response = await request.close().timeout(_metaTimeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>().timeout(_metaTimeout, onTimeout: () {});
      return null;
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(_metaTimeout)) {
      bytes.addAll(chunk);
      if (bytes.length > _maxFeedBytes) break;
    }
    return parseReleaseFeed(utf8.decode(bytes, allowMalformed: true));
  }

  /// Fetches `releases.atom` to populate release notes, build number and APK SHA-256.
  Future<void> loadDetails({bool force = false}) {
    final current = _latest;
    if (current != null && current.hasDetails && !force) return Future.value();
    final existing = _inFlightDetails;
    if (existing != null) return existing;
    final future = _runLoadDetails();
    _inFlightDetails = future;
    future.whenComplete(() {
      if (identical(_inFlightDetails, future)) _inFlightDetails = null;
    });
    return future;
  }

  Future<void> _runLoadDetails() async {
    _loadingDetails = true;
    _detailsFailed = false;
    notifyListeners();
    try {
      final entries = await _fetchReleaseFeed();
      final matched = entries == null ? null : pickReleaseFromFeed(entries, preferredTag: _latest?.tag);
      if (matched == null) {
        _detailsFailed = true;
        return;
      }
      final existing = _latest;
      if (existing != null && existing.tag == matched.tag) {
        _latest = existing.copyWith(
          build: matched.build,
          publishedAt: matched.publishedAt,
          notes: matched.notes,
          sha256: matched.sha256,
        );
      } else if (existing == null) {
        _latest = matched.copyWith(apkUrl: _resolveApkUrl(matched.tag));
      } else {
        // Keep the tag reported by `/releases/latest` as authoritative; only borrow details when
        // the feed entry actually matches it.
        _detailsFailed = true;
        return;
      }
      if (_phase == UpdatePhase.available || _phase == UpdatePhase.upToDate) {
        _phase = hasUpdate ? UpdatePhase.available : UpdatePhase.upToDate;
      }
    } catch (_) {
      _detailsFailed = true;
    } finally {
      _loadingDetails = false;
      notifyListeners();
    }
  }

  /// Checks whether a verified APK for the current [latest] release is already on disk.
  Future<String?> cachedApkPath() async {
    final release = _latest;
    if (release == null) return null;
    final target = await TempFiles.file(_apkFileName(release.version));
    if (!await target.exists()) return null;
    final expected = release.sha256;
    if (expected != null) {
      final actual = await sha256OfFile(target);
      if (actual != expected) {
        await TempFiles.delete(target.path);
        return null;
      }
    }
    return target.path;
  }

  /// Downloads the APK for [latest] into `TempFiles`, verifying SHA-256 before atomic rename.
  /// Returns the ready APK file path on success, or null on cancellation/failure.
  Future<String?> download() {
    final existing = _inFlightDownload;
    if (existing != null) return existing;
    final future = _runDownload();
    _inFlightDownload = future;
    future.whenComplete(() {
      if (identical(_inFlightDownload, future)) _inFlightDownload = null;
    });
    return future;
  }

  Future<String?> _runDownload() async {
    final release = _latest;
    if (release == null) return null;

    // Make sure we have the expected SHA-256 when possible before trusting/downloading the APK.
    if (!release.hasDetails && !_detailsFailed) {
      await loadDetails();
    }
    final activeRelease = _latest ?? release;

    // Reuse an already-downloaded, verified APK so granting "install unknown apps" does not
    // force a second 30+ MB download.
    final cached = await cachedApkPath();
    if (cached != null) {
      _downloadedApkPath = cached;
      _downloadPhase = DownloadPhase.ready;
      _downloadError = null;
      notifyListeners();
      return cached;
    }

    _cancelled = false;
    _downloadPhase = DownloadPhase.downloading;
    _downloadedBytes = 0;
    _totalBytes = null;
    _downloadedApkPath = null;
    _downloadError = null;
    notifyListeners();

    final target = await TempFiles.file(_apkFileName(activeRelease.version));
    final part = await TempFiles.file('${_apkFileName(activeRelease.version)}.part');
    await TempFiles.delete(part.path);

    final client = HttpClient()
      ..connectionTimeout = _metaTimeout
      ..userAgent = 'INF/$currentVersion';
    _downloadClient = client;

    IOSink? fileSink;
    final usingMirror = _activeMirrorPrefix != null;
    try {
      final downloadUrl = _resolveApkUrl(activeRelease.tag);
      final request = await client.getUrl(Uri.parse(downloadUrl)).timeout(_metaTimeout);
      final response = await request.close().timeout(_metaTimeout);
      if (response.statusCode != HttpStatus.ok || response.headers.contentType?.mimeType == 'text/html') {
        await response.drain<void>().timeout(_metaTimeout, onTimeout: () {});
        throw HttpException('HTTP ${response.statusCode}');
      }

      final contentLength = response.contentLength;
      if (contentLength > 0) {
        _totalBytes = contentLength;
        notifyListeners();
      }

      fileSink = part.openWrite();
      final digestSink = _DigestSink();
      final hashInput = sha256.startChunkedConversion(digestSink);
      final stopwatch = Stopwatch()..start();
      var lastNotifyMs = 0;

      final completer = Completer<void>();
      _downloadCompleter = completer;
      _downloadSub = response.timeout(_chunkTimeout).listen(
        (chunk) {
          if (_cancelled) return;
          fileSink!.add(chunk);
          hashInput.add(chunk);
          _downloadedBytes += chunk.length;
          final elapsed = stopwatch.elapsedMilliseconds;
          if (elapsed - lastNotifyMs >= _progressInterval.inMilliseconds) {
            lastNotifyMs = elapsed;
            notifyListeners();
          }
        },
        onError: (Object error, StackTrace stack) {
          if (!completer.isCompleted) completer.completeError(error, stack);
        },
        onDone: () {
          if (!completer.isCompleted) completer.complete();
        },
        cancelOnError: true,
      );

      await completer.future;
      _downloadSub = null;
      _downloadCompleter = null;

      if (_cancelled) {
        await _closeSink(fileSink);
        fileSink = null;
        await TempFiles.delete(part.path);
        _resetDownloadToIdle();
        return null;
      }

      _downloadPhase = DownloadPhase.verifying;
      notifyListeners();

      await fileSink.flush();
      await fileSink.close();
      fileSink = null;
      hashInput.close();

      if (contentLength > 0 && _downloadedBytes != contentLength) {
        await TempFiles.delete(part.path);
        _failDownload('下载不完整，请重试或在浏览器中打开下载');
        return null;
      }

      final expectedSha = activeRelease.sha256;
      if (expectedSha != null) {
        final actualSha = digestSink.digest.toString().toLowerCase();
        if (actualSha != expectedSha) {
          await TempFiles.delete(part.path);
          _failDownload('安装包校验未通过（下载不完整），请重试或在浏览器中打开下载');
          return null;
        }
      }

      if (await target.exists()) await TempFiles.delete(target.path);
      await part.rename(target.path);

      _downloadedApkPath = target.path;
      _downloadPhase = DownloadPhase.ready;
      _downloadError = null;
      notifyListeners();
      return target.path;
    } catch (_) {
      await _closeSink(fileSink);
      await TempFiles.delete(part.path);
      if (_cancelled) {
        _resetDownloadToIdle();
      } else {
        _failDownload(
          usingMirror
              ? '当前镜像通道下载失败，可切换其他通道重试或在浏览器中打开下载'
              : '下载失败，GitHub 可能暂时无法直连，可切换镜像通道重试或在浏览器中打开下载',
        );
      }
      return null;
    } finally {
      _downloadSub = null;
      _downloadCompleter = null;
      if (identical(_downloadClient, client)) _downloadClient = null;
      client.close(force: true);
    }
  }

  /// Cancels an active download and cleans up its partial file.
  void cancelDownload() {
    if (!isDownloading) return;
    _cancelled = true;
    _downloadSub?.cancel();
    _downloadSub = null;
    final completer = _downloadCompleter;
    _downloadCompleter = null;
    if (completer != null && !completer.isCompleted) completer.complete();
    _downloadClient?.close(force: true);
    _downloadClient = null;
    _resetDownloadToIdle();
  }

  void _resetDownloadToIdle() {
    _downloadPhase = DownloadPhase.idle;
    _downloadedBytes = 0;
    _totalBytes = null;
    _downloadError = null;
    notifyListeners();
  }

  void _failDownload(String message) {
    _downloadPhase = DownloadPhase.failed;
    _downloadError = message;
    notifyListeners();
  }

  static String _apkFileName(String version) => 'INF-$version.apk';

  static Future<void> _closeSink(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.close();
    } catch (_) {}
  }

  @override
  void dispose() {
    cancelDownload();
    _metaClient?.close(force: true);
    _metaClient = null;
    super.dispose();
  }
}
