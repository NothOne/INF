import 'dart:math' as math;

import 'session.dart';
import 'weibo_com_session.dart';

String sanitizeImageUrl(String? value) => secureUrl(value);

/// Android refuses cleartext HTTP in the WebView and the video player, and the API still hands
/// out `http://` links and video URLs whose hosts all answer on HTTPS.
String secureUrl(String? value) {
  if (value == null) return '';
  var url = value.trim();
  if (url.startsWith('//')) url = 'https:$url';
  if (url.toLowerCase().startsWith('http://')) url = 'https://${url.substring(7)}';
  return url;
}

/// Weibo's video CDN signs each address with an `Expires` time (Unix seconds); past it the CDN
/// answers 403. Unsigned addresses never expire.
bool signedUrlExpired(String url, DateTime now) {
  final expires = int.tryParse(Uri.tryParse(url)?.queryParameters['Expires'] ?? '');
  return expires != null && expires * 1000 <= now.millisecondsSinceEpoch;
}

/// sinaimg wants Weibo as the referrer; chat attachments on `upload.api.weibo.com` also need the
/// signed-in weibo.com Cookie and chat Referer; third-party covers (Bilibili's hdslb.com) refuse
/// Weibo's referrer and get none.
///
/// `weibocdn.com` (video and podcast CDN) checks the referrer before the address's `ssig`: with no
/// Weibo referrer it answers 403 `byte-error-code 00068` (deny code 68) even for a valid signature,
/// and only with one does the request reach the signature check. The players take these headers.
Map<String, String> weiboImageHeaders([String? url]) {
  final host = url == null ? null : Uri.tryParse(sanitizeImageUrl(url))?.host.toLowerCase();
  if (host == 'upload.api.weibo.com') {
    final cookie = WeiboComSession.instance.cachedCookie;
    return {
      'Referer': 'https://api.weibo.com/chat',
      'User-Agent': Session.instance.userAgent,
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };
  }
  final weibo = host == null ||
      host.endsWith('sinaimg.cn') ||
      host.endsWith('weibo.com') ||
      host.endsWith('weibo.cn') ||
      host.endsWith('weibocdn.com');
  return {
    if (weibo) 'Referer': 'https://m.weibo.cn/',
    'User-Agent': Session.instance.userAgent,
  };
}

final RegExp _sinaimg = RegExp(r'^(https://[^/]*sinaimg\.cn/)([A-Za-z0-9_.]+)/([^/]+)$');

/// sinaimg serves every picture at a handful of sizes named by the first path segment
/// (`orj360`, `mw690`, `large`, …). Returns [url] unchanged when it is not such a URL.
String sinaimgSized(String url, String size) {
  final clean = sanitizeImageUrl(url);
  final match = _sinaimg.firstMatch(clean);
  if (match == null) return clean;
  return '${match.group(1)!}$size/${match.group(3)!}';
}

final RegExp _avatarCrop = RegExp(r'(/crop\.\d+\.\d+\.\d+\.\d+)\.\d+/');
final RegExp _avatarSize = RegExp(r'(sinaimg\.cn)/(orj|thumb|mw)\d+/');

/// An avatar at its full size: the crop's last number is the size it is drawn at, and 1024 is
/// the largest; the signature in the query does not cover it.
String avatarLarge(String url) => _avatarCrop.hasMatch(url)
    ? url.replaceFirstMapped(_avatarCrop, (m) => '${m[1]}.1024/')
    : url.replaceFirstMapped(_avatarSize, (m) => '${m[1]}/large/');

/// The width to decode a [width]×[height] picture at, or null for its own size. Impeller clamps a
/// decode to the GPU's largest texture ([maxTexture]; 8192 on HarmonyOS tablets) one side at a
/// time, which squashes a long picture rather than scaling it, so a picture taller than that is
/// asked for narrower, keeping its shape. An [original] can be tens of megapixels; past 4096 wide
/// the extra decode buys no visible detail even at full zoom, only memory.
int? viewerDecodeWidth({required int width, required int height, required bool original, required int maxTexture}) {
  if (width <= 0 || height <= 0) return null;
  var decode = width;
  if (original) decode = math.min(decode, 4096);
  // Headroom: the API's size can be off by a few pixels from the file's.
  final fit = maxTexture * 0.95;
  if (decode * height / width > fit) decode = (fit * width / height).floor();
  return decode < width ? decode : null;
}
