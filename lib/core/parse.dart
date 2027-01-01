import 'dart:convert';
import 'dart:math' as math;

import 'links.dart';
import 'models.dart';
import 'weibo_html.dart';
import 'weibo_json.dart';
import 'weibo_time.dart';

/// Everything a JSON answer becomes, plus the three things every reader of it needs: the lenient
/// scalar readers, the time and count formatting, and the HTML-to-text for a post's words. They
/// live in their own files — `weibo_json.dart`, `weibo_time.dart`, `weibo_html.dart` — because they
/// are pure and are used far from the parsers; this file re-exports them so a caller still has one
/// import for "read Weibo's answer".
export 'weibo_html.dart';
export 'weibo_json.dart';
export 'weibo_time.dart';

// ---------------------------------------------------------------------------------------------
// Users and statuses

final _defaultAvatar = RegExp(r'default_avatar_(male|female)_\d+');

/// m.weibo.cn's comments give an account still on the default avatar a dead address,
/// `ss1.sinaimg.cn/orj480/default_avatar_male_180&690`; the picture lives under `default/images`.
String defaultAvatarFixed(String url) {
  final match = _defaultAvatar.firstMatch(url);
  if (match == null || url.contains('/default/images/')) return url;
  return 'https://tvax1.sinaimg.cn/default/images/default_avatar_${match.group(1)}_180.gif';
}

User? toUser(dynamic element) {
  final json = asMap(element);
  if (json == null) return null;
  final id = idOf(json['id']);
  if (id == null) return null;
  String? avatar;
  for (final key in ['avatar_hd', 'avatar_large', 'profile_image_url']) {
    final value = textOf(json[key]);
    if (value != null && value.isNotEmpty) {
      avatar = defaultAvatarFixed(value);
      break;
    }
  }
  final followers = countOf(json['followers_count']);
  final rawGender = textOf(json['gender']);
  return User(
    id: id,
    screenName: textOf(json['screen_name']) ?? '',
    avatarUrl: avatar,
    description: textOf(json['description']) ?? '',
    verified: boolOf(json['verified']),
    verifiedBadge: verifiedBadgeOf(json),
    gender: rawGender == 'm' || rawGender == 'f' ? rawGender : null,
    vip: vipIconOf(json),
    followersCount: followers != 0 ? followers : countOf(json['followers_count_str']),
    followingCount: countOf(json['follow_count']),
    statusesCount: countOf(json['statuses_count']),
    following: boolOf(json['following']),
  );
}

Status? toStatus(dynamic element) {
  final json = asMap(element);
  if (json == null) return null;
  final id = idOf(json['id']) ?? idOf(json['mid']);
  if (id == null) return null;
  final html = textOf(json['text']) ?? textOf(json['raw_text']) ?? '';
  final rich = weiboHtmlToRichText(html);
  final convertedText = rich.text;
  final links = _mergeUrlStructImages(json, rich.links);
  final pageInfo = asMap(json['page_info']);
  // Parsed before the outer media is decided: weibo.com's copy of a repost repeats the quoted
  // post's video in the repost's own `page_info`, and that video belongs to the quoted block.
  final repost = toStatus(json['retweeted_status']);
  final mixed = _mediaFromMixMedia(json);
  final List<Media> media;
  if (mixed.isNotEmpty) {
    _applyPicVideo(mixed, textOf(json['pic_video']));
    media = mixed;
  } else {
    final pics = _imagesFromPics(json);
    final baseImages = pics.isNotEmpty ? pics : _imagesFromPicInfos(json);
    final images = _completeImagesFromPicIds(json, baseImages);
    _applyPicVideo(images, textOf(json['pic_video']));
    media = <Media>[...images];
  }
  final video = _videoFrom(pageInfo);
  if (video != null &&
      !_quotedHasVideo(repost, video) &&
      !media.any((m) => m.kind == MediaKind.video && _videoKey(m.url) == _videoKey(video.url))) {
    media.add(video);
  }

  final topicNames = <String>{
    ...RegExp(r'#([^#\n]+)#').allMatches(convertedText).map((m) => m.group(1)!),
    ...asList(json['topic_struct'])
        .map((e) => textOf(asMap(e)?['topic_title']))
        .whereType<String>()
        .where((value) => value.isNotEmpty),
  }.toList();

  final sourceText = textOf(json['source']);
  final author = toUser(json['user']) ?? const User(id: '', screenName: '');
  final vote = _voteOf(pageInfo);
  final live = _liveFrom(pageInfo, fallbackAuthor: author, fallbackMid: id);
  final hasVote = vote != null || intOf(json['is_vote']) == 1 || boolOf(json['is_vote']);
  return Status(
    id: id,
    author: author,
    text: convertedText,
    createdAt: parseWeiboTime(textOf(json['created_at'])),
    source: sourceText == null ? null : weiboHtmlToText(sourceText).trim(),
    media: media,
    repostOf: repost,
    repostsCount: countOf(json['reposts_count']),
    commentsCount: countOf(json['comments_count']),
    likesCount: countOf(json['attitudes_count']),
    liked: intOf(json['attitudes_status']) == 1 || boolOf(json['liked']),
    favorited: boolOf(json['favorited']),
    topics: topicNames.map(Topic.new).toList(),
    place: pageInfo != null && textOf(pageInfo['type']) == 'place'
        ? Place(
            textOf(pageInfo['page_title']) ?? '',
            url: _pageUrlOf(pageInfo),
            address: textOf(pageInfo['content1']),
            summary: textOf(pageInfo['content2']),
            picUrl: textOf(asMap(pageInfo['page_pic'])?['url']),
          )
        : null,
    article: _articleCard(pageInfo),
    card: (vote != null || live != null) ? null : _linkCard(pageInfo),
    audio: _voiceOf(asMap(json['blog_audio'])) ?? _audioFrom(pageInfo) ?? _voiceFromStub(html),
    live: live,
    vote: vote,
    hasVote: hasVote,
    links: links,
    isLongText: boolOf(json['isLongText']) || hasWeiboExpandMarker(html),
    region: textOf(json['region_name']),
    pinned: intOf(json['isTop']) == 1 ||
        (textOf(asMap(json['title'])?['text'])?.contains('置顶') ?? false),
    editCount: intOf(json['edit_count']) ?? 0,
    visibleType: intOf(asMap(json['visible'])?['type']),
  );
}

List<Media> _imagesFromPics(Map<String, dynamic> json) {
  final pics = json['pics'];
  final elements = <dynamic>[];
  if (pics is List) {
    elements.addAll(pics);
  } else if (pics is Map) {
    final entries = pics.entries.toList()
      ..sort((a, b) {
        final ai = int.tryParse(a.key.toString()) ?? 1 << 30;
        final bi = int.tryParse(b.key.toString()) ?? 1 << 30;
        return ai.compareTo(bi);
      });
    elements.addAll(entries.map((e) => e.value));
  }
  final result = <Media>[];
  for (final element in elements) {
    final pic = asMap(element);
    if (pic == null) continue;
    final large = asMap(pic['large']);
    final largeUrl = textOf(large?['url']);
    final preview = textOf(pic['url']);
    final url = (largeUrl != null && largeUrl.isNotEmpty) ? largeUrl : preview;
    if (url == null || url.isEmpty) continue;
    final geo = asMap(large?['geo']) ?? asMap(pic['geo']);
    // An all-video post lists one entry per video here, `type: video`, each with its own playable
    // address and length; the post's `page_info` names one of them again at another rendition.
    if (textOf(pic['type']) == 'video') {
      final playable = textOf(pic['videoSrc']);
      if (playable != null && playable.isNotEmpty) {
        result.add(Media.video(
          playable,
          previewUrl: (preview != null && preview.isNotEmpty) ? preview : url,
          durationMs: ((doubleOf(pic['duration']) ?? 0) * 1000).round(),
        ));
        continue;
      }
    }
    result.add(Media.image(
      url,
      previewUrl: (preview != null && preview.isNotEmpty) ? preview : url,
      width: intOf(geo?['width']) ?? 0,
      height: intOf(geo?['height']) ?? 0,
      liveUrl: _liveUrlOf(pic, 'videoSrc'),
    ));
  }
  return result;
}

/// A live photo's motion clip. m.weibo.cn names it `videoSrc`, weibo.com `video`; when only the
/// clip's `fid` survives, video.weibo.com still redirects the bare livephoto address to a signed one.
/// GIFs carry the same fields with an mp4, so only `type: livephoto` counts.
String? _liveUrlOf(Map<String, dynamic> pic, String key) {
  if (textOf(pic['type']) != 'livephoto') return null;
  final url = textOf(pic[key]) ?? textOf(pic['video']);
  if (url != null && url.isNotEmpty) return url;
  final fid = textOf(pic['fid']);
  if (fid != null && fid.isNotEmpty) return livePhotoUrl(fid);
  return null;
}

String livePhotoUrl(String fid) => 'https://video.weibo.com/media/play?livephoto='
    '${Uri.encodeComponent('https://livephoto.us.sinaimg.cn/$fid.mov')}';

/// weibo.com's `pic_video` lists the live pictures as `index:fid` pairs, e.g. `0:000C6S…,2:000Fx…`.
void _applyPicVideo(List<Media> images, String? picVideo) {
  if (picVideo == null || picVideo.isEmpty) return;
  for (final pair in picVideo.split(',')) {
    final colon = pair.indexOf(':');
    if (colon <= 0) continue;
    final index = int.tryParse(pair.substring(0, colon).trim());
    final fid = pair.substring(colon + 1).trim();
    if (index == null || index < 0 || index >= images.length || fid.isEmpty) continue;
    final image = images[index];
    if (image.kind != MediaKind.image || image.isLive) continue;
    images[index] = Media.image(
      image.url,
      previewUrl: image.previewUrl,
      width: image.width,
      height: image.height,
      liveUrl: livePhotoUrl(fid),
    );
  }
}

List<Media> _mediaFromMixMedia(Map<String, dynamic> json) {
  final items = asList(asMap(json['mix_media_info'])?['items']);
  if (items.isEmpty) return const [];
  final result = <Media>[];
  for (final element in items) {
    final item = asMap(element);
    if (item == null) continue;
    final type = textOf(item['type']);
    final data = asMap(item['data']);
    if (data == null) continue;
    if (type == 'video') {
      final video = _videoFrom(data);
      if (video != null) result.add(video);
    } else if (type == 'pic') {
      final image = _imageFromPicInfo(data);
      if (image != null) result.add(image);
    }
  }
  return result;
}

/// Completes picture lists when `pic_ids` carries more entries than `pics` or `pic_infos`:
/// m.weibo.cn caps `pics` at 9 on mixed-media posts and omits `pics` on some retweeted payloads,
/// while still listing every id in `pic_ids`.
List<Media> _completeImagesFromPicIds(Map<String, dynamic> json, List<Media> existing) {
  final ids = asList(json['pic_ids']).map(idOf).whereType<String>().where((id) => id.isNotEmpty).toList();
  if (ids.isEmpty) return existing;
  final seen = <String>{
    for (final media in existing) ?(picIdOfUrl(media.url) ?? picIdOfUrl(media.previewUrl)),
  };
  final missing = [for (final id in ids) if (seen.add(id)) id];
  if (missing.isEmpty) return existing;
  final host = existing.map((m) => sinaimgHostOf(m.url) ?? sinaimgHostOf(m.previewUrl)).whereType<String>().firstOrNull ??
      sinaimgHostOf(textOf(json['original_pic']) ?? textOf(json['bmiddle_pic']) ?? textOf(json['thumbnail_pic']));
  return [
    ...existing,
    for (final pid in missing) mediaFromPicId(pid, host: host),
  ];
}

List<Media> _imagesFromPicInfos(Map<String, dynamic> json) {
  final ids = asList(json['pic_ids']);
  final infos = asMap(json['pic_infos']);
  final infoList = <Map<String, dynamic>>[];
  if (infos != null) {
    if (ids.isEmpty) {
      // Some retweeted_status payloads contain pic_infos but no pic_ids.
      infoList.addAll(infos.values.map(asMap).whereType<Map<String, dynamic>>());
    } else {
      for (final idElement in ids) {
        final picId = idOf(idElement);
        final info = picId == null ? null : asMap(infos[picId]);
        if (info != null) infoList.add(info);
      }
    }
  } else if (json['pic_infos'] is List) {
    infoList.addAll(asList(json['pic_infos']).map(asMap).whereType<Map<String, dynamic>>());
  }
  if (infoList.isEmpty) return const [];
  final result = <Media>[];
  for (final info in infoList) {
    final image = _imageFromPicInfo(info);
    if (image != null) result.add(image);
  }
  return result;
}

Media? _imageFromPicInfo(Map<String, dynamic> info) {
  Map<String, dynamic>? original;
  for (final name in ['mw2000', 'largest', 'original', 'large', 'woriginal']) {
    final candidate = asMap(info[name]);
    final url = textOf(candidate?['url']);
    if (candidate != null && url != null && url.isNotEmpty) {
      original = candidate;
      break;
    }
  }
  if (original == null) return null;
  Map<String, dynamic>? preview;
  for (final name in ['bmiddle', 'large', 'thumbnail']) {
    final candidate = asMap(info[name]);
    final url = textOf(candidate?['url']);
    if (candidate != null && url != null && url.isNotEmpty) {
      preview = candidate;
      break;
    }
  }
  Map<String, dynamic>? size;
  for (final name in ['largest', 'original', 'mw2000', 'large', 'woriginal']) {
    final candidate = asMap(info[name]);
    if (candidate != null && ((intOf(candidate['width']) ?? 0) > 0 || (intOf(candidate['height']) ?? 0) > 0)) {
      size = candidate;
      break;
    }
  }
  final url = textOf(original['url'])!;
  String? hdrUrl;
  for (final name in ['mw2000', 'largest', 'original', 'large', 'woriginal']) {
    final candidate = textOf(asMap(info[name])?['hdr_url']);
    if (candidate != null && candidate.isNotEmpty) {
      hdrUrl = candidate;
      break;
    }
  }
  return Media.image(
    url,
    previewUrl: textOf(preview?['url']) ?? url,
    width: intOf(size?['width']) ?? 0,
    height: intOf(size?['height']) ?? 0,
    liveUrl: _liveUrlOf(info, 'video'),
    hdrUrl: hdrUrl,
    isHdr: hdrUrl != null,
  );
}

/// Attaches bundled picture lists from weibo.com's `url_struct` (such as 「查看2张图片」 in a
/// repost chain) onto the corresponding [WeiboLink]s in [base].
Map<String, WeiboLink> _mergeUrlStructImages(Map<String, dynamic> json, Map<String, WeiboLink> base) {
  final structs = asList(json['url_struct']).map(asMap).whereType<Map<String, dynamic>>().toList();
  if (structs.isEmpty) return base;
  var result = base;
  void attach(String key, List<Media> images, String? title) {
    if (identical(result, base)) result = Map<String, WeiboLink>.from(base);
    final existing = result[key];
    final currentLabel = existing?.label ?? '';
    final label = images.length > 1 && (currentLabel.isEmpty || currentLabel == '查看图片')
        ? (title != null && title.isNotEmpty && title != '查看图片' ? title : '查看${images.length}张图片')
        : (currentLabel.isNotEmpty ? currentLabel : (title ?? ''));
    result[key] = WeiboLink(
      url: key,
      label: label,
      kind: existing?.kind ?? LinkKind.web,
      images: images,
    );
  }

  for (final entry in structs) {
    final parsed = _completeImagesFromPicIds(entry, _imagesFromPicInfos(entry));
    if (parsed.isEmpty) {
      final ori = textOf(entry['ori_url']);
      if (ori != null && linkTargetOf(ori) is SuperTopicTarget && !result.containsKey(ori)) {
        if (identical(result, base)) result = Map<String, WeiboLink>.from(base);
        result[ori] = WeiboLink(
          url: ori,
          label: textOf(entry['url_title']) ?? '超话',
          kind: LinkKind.superTopic,
        );
      }
      continue;
    }
    final title = textOf(entry['url_title']);
    final entryPids = {
      for (final img in parsed) ?picIdOfUrl(img.url),
    };
    var matched = false;
    for (final candidate in [textOf(entry['short_url']), textOf(entry['ori_url']), textOf(entry['h5_target_url'])]) {
      if (candidate != null && result.containsKey(candidate)) {
        attach(candidate, parsed, title);
        matched = true;
      }
    }
    for (final key in result.keys.toList()) {
      final pid = picIdOfUrl(key);
      if (pid != null && entryPids.contains(pid)) {
        attach(key, parsed, title);
        matched = true;
      }
    }
    if (!matched) {
      final fallback = parsed.first.url;
      attach(fallback, parsed, title);
    }
  }
  return result;
}

/// Folds richer media and bundled link pictures from weibo.com's `ajax/statuses/show` into the
/// [Status] parsed from m.weibo.cn, keeping m.weibo.cn's text and URLs as the anchor keys.
Status mergeStatusDetails(Status base, Status supplemental) {
  final baseVideos = base.media.where((m) => m.kind == MediaKind.video).toList();
  final extraVideos = supplemental.media.where((m) => m.kind == MediaKind.video).toList();
  final baseHdr = base.media.where((m) => m.hasHdr).length;
  final extraHdr = supplemental.media.where((m) => m.hasHdr).length;
  final baseVideoRes = baseVideos.fold<int>(0, (best, m) => best >= _videoUrlRes(m.url) ? best : _videoUrlRes(m.url));
  final extraVideoRes = extraVideos.fold<int>(0, (best, m) => best >= _videoUrlRes(m.url) ? best : _videoUrlRes(m.url));
  final media = (supplemental.media.length > base.media.length ||
          (supplemental.media.length == base.media.length &&
              (extraVideos.length > baseVideos.length ||
                  (extraVideos.length == baseVideos.length &&
                      (extraHdr > baseHdr || (extraHdr == baseHdr && extraVideoRes > baseVideoRes))))))
      ? supplemental.media
      : base.media;

  final byPid = <String, WeiboLink>{};
  for (final link in supplemental.links.values) {
    if (link.images.isEmpty) continue;
    for (final img in link.images) {
      final pid = picIdOfUrl(img.url) ?? picIdOfUrl(img.previewUrl);
      if (pid != null) byPid[pid] = link;
    }
  }

  final adoptText = base.isLongText &&
      !supplemental.isLongText &&
      supplemental.text.length > base.text.length;
  var links = base.links;
  if (adoptText && supplemental.links.isNotEmpty) {
    final mergedLinks = Map<String, WeiboLink>.from(base.links);
    for (final entry in supplemental.links.entries) {
      final prev = mergedLinks[entry.key];
      if (prev == null || entry.value.images.length >= prev.images.length) {
        mergedLinks[entry.key] = entry.value;
      }
    }
    links = mergedLinks;
  }
  final effectiveText = adoptText ? supplemental.text : base.text;
  if (byPid.isNotEmpty) {
    Map<String, WeiboLink>? updated;
    for (final entry in links.entries) {
      final pid = picIdOfUrl(entry.key);
      final richer = pid == null ? null : byPid[pid];
      if (richer != null && richer.images.length > entry.value.images.length) {
        updated ??= Map<String, WeiboLink>.from(links);
        final label = richer.images.length > 1 && (entry.value.label.isEmpty || entry.value.label == '查看图片')
            ? '查看${richer.images.length}张图片'
            : entry.value.label;
        updated[entry.key] = WeiboLink(
          url: entry.key,
          label: label,
          kind: entry.value.kind,
          images: richer.images,
        );
      }
    }
    // Also attach directly for any inline image URL present in text that had no WeiboLink entry yet.
    for (final imageUrl in inlineSinaimgUrls(effectiveText)) {
      if ((updated ?? links).containsKey(imageUrl)) continue;
      final pid = picIdOfUrl(imageUrl);
      final richer = pid == null ? null : byPid[pid];
      if (richer != null && richer.images.length > 1) {
        updated ??= Map<String, WeiboLink>.from(links);
        updated[imageUrl] = WeiboLink(
          url: imageUrl,
          label: '查看${richer.images.length}张图片',
          images: richer.images,
        );
      }
    }
    if (updated != null) links = updated;
  }

  final repost = (base.repostOf != null && supplemental.repostOf != null && base.repostOf!.id == supplemental.repostOf!.id)
      ? mergeStatusDetails(base.repostOf!, supplemental.repostOf!)
      : base.repostOf;
  final vote = supplemental.vote ?? base.vote;
  final hasVote = base.hasVote || supplemental.hasVote;

  if (!adoptText &&
      identical(media, base.media) &&
      identical(links, base.links) &&
      identical(repost, base.repostOf) &&
      identical(vote, base.vote) &&
      hasVote == base.hasVote) {
    return base;
  }
  return base.copyWith(
    text: adoptText ? supplemental.text : null,
    isLongText: adoptText ? false : null,
    media: media,
    links: links,
    repostOf: repost,
    vote: vote,
    hasVote: hasVote,
  );
}

/// The same video served at another rendition: the CDN address differs only in `label` and the
/// signature, so everything before the query is what identifies it.
String _videoKey(String url) {
  final uri = Uri.tryParse(url);
  return uri == null ? url : '${uri.host}${uri.path}';
}

/// Whether [video] belongs to the quoted post or to one it quotes in turn. Weibo's weibo.com copy
/// hangs that video's `page_info` on the repost as well, so without this the same video was drawn
/// twice: once under the repost, which does not own it, and again inside the quoted block.
bool _quotedHasVideo(Status? quoted, Media video) {
  for (var current = quoted; current != null; current = current.repostOf) {
    if (current.media.any((m) => m.kind == MediaKind.video && _videoKey(m.url) == _videoKey(video.url))) {
      return true;
    }
  }
  return false;
}

Media? _videoFrom(Map<String, dynamic>? pageInfo) {
  // weibo.com numbers `type` and names the kind in `object_type`.
  if (pageInfo == null) return null;
  final type = textOf(pageInfo['type']);
  final objectType = textOf(pageInfo['object_type']);
  if (type == 'live' || type == '26' || objectType == 'live') return null;
  if (type != 'video' && objectType != 'video') return null;
  final urls = asMap(pageInfo['urls']);
  final mediaInfo = asMap(pageInfo['media_info']);
  final candidates = [
    urls?['mp4_720p_mp4'],
    urls?['mp4_hd_mp4'],
    mediaInfo?['mp4_720p_mp4'],
    mediaInfo?['mp4_hd_url'],
    mediaInfo?['stream_url_hd'],
    mediaInfo?['mp4_sd_url'],
    mediaInfo?['stream_url'],
    urls?['mp4_ld_mp4'],
  ];
  String? url = _bestVideoStream(mediaInfo, hdrOnly: false);
  if (url == null) {
    for (final candidate in candidates) {
      final value = textOf(candidate);
      if (value != null && value.isNotEmpty) {
        url = value;
        break;
      }
    }
  }
  if (url == null) return null;
  final pagePic = pageInfo['page_pic'];
  final bigPic = asMap(asMap(mediaInfo?['big_pic_info'])?['pic_big']);
  final String? cover = (pagePic is Map ? textOf(pagePic['url']) : textOf(pagePic)) ?? textOf(bigPic?['url']);
  final duration = doubleOf(mediaInfo?['duration']);
  final hdrStream = _bestVideoStream(mediaInfo, hdrOnly: true);
  final mediaAttr = asMap(mediaInfo?['media_attr']);
  final attrDr = textOf(mediaAttr?['dr'])?.toUpperCase() ?? '';
  final attrDolby = textOf(mediaAttr?['dolby'])?.toLowerCase() ?? '';
  final isHdr = hdrStream != null ||
      attrDr.contains('HDR') ||
      attrDr.contains('HLG') ||
      attrDr.contains('PQ') ||
      attrDolby.contains('dolby_vision');
  return Media.video(
    url,
    previewUrl: cover ?? '',
    durationMs: duration == null ? 0 : (duration * 1000).round(),
    hdrUrl: hdrStream,
    isHdr: isHdr,
  );
}

final _templateResRe = RegExp(r'[?&]template=(\d+)x(\d+)');
final _labelResRe = RegExp(r'[?&]label=mp4_(\d+)p');

/// Estimates a video URL's resolution (short side / label height) for comparing `m.weibo.cn` and
/// `weibo.com` streams without hitting the network.
int _videoUrlRes(String url) {
  final tpl = _templateResRe.firstMatch(url);
  if (tpl != null) {
    final w = int.parse(tpl.group(1)!);
    final h = int.parse(tpl.group(2)!);
    return w < h ? w : h;
  }
  final lbl = _labelResRe.firstMatch(url);
  if (lbl != null) return int.parse(lbl.group(1)!);
  if (url.contains('label=mp4_hd')) return 480;
  if (url.contains('label=mp4_ld') || url.contains('label=mp4_sd')) return 360;
  return 0;
}

bool _isHdrTrack(Map<String, dynamic>? meta, Map<String, dynamic> info) {
  final transcode = asMap(asMap(info['extension'])?['transcode_info']);
  final dr = textOf(transcode?['origin_video_dr'])?.toUpperCase() ?? '';
  final transfer = textOf(info['color_transfer'])?.toLowerCase() ?? '';
  final codec = textOf(info['video_codecs'])?.toLowerCase() ?? textOf(info['video_codec'])?.toLowerCase() ?? '';
  final metaLabel = textOf(meta?['label'])?.toLowerCase() ?? '';
  final qualityLabel = textOf(meta?['quality_label'])?.toLowerCase() ?? '';
  final qualityDesc = textOf(meta?['quality_desc'])?.toLowerCase() ?? '';
  final infoLabel = textOf(info['label'])?.toLowerCase() ?? '';
  final labels = '$metaLabel $qualityLabel $qualityDesc $infoLabel';
  return transfer == 'smpte2084' ||
      transfer == 'arib-std-b67' ||
      transfer == 'pq' ||
      transfer == 'hlg' ||
      boolOf(info['dolby_vision']) ||
      dr.contains('HDR') ||
      dr.contains('HLG') ||
      dr.contains('PQ') ||
      dr.contains('DV') ||
      dr.contains('DOLBY') ||
      codec.startsWith('dvhe') ||
      codec.startsWith('dvh1') ||
      codec.contains('dovi') ||
      labels.contains('hdr') ||
      labels.contains('hlg') ||
      labels.contains('dolby') ||
      labels.contains('dovi') ||
      labels.contains('杜比');
}

/// Picks the highest-quality stream from `media_info.playback_list`: HDR-only when [hdrOnly] is
/// true, or the best non-HDR fallback stream when [hdrOnly] is false.
String? _bestVideoStream(Map<String, dynamic>? mediaInfo, {required bool hdrOnly}) {
  final list = asList(mediaInfo?['playback_list']);
  if (list.isEmpty) return null;
  String? bestUrl;
  var bestRank = -1;
  var bestFps = -1;
  var bestBitrate = -1;
  for (final element in list) {
    final item = asMap(element);
    if (item == null) continue;
    final meta = asMap(item['meta']);
    final info = asMap(item['play_info']);
    if (info == null) continue;
    if (intOf(meta?['type']) == 3 || intOf(info['type']) == 3) continue;
    final mime = textOf(info['mime'])?.toLowerCase() ?? '';
    if (mime.startsWith('image/')) continue;
    final streamUrl = textOf(info['url']);
    if (streamUrl == null || streamUrl.isEmpty) continue;
    if (_isHdrTrack(meta, info) != hdrOnly) continue;
    final rank = intOf(meta?['quality_index']) ?? intOf(info['height']) ?? 0;
    final fps = intOf(info['fps']) ?? 0;
    final bitrate = intOf(info['bitrate']) ?? 0;
    if (rank > bestRank ||
        (rank == bestRank && fps > bestFps) ||
        (rank == bestRank && fps == bestFps && bitrate > bestBitrate)) {
      bestRank = rank;
      bestFps = fps;
      bestBitrate = bitrate;
      bestUrl = streamUrl;
    }
  }
  return bestUrl;
}

/// A voice post's recording. Its `duration` is in milliseconds.
AudioClip? _voiceOf(Map<String, dynamic>? audio) {
  final url = textOf(audio?['media_url']);
  if (audio == null || url == null) return null;
  return AudioClip(
    url: _secureUrl(url),
    title: '语音',
    durationMs: intOf(audio['duration']) ?? 0,
    transcript: textOf(audio['transcript'])?.trim(),
    voice: true,
  );
}

/// A podcast or any other sound card (weibo.com's `object_type: podcast_audio`, `type: 44`). Its
/// `duration` is in seconds, like a video's.
AudioClip? _audioFrom(Map<String, dynamic>? pageInfo) {
  if (pageInfo == null) return null;
  final type = textOf(pageInfo['type']) ?? '';
  final objectType = textOf(pageInfo['object_type']) ?? '';
  if (!objectType.contains('audio') && !const {'audio', '44', 'podcast'}.contains(type)) return null;
  final media = asMap(pageInfo['media_info']);
  String? url;
  for (final key in ['stream_url_hd', 'stream_url', 'mp3_url', 'url']) {
    url = textOf(media?[key]);
    if (url != null) break;
  }
  if (url == null) return null;
  final cardInfo = asMap(pageInfo['card_info']);
  final pagePic = pageInfo['page_pic'];
  final cover = pagePic is Map ? textOf(pagePic['url']) : textOf(pagePic);
  final duration = doubleOf(media?['duration']);
  return AudioClip(
    url: _secureUrl(url),
    title: textOf(cardInfo?['title']) ?? textOf(pageInfo['page_title']) ?? textOf(pageInfo['content1']) ?? '音频',
    author: textOf(cardInfo?['author_name']) ?? textOf(asMap(media?['author_info'])?['screen_name']),
    coverUrl: textOf(cardInfo?['cover']) ?? cover,
    durationMs: duration == null ? 0 : (duration * 1000).round(),
  );
}

/// The voice clip a text-only voice post implies, its address left for weibo.com to sign at play
/// time. [voiceStub], the pattern that finds the stub, lives with the HTML reader.
AudioClip? _voiceFromStub(String html) {
  final stub = voiceStub.firstMatch(html);
  if (stub == null) return null;
  final length = _voiceLength.firstMatch(stub.group(1)!.replaceAll('&quot;', '"').trim());
  final seconds = length == null ? 0 : (int.parse(length.group(1) ?? '0') * 60 + int.parse(length.group(2)!));
  return AudioClip(url: '', title: '语音', durationMs: seconds * 1000, voice: true);
}

final _voiceLength = RegExp(r'''^(?:(\d+)')?(\d+)''');

/// http → https: Android plays no cleartext media.
String _secureUrl(String url) {
  if (url.startsWith('//')) return 'https:$url';
  return url.startsWith('http://') ? 'https://${url.substring(7)}' : url;
}

Article? _articleCard(Map<String, dynamic>? pageInfo) {
  if (pageInfo == null) return null;
  const articleHosts = {'card.weibo.com', 'media.weibo.cn'};
  const prefix = 'https://card.weibo.com/article/m/show/id/';
  final type = textOf(pageInfo['type']) ?? '';
  String? directUrl;
  for (final key in ['page_url', 'url', 'scheme']) {
    final value = textOf(pageInfo[key]);
    if (value != null && value.startsWith('http')) {
      directUrl = value;
      break;
    }
  }
  String? host;
  if (directUrl != null) {
    try {
      host = Uri.parse(directUrl).host.toLowerCase();
    } catch (_) {}
  }
  final isArticleHost = host != null && articleHosts.contains(host);
  if (type != 'article' && !isArticleHost) return null;
  final objectId = textOf(pageInfo['object_id']);
  final url = directUrl ?? (objectId != null && objectId.isNotEmpty ? prefix + objectId : null);
  if (url == null) return null;
  String title = '';
  for (final key in ['page_title', 'content1', 'title']) {
    final value = textOf(pageInfo[key]);
    if (value != null && value.isNotEmpty) {
      title = value;
      break;
    }
  }
  String? summary;
  for (final key in ['content2', 'content1']) {
    final value = textOf(pageInfo[key]);
    if (value != null && value.isNotEmpty && value != title) {
      summary = value;
      break;
    }
  }
  return Article(url: url, title: title, summary: summary);
}

String? _pageUrlOf(Map<String, dynamic> pageInfo) {
  for (final key in ['page_url', 'url_ori', 'url', 'scheme']) {
    final value = textOf(pageInfo[key]);
    if (value != null && value.isNotEmpty) return value;
  }
  return null;
}

/// Cards other parts of the post already show (a playable video or sound, an article, the place
/// line, a topic that is in the text) are left out; everything else gets the generic card, also
/// Parses a Weibo poll (`vote_object`) from either `page_info.card_info.vote_object` or the
/// response of `statuses/setVote` / `statuses/cancelVote`.
///
/// Only the standard interactive types (`0` text, `1` picture, `4`/`5` avatar variants) are rendered
/// inline; exotic campaign vote types return null so `_linkCard` falls back to opening the web page.
Vote? parseVoteObject(Map<String, dynamic>? raw, {String? fallbackTitle}) {
  if (raw == null) return null;
  final id = textOf(raw['id']);
  if (id == null || id.isEmpty) return null;
  final voteType = intOf(raw['vote_type']) ?? 0;
  if (!const {0, 1, 4, 5}.contains(voteType)) return null;
  final options = <VoteOption>[];
  for (final element in asList(raw['vote_list'])) {
    final item = asMap(element);
    if (item == null) continue;
    final optionId = textOf(item['id']);
    if (optionId == null || optionId.isEmpty) continue;
    final label = weiboHtmlToText(textOf(item['content']) ?? '').trim();
    final pic = textOf(item['pic']);
    options.add(VoteOption(
      id: optionId,
      label: label,
      votes: intOf(item['part_num']) ?? 0,
      ratio: (doubleOf(item['part_ratio']) ?? 0).clamp(0.0, 1.0),
      selected: intOf(item['selected']) == 1 || boolOf(item['selected']),
      picUrl: (pic != null && pic.isNotEmpty) ? pic : null,
    ));
  }
  if (options.isEmpty) return null;
  String cleanTitle(String? s) {
    final trimmed = (s ?? '').trim();
    return (trimmed.isEmpty || trimmed == '#') ? '' : weiboHtmlToText(trimmed).trim();
  }

  final title = cleanTitle(fallbackTitle).isNotEmpty
      ? cleanTitle(fallbackTitle)
      : cleanTitle(textOf(raw['content']));
  final expireSec = intOf(raw['expire_date']);
  final multi = intOf(raw['is_multi_select']) == 1 || boolOf(raw['is_multi_select']);
  final minRaw = intOf(raw['minimum']) ?? 1;
  final minChoices = minRaw.clamp(1, options.length);
  final maxRaw = multi ? (intOf(raw['maximum']) ?? options.length) : 1;
  final maxChoices = maxRaw.clamp(minChoices, options.length);
  final choiceCount = intOf(raw['choice_count']) ?? 4;
  final unit = textOf(raw['part_num_unitname']);
  final hint = textOf(raw['participant_type_desc']);
  final errorMsg = textOf(raw['error_msg']);
  return Vote(
    id: id,
    title: title,
    targetUrl: textOf(raw['target_url']),
    creatorName: textOf(raw['user_nick']),
    voteType: voteType,
    state: intOf(raw['state']) ?? 1,
    expireAt: (expireSec != null && expireSec > 0)
        ? DateTime.fromMillisecondsSinceEpoch(expireSec * 1000)
        : null,
    multiSelect: multi,
    minChoices: minChoices,
    maxChoices: maxChoices,
    choiceHint: (hint != null && hint.isNotEmpty) ? hint : null,
    unit: (unit != null && unit.isNotEmpty) ? unit : '票',
    participants: intOf(raw['part_info']) ?? 0,
    voted: (intOf(raw['parted']) ?? 0) > 0 || options.any((o) => o.selected),
    initialShown: choiceCount > 0 ? choiceCount : 4,
    options: options,
    errorMessage: (errorMsg != null && errorMsg.isNotEmpty) ? errorMsg : null,
  );
}

Vote? _voteOf(Map<String, dynamic>? pageInfo) {
  if (pageInfo == null) return null;
  final voteRaw = asMap(asMap(pageInfo['card_info'])?['vote_object']);
  if (voteRaw == null) return null;
  return parseVoteObject(voteRaw, fallbackTitle: textOf(pageInfo['page_title']));
}

/// one Weibo left without an address or title, which [WeiboApi.cardUrl] and the fallback page
/// still open.
LinkCard? _linkCard(Map<String, dynamic>? pageInfo) {
  if (pageInfo == null || _videoFrom(pageInfo) != null || _articleCard(pageInfo) != null) return null;
  if (_audioFrom(pageInfo) != null || _liveFrom(pageInfo) != null) return null;
  final banner = _bannerCard(pageInfo);
  if (banner != null) return banner;
  final type = textOf(pageInfo['type']) ?? '';
  final objectType = textOf(pageInfo['object_type']) ?? '';
  if (const {'place', 'topic', 'search_topic', 'article'}.contains(type)) return null;
  final cardInfo = asMap(pageInfo['card_info']);
  final media = asMap(pageInfo['media_info']);
  final video = type == 'video' || objectType == 'video';
  final url = _pageUrlOf(pageInfo) ?? textOf(media?['h5_url']) ?? textOf(cardInfo?['scheme']) ?? '';
  final content1 = textOf(pageInfo['content1']);
  final content2 = textOf(pageInfo['content2']) ?? textOf(pageInfo['page_desc']);
  final pagePic = pageInfo['page_pic'];
  final image = (pagePic is Map ? textOf(pagePic['url']) : textOf(pagePic)) ?? textOf(cardInfo?['cover']) ?? textOf(cardInfo?['pic_url']);
  var title = textOf(pageInfo['page_title']) ?? textOf(cardInfo?['title']) ?? content1 ?? '';
  final kind = type == 'hudongvote' || objectType == 'hudongvote'
      ? LinkKind.vote
      : (video ? LinkKind.video : (type == 'music' || objectType.contains('audio') ? LinkKind.audio : linkKindOf(url)));
  final typeLabel = switch (type) {
    'hudongvote' => '投票',
    'wenda' => '问答',
    'group' => '群聊',
    'user' => '用户',
    'live' => '直播',
    'music' => '音乐',
    'movie' => '影视',
    'book' => '书籍',
    'goods' || 'shop' => '商品',
    'event' || 'activity' => '活动',
    'story' => '故事',
    'panorama' => '全景',
    _ when video => '视频',
    _ => kind == LinkKind.web ? (url.isEmpty ? '卡片' : siteNameOf(url) ?? '网页') : linkKindLabel(kind),
  };
  if (title.isEmpty && url.isEmpty && image == null) return null;
  if (title.isEmpty) title = video ? '这个视频无法在这里播放' : typeLabel;
  final summary = [content1, content2].firstWhere((value) => value != null && value.isNotEmpty && value != title, orElse: () => null);
  return LinkCard(
    url: url,
    title: title,
    summary: summary == null ? null : weiboHtmlToText(summary),
    imageUrl: image == null || image.isEmpty ? null : image,
    typeLabel: typeLabel,
    kind: kind,
  );
}

/// The birthday and medal posts: a transparent picture over a background, and often no text.
/// m.weibo.cn sends `type: bigPic` (the address, when there is one, in `page_pic.scheme`);
/// weibo.com sends a `card_info` of `card_type` 107.
LinkCard? _bannerCard(Map<String, dynamic> pageInfo) {
  String? foreground;
  String? background;
  String? url;
  String? title;
  final cardInfo = asMap(pageInfo['card_info']);
  if (textOf(pageInfo['type']) == 'bigPic') {
    final pagePic = asMap(pageInfo['page_pic']);
    foreground = textOf(pagePic?['url']);
    background = textOf(pageInfo['media_pic_url']);
    url = textOf(pagePic?['scheme']) ?? textOf(pageInfo['page_url']);
    title = textOf(pageInfo['title']);
  } else if (cardInfo != null && textOf(cardInfo['card_type']) == '107') {
    foreground = textOf(cardInfo['pic_url']);
    background = textOf(asMap(asMap(asMap(cardInfo['page_info'])?['pic_info'])?['pic_big'])?['url']);
    url = textOf(pageInfo['page_url']) ?? textOf(cardInfo['scheme']);
    title = textOf(cardInfo['title']);
  } else {
    return null;
  }
  if (foreground == null || foreground.isEmpty) return null;
  return LinkCard(
    url: url ?? '',
    title: title ?? '',
    imageUrl: foreground,
    backgroundUrl: background == null || background.isEmpty ? null : background,
    banner: true,
  );
}

// ---------------------------------------------------------------------------------------------
// Feeds

List<Map<String, dynamic>> mblogCards(dynamic cards) {
  final result = <Map<String, dynamic>>[];
  void visit(dynamic element) {
    final card = asMap(element);
    if (card == null) return;
    if (intOf(card['card_type']) == 9) {
      final own = asMap(card['mblog']);
      if (own != null) result.add(own);
    }
    // Picture search draws rows of pictures, each with the post it belongs to.
    for (final pic in asList(card['pics'])) {
      final own = asMap(asMap(pic)?['mblog']);
      if (own != null && !result.any((mblog) => idOf(mblog['id']) == idOf(own['id']))) result.add(own);
    }
    for (final nested in asList(card['card_group'])) {
      visit(nested);
    }
  }
  for (final element in asList(cards)) {
    visit(element);
  }
  return result;
}

/// Reposts of one status. m.weibo.cn returns them under `data`, sometimes with a
/// `hot_data` list in front; a bare list is accepted too.
List<Status> parseReposts(dynamic data) {
  if (data == null) return const [];
  if (data is List) return _statusesOf(data);
  final root = asMap(data);
  if (root == null) return const [];
  final hot = root['hot_data'];
  final body = root['data'] ?? root['reposts'] ?? root['statuses'];
  return _statusesOf([
    if (hot is List) ...hot,
    if (body is List) ...body,
  ]);
}

List<Status> _statusesOf(List<dynamic> elements) {
  final items = <Status>[];
  for (final element in elements) {
    final status = toStatus(element);
    if (status != null) items.add(status);
  }
  return items;
}

/// A page of one of the home feed's sources: the timelines answer a list of statuses, the
/// containers a list of cards.
PageResult<Status> parseFeed(FeedKind kind, dynamic data, int page) => switch (kind) {
      FeedKind.all ||
      FeedKind.followingAll ||
      FeedKind.special ||
      FeedKind.group ||
      FeedKind.circle ||
      FeedKind.private =>
        parseFriendsFeed(data),
      _ => parseContainerStatuses(data, page),
    };

PageResult<Status> parseFriendsFeed(dynamic data) {
  final root = asMap(data);
  final statusElements = data is List
      ? data
      : root != null
          ? (root['statuses'] is List
              ? root['statuses'] as List
              : (root['list'] is List ? root['list'] as List : const []))
          : const [];
  final items = <Status>[];
  for (final element in statusElements) {
    final status = toStatus(element);
    if (status != null) items.add(status);
  }
  String? next;
  if (items.isNotEmpty && root != null) {
    for (final key in ['max_id', 'next_cursor']) {
      final value = idOf(root[key]);
      if (value != null && value.isNotEmpty && value != '0') {
        next = value;
        break;
      }
    }
  }
  return PageResult(items, next);
}

PageResult<Status> parseContainerStatuses(dynamic data, int page) {
  final root = asMap(data);
  if (root == null) return const PageResult([], null);
  final items = <Status>[];
  for (final mblog in mblogCards(root['cards'])) {
    final status = toStatus(mblog);
    if (status != null) items.add(status);
  }
  final reported = intOf(asMap(root['cardlistInfo'])?['page']);
  final next = reported != null && reported > page ? reported : page + 1;
  return PageResult(items, items.isEmpty ? null : next.toString());
}

PageResult<Status> parseUserTimeline(dynamic data) {
  final root = asMap(data);
  if (root == null) return const PageResult([], null);
  final items = <Status>[];
  for (final mblog in mblogCards(root['cards'])) {
    final status = toStatus(mblog);
    if (status != null) items.add(status);
  }
  final next = idOf(asMap(root['cardlistInfo'])?['since_id']);
  return PageResult(
    items,
    (next != null && next.isNotEmpty && next != '0' && items.isNotEmpty) ? next : null,
  );
}

// ---------------------------------------------------------------------------------------------
// Comments

Comment? toComment(dynamic element, String statusId) {
  final json = asMap(element);
  if (json == null) return null;
  final id = idOf(json['id']) ?? textOf(json['idstr']);
  if (id == null) return null;
  final author = toUser(json['user']);
  if (author == null) return null;
  final replies = <Comment>[];
  for (final reply in asList(json['comments'])) {
    final parsed = toComment(reply, statusId);
    if (parsed != null) replies.add(parsed);
  }
  final images = _commentImages(json);
  final total = countOf(json['total_number']);
  return Comment(
    id: id,
    statusId: statusId,
    author: author,
    text: weiboHtmlToText(textOf(json['text']) ?? ''),
    createdAt: parseWeiboTime(textOf(json['created_at'])),
    likesCount: countOf(json['like_count'] ?? json['like_counts']),
    liked: boolOf(json['liked']),
    region: textOf(json['source']),
    replyTo: _replyToOf(json),
    replies: replies,
    repliesCount: total > replies.length ? total : replies.length,
    images: images,
    badges: _commentBadges(json),
  );
}

List<CommentBadge> _commentBadges(Map<String, dynamic> json) {
  final result = <CommentBadge>[];
  for (final raw in asList(json['comment_badge'])) {
    final map = asMap(raw);
    if (map == null) continue;
    final url = textOf(map['pic_url']);
    if (url == null || !url.startsWith('http')) continue;
    final aspect = (map['length'] as num?)?.toDouble() ?? 1.33;
    result.add(CommentBadge(
      url: url,
      aspect: aspect > 0.2 && aspect < 8.0 ? aspect : 1.33,
      name: textOf(map['name']) ?? '',
    ));
  }
  return result;
}

/// Who a reply answers. m.weibo.cn sends the answered comment as `reply_comment`; older answers
/// carry only the name in `reply_text` ("回复@某人:…"), so that is read as the fallback. Without
/// this the 「回复 X：」 prefix never appeared on a reply — [Comment.replyTo] had no source at all.
User? _replyToOf(Map<String, dynamic> json) {
  final answered = asMap(json['reply_comment']);
  if (answered != null) {
    final user = toUser(answered['user']);
    if (user != null) return user;
  }
  final text = textOf(json['reply_text']);
  if (text == null) return null;
  final match = RegExp(r'回复\s*@([^:：\s]+)').firstMatch(text);
  final name = match?.group(1);
  if (name == null || name.isEmpty) return null;
  return User(id: '', screenName: name);
}

List<Media> _commentImages(Map<String, dynamic> comment) {
  final candidates = <Map<String, dynamic>>[
    ...asList(comment['pics']).map(asMap).whereType<Map<String, dynamic>>(),
    if (asMap(comment['pic']) != null) asMap(comment['pic'])!,
  ];
  final result = <Media>[];
  for (final item in candidates) {
    // A video in a comment is not a picture: it cannot be drawn by the picture grid, so it is
    // left out of the images rather than shown as a still frame that plays nothing.
    if (textOf(item['type']) == 'video') continue;
    final thumb = textOf(item['url']);
    // `&690` is part of the default avatar's dead address, not a picture size: it is matched on the
    // path itself, so a 690-wide thumbnail is no longer dropped as if it were an avatar.
    if (thumb == null || !thumb.startsWith('http') || thumb.contains('/default_avatar')) continue;
    final large = asMap(item['large']);
    final full = textOf(large?['url']);
    final geo = asMap(large?['geo']) ?? asMap(item['geo']);
    result.add(Media.image(
      (full != null && full.startsWith('http')) ? full : thumb,
      previewUrl: thumb,
      width: intOf(geo?['width']) ?? 0,
      height: intOf(geo?['height']) ?? 0,
    ));
  }
  final seen = <String>{};
  return result.where((image) => seen.add(image.url)).toList();
}

/// [maxIdType] is what the request asked for, used when the answer does not say. Weibo leaves
/// `max_id_type` out of the first page of 按时间 often enough that defaulting it to 0 turned every
/// later page back into the hot order, which repeats and reorders the comments already shown.
PageResult<Comment> parseCommentPage(Map<String, dynamic>? container, String statusId, {String? maxIdType}) {
  if (container == null) return const PageResult([], null);
  // hotFlowChild wraps its list one level deeper than hotflow:
  // { data: { data: [...], max_id: ... } }
  final dataNode = container['data'];
  final nested = dataNode is Map ? asMap(dataNode) : null;
  final rawItems = dataNode is List
      ? dataNode
      : (nested?['data'] is List ? nested!['data'] as List : const []);
  final pageRoot = nested ?? container;
  final items = <Comment>[];
  for (final element in rawItems) {
    final comment = toComment(element, statusId);
    if (comment != null) items.add(comment);
  }
  final maxId = idOf(pageRoot['max_id']);
  final type = intOf(pageRoot['max_id_type'])?.toString() ?? maxIdType ?? '0';
  final next = (maxId != null && maxId != '0' && items.isNotEmpty) ? '$maxId:$type' : null;
  return PageResult(items, next);
}

// ---------------------------------------------------------------------------------------------
// Messages and notifications

List<Map<String, dynamic>> _listItems(dynamic data) {
  final root = asMap(data);
  final list = data is List ? data : root?['data'];
  return asList(list).map(asMap).whereType<Map<String, dynamic>>().toList();
}

NotificationItem? _toNotification(Map<String, dynamic> json, NotificationKind kind) {
  final user = toUser(json['user']);
  if (user == null) return null;
  final id = idOf(json['id']) ?? idOf(json['mid']);
  if (id == null) return null;
  final text = weiboHtmlToText(textOf(json['text']) ?? '');
  Map<String, dynamic>? target;
  String? statusId;
  String? commentId;
  String? rootCommentId;
  if (kind == NotificationKind.mentionInStatus) {
    target = asMap(json['retweeted_status']);
    statusId = id;
  } else {
    target = asMap(json['status']);
    statusId = idOf(target?['id']) ?? idOf(target?['mid']);
    commentId = kind == NotificationKind.like ? null : id;
    if (kind == NotificationKind.comment || kind == NotificationKind.mentionInComment) {
      final reply = asMap(json['reply_comment']);
      final candidateRoot = idOf(json['rootid']) ??
          idOf(json['rootidstr']) ??
          idOf(json['root_id']) ??
          idOf(reply?['rootid']) ??
          idOf(reply?['rootidstr']) ??
          idOf(reply?['root_id']) ??
          idOf(reply?['id']) ??
          idOf(reply?['mid']);
      if (candidateRoot != null && candidateRoot != '0' && candidateRoot != commentId) {
        rootCommentId = candidateRoot;
      }
    }
  }
  final targetStatus = toStatus(target);
  String? targetImage;
  if (targetStatus != null) {
    for (final media in targetStatus.media) {
      if (media.kind == MediaKind.image) {
        targetImage = media.previewUrl;
        break;
      }
      if (media.kind == MediaKind.video && media.previewUrl.isNotEmpty) {
        targetImage = media.previewUrl;
        break;
      }
    }
  }
  final targetText = targetStatus == null
      ? null
      : (targetStatus.author.screenName.isEmpty
          ? targetStatus.text
          : '@${targetStatus.author.screenName}：${targetStatus.text}');
  return NotificationItem(
    id: '${kind.name}-$id',
    kind: kind,
    user: user,
    text: kind == NotificationKind.like && text.isEmpty ? '赞了你的微博' : text,
    createdAt: parseWeiboTime(textOf(json['created_at'])),
    statusId: statusId,
    commentId: commentId,
    rootCommentId: rootCommentId,
    targetStatus: targetStatus,
    targetText: targetText,
    targetImage: targetImage,
  );
}

List<NotificationItem> parseNotifications(dynamic data, NotificationKind kind) {
  final items = <NotificationItem>[];
  for (final json in _listItems(data)) {
    final notification = _toNotification(json, kind);
    if (notification != null) items.add(notification);
  }
  return items;
}

String? groupIdOf(String? scheme) {
  final raw = scheme?.trim() ?? '';
  if (raw.isEmpty) return null;
  final index = raw.indexOf('gid=');
  if (index < 0) return null;
  final value = raw.substring(index + 4).split('&').first;
  return value.isEmpty ? null : value;
}

List<Conversation> parseConversations(dynamic data) {
  final result = <Conversation>[];
  for (final item in _listItems(data)) {
    final user = toUser(item['user']);
    if (user == null) continue;
    result.add(Conversation(
      user: user,
      lastText: weiboHtmlToText(textOf(item['text']) ?? ''),
      updatedAt: parseWeiboTime(textOf(item['created_at'])),
      unread: intOf(item['unread']) ?? intOf(item['unread_count']) ?? 0,
      groupId: groupIdOf(textOf(item['scheme'])),
    ));
  }
  return result;
}

const _chatMssSource = '209678993';

/// Builds the authenticated MSS download URL for a chat attachment `fid` (image or video).
String chatMssUrl(String fid, {bool imageOrigin = false}) =>
    'https://upload.api.weibo.com/2/mss/msget?source=$_chatMssSource&fid=${Uri.encodeQueryComponent(fid)}'
    '${imageOrigin ? '&imageType=origin' : ''}';

String? _firstFid(dynamic raw) {
  if (raw == null) return null;
  if (raw is List) {
    for (final item in raw) {
      final value = idOf(item);
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }
  final text = idOf(raw);
  if (text == null || text.isEmpty) return null;
  final first = text.split(',').first.trim();
  return first.isEmpty ? null : first;
}

Map<String, dynamic>? _asJsonMap(dynamic raw) {
  final direct = asMap(raw);
  if (direct != null) return direct;
  if (raw is String && raw.trim().startsWith('{')) {
    try {
      return asMap(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }
  return null;
}

(int?, int?) _parseDimPair(String? raw, String sep) {
  if (raw == null || raw.isEmpty) return (null, null);
  final match = RegExp('(\\d+)$sep(\\d+)').firstMatch(raw);
  if (match == null) return (null, null);
  return (int.tryParse(match.group(1)!), int.tryParse(match.group(2)!));
}

ChatMedia? _parseChatMedia(Map<String, dynamic> msg, int mediaType) {
  // 1. Sticker / animated GIF carried in `pic_infos` (list or map keyed by pic id).
  final rawPicInfos = msg['pic_infos'];
  final picList = rawPicInfos is Map ? rawPicInfos.values.toList() : asList(rawPicInfos);
  if (picList.isNotEmpty) {
    final pic = asMap(picList.first);
    final url = textOf(pic?['original_pic']) ?? textOf(pic?['thumbnail_pic']) ?? textOf(pic?['url']);
    if (url != null && url.isNotEmpty) {
      var (w, h) = _parseDimPair(textOf(pic?['thumbnail_size']), r'[*xX]');
      w ??= intOf(pic?['width']);
      h ??= intOf(pic?['height']);
      return ChatMedia(
        kind: MediaKind.image,
        url: _https(url),
        width: w,
        height: h,
        isGif: true,
      );
    }
  }

  // 2. MSS attachment fid (`att_ids` or `fids`).
  final fid = _firstFid(msg['att_ids']) ?? _firstFid(msg['fids']) ?? idOf(msg['fid']);
  if (fid == null || fid.isEmpty) return null;

  final extText = _asJsonMap(msg['ext_text']);
  final annotations = _asJsonMap(msg['annotations']);
  final liveFid = idOf(msg['live_photo_video_fid']) ??
      idOf(extText?['live_photo_video_fid']) ??
      idOf(annotations?['live_photo_video_fid']);
  final coverFid = idOf(msg['ext_text_video_pic_fid']) ??
      idOf(extText?['video_pic_fid']) ??
      idOf(annotations?['video_pic_fid']);

  if (mediaType == 10 || (coverFid != null && coverFid.isNotEmpty)) {
    return ChatMedia(
      kind: MediaKind.video,
      fid: fid,
      url: chatMssUrl(fid),
      coverFid: coverFid,
      thumbnailUrl: (coverFid != null && coverFid.isNotEmpty) ? chatMssUrl(coverFid, imageOrigin: true) : null,
    );
  }
  if (mediaType == 1 || (liveFid != null && liveFid.isNotEmpty)) {
    return ChatMedia(
      kind: MediaKind.image,
      fid: fid,
      url: chatMssUrl(fid, imageOrigin: true),
      liveVideoUrl: (liveFid != null && liveFid.isNotEmpty) ? chatMssUrl(liveFid) : null,
    );
  }
  return null;
}

List<ChatLinkMeta> _parseChatLinkMetas(dynamic raw) {
  final result = <ChatLinkMeta>[];
  final seen = <String>{};
  for (final item in asList(raw)) {
    final map = asMap(item);
    if (map == null) continue;
    final info = asMap(map['info']);
    final shortUrl = textOf(info?['url_short']) ?? textOf(map['url_short']) ?? '';
    final longUrl = textOf(info?['url_long']) ?? textOf(map['url_long']);
    final status = toStatus(map['status']);
    final user = toUser(map['user']);
    final outerObj = asMap(map['object']);
    final innerObj = asMap(outerObj?['object']);

    final objUrl = textOf(innerObj?['url']) ?? textOf(outerObj?['url']);
    final key = shortUrl.isNotEmpty ? shortUrl : (longUrl ?? objUrl ?? '');
    if (key.isEmpty || !seen.add(key)) continue;

    final image = textOf(asMap(innerObj?['image'])?['url']) ??
        textOf(asMap(outerObj?['image'])?['url']) ??
        textOf(innerObj?['url']);
    final imgUrl = (image != null &&
            (image.contains('sinaimg') ||
                image.endsWith('.jpg') ||
                image.endsWith('.jpeg') ||
                image.endsWith('.png') ||
                image.endsWith('.webp') ||
                image.endsWith('.gif')))
        ? _https(image)
        : null;

    result.add(ChatLinkMeta(
      shortUrl: shortUrl.isNotEmpty ? shortUrl : key,
      longUrl: (longUrl != null && longUrl.isNotEmpty) ? longUrl : objUrl,
      title: textOf(innerObj?['display_name']) ?? textOf(outerObj?['display_name']) ?? textOf(innerObj?['title']),
      description: textOf(innerObj?['summary']) ?? textOf(outerObj?['summary']),
      imageUrl: imgUrl,
      site: textOf(innerObj?['title']),
      status: status,
      user: user,
    ));
  }
  return result;
}

String _https(String url) {
  final trimmed = url.trim();
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  if (trimmed.toLowerCase().startsWith('http://')) return 'https://${trimmed.substring(7)}';
  return trimmed;
}

DirectMessage? _toMessage(Map<String, dynamic> msg, {Map<String, User>? users}) {
  final fromUser = asMap(msg['from_user']);
  final senderId = idOf(msg['sender_id']) ?? idOf(msg['from_uid']) ?? idOf(fromUser?['id']);
  final id = idOf(msg['id']) ?? idOf(msg['mid']);
  if (senderId == null || id == null) return null;
  final senderName = textOf(msg['sender_screen_name']) ??
      textOf(fromUser?['screen_name']) ??
      users?[senderId]?.screenName;
  final rawAvatar = textOf(fromUser?['profile_image_url']) ??
      textOf(fromUser?['avatar_large']) ??
      users?[senderId]?.avatarUrl;
  final mediaType = intOf(msg['media_type']) ?? 0;
  final rawText = textOf(msg['content']) ?? textOf(msg['text']) ?? '';
  return DirectMessage(
    id: id,
    senderId: senderId,
    text: weiboHtmlToText(rawText),
    createdAt: parseWeiboTime(textOf(msg['created_at']) ?? textOf(msg['time'])),
    senderName: (senderName != null && senderName.isNotEmpty) ? senderName : null,
    senderAvatar: (rawAvatar != null && rawAvatar.isNotEmpty) ? defaultAvatarFixed(_https(rawAvatar)) : null,
    mediaType: mediaType,
    media: _parseChatMedia(msg, mediaType),
    links: _parseChatLinkMetas(msg['url_objects']),
  );
}

(List<DirectMessage>, Map<String, User>) parseChat(dynamic data) {
  final root = asMap(data);
  if (root == null) return (const <DirectMessage>[], const <String, User>{});
  final users = <String, User>{};
  final usersJson = asMap(root['users']);
  if (usersJson != null) {
    for (final value in usersJson.values) {
      final user = toUser(value);
      if (user != null) users[user.id] = user;
    }
  }
  final messages = <DirectMessage>[];
  for (final element in asList(root['msgs'])) {
    final msg = asMap(element);
    if (msg == null) continue;
    final parsed = _toMessage(msg, users: users);
    if (parsed != null) messages.add(parsed);
  }
  messages.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return (messages, users);
}

List<DirectMessage> parseGroupChat(dynamic data) {
  final root = asMap(data);
  if (root == null) return const [];
  final users = <String, User>{};
  final usersJson = asMap(root['users']);
  if (usersJson != null) {
    for (final entry in usersJson.entries) {
      final user = toUser(entry.value);
      if (user != null) users[user.id.isEmpty ? entry.key : user.id] = user;
    }
  }
  final messages = <DirectMessage>[];
  for (final element in asList(root['msgs'])) {
    final msg = asMap(element);
    if (msg == null) continue;
    final parsed = _toMessage(msg, users: users);
    if (parsed != null) messages.add(parsed);
  }
  messages.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return messages;
}

/// Parses group messages from `api.weibo.com/webim/groupchat/query_messages.json`.
///
/// Returned newest-first (matching [parseGroupChat]), along with the `nextCursor` (`minId - 1`)
/// for paging further back in history.
PageResult<DirectMessage> parseWebimGroupMessages(Map<String, dynamic>? root, {int requestedCount = 20}) {
  if (root == null) return const PageResult(<DirectMessage>[], null);
  final rawList = asList(root['messages']);
  final messages = <DirectMessage>[];
  BigInt? minId;
  for (final element in rawList) {
    final msg = asMap(element);
    if (msg == null) continue;
    final parsed = _toMessage(msg);
    if (parsed == null) continue;
    messages.add(parsed);
    final numeric = BigInt.tryParse(parsed.id);
    if (numeric != null && (minId == null || numeric < minId)) minId = numeric;
  }
  messages.sort((a, b) {
    final timeCmp = b.createdAt.compareTo(a.createdAt);
    if (timeCmp != 0) return timeCmp;
    final ai = BigInt.tryParse(a.id);
    final bi = BigInt.tryParse(b.id);
    if (ai != null && bi != null) return bi.compareTo(ai);
    return b.id.compareTo(a.id);
  });
  String? nextCursor;
  if (messages.length >= requestedCount && minId != null && minId > BigInt.one) {
    nextCursor = (minId - BigInt.one).toString();
  }
  return PageResult(messages, nextCursor);
}

/// Parses `upload.api.weibo.com/2/mss/meta_query.json` for a chat attachment `fid`.
ChatMediaMeta? parseChatMediaMeta(Map<String, dynamic>? map, {String fallbackFid = ''}) {
  if (map == null) return null;
  final fid = idOf(map['fid']) ?? fallbackFid;
  if (fid.isEmpty) return null;
  String? thumb(String key) {
    final raw = textOf(map[key]);
    if (raw == null || raw.isEmpty) return null;
    final url = _https(raw);
    if (url.contains('source=')) return url;
    return '$url${url.contains('?') ? '&' : '?'}source=$_chatMssSource';
  }

  final thumb240 = thumb('thumbnail_240');
  final thumb600 = thumb('thumbnail_600');
  var (w, h) = _parseDimPair(textOf(map['videosize']), r'[*xX]');
  if (w == null || h == null) {
    (w, h) = _parseDimPair(textOf(map['thumbnail_240']) ?? textOf(map['thumbnail_600']), ',');
  }
  return ChatMediaMeta(
    fid: fid,
    extension: textOf(map['extension']),
    thumbnail240: thumb240,
    thumbnail600: thumb600,
    width: w,
    height: h,
    durationSec: intOf(map['videotime']),
  );
}

/// The group's title, which is where m.weibo.cn keeps its name and member count.
String? groupTitle(dynamic data) {
  final title = textOf(asMap(asMap(data)?['data'])?['title']) ?? textOf(asMap(data)?['title']);
  return (title == null || title.isEmpty) ? null : title;
}

final _htmlMarkupPattern = RegExp(r'</?(?:a|br|p|div|span|img)\b', caseSensitive: false);

/// The announcement out of a `bulletin`'s content, or null when it says nothing.
///
/// Only runs through `weiboHtmlToText` when real HTML tags appear — otherwise plain-text notices
/// containing `<...>` brackets or comparisons (`a < b ... c > d`) would lose everything between
/// the angle brackets.
String? parseGroupNotice(dynamic content) {
  final raw = textOf(content);
  if (raw == null) return null;
  final text = _htmlMarkupPattern.hasMatch(raw)
      ? weiboHtmlToText(raw).trim()
      : decodeHtmlEntities(raw).replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  return text.isEmpty ? null : text;
}

String? _pickBulletinNotice(Map<String, dynamic> map, Map<String, dynamic>? bulletin) {
  String? best;
  void consider(dynamic raw) {
    final parsed = parseGroupNotice(raw);
    if (parsed != null && (best == null || parsed.length > best!.length)) {
      best = parsed;
    }
  }

  if (bulletin != null) {
    for (final key in const ['full_content', 'long_content', 'content', 'detail', 'text', 'body', 'summary']) {
      consider(bulletin[key]);
    }
  } else if (map['bulletin'] is String) {
    consider(map['bulletin']);
  }
  consider(map['bulletin_content']);
  consider(map['notice']);
  return best;
}

/// Parses group metadata out of either `groupchat/query.json` or `query_group.json`.
GroupInfo parseGroupInfo(String gid, Map<String, dynamic>? map) {
  if (map == null) return GroupInfo(gid: gid, name: '');
  final bulletin = asMap(map['bulletin']);
  final admins = {for (final id in asList(map['admins'])) idOf(id) ?? ''}..remove('');
  final rawAvatar = textOf(map['round_avatar']) ?? textOf(map['avatar']);
  final rawScheme = (textOf(bulletin?['scheme']) ?? textOf(bulletin?['url']) ?? textOf(bulletin?['link']))?.trim();
  return GroupInfo(
    gid: gid,
    name: textOf(map['name']) ?? textOf(map['system_name']) ?? '',
    avatarUrl: (rawAvatar != null && rawAvatar.isNotEmpty) ? _https(rawAvatar) : null,
    summary: parseGroupNotice(map['summary']),
    memberCount: intOf(map['member_count']) ?? 0,
    maxMembers: intOf(map['max_member']) ?? 0,
    ownerId: idOf(map['owner']) ?? '',
    adminIds: admins,
    notice: _pickBulletinNotice(map, bulletin),
    noticeScheme: (rawScheme != null && rawScheme.isNotEmpty) ? rawScheme : null,
    noticeTime: intOf(bulletin?['time']) ?? intOf(bulletin?['update_time']) ?? intOf(bulletin?['create_time']),
    createdAt: intOf(map['create_time']),
    place: textOf(asMap(map['position'])?['name']),
  );
}

/// The members out of a `query_group.json` answer.
///
/// The answer carries them under `member_infos`, and some answers also under `members` — both are
/// read, because which one is populated has varied. A member's name is `screen_name`, falling back to
/// the remark the reader gave them and then to the pinyin field.
List<GroupMember> parseGroupMembers(Map<String, dynamic>? root) {
  if (root == null) return const [];
  final members = <GroupMember>[];
  final seen = <String>{};
  void add(dynamic raw) {
    final map = asMap(raw);
    if (map == null) return;
    final uid = idOf(map['uid']) ?? idOf(map['id']);
    if (uid == null || uid.isEmpty || !seen.add(uid)) return;
    final name = textOf(map['screen_name']) ??
        textOf(map['name']) ??
        textOf(map['jp']) ??
        uid;
    final rawAvatar = textOf(map['profile_image_url']) ??
        textOf(map['avatar_large']) ??
        textOf(map['avatar']) ??
        '';
    members.add(GroupMember(
      uid: uid,
      screenName: name,
      avatarUrl: rawAvatar.isEmpty ? '' : defaultAvatarFixed(_https(rawAvatar)),
      verified: boolOf(map['verified']),
      verifiedBadge: verifiedBadgeOf(map),
      level: intOf(map['level']) ?? 0,
      jp: textOf(map['jp']) ?? '',
      qp: textOf(map['qp']) ?? '',
    ));
  }

  for (final raw in asList(root['member_infos'])) {
    add(raw);
  }
  for (final raw in asList(root['members'])) {
    add(raw);
  }
  return members;
}

UnreadCounts parseUnread(dynamic data) {
  final root = asMap(data);
  if (root == null) return const UnreadCounts();
  return UnreadCounts(
    mentionsInStatuses: intOf(root['mention_status']) ?? 0,
    mentionsInComments: intOf(root['mention_cmt']) ?? 0,
    comments: intOf(root['cmt']) ?? 0,
    likes: intOf(root['attitude']) ?? 0,
    messages: intOf(root['dm']) ?? 0,
  );
}

// ---------------------------------------------------------------------------------------------
// Profiles, relations, search, topics

UserProfile? parseUserProfile(dynamic data) {
  final info = asMap(asMap(data)?['userInfo']);
  if (info == null) return null;
  final user = toUser(info);
  if (user == null) return null;
  return UserProfile(
    user: user,
    coverUrl: profileCover(textOf(info['cover_image_phone'])),
    verifiedReason: textOf(info['verified_reason']),
    following: user.following,
    followsYou: boolOf(info['follow_me']),
  );
}

PageResult<User> parseRelations(dynamic data, int page) {
  final root = asMap(data);
  if (root == null) return const PageResult([], null);
  final users = <User>[];
  void visit(dynamic element) {
    final card = asMap(element);
    if (card == null) return;
    final own = toUser(card['user']);
    if (own != null && own.screenName.isNotEmpty) users.add(own);
    for (final nested in asList(card['card_group'])) {
      visit(nested);
    }
  }
  for (final card in asList(root['cards'])) {
    visit(card);
  }
  final seen = <String>{};
  final unique = users.where((u) => seen.add(u.id)).toList();
  final total = intOf(asMap(root['cardlistInfo'])?['total']);
  const pageSize = 20;
  final hasMore = unique.isNotEmpty && (total == null || page * pageSize < total);
  return PageResult(unique, hasMore ? (page + 1).toString() : null);
}

List<HotSearch> parseHotSearch(dynamic data) {
  final root = asMap(data);
  if (root == null) return const [];
  final result = <HotSearch>[];
  for (final card in asList(root['cards'])) {
    for (final element in asList(asMap(card)?['card_group'])) {
      final item = asMap(element);
      if (item == null) continue;
      final word = textOf(item['desc'])?.trim();
      if (word == null || word.isEmpty) continue;
      final scheme = textOf(item['scheme']);
      final heat = textOf(item['desc_extr']) ?? idOf(item['desc_extr']);
      result.add(HotSearch(
        word: word,
        query: _searchQueryOf(scheme) ?? word,
        heat: heat?.trim(),
        iconUrl: textOf(item['icon']),
        pinned: item['promotion'] != null || (textOf(item['pic'])?.contains('stick') ?? false),
      ));
    }
  }
  final seen = <String>{};
  var rank = 0;
  return [
    for (final entry in result)
      if (seen.add(entry.word))
        entry.pinned
            ? entry
            : HotSearch(
                word: entry.word,
                query: entry.query,
                heat: entry.heat,
                iconUrl: entry.iconUrl,
                heatValue: countOf(entry.heat),
                rank: ++rank,
              ),
  ];
}

/// weibo.com's `statuses/hot_band`: the same board as m.weibo.cn, with the rank, badge, category
/// and the time each entry made the list.
///
/// 我的热搜 (`statuses/mineBand`) and 同城 (`statuses/city`) answer in the same board shape with a
/// few fields spelled differently: 我的 lists its rows under `realtime`, 同城 calls the words `query`
/// and the heat `display_hot` (a string like `12.3万` as often as a number), and the line under a
/// 同城 entry is `display_info` rather than `category`.
List<HotSearch> parseHotBand(dynamic data, {HotBoard board = HotBoard.realtime}) {
  final root = asMap(data);
  if (root == null) return const [];
  final result = <HotSearch>[];
  final gov = asMap(root['hotgov']);
  final govWord = gov == null ? null : (textOf(gov['word']) ?? textOf(gov['name']))?.trim();
  if (gov != null && govWord != null && govWord.isNotEmpty) {
    result.add(HotSearch(
      word: govWord.replaceAll('#', ''),
      query: govWord.startsWith('#') ? govWord : '#$govWord#',
      label: textOf(gov['icon_desc']) ?? textOf(gov['small_icon_desc']),
      labelColor: _hexColor(textOf(gov['icon_desc_color'])),
      pinned: true,
    ));
  }
  final rows = board == HotBoard.mine ? asList(root['realtime']) : asList(root['band_list']);
  var rank = 0;
  for (final element in rows) {
    final item = asMap(element);
    if (item == null || boolOf(item['is_ad']) || item['topic_ad'] != null && boolOf(item['topic_ad'])) continue;
    final word = (textOf(item['word']) ?? textOf(item['query']) ?? textOf(item['note']))?.trim();
    if (word == null || word.isEmpty) continue;
    rank++;
    final scheme = textOf(item['word_scheme'])?.trim();
    final topic = boolOf(item['topic_flag']) || (scheme?.startsWith('#') ?? false);
    // 同城 sends a formatted string; every other board only sends the number.
    final displayHot = textOf(item['display_hot'])?.trim();
    final heatValue = displayHot != null && displayHot.isNotEmpty ? countOf(displayHot) : intOf(item['num']);
    // 同城's string is the board's own wording and is kept as it came; a plain count (a number sent
    // as text) is formatted the way every other board's heat is.
    final heatText = displayHot != null && displayHot.isNotEmpty && displayHot != '$heatValue'
        ? displayHot
        : (heatValue == null || heatValue <= 0 ? null : compactCount(heatValue));
    final label = textOf(item['label_name']) ?? textOf(item['icon_desc']) ?? _flagLabel(intOf(item['flag']));
    final onboard = intOf(item['onboard_time']);
    result.add(HotSearch(
      word: word,
      query: topic ? '#${word.replaceAll('#', '')}#' : word,
      heat: heatText,
      heatValue: heatValue,
      rank: rank,
      iconUrl: textOf(item['image_url']),
      label: label,
      labelColor: _hexColor(textOf(item['icon_desc_color'])),
      category: (textOf(item['category']) ?? textOf(item['display_info']))?.split(',').first.trim(),
      onboardAt: onboard == null || onboard <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(onboard * 1000),
      board: board,
    ));
  }
  final seen = <String>{};
  return result.where((entry) => seen.add(entry.word)).toList();
}

/// The badge a board row's `flag` stands for, for the rows that carry no `icon_desc` at all:
/// `hot_band.json` and its other boards write `flag: 1` with 新 and `flag: 2` with 热. Any other
/// value is left to the icon rather than guessed, since the page colours 新/热 and nothing else.
String? _flagLabel(int? flag) => switch (flag) {
      1 => '新',
      2 => '热',
      _ => null,
    };

/// 同城's own answer says which city it drew: `{city_code: …, city_name: …}` below the envelope — the
/// transport hands a caller the `data` member, which is where these live. Null when it named no city,
/// which is what a refused or redirected request does.
CityChoice? parseHotCityMeta(dynamic data) {
  final root = asMap(data);
  if (root == null) return null;
  final code = textOf(root['city_code'])?.trim();
  final name = textOf(root['city_name'])?.trim();
  if (code == null || name == null || code.isEmpty || name.isEmpty) return null;
  return CityChoice(code: code, name: name);
}

/// weibo.com's `feed/allGroups`: the 推荐 channels are its groups of type 1, 我的频道 then 频道推荐.
/// Its 热门 becomes two: [RecommendChannel.hot] for the account and [RecommendChannel.everyone].
List<RecommendChannel> parseRecommendChannels(dynamic data) {
  final result = <RecommendChannel>[];
  final seen = <String>{};
  var first = true;
  for (final element in asList(asMap(data)?['groups'])) {
    final group = asMap(element);
    if (group == null || intOf(group['group_type']) != 1) continue;
    for (final item in asList(group['group'])) {
      final channel = asMap(item);
      final gid = idOf(channel?['gid']);
      final container = textOf(channel?['containerid']);
      final title = textOf(channel?['title'])?.trim();
      if (gid == null || container == null || title == null || title.isEmpty || !seen.add(gid)) continue;
      if (gid == RecommendChannel.hot.gid) {
        result.addAll(const [RecommendChannel.hot, RecommendChannel.everyone]);
        continue;
      }
      result.add(RecommendChannel(gid: gid, containerId: container, title: title, featured: first));
    }
    first = false;
  }
  if (!result.any((channel) => channel.personal)) result.insertAll(0, const [RecommendChannel.hot, RecommendChannel.everyone]);
  return result;
}

/// weibo.com's `feed/hottimeline`: every call is a fresh draw, so pages overlap.
List<Status> parseHotTimeline(dynamic data) =>
    asList(asMap(data)?['statuses']).map(toStatus).whereType<Status>().toList();

/// weibo.com's `statuses/editHistory`: every version of a post's words, and every change of who
/// could see it, newest first.
///
/// The versions are full status objects (`id: -1` on all of them, which is why they must not be
/// filed into `Entities`). A change of visibility is not a version at all: it carries
/// `history_type: 2`, the time it happened in `modify_visible_at`, and Weibo's own sentence
/// ("从好友圈变为公开") in `text`.
List<EditRecord> parseEditHistory(dynamic data) {
  final records = <EditRecord>[];
  for (final element in asList(asMap(data)?['statuses'])) {
    final entry = asMap(element);
    if (entry == null) continue;
    if (intOf(entry['history_type']) == 2) {
      final sentence = weiboHtmlToText(textOf(entry['text']) ?? '').trim();
      records.add(
        EditRecord(
          createdAt: parseWeiboTime(
            textOf(entry['modify_visible_at']) ?? textOf(entry['created_at']),
          ),
          visibleChange: sentence.isEmpty ? '可见范围有变化' : sentence,
        ),
      );
      continue;
    }
    final version = toStatus(entry);
    if (version == null) continue;
    records.add(
      EditRecord(
        createdAt: version.createdAt,
        text: version.text,
        links: version.links,
        images: version.media
            .where((media) => media.kind == MediaKind.image)
            .toList(),
      ),
    );
  }
  return records;
}

int? _hexColor(String? hex) {
  final value = hex?.trim().replaceFirst('#', '');
  if (value == null || (value.length != 6 && value.length != 8)) return null;
  final parsed = int.tryParse(value, radix: 16);
  if (parsed == null) return null;
  return value.length == 6 ? 0xFF000000 | parsed : parsed;
}

/// passport's `sso/v2/qrcode/image`; the code's content is the `data` parameter of its image URL.
QrLogin? parseQrLogin(dynamic data) {
  final root = asMap(data);
  if (intOf(root?['retcode']) != 20000000) return null;
  final body = asMap(root?['data']);
  final qrid = textOf(body?['qrid']);
  final image = textOf(body?['image']);
  if (qrid == null || image == null) return null;
  final scan = Uri.tryParse(image)?.queryParameters['data'];
  if (scan == null || !scan.startsWith('https://')) return null;
  return QrLogin(qrid: qrid, imageUrl: image, scanUrl: scan);
}

/// passport's `sso/v2/qrcode/check`, answered with the retcodes its own login page switches on.
QrLoginStatus parseQrLoginStatus(dynamic data) {
  final root = asMap(data);
  final message = textOf(root?['msg']);
  switch (intOf(root?['retcode'])) {
    case 20000000:
      return QrLoginStatus(QrLoginState.confirmed, message: message, url: textOf(asMap(root?['data'])?['url']));
    case 50114001:
      return QrLoginStatus(QrLoginState.waiting, message: message);
    case 50114002:
      return QrLoginStatus(QrLoginState.scanned, message: message);
    case 50114003:
    case 50114004:
    case 50114015:
      return QrLoginStatus(QrLoginState.failed, message: message);
    default:
      return QrLoginStatus(QrLoginState.waiting, message: message);
  }
}

/// weibo.com's `side/search`: query completions and matching accounts.
SearchSuggestions parseSearchSuggestions(dynamic data) {
  final root = asMap(data);
  if (root == null) return const SearchSuggestions();
  final words = <SearchSuggestion>[];
  final seen = <String>{};
  for (final element in asList(root['hotquery'])) {
    final item = asMap(element);
    final word = textOf(item?['suggestion'])?.trim();
    if (item == null || word == null || word.isEmpty || !seen.add(word)) continue;
    words.add(SearchSuggestion(
      word: word,
      count: intOf(item['count']),
      hot: (intOf(item['top_flag']) ?? 0) > 0,
    ));
  }
  final users = <User>[];
  final userIds = <String>{};
  for (final element in asList(root['users'])) {
    final user = toUser(element);
    if (user != null && user.screenName.isNotEmpty && userIds.add(user.id)) users.add(user);
  }
  return SearchSuggestions(words: words, users: users);
}

final _channelType = RegExp(r'type(?:=|%3D)(\d+)', caseSensitive: false);

/// The tabs a search offers, from the head of its first page
/// (`cardlistInfo.cardlist_head_cards[].channel_list`, each naming its `100103type=<n>&q=…`
/// container). 用户 is put back when the list leaves it out. Null when the page does not say.
List<SearchChannel>? parseSearchChannels(dynamic data) {
  final info = asMap(asMap(data)?['cardlistInfo']);
  final channels = <SearchChannel>[];
  final seen = <int>{};
  for (final head in asList(info?['cardlist_head_cards'])) {
    for (final element in asList(asMap(head)?['channel_list'])) {
      final channel = asMap(element);
      final name = textOf(channel?['name'])?.trim();
      final container = textOf(channel?['containerid']) ?? '';
      final type = intOf(_channelType.firstMatch(container)?.group(1)) ?? intOf(channel?['id']);
      if (name == null || type == null || !seen.add(type)) continue;
      channels.add(SearchChannel(name, type));
    }
  }
  if (channels.length < 2) return null;
  if (!seen.contains(SearchChannel.users)) channels.insert(math.min(3, channels.length), const SearchChannel('用户', SearchChannel.users));
  return channels;
}

/// A search page's cards that are neither posts nor people: topics (`card_type` 8 with a
/// `title_sub`), super topics, places and whatever else a channel lists.
List<SearchEntry> parseSearchEntries(dynamic data) {
  final result = <SearchEntry>[];
  String? plain(dynamic value) {
    final text = textOf(value);
    if (text == null) return null;
    final clean = weiboHtmlToText(text).trim();
    return clean.isEmpty ? null : clean;
  }

  void visit(dynamic element) {
    final card = asMap(element);
    if (card == null) return;
    final type = intOf(card['card_type']);
    if (type != 9 && type != 11 && type != 58 && card['user'] == null && card['mblog'] == null) {
      final title = plain(card['title_sub']) ?? plain(card['title']) ?? plain(card['desc']);
      final url = textOf(card['scheme']) ?? textOf(card['openurl']);
      final subtitle = plain(card['desc1']);
      if (title != null && (url != null || subtitle != null)) {
        result.add(SearchEntry(
          title: title,
          subtitle: subtitle,
          detail: plain(card['desc2']),
          imageUrl: textOf(card['pic']) ?? textOf(card['icon']),
          url: url,
        ));
      }
    }
    for (final nested in asList(card['card_group'])) {
      visit(nested);
    }
  }

  for (final card in asList(asMap(data)?['cards'])) {
    visit(card);
  }
  return result;
}

/// weibo.com's `profile/info` `tabList`, in INF's order; the posts and 精选 tabs always come.
List<ProfileTab> parseProfileTabs(dynamic data) {
  final keys = {for (final tab in asList(asMap(data)?['tabList'])) textOf(asMap(tab)?['name'])};
  if (keys.isEmpty) return ProfileTab.fallback;
  return [
    for (final tab in ProfileTab.values)
      if (tab == ProfileTab.posts || tab == ProfileTab.featured || keys.contains(tab.key)) tab,
  ];
}

/// weibo.com's `profile/info` (tabs, `user.status_total_counter`) and `profile/detail` (facts).
ProfileExtras parseProfileExtras(dynamic info, dynamic detail) {
  final user = asMap(asMap(info)?['user']);
  final counter = asMap(user?['status_total_counter']);
  final gender = textOf(user?['gender']);
  final about = asMap(detail);
  String? plain(dynamic value) {
    final text = textOf(value)?.trim();
    return text == null || text.isEmpty ? null : text;
  }

  final ip = plain(about?['ip_location']);
  final birthday = plain(about?['birthday']);
  final createdAt = plain(about?['created_at']);
  final credit = plain(asMap(about?['sunshine_credit'])?['level']);
  return ProfileExtras(
    tabs: parseProfileTabs(info),
    interactions: intOf(counter?['total_cnt']),
    likes: intOf(counter?['like_cnt']),
    comments: intOf(counter?['comment_cnt']),
    reposts: intOf(counter?['repost_cnt']),
    facts: [
      if (ip != null) ip.startsWith('IP') ? ip : 'IP属地：$ip',
      ?birthday,
      if (createdAt != null && createdAt.length >= 10) '${createdAt.substring(0, 10)} 加入微博',
      ?credit,
      for (final label in asList(about?['label_desc'])) ?plain(asMap(label)?['name']),
    ],
    coverUrl: profileCover(textOf(user?['cover_image_phone'])),
    verified: user == null ? null : verifiedBadgeOf(user),
    vip: user == null ? null : vipIconOf(user),
    gender: gender == 'm' || gender == 'f' ? gender : null,
  );
}

/// A cover at full size. `cover_image_phone` may list several, `;`-separated, as 640px crops;
/// the two stock covers are swapped for the one weibo.com itself shows instead.
String? profileCover(String? raw) {
  final first = raw?.split(';').first.trim();
  if (first == null || first.isEmpty) return null;
  return first
      .replaceAll(RegExp(r'549d0121tw1egm1kjly3jj20hs0hsq4f|9d44112bjw1f1xl1c10tuj20hs0hs0tw'), '70ace9b7ly1ggzusnypoej20yi0yiaop')
      .replaceAll(RegExp(r'crop\.0\.0\.640\.640\.640'), 'mw2000');
}

/// weibo.com's own choice of V colour from `verified_type` and `verified_type_ext`.
VerifiedBadge? verifiedBadgeOf(Map<String, dynamic> user) {
  if (!boolOf(user['verified'])) return null;
  final type = intOf(user['verified_type']);
  final ext = intOf(user['verified_type_ext']);
  if (type == 0) {
    return switch (ext) { 1 => VerifiedBadge.gold, 2 => VerifiedBadge.orange, _ => VerifiedBadge.yellow };
  }
  if (type != null && type >= 1 && type <= 7) {
    if (ext == -1) return VerifiedBadge.grey;
    return type == 3 && ext == 53 ? VerifiedBadge.red : VerifiedBadge.blue;
  }
  return null;
}

/// The 会员 icon weibo.com draws. Its artwork stops at VIP 7, SVIP 10 and VVIP 5.
VipIcon? vipIconOf(Map<String, dynamic> user) {
  final rank = intOf(user['mbrank']) ?? 0;
  final type = intOf(user['mbtype']) ?? 0;
  if (rank <= 0 || type == 0 || type == 2) return null;
  final (kind, top, aspect) = boolOf(user['vvip'])
      ? ('vvip', 5, 77 / 28)
      : boolOf(user['svip'])
          ? ('svip', 10, 54 / 42)
          : ('vip', 7, 1.0);
  return VipIcon(
    'https://h5.sinaimg.cn/upload/108/1866/2022/11/02/${kind}_${rank.clamp(1, top)}.png',
    aspect,
    kind: kind,
    // The artwork stops short of the top levels; the label still says what Weibo reports.
    level: rank,
  );
}

/// weibo.com's plain lists of posts, `{list}`: the profile search.
List<Status> parseStatusList(dynamic data) => _statusesOf(asList(asMap(data)?['list']));

/// `statuses/searchProfile`'s time-filtered answer. It holds at most 50 posts and has no cursor of
/// its own; the next page has to ask with `endtime` before the oldest post here. Weibo timestamps
/// are whole seconds, so posts sharing the boundary second are not all reachable by this cursor.
PageResult<Status> parseUserTimeStatuses(dynamic data, {required int start}) {
  final kept = <Status>[];
  var oldest = 0;
  for (final status in parseStatusList(data)) {
    final seconds = status.createdAt.millisecondsSinceEpoch ~/ 1000;
    if (seconds < start) continue;
    kept.add(status);
    if (oldest == 0 || seconds < oldest) oldest = seconds;
  }
  if (kept.isEmpty) return const PageResult([], null);
  final next = oldest - 1;
  return PageResult(kept, next >= start ? '$next' : null);
}

/// weibo.com's cursor lists of posts (`profile/getWaterFallContent`, `profile/getAudioList`):
/// `{list, next_cursor}`, the cursor `-1` or `0` at the end.
PageResult<Status> parseCursorStatuses(dynamic data) {
  final root = asMap(data);
  final items = _statusesOf(asList(root?['list']));
  final next = idOf(root?['next_cursor']);
  final more = items.isNotEmpty && next != null && next != '0' && next != '-1';
  return PageResult(items, more ? next : null);
}

/// weibo.com's `profile/getImageWall`: picture ids with the post each came from, `since_id` `0`
/// at the end.
PageResult<ProfilePhoto> parseImageWall(dynamic data) {
  final root = asMap(data);
  final photos = <ProfilePhoto>[];
  for (final element in asList(root?['list'])) {
    final item = asMap(element);
    final pid = textOf(item?['pid']);
    if (item == null || pid == null) continue;
    photos.add(ProfilePhoto(
      Media.image(
        'https://wx1.sinaimg.cn/mw2000/$pid.jpg',
        previewUrl: 'https://wx1.sinaimg.cn/orj360/$pid.jpg',
        liveUrl: _liveUrlOf(item, 'video'),
      ),
      statusId: idOf(item['mid']),
    ));
  }
  final next = idOf(root?['since_id']);
  return PageResult(photos, photos.isEmpty || next == null || next == '0' ? null : next);
}

/// A post's sound out of weibo.com's copy of it, which signs the address and carries the
/// transcript.
AudioClip? audioClipOf(dynamic status) {
  final json = asMap(status);
  if (json == null) return null;
  return _voiceOf(asMap(json['blog_audio'])) ?? _audioFrom(asMap(json['page_info']));
}

/// Whether `weibo.com/ajax/multimedia/createCert` granted a media signing certificate
/// (`ok > 0 && result` truthy, matching weibo.com's `AudioBar` / `Ssig` plugin).
bool parseMultimediaCertOk(dynamic raw) {
  final map = asMap(raw);
  if (map == null || (intOf(map['ok']) ?? 0) <= 0) return false;
  final result = map['result'];
  if (result == null || result == false || result == 0) return false;
  if (result is String) {
    final trimmed = result.trim().toLowerCase();
    return trimmed.isNotEmpty && trimmed != '0' && trimmed != 'false';
  }
  if (result is Map) return result.isNotEmpty;
  if (result is List) return result.isNotEmpty;
  return true;
}

/// Refreshed signed media URL from `weibo.com/ajax/multimedia/getSsigUrl` (`{url}` or
/// `{ok: 1, data: {url}}`).
String? parseRefreshedMediaUrl(dynamic raw) {
  final map = asMap(raw);
  if (map == null) return null;
  if (map.containsKey('ok') && (intOf(map['ok']) ?? 0) <= 0) return null;
  final data = asMap(map['data']) ?? map;
  final url = textOf(data['url']);
  if (url == null || url.isEmpty) return null;
  return _secureUrl(url);
}

final _statLabelFirst = RegExp(r'(阅读|讨论|原创|互动)(?:量|数|人数)?\s*([\d.]+\s*[万亿]?)');
final _statNumberFirst = RegExp(r'([\d.]+\s*[万亿]?)\s*(阅读|讨论|原创|互动)');

/// Figures in a stats line, which Weibo writes both ways: 「阅读量501.5万 讨论量1929」 and
/// 「1.2亿阅读 3.4万讨论」.
Map<String, int> _statsOf(String text) {
  final result = <String, int>{};
  for (final match in _statLabelFirst.allMatches(text)) {
    result.putIfAbsent(match.group(1)!, () => countOf(match.group(2)!.replaceAll(' ', '')));
  }
  if (result.isEmpty) {
    for (final match in _statNumberFirst.allMatches(text)) {
      result.putIfAbsent(match.group(2)!, () => countOf(match.group(1)!.replaceAll(' ', '')));
    }
  }
  return result;
}

/// The head of an m.weibo.cn topic or search container:
/// `cardlistInfo.cardlist_head_cards[].head_data` with a title, a cover, a stats line in
/// `midtext` and 「主持人：… | 14家媒体发布」 in `downtext`.
TopicInfo? parseTopicInfo(dynamic data) {
  final info = asMap(asMap(data)?['cardlistInfo']);
  if (info == null) return null;
  for (final head in asList(info['cardlist_head_cards'])) {
    final headData = asMap(asMap(head)?['head_data']);
    if (headData == null) continue;
    String? stats;
    Map<String, int> figures = const {};
    String? host;
    final notes = <String>[];
    for (final key in ['midtext', 'downtext', 'desc']) {
      final text = textOf(headData[key])?.replaceAll(RegExp(r'详情\s*>?'), '').trim();
      if (text == null || text.isEmpty) continue;
      final parsed = _statsOf(text);
      if (parsed.isNotEmpty && stats == null) {
        stats = text;
        figures = parsed;
        continue;
      }
      for (final part in text.split('|').map((part) => part.trim()).where((part) => part.isNotEmpty)) {
        final named = RegExp(r'^主持人[：:]\s*(.+)$').firstMatch(part);
        if (named != null) {
          host ??= named.group(1)!.trim();
        } else {
          notes.add(part);
        }
      }
    }
    final parsed = TopicInfo(
      title: textOf(headData['title']),
      coverUrl: textOf(headData['portrait_url']),
      stats: stats,
      reads: figures['阅读'],
      discussions: figures['讨论'],
      originals: figures['原创'],
      interactions: figures['互动'],
      host: host,
      note: notes.isEmpty ? null : notes.join(' · '),
    );
    if (!parsed.isEmpty) return parsed;
  }
  return null;
}

/// m.s.weibo.com's `ajax_topic/detail`, the card behind 「详情>」 on a topic head.
TopicInfo? parseTopicDetail(dynamic data) {
  final root = asMap(data);
  final base = asMap(root?['baseInfo']);
  if (root == null || base == null) return null;
  final object = asMap(base['object']);
  final count = asMap(base['count']);
  final claim = asMap(base['claim_info']);
  final band = asMap(asMap(asMap(base['band_info'])?['hot_band'])?['ori']);
  final summary = textOf(object?['summary']);
  final hostName = textOf(claim?['screen_name']);
  final boards = <TopicBoardStint>[];
  for (final element in asList(asMap(asMap(root['baseData'])?['m_rank_pos_duration'])?['data'])) {
    final item = asMap(element);
    final name = textOf(item?['cate_desc']);
    if (item == null || name == null) continue;
    final on = _boardTime(item['on_board_time']);
    final off = _boardTime(item['off_board_time']);
    boards.add(TopicBoardStint(
      board: name,
      bestRank: intOf(item['top_pos']),
      minutes: intOf(item['duration_minute']) ?? 0,
      onAt: on,
      // A board still running reports the latest update as its end.
      offAt: off != null && DateTime.now().difference(off) > const Duration(minutes: 12) ? off : null,
    ));
  }
  List<User> usersOf(dynamic list) => [
        for (final element in asList(list))
          if (toUser(element) case final user? when user.screenName.isNotEmpty) user,
      ];
  final media = asMap(root['media_info']);
  final created = intOf(asMap(object?['creator'])?['create_at']) ?? intOf(object?['create_at']);
  int? positive(dynamic value) {
    final number = intOf(value);
    return number == null || number <= 0 ? null : number;
  }

  final category = textOf(band?['category']) ?? textOf(object?['category_str']) ?? textOf(object?['category'])?.split('|').first;
  final parsed = TopicInfo(
    title: textOf(object?['display_name']),
    lead: summary == null ? null : weiboHtmlToText(summary).trim(),
    coverUrl: textOf(asMap(object?['image'])?['url']),
    reads: positive(count?['read']),
    discussions: positive(count?['mention']),
    originals: positive(count?['ori_m']),
    interactions: positive(count?['interact']),
    host: hostName,
    hostId: hostName == null ? null : idOf(claim?['idstr']) ?? idOf(claim?['id']),
    note: textOf(media?['show_str']) == null ? null : '${textOf(media?['show_str'])}发布',
    category: category == null || category.trim().isEmpty ? null : category.trim(),
    highlight: textOf(asMap(base['dim_data'])?['content']),
    boards: boards,
    contributors: usersOf(base['lists_users']),
    media: usersOf(media?['users']),
    createdAt: created == null || created <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(created * 1000),
    firstStatusId: idOf(asMap(object?['creator'])?['mid']),
  );
  return parsed.isEmpty && parsed.interactions == null ? null : parsed;
}

/// Board times are written `yyyyMMddHHmm` in Beijing time.
DateTime? _boardTime(dynamic value) {
  final text = textOf(value);
  if (text == null || text.length != 12 || int.tryParse(text) == null) return null;
  int part(int from, int to) => int.parse(text.substring(from, to));
  return DateTime.utc(part(0, 4), part(4, 6), part(6, 8), part(8, 10), part(10, 12))
      .subtract(const Duration(hours: 8))
      .toLocal();
}

/// m.s.weibo.com's `ajax_topic/trend`: hourly reads for the last day.
List<TopicTrendPoint> parseTopicTrend(dynamic data) => [
      for (final element in asList(asMap(data)?['read']))
        if (asMap(element) case final point?)
          TopicTrendPoint(textOf(point['time']) ?? '', intOf(point['value']) ?? 0),
    ];

/// The comment a reply thread hangs off. hotFlowChild sends it as `rootComment`, a one-item list.
Comment? parseRootComment(Map<String, dynamic>? root, String statusId) {
  if (root == null) return null;
  final node = root['rootComment'] ?? asMap(root['data'])?['rootComment'];
  final first = node is List ? (node.isEmpty ? null : node.first) : node;
  return toComment(first, statusId);
}

String? _searchQueryOf(String? scheme) {
  if (scheme == null) return null;
  try {
    final uri = Uri.parse(scheme);
    final q = uri.queryParameters['q'];
    if (q != null && q.isNotEmpty) return q;
    final container = uri.queryParameters['containerid'];
    if (container == null) return null;
    for (final part in container.split('&')) {
      if (part.startsWith('q=') && part.length > 2) return part.substring(2);
    }
  } catch (_) {}
  return null;
}

/// `m.weibo.cn/api/config/list`: the custom groups a signed-in account has, and nothing else.
List<FeedSource> parseFeedGroups(dynamic data) {
  final root = asMap(data);
  if (root == null) return const [];
  final result = <FeedSource>[];
  for (final element in asList(root['groups'])) {
    final group = asMap(element);
    if (group == null) continue;
    final gid = idOf(group['gid']);
    final name = textOf(group['name']);
    if (gid == null || name == null || name.isEmpty) continue;
    result.add(FeedSource(FeedKind.group, name, gid));
  }
  return result;
}

/// weibo.com's `feed/allGroups` read as the home feed's source list: 全部关注 and 特别关注 from
/// 默认分组, the account's own groups from 我的分组.
///
/// The answer carries both feed groups and 推荐 channels in one list; the `group_type` tells them
/// apart — 0 is a feed, 1 is a channel — which is the same split [parseRecommendChannels] makes from
/// the other side.
({FeedSource? followingAll, FeedSource? special, List<FeedSource> custom}) parseWeiboComFeedGroups(dynamic data) {
  FeedSource? followingAll;
  FeedSource? special;
  final custom = <FeedSource>[];
  final seen = <String>{};
  for (final element in asList(asMap(data)?['groups'])) {
    final group = asMap(element);
    if (group == null || intOf(group['group_type']) != 0) continue;
    final own = textOf(group['title'])?.trim() == '我的分组';
    for (final entry in asList(group['group'])) {
      final item = asMap(entry);
      final gid = idOf(item?['gid']);
      final name = textOf(item?['title'])?.trim();
      if (gid == null || name == null || name.isEmpty) continue;
      // The two system feeds are recognised by name wherever they sit: 全部关注 also has the list
      // id its timeline is asked for, which is the `10001<uid>` prefix.
      if (followingAll == null && (gid.startsWith('10001') || name == '全部关注')) {
        followingAll = FeedSource(FeedKind.followingAll, '全部关注', gid);
        continue;
      }
      if (special == null && name == '特别关注') {
        special = FeedSource(FeedKind.special, '特别关注', gid);
        continue;
      }
      // 最新微博 (11001<uid>) is the chronological feed m.weibo.cn answers, which the app already
      // lists as 最新, and 互相关注 has no timeline this app reads; neither is a group to offer.
      if (!own) continue;
      // 悄悄关注 is its own feed (m.weibo.cn's `feed/private`) and is added beside these, not among
      // them, so reading it here would list it twice.
      if (name == '悄悄关注' || idOf(item?['type']) == '5' || gid.startsWith('10005')) continue;
      if (seen.add(gid)) custom.add(FeedSource(FeedKind.group, name, gid));
    }
  }
  return (followingAll: followingAll, special: special, custom: custom);
}

final _superTopicLevel = RegExp(r'(LV\.?\s*\d+)', caseSensitive: false);
final _superTopicFansPrefix = RegExp(r'^([0-9]+(?:\.[0-9]+)?[万亿]?粉丝)\s*');
final _superTopicRecommendHint = RegExp(r'推荐|热门|猜你喜欢|感兴趣|发现|榜单|排行|recommend|hot', caseSensitive: false);

bool _isSuperTopicRecommendGroup(Map<String, dynamic> card) {
  final title = textOf(card['title']) ?? '';
  final itemid = textOf(card['itemid']) ?? '';
  if (_superTopicRecommendHint.hasMatch(title) || _superTopicRecommendHint.hasMatch(itemid)) {
    return true;
  }
  final group = asList(card['card_group']);
  if (group.isNotEmpty) {
    final first = asMap(group.first);
    if (first != null && intOf(first['card_type']) == 42) {
      final header = textOf(first['desc']) ?? textOf(first['title']) ?? '';
      if (_superTopicRecommendHint.hasMatch(header)) return true;
    }
  }
  return false;
}

bool _isExplicitlyUnfollowedSuperTopicCard(Map<String, dynamic> card) {
  final rawFollowed = card['followed'];
  if (rawFollowed == 0 || rawFollowed == false) return true;
  final firstBtn = asMap(asList(card['buttons']).firstOrNull);
  final btnName = textOf(firstBtn?['name'])?.trim();
  if (btnName == '关注' || btnName == '+关注' || btnName == '加关注') return true;
  final btnSubType = intOf(firstBtn?['sub_type']);
  if (textOf(firstBtn?['type']) == 'follow' && btnSubType == 0) return true;
  return false;
}

PageResult<SuperTopic> parseSuperTopics(dynamic data) {
  final root = asMap(data);
  if (root == null) return const PageResult([], null);
  final topics = <SuperTopic>[];
  void visit(dynamic element) {
    final card = asMap(element);
    if (card == null) return;
    if (_isSuperTopicRecommendGroup(card)) return;
    if (intOf(card['card_type']) == 8) {
      if (_isExplicitlyUnfollowedSuperTopicCard(card)) return;
      final name = textOf(card['title_sub']);
      if (name != null && name.isNotEmpty) {
        String? containerId;
        final scheme = textOf(card['scheme']);
        if (scheme != null) {
          try {
            final raw = Uri.parse(scheme).queryParameters['containerid'];
            if (raw != null && raw.isNotEmpty) {
              containerId = isSuperTopicContainer(raw) ? canonicalSuperTopicId(raw) : raw;
            }
          } catch (_) {}
        }
        final desc1 = textOf(card['desc1']);
        final desc2 = textOf(card['desc2']);
        String? level;
        String? desc;
        if (desc1 != null && desc1.isNotEmpty) {
          final match = _superTopicLevel.firstMatch(desc1);
          if (match != null) {
            level = match.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase();
            final rest = desc1.replaceFirst(match.group(0)!, '').trim();
            if (rest.isNotEmpty) desc = rest;
          } else {
            desc = desc1;
          }
        }
        bool? checkedIn;
        final firstBtn = asMap(asList(card['buttons']).firstOrNull);
        final btnName = textOf(firstBtn?['name']);
        if (btnName != null) {
          if (btnName.contains('已签')) {
            checkedIn = true;
          } else if (btnName == '签到') {
            checkedIn = false;
          }
        }
        topics.add(SuperTopic(
          name: name,
          iconUrl: textOf(card['pic']),
          containerId: (containerId != null && containerId.isNotEmpty) ? containerId : null,
          followersLabel: desc2,
          desc: desc,
          level: level,
          followed: intOf(card['followed']) != 0,
          checkedIn: checkedIn,
        ));
      }
    }
    for (final nested in asList(card['card_group'])) {
      visit(nested);
    }
  }
  for (final card in asList(root['cards'])) {
    visit(card);
  }
  final seen = <String>{};
  final unique = topics.where((topic) => seen.add(topic.containerId ?? topic.name)).toList();
  final next = idOf(asMap(root['cardlistInfo'])?['since_id']);
  return PageResult(unique, (next != null && unique.isNotEmpty) ? next : null);
}

/// Parses `weibo.com/ajax/profile/topicContent?tabid=231093_-_chaohua`: returns strictly the
/// account's followed super topics from `data.list` (ignoring `fixedData` recommendations).
PageResult<SuperTopic> parseWeiboComFollowedSuperTopics(dynamic data, int page) {
  final root = asMap(data);
  if (root == null) return const PageResult([], null);
  final topics = <SuperTopic>[];
  final seen = <String>{};
  for (final element in asList(root['list'])) {
    final item = asMap(element);
    if (item == null) continue;
    final followingRaw = item['following'];
    if (followingRaw == false || followingRaw == 0) continue;
    final name = textOf(item['title'])?.trim();
    if (name == null || name.isEmpty) continue;
    final rawId = textOf(item['oid']) ?? textOf(item['idstr']) ?? textOf(item['link']);
    final id = (rawId != null && rawId.isNotEmpty) ? canonicalSuperTopicId(rawId) : null;
    if (id != null && !seen.add(id)) continue;

    final c1 = textOf(item['content1'])?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    final c2 = textOf(item['content2'])?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    String? level;
    String? followers;
    final descParts = <String>[];

    for (final raw in [c1, c2]) {
      if (raw.isEmpty) continue;
      var text = raw;
      final lv = _superTopicLevel.firstMatch(text);
      if (lv != null && level == null) {
        level = lv.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase();
        text = text.replaceFirst(lv.group(0)!, '').trim();
      }
      if (text.isEmpty) continue;
      if (followers == null && text.contains('粉丝')) {
        followers = text;
      } else {
        descParts.add(text);
      }
    }

    final picRaw = textOf(item['pic']) ?? textOf(item['avatar_hd']);
    topics.add(SuperTopic(
      name: name,
      iconUrl: (picRaw != null && picRaw.isNotEmpty) ? _https(picRaw) : null,
      containerId: (id != null && id.isNotEmpty) ? id : null,
      followersLabel: followers,
      desc: descParts.isEmpty ? null : descParts.join(' · '),
      level: level,
      followed: true,
    ));
  }
  final maxPage = intOf(root['max_page']);
  final nextCursor = intOf(root['next_cursor']);
  final hasMore = maxPage != null
      ? page < maxPage
      : (nextCursor != null && nextCursor != 0 && topics.isNotEmpty);
  return PageResult(topics, hasMore ? 'w:${page + 1}' : null);
}

/// Decodes the opaque cursor string stored by [parseSuperTopicPage] back into query parameters for
/// `weibo.com/ajax_proxy/chaohua/page`.
Map<String, String> decodeSuperTopicCursor(String? cursor) {
  if (cursor == null || cursor.isEmpty) return const {};
  try {
    final decoded = asMap(jsonDecode(cursor));
    if (decoded == null) return const {};
    return {
      for (final entry in decoded.entries)
        if (entry.value != null && entry.value.toString().isNotEmpty) entry.key: entry.value.toString(),
    };
  } catch (_) {
    return {'since_id': cursor};
  }
}

/// Parses one page from `weibo.com/ajax_proxy/chaohua/page?flowId=...`: header metadata, section
/// channels, sub-sort filter pills, pinned notice, feed posts, and cursor for the next page.
SuperTopicPageData parseSuperTopicPage(dynamic data, {required String fallbackId}) {
  final root = asMap(data);
  final canonical = canonicalSuperTopicId(fallbackId);
  if (root == null) {
    return const SuperTopicPageData(posts: PageResult([], null));
  }

  final headerData = asMap(asMap(root['header'])?['data']);
  SuperTopicDetail? detail;
  if (headerData != null) {
    final rawOid = textOf(headerData['oid']);
    final id = rawOid != null && rawOid.isNotEmpty ? canonicalSuperTopicId(rawOid) : canonical;
    final oid = (rawOid != null && rawOid.isNotEmpty) ? rawOid : '1022:$id';
    final rawName = textOf(headerData['nick']) ?? textOf(headerData['page_title']) ?? '';
    final avatarRaw = textOf(headerData['portrait_hd']) ?? textOf(headerData['portrait']);
    final bgRaw = textOf(headerData['background_image']);
    String? desc = textOf(headerData['desc']);
    if (desc == null || desc.isEmpty) {
      for (final entry in asList(headerData['desc_list'])) {
        final text = textOf(asMap(entry)?['text']);
        if (text != null && text.isNotEmpty) {
          desc = text.replaceFirst(RegExp(r'^简介[：:]\s*'), '').trim();
          break;
        }
      }
    }
    final stats = <SuperTopicStat>[];
    for (final entry in asList(headerData['desc_more'])) {
      final map = asMap(entry);
      if (map == null) continue;
      final value = textOf(map['desc_num']);
      if (value == null || value.isEmpty) continue;
      final label = textOf(map['desc']);
      final leftIcon = (textOf(map['left_icon']) ?? '').toLowerCase();
      if (label != null && label.isNotEmpty) {
        stats.add(SuperTopicStat(value: value, label: label));
      } else if (leftIcon.contains('star')) {
        stats.add(SuperTopicStat(value: value, label: '评分', isRating: true));
      }
    }
    final labels = <String>[];
    for (final entry in asList(headerData['label_list'])) {
      final label = textOf(asMap(entry)?['text']);
      if (label != null && label.isNotEmpty && !labels.contains(label)) labels.add(label);
    }
    final channels = <SuperTopicChannel>[];
    final seenFlow = <String>{};
    for (final entry in asList(asMap(root['channelInfo'])?['channels'])) {
      final map = asMap(entry);
      if (map == null) continue;
      final title = textOf(map['title']);
      final flowId = textOf(map['flowId']);
      if (title == null || title.isEmpty || flowId == null || flowId.isEmpty) continue;
      if (!seenFlow.add(flowId)) continue;
      channels.add(SuperTopicChannel(
        title: title,
        flowId: flowId,
        channelId: textOf(map['channelId']),
      ));
    }
    detail = SuperTopicDetail(
      containerId: id,
      oid: oid,
      name: rawName,
      avatarUrl: avatarRaw != null && avatarRaw.isNotEmpty ? _secureUrl(avatarRaw) : null,
      coverUrl: bgRaw != null && bgRaw.isNotEmpty ? _secureUrl(bgRaw) : null,
      desc: desc != null && desc.isNotEmpty ? desc : null,
      stats: stats,
      labels: labels,
      channels: channels,
      shareUrl: textOf(headerData['share_link_url']) ?? textOf(headerData['share_server_url']),
    );
  }

  final posts = <Status>[];
  final seenIds = <String>{};
  final sortOptions = <SuperTopicSortOption>[];
  String? pinnedNotice;

  for (final element in asList(root['items'])) {
    final item = asMap(element);
    if (item == null) continue;
    final category = textOf(item['category']);
    if (category == 'feed') {
      final status = toStatus(item['data']);
      if (status != null && seenIds.add(status.id)) {
        posts.add(status);
      }
    } else if (category == 'card') {
      final card = asMap(item['data']);
      if (card == null) continue;
      final cardType = intOf(card['card_type']);
      if (cardType == 121) {
        final seenSort = <String>{};
        for (final raw in asList(card['filter_group'])) {
          final option = asMap(raw);
          if (option == null) continue;
          final label = textOf(option['name']);
          final flowId = textOf(option['containerid']);
          if (label == null || label.isEmpty || flowId == null || flowId.isEmpty) continue;
          if (seenSort.add(flowId)) {
            sortOptions.add(SuperTopicSortOption(label: label, flowId: flowId));
          }
        }
      } else if (cardType == 4 && textOf(card['itemid']) == 'page_activity_puttop') {
        final notice = textOf(card['desc']);
        if (notice != null && notice.isNotEmpty) pinnedNotice ??= notice;
      }
    }
  }

  String? nextCursor;
  final moreParams = asMap(asMap(root['moreInfo'])?['params']);
  if (posts.isNotEmpty && moreParams != null) {
    final cursorMap = <String, String>{};
    for (final key in const ['since_id', 'page', 'max_id', 'count', 'page_common_ext']) {
      final raw = moreParams[key];
      if (raw == null) continue;
      final value = raw.toString().trim();
      if (value.isNotEmpty) cursorMap[key] = value;
    }
    if (cursorMap.containsKey('since_id') || cursorMap.containsKey('page')) {
      nextCursor = jsonEncode(cursorMap);
    }
  }

  return SuperTopicPageData(
    posts: PageResult(posts, nextCursor),
    detail: detail,
    sortOptions: sortOptions,
    pinnedNotice: pinnedNotice,
  );
}

/// Parses `weibo.com/ajax_proxy/chaohua/page/extend`: follow/check-in state, banner cover image,
/// and related super topics.
SuperTopicDetail? parseSuperTopicExtend(dynamic data, {required String containerId}) {
  final root = asMap(data);
  if (root == null) return null;
  final id = canonicalSuperTopicId(containerId);
  final bgRaw = textOf(root['PCBgImg']);
  final recommends = <SuperTopic>[];
  final seen = <String>{};
  for (final element in asList(root['recommend_topics'])) {
    final item = asMap(element);
    if (item == null) continue;
    final name = textOf(item['object_name']);
    if (name == null || name.isEmpty) continue;
    final url = textOf(item['url']) ?? '';
    final targetId = url.contains('100808') ? canonicalSuperTopicId(url) : null;
    if (targetId == null || !isSuperTopicContainer(targetId)) continue;
    if (!seen.add(targetId)) continue;
    final avatarRaw = textOf(item['avatar_img']);
    final rawDesc = textOf(item['desc'])?.replaceAll(RegExp(r'\s+'), ' ').trim();
    recommends.add(SuperTopic(
      name: name,
      iconUrl: avatarRaw != null && avatarRaw.isNotEmpty ? _https(avatarRaw) : null,
      containerId: targetId,
      desc: rawDesc != null && rawDesc.isNotEmpty ? rawDesc : null,
    ));
  }
  return SuperTopicDetail(
    containerId: id,
    oid: '1022:$id',
    name: '',
    coverUrl: bgRaw != null && bgRaw.isNotEmpty ? _secureUrl(bgRaw) : null,
    followed: root.containsKey('is_followed') ? boolOf(root['is_followed']) : null,
    followLabel: textOf(root['follow_btn_text']),
    checkedIn: root.containsKey('is_checked') ? boolOf(root['is_checked']) : null,
    isEmcee: boolOf(root['is_emcee']),
    recommendTopics: recommends,
  );
}

/// Parses `weibo.com/ajax/stopic/cates`: categories for browsing super topics.
List<SuperTopicCategory> parseSuperTopicCates(dynamic data) {
  final root = asMap(data);
  final list = root != null ? asList(root['data']) : asList(data);
  final cates = <SuperTopicCategory>[];
  final seen = <int>{};
  for (final element in list) {
    final item = asMap(element);
    if (item == null) continue;
    final id = intOf(item['id']);
    final name = textOf(item['name'])?.trim();
    if (id == null || name == null || name.isEmpty) continue;
    // Skip Weibo's internal test bucket (`id: 13`, `name: 测试`).
    if (id == 13 || name == '测试') continue;
    if (seen.add(id)) cates.add(SuperTopicCategory(id: id, name: name));
  }
  return cates;
}

/// Parses `weibo.com/ajax/stopic/list`: super topics in a category or matching a search keyword.
PageResult<SuperTopic> parseSuperTopicList(dynamic data, int page) {
  final root = asMap(data);
  if (root == null) return const PageResult([], null);
  final topics = <SuperTopic>[];
  final seen = <String>{};
  for (final element in asList(root['data'])) {
    final item = asMap(element);
    if (item == null) continue;
    final name = textOf(item['title'])?.trim();
    final rawId = textOf(item['page_id']);
    if (name == null || name.isEmpty || rawId == null || rawId.isEmpty) continue;
    final id = canonicalSuperTopicId(rawId);
    if (!seen.add(id)) continue;
    final rawDesc = textOf(item['description'])?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    String? followers;
    String? desc;
    if (rawDesc.isNotEmpty) {
      final match = _superTopicFansPrefix.firstMatch(rawDesc);
      if (match != null) {
        followers = match.group(1);
        final rest = rawDesc.substring(match.end).trim();
        if (rest.isNotEmpty) desc = rest;
      } else {
        desc = rawDesc;
      }
    }
    final imageRaw = textOf(item['image']);
    topics.add(SuperTopic(
      name: name,
      iconUrl: imageRaw != null && imageRaw.isNotEmpty ? _secureUrl(imageRaw) : null,
      containerId: id,
      followersLabel: followers,
      desc: desc,
    ));
  }
  final totalPages = intOf(root['count']);
  final hasMore = topics.isNotEmpty && (totalPages != null ? page < totalPages : false);
  return PageResult(topics, hasMore ? '${page + 1}' : null);
}

/// Parses `weibo.com/ajax_proxy/chaohua/pcmain/objs`: frequently visited super topics shown on
/// weibo.com's home sidebar (`经常访问的超话`). Mirrors `CardVisitedSuperTopic.normalizeList`.
List<SuperTopic> parseVisitedSuperTopics(dynamic data) {
  final rootMap = asMap(data);
  final inner = rootMap != null ? (rootMap['data'] ?? rootMap) : data;
  final innerMap = asMap(inner);
  final rawList = inner is List
      ? inner
      : asList(
          innerMap?['list'] ??
              innerMap?['items'] ??
              innerMap?['objs'] ??
              innerMap?['topic_list'] ??
              innerMap?['topics'] ??
              innerMap?['super_topics'],
        );
  final topics = <SuperTopic>[];
  final seen = <String>{};
  for (final element in rawList) {
    final item = asMap(element);
    if (item == null) continue;
    final name = (textOf(item['name']) ??
            textOf(item['title']) ??
            textOf(item['object_name']) ??
            textOf(item['page_title']))
        ?.trim();
    if (name == null || name.isEmpty) continue;
    final rawId = textOf(item['page_id']) ??
        textOf(item['pageid']) ??
        textOf(item['id']) ??
        textOf(item['url']) ??
        textOf(item['scheme']) ??
        textOf(item['page_url']);
    final id = (rawId != null && rawId.isNotEmpty) ? canonicalSuperTopicId(rawId) : null;
    if (id != null && !seen.add(id)) continue;
    final rawDesc = (textOf(item['desc']) ??
            textOf(item['description']) ??
            textOf(item['summary']) ??
            textOf(item['subtitle']))
        ?.replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    String? followers;
    String? desc;
    if (rawDesc != null && rawDesc.isNotEmpty) {
      final match = _superTopicFansPrefix.firstMatch(rawDesc);
      if (match != null) {
        followers = match.group(1);
        final rest = rawDesc.substring(match.end).trim();
        if (rest.isNotEmpty) desc = rest;
      } else {
        desc = rawDesc;
      }
    }
    final avatarRaw =
        textOf(item['avatar']) ?? textOf(item['avatar_img']) ?? textOf(item['pic']) ?? textOf(item['cover']);
    final checkedRaw = item['is_checked'];
    final bool? checkedIn = checkedRaw is bool
        ? checkedRaw
        : (checkedRaw is num ? checkedRaw != 0 : null);
    topics.add(SuperTopic(
      name: name,
      iconUrl: avatarRaw != null && avatarRaw.isNotEmpty ? _https(avatarRaw) : null,
      containerId: (id != null && id.isNotEmpty) ? id : null,
      followersLabel: followers,
      desc: desc,
      checkedIn: checkedIn,
    ));
  }
  return topics;
}

/// Interprets the JSON envelope of `POST weibo.com/ajax_proxy/chaohua/page/checkin`.
({SuperTopicCheckinResult? result, bool needsLogin, String? error}) parseSuperTopicCheckin(dynamic data) {
  final root = asMap(data);
  if (root == null) return (result: null, needsLogin: false, error: '签到响应格式错误');
  final code = intOf(root['code']);
  if (code == 100003) return (result: null, needsLogin: true, error: textOf(root['msg']) ?? '请先登录');
  if (code == 100000) {
    return (
      result: SuperTopicCheckinResult(
        alreadyChecked: false,
        title: textOf(root['title']) ?? '签到成功',
        subtitle: textOf(root['sub_title']),
      ),
      needsLogin: false,
      error: null,
    );
  }
  if (code == 382004) {
    return (
      result: const SuperTopicCheckinResult(alreadyChecked: true, title: '今日已签到'),
      needsLogin: false,
      error: null,
    );
  }
  return (result: null, needsLogin: false, error: textOf(root['msg']) ?? '签到失败');
}

/// Interprets the JSON envelope of `POST weibo.com/ajax_proxy/chaohua/page/follow` or `/unfollow`.
({bool ok, bool needsLogin, String? error}) parseSuperTopicFollowResult(dynamic data, {required bool follow}) {
  final root = asMap(data);
  if (root == null) return (ok: false, needsLogin: false, error: follow ? '关注失败' : '取消关注失败');
  final code = intOf(root['code']);
  if (code == 100003) return (ok: false, needsLogin: true, error: textOf(root['msg']) ?? '请先登录');
  if (follow) {
    if (code == 100000) {
      final btnText = textOf(root['follow_btn_text']);
      if (btnText != null && btnText.isNotEmpty && btnText != '已关注') {
        return (ok: false, needsLogin: false, error: textOf(root['msg']) ?? '关注失败');
      }
      return (ok: true, needsLogin: false, error: null);
    }
    return (ok: false, needsLogin: false, error: textOf(root['msg']) ?? '关注失败');
  } else {
    if (code == 10000 || code == 100000) {
      return (ok: true, needsLogin: false, error: null);
    }
    return (ok: false, needsLogin: false, error: textOf(root['msg']) ?? '取消关注失败');
  }
}

// ---------------------------------------------------------------------------------------------
// Emoji

Map<String, String> collectEmoji(dynamic root) {
  final found = <String, String>{};
  void visit(dynamic element) {
    if (element is Map) {
      for (final value in element.values) {
        visit(value);
      }
    } else if (element is List) {
      for (final value in element) {
        visit(value);
      }
    } else if (element is String && element.toLowerCase().contains('<img')) {
      for (final match in RegExp(r'<img\b([^>]*)>', caseSensitive: false).allMatches(element)) {
        final attributes = match.group(1) ?? '';
        final alt = RegExp(r'\balt\s*=\s*["\x27]([^"\x27]*)["\x27]', caseSensitive: false)
            .firstMatch(attributes)
            ?.group(1)
            ?.trim();
        if (alt == null || !RegExp(r'^\[[^\[\]\s]{1,12}\]$').hasMatch(alt)) continue;
        var src = RegExp(r'\bsrc\s*=\s*["\x27]([^"\x27]*)["\x27]', caseSensitive: false)
            .firstMatch(attributes)
            ?.group(1)
            ?.trim();
        if (src == null) continue;
        if (src.startsWith('//')) {
          src = 'https:$src';
        } else if (src.startsWith('http://')) {
          src = 'https://${src.substring(7)}';
        } else if (!src.startsWith('https://')) {
          continue;
        }
        found[alt] = src;
      }
    }
  }
  visit(root);
  return found;
}

// ---------------------------------------------------------------------------------------------
// Offline sample data

List<Status> parseFakeTimeline(String source) {
  final root = jsonDecode(source);
  final statuses = asList(asMap(root)?['statuses']);
  final result = <Status>[];
  for (final element in statuses) {
    final json = asMap(element);
    if (json == null) continue;
    final author = asMap(json['author']);
    if (author == null) continue;
    final media = <Media>[];
    for (final m in asList(json['media'])) {
      final item = asMap(m);
      if (item == null) continue;
      if (textOf(item['type']) == 'video') {
        media.add(Media.video(textOf(item['url']) ?? '', previewUrl: textOf(item['cover_url']) ?? ''));
      } else {
        media.add(Media.image(
          textOf(item['url']) ?? '',
          previewUrl: textOf(item['preview_url']) ?? textOf(item['url']) ?? '',
          width: intOf(item['width']) ?? 0,
          height: intOf(item['height']) ?? 0,
        ));
      }
    }
    final articleJson = asMap(json['article']);
    final repostJson = asMap(json['repost_of']);
    final placeJson = asMap(json['place']);
    result.add(Status(
      id: textOf(json['id']) ?? '',
      author: User(
        id: textOf(author['id']) ?? '',
        screenName: textOf(author['screen_name']) ?? '',
        avatarUrl: textOf(author['avatar_url']),
        description: textOf(author['description']) ?? '',
        verified: author['verified'] == true,
        followersCount: intOf(author['followers_count']) ?? 0,
        followingCount: intOf(author['following_count']) ?? 0,
        statusesCount: intOf(author['statuses_count']) ?? 0,
      ),
      text: textOf(json['text']) ?? '',
      createdAt: parseWeiboTime(textOf(json['created_at'])),
      source: textOf(json['source']),
      media: media,
      repostOf: repostJson == null
          ? null
          : Status(
              id: textOf(repostJson['id']) ?? '',
              author: User(
                id: textOf(asMap(repostJson['author'])?['id']) ?? '',
                screenName: textOf(asMap(repostJson['author'])?['screen_name']) ?? '',
                avatarUrl: textOf(asMap(repostJson['author'])?['avatar_url']),
              ),
              text: textOf(repostJson['text']) ?? '',
              createdAt: parseWeiboTime(textOf(repostJson['created_at'])),
            ),
      repostsCount: intOf(json['reposts_count']) ?? 0,
      commentsCount: intOf(json['comments_count']) ?? 0,
      likesCount: intOf(json['likes_count']) ?? 0,
      liked: json['liked'] == true,
      topics: asList(json['topics']).map((e) => Topic(e.toString())).toList(),
      place: placeJson == null ? null : Place(textOf(placeJson['name']) ?? ''),
      article: articleJson == null
          ? null
          : Article(
              url: textOf(articleJson['url']) ?? '',
              title: textOf(articleJson['title']) ?? '',
              summary: textOf(articleJson['summary']),
            ),
      isLongText: json['is_long_text'] == true,
      region: textOf(json['region']),
    ));
  }
  return result;
}

// ---------------------------------------------------------------------------------------------
// Topic suggestions & 微博智搜 (ai.s.weibo.com)

/// Topic name suggestions from `weibo.com/ajax/mblog/topic?q=...`.
List<String> parseTopicSuggestions(dynamic data) {
  final seen = <String>{};
  final result = <String>[];
  for (final raw in asList(data)) {
    final name = (asMap(raw)?['topic'] ?? asMap(raw)?['name'] ?? (raw is String ? raw : null))?.toString().trim();
    if (name == null || name.isEmpty) continue;
    final clean = name.replaceAll('#', '').trim();
    if (clean.isEmpty || !seen.add(clean)) continue;
    result.add(clean);
  }
  return result;
}

final _wbCustomBlockPattern = RegExp(r'```wbCustomBlock\s*(\{[\s\S]*?\})\s*```');

/// Parses an answer from `ai.s.weibo.com/api/wis/show.json` into structured blocks.
AiSearchResult parseAiSearchResult(dynamic data, String query) {
  final map = asMap(data);
  if (map == null) return AiSearchResult(query: query, status: 0);
  final status = intOf(map['status']) ?? 0;
  final model = textOf(map['model']);
  final linkList = [
    for (final raw in asList(map['link_list']))
      if (textOf(raw) != null && textOf(raw)!.isNotEmpty) textOf(raw)!,
  ];

  var body = textOf(map['msg']) ?? '';
  String? thinking;
  final thinkStart = body.indexOf('<think>');
  if (thinkStart >= 0) {
    final thinkEnd = body.indexOf('</think>', thinkStart + 7);
    if (thinkEnd >= 0) {
      final t = body.substring(thinkStart + 7, thinkEnd).trim();
      if (t.isNotEmpty) thinking = t;
      body = (body.substring(0, thinkStart) + body.substring(thinkEnd + 8)).trim();
    } else {
      final t = body.substring(thinkStart + 7).trim();
      if (t.isNotEmpty) thinking = t;
      body = body.substring(0, thinkStart).trim();
    }
  }

  final blocks = <AiSearchBlock>[];
  void appendTextChunk(String chunk) {
    for (final rawLine in chunk.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final heading = RegExp(r'^(#{1,4})\s+(.+)$').firstMatch(line);
      if (heading != null) {
        blocks.add(AiSearchBlock(
          kind: AiSearchBlockKind.heading,
          level: heading.group(1)!.length,
          text: heading.group(2)!.trim(),
        ));
        continue;
      }
      final bullet = RegExp(r'^[-*•]\s+(.+)$').firstMatch(line);
      if (bullet != null) {
        blocks.add(AiSearchBlock(kind: AiSearchBlockKind.bullet, text: bullet.group(1)!.trim()));
        continue;
      }
      blocks.add(AiSearchBlock(kind: AiSearchBlockKind.paragraph, text: line));
    }
  }

  var cursor = 0;
  for (final match in _wbCustomBlockPattern.allMatches(body)) {
    if (match.start > cursor) {
      appendTextChunk(body.substring(cursor, match.start));
    }
    cursor = match.end;
    Map<String, dynamic>? payload;
    try {
      payload = asMap(jsonDecode(match.group(1)!));
    } on FormatException {
      payload = null;
    }
    if (payload == null) continue;
    final kind = textOf(payload['type']);
    if (kind == 'quoted') {
      final quotes = <AiSearchQuote>[];
      for (final item in asList(asMap(payload['data'])?['quote_list'])) {
        final q = asMap(item);
        if (q == null) continue;
        final name = textOf(q['name']) ?? textOf(q['title']) ?? '';
        final scheme = textOf(q['scheme']) ?? textOf(q['url']) ?? '';
        if (name.isEmpty && scheme.isEmpty) continue;
        quotes.add(AiSearchQuote(
          name: name.isNotEmpty ? name : '来源',
          scheme: scheme,
          label: textOf(q['label']),
        ));
      }
      if (quotes.isNotEmpty) {
        if (blocks.isNotEmpty && blocks.last.kind != AiSearchBlockKind.media) {
          final prev = blocks.removeLast();
          blocks.add(AiSearchBlock(
            kind: prev.kind,
            text: prev.text,
            level: prev.level,
            quotes: [...prev.quotes, ...quotes],
          ));
        } else {
          blocks.add(AiSearchBlock(kind: AiSearchBlockKind.paragraph, quotes: quotes));
        }
      }
    } else if (kind == 'mediablock') {
      final media = <AiSearchMedia>[];
      for (final item in asList(payload['data'])) {
        final m = asMap(item);
        if (m == null) continue;
        final img = textOf(m['img']) ?? textOf(m['pic']);
        if (img == null || !img.startsWith('http')) continue;
        media.add(AiSearchMedia(
          imageUrl: img,
          scheme: textOf(m['scheme']),
          statusId: idOf(m['cur_mid']) ?? idOf(m['mid']),
        ));
      }
      if (media.isNotEmpty) {
        blocks.add(AiSearchBlock(kind: AiSearchBlockKind.media, media: media));
      }
    }
  }
  if (cursor < body.length) {
    appendTextChunk(body.substring(cursor));
  }

  return AiSearchResult(
    query: query,
    status: status,
    model: model,
    thinking: thinking,
    blocks: blocks,
    linkList: linkList,
  );
}

// ---------------------------------------------------------------------------------------------
// Live (weibo.com/l/*)

/// Extracts a live room summary from a post's `page_info` (`type: live` on m.weibo.cn,
/// `type: '26'` / `object_type: 'live'` on weibo.com).
LiveRoomSummary? _liveFrom(
  Map<String, dynamic>? pageInfo, {
  User? fallbackAuthor,
  String? fallbackMid,
}) {
  if (pageInfo == null) return null;
  final type = textOf(pageInfo['type']) ?? '';
  final objectType = textOf(pageInfo['object_type']) ?? '';
  final isLive = type == 'live' || type == '26' || objectType == 'live';
  if (!isLive) return null;

  final media = asMap(pageInfo['media_info']);
  final candidates = [
    idOf(media?['live_id']),
    idOf(pageInfo['object_id']),
    extractLiveId(textOf(pageInfo['page_url']) ?? ''),
    extractLiveId(textOf(media?['open_scheme']) ?? ''),
    extractLiveId(textOf(media?['stream_url']) ?? ''),
    idOf(pageInfo['page_id']),
  ];
  String? liveId;
  for (final candidate in candidates) {
    if (candidate != null && candidate.isNotEmpty) {
      liveId = extractLiveId(candidate) ?? candidate;
      break;
    }
  }
  if (liveId == null || liveId.isEmpty) return null;

  final pagePic = pageInfo['page_pic'];
  final cover = pagePic is Map ? textOf(pagePic['url']) : textOf(pagePic);
  final width = (pagePic is Map ? intOf(pagePic['width']) : null) ?? 0;
  final height = (pagePic is Map ? intOf(pagePic['height']) : null) ?? 0;
  final title = textOf(pageInfo['content2']) ??
      textOf(pageInfo['page_desc']) ??
      textOf(pageInfo['page_title']) ??
      textOf(pageInfo['content1']) ??
      '微博直播';
  final hasReplay = (textOf(media?['replay_hd']) ?? textOf(media?['replay_ld']) ?? '').isNotEmpty;
  final rawStatus = intOf(media?['live_status']) ?? intOf(media?['real_status']);
  final viewers = intOf(media?['real_chatroom_users']) ?? intOf(media?['live_replay_counts']);
  final startSec = intOf(media?['live_start_time']);
  final startTime = startSec != null && startSec > 0
      ? DateTime.fromMillisecondsSinceEpoch(startSec > 100000000000 ? startSec : startSec * 1000)
      : null;

  final host = fallbackAuthor != null && fallbackAuthor.screenName.isNotEmpty
      ? fallbackAuthor
      : User(
          id: idOf(pageInfo['oid']) ?? '',
          screenName: textOf(pageInfo['page_title'])?.replaceFirst(RegExp(r'的微博直播$'), '') ?? '',
        );

  return LiveRoomSummary(
    liveId: liveId,
    title: title,
    coverUrl: cover != null && cover.isNotEmpty ? _secureUrl(cover) : null,
    host: host,
    status: LiveStatus.fromCode(rawStatus, hasReplay: hasReplay),
    mid: fallbackMid,
    viewerCount: viewers != null && viewers > 0 ? viewers : null,
    startTime: startTime,
    width: width,
    height: height,
  );
}

DateTime? _liveEpoch(dynamic raw) {
  final value = intOf(raw);
  if (value == null || value <= 0) return null;
  return DateTime.fromMillisecondsSinceEpoch(value > 100000000000 ? value : value * 1000);
}

final _liveQualitySuffix = RegExp(r'^(https://[^?#]+?)(?:_wb\d+avc)?\.m3u8(\?.*)?$', caseSensitive: false);

/// Derives selectable HLS stream variants (`原画` / `1080P` / `720P` / `480P`) from a Weibo Live
/// `plwb*.live.weibo.com` m3u8 URL. Non-matching URLs return a single `默认` entry.
List<LiveQuality> buildLiveQualities(String? hlsUrl) {
  final clean = hlsUrl == null || hlsUrl.isEmpty ? '' : _secureUrl(hlsUrl);
  if (clean.isEmpty) return const [];
  final match = _liveQualitySuffix.firstMatch(clean);
  if (match == null || !clean.contains('.live.weibo.com/')) {
    return [LiveQuality(label: '默认', url: clean)];
  }
  final base = match.group(1)!;
  final query = match.group(2) ?? '';
  final list = <LiveQuality>[
    LiveQuality(label: '原画', url: '$base.m3u8$query'),
    LiveQuality(label: '1080P', url: '${base}_wb1080avc.m3u8$query'),
    LiveQuality(label: '720P', url: '${base}_wb720avc.m3u8$query'),
    LiveQuality(label: '480P', url: '${base}_wb480avc.m3u8$query'),
  ];
  if (!list.any((q) => q.url == clean)) {
    return [LiveQuality(label: '默认', url: clean), ...list];
  }
  return list;
}

String? _normalizeLiveHlsUrl(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final clean = _secureUrl(raw.trim());
  // `show_pc_live.json` mistakenly returns a `.flv` address in `live_origin_hls_url`.
  if (clean.toLowerCase().contains('.flv')) {
    return clean.replaceFirstMapped(
      RegExp(r'\.flv(\?|$)', caseSensitive: false),
      (match) => '.m3u8${match.group(1) ?? ''}',
    );
  }
  return clean;
}

User _parseLiveUser(Map<String, dynamic>? raw) {
  if (raw == null) return const User(id: '', screenName: '');
  final uid = idOf(raw['uid']) ?? idOf(raw['idstr']) ?? idOf(raw['id']) ?? '';
  final name = textOf(raw['screen_name']) ?? textOf(raw['screenName']) ?? textOf(raw['name']) ?? '';
  final avatar = textOf(raw['avatar_hd']) ??
      textOf(raw['avatar']) ??
      textOf(raw['avatar_large']) ??
      textOf(raw['profile_image_url']) ??
      textOf(raw['profileImageUrl']);
  final verified = boolOf(raw['verified']) || intOf(raw['verified']) == 1;
  final verifiedType = intOf(raw['verified_type']) ?? intOf(raw['verifiedType']);
  final verifiedTypeExt = intOf(raw['verified_type_ext']) ?? intOf(raw['verifiedTypeExt']);
  final followers = intOf(raw['followers_count']) ?? intOf(raw['friends_count']) ?? 0;
  final gender = textOf(raw['gender']);
  return User(
    id: uid,
    screenName: name,
    avatarUrl: avatar == null || avatar.isEmpty ? null : _secureUrl(avatar),
    verified: verified,
    verifiedBadge: _verifiedBadgeFromFields(verified: verified, type: verifiedType, ext: verifiedTypeExt),
    gender: gender == 'm' || gender == 'f' ? gender : null,
    followersCount: followers,
  );
}

VerifiedBadge? _verifiedBadgeFromFields({required bool verified, int? type, int? ext}) {
  if (!verified && (type == null || type < 0)) return null;
  if (type == 0) return ext == 1 || ext == 2 ? VerifiedBadge.gold : VerifiedBadge.yellow;
  if (type == 1 || type == 2 || type == 3 || type == 4 || type == 5 || type == 6 || type == 7) {
    return VerifiedBadge.blue;
  }
  return verified ? VerifiedBadge.yellow : null;
}

/// Parses `weibo.com/l/!/2/wblive/pc_recommend/list.json` `data` field.
List<LiveRoomSummary> parseLiveRecommendList(dynamic data) {
  final map = asMap(data);
  final rawList = asList(map?['data'] ?? (data is List ? data : null));
  final rooms = <LiveRoomSummary>[];
  final seen = <String>{};
  for (final element in rawList) {
    final item = asMap(element);
    if (item == null) continue;
    final liveId = idOf(item['liveid']) ?? idOf(item['live_id']);
    if (liveId == null || liveId.isEmpty || !seen.add(liveId)) continue;
    final uid = idOf(item['uid']) ?? '';
    final nickname = textOf(item['nickname']) ?? textOf(item['screen_name']) ?? '';
    final cover = textOf(item['cover']);
    final title = textOf(item['title']) ?? (nickname.isNotEmpty ? '$nickname的微博直播' : '微博直播');
    rooms.add(LiveRoomSummary(
      liveId: liveId,
      title: title,
      coverUrl: cover != null && cover.isNotEmpty ? _secureUrl(cover) : null,
      host: User(id: uid, screenName: nickname),
      status: LiveStatus.live,
    ));
  }
  return rooms;
}

/// Parses `weibo.com/l/pc/anchor/live` `data` field.
LiveRoom? parseLiveAnchorDetail(dynamic data, {String? fallbackLiveId}) {
  final map = asMap(data);
  final item = asMap(map?['item']);
  if (item == null) return null;
  final liveId = idOf(item['live_id']) ?? fallbackLiveId ?? '';
  if (liveId.isEmpty) return null;

  final userRaw = asMap(map?['user_info']);
  final host = _parseLiveUser(userRaw);
  final streamInfo = asMap(item['stream_info']);
  final pull = asMap(streamInfo?['pull']);
  final replayMap = asMap(streamInfo?['replay_url']);
  final hls = _normalizeLiveHlsUrl(textOf(pull?['live_origin_hls_url']));
  final flvRaw = textOf(pull?['live_origin_flv_url']);
  final flv = flvRaw != null && flvRaw.isNotEmpty ? _secureUrl(flvRaw) : null;
  final replayRaw = textOf(replayMap?['origin']) ?? textOf(replayMap?['hd']) ?? textOf(replayMap?['ld']);
  final replay = replayRaw != null && replayRaw.isNotEmpty ? _secureUrl(replayRaw) : null;
  final width = intOf(item['width']) ?? 0;
  final height = intOf(item['height']) ?? 0;
  final landscape = boolOf(item['landscape']) || intOf(item['landscape']) == 1 || width > height;
  final watchLimitInfo = asMap(item['watch_limit_info']);
  final watchLimit = intOf(watchLimitInfo?['type']) ?? intOf(item['watch_limit']) ?? 0;
  final cover = textOf(item['cover']);
  final status = LiveStatus.fromCode(
    intOf(item['status']),
    hasReplay: replay != null && replay.isNotEmpty,
  );
  final rawTitle = textOf(item['desc']) ?? textOf(item['title']);
  final title = (rawTitle != null && rawTitle.isNotEmpty)
      ? rawTitle
      : (host.screenName.isNotEmpty ? '${host.screenName}的微博直播' : '微博直播');

  return LiveRoom(
    liveId: liveId,
    title: title,
    coverUrl: cover != null && cover.isNotEmpty ? _secureUrl(cover) : null,
    status: status,
    mid: idOf(item['mid']),
    width: width,
    height: height,
    landscape: landscape,
    host: host,
    verifiedReason: textOf(userRaw?['verified_reason'])?.trim().isNotEmpty == true
        ? textOf(userRaw?['verified_reason'])!.trim()
        : null,
    startTime: _liveEpoch(item['auto_stime'] ?? item['auto_weibo_time']),
    hlsUrl: hls,
    flvUrl: flv,
    replayUrl: replay,
    qualities: buildLiveQualities(hls),
    repostsCount: countOf(item['reposts_count']),
    commentsCount: countOf(item['comments_count']),
    attitudesCount: countOf(item['attitudes_count']),
    following: boolOf(item['following']) || intOf(item['following']) == 1,
    liked: boolOf(item['liked']) || intOf(item['liked']) == 1,
    watchLimit: watchLimit,
    paid: watchLimit == 0,
  );
}

/// Parses `weibo.com/l/!/2/wblive/room/show_pc_live.json` `data` field.
LiveRoom? parseLiveShowPc(dynamic data, {String? fallbackLiveId}) {
  final map = asMap(data);
  if (map == null) return null;
  final liveId = idOf(map['liveId']) ?? idOf(map['live_id']) ?? fallbackLiveId ?? '';
  if (liveId.isEmpty) return null;

  final userRaw = asMap(map['user']);
  var host = _parseLiveUser(userRaw);
  final friendsCount = intOf(map['friends_count']);
  if (host.followersCount == 0 && friendsCount != null && friendsCount > 0) {
    host = host.copyWith(followersCount: friendsCount);
  }
  final hls = _normalizeLiveHlsUrl(textOf(map['live_origin_hls_url']));
  final flvRaw = textOf(map['live_origin_flv_url']);
  final flv = flvRaw != null && flvRaw.isNotEmpty ? _secureUrl(flvRaw) : null;
  final replayRaw = textOf(map['replay_origin_url']);
  final replay = replayRaw != null && replayRaw.isNotEmpty ? _secureUrl(replayRaw) : null;
  final width = intOf(map['width']) ?? 0;
  final height = intOf(map['height']) ?? 0;
  final playSwitch = intOf(map['play_switch']) ?? 1;
  final watchLimit = intOf(map['watch_limit']) ?? 0;
  final payStatus = intOf(map['pay_live_status']);
  final paid = watchLimit == 0 || payStatus == 1;
  final cover = textOf(map['cover']);
  final status = LiveStatus.fromCode(
    intOf(map['status']),
    hasReplay: replay != null && replay.isNotEmpty,
    playSwitch: playSwitch,
  );
  final rawTitle = textOf(map['title']);
  final title = (rawTitle != null && rawTitle.isNotEmpty)
      ? rawTitle
      : (host.screenName.isNotEmpty ? '${host.screenName}的微博直播' : '微博直播');

  return LiveRoom(
    liveId: liveId,
    title: title,
    coverUrl: cover != null && cover.isNotEmpty ? _secureUrl(cover) : null,
    status: status,
    mid: idOf(map['mid']),
    width: width,
    height: height,
    landscape: width >= height && width > 0,
    host: host,
    startTime: _liveEpoch(map['startTime']),
    endTime: _liveEpoch(map['endTime']),
    hlsUrl: hls,
    flvUrl: flv,
    replayUrl: replay,
    qualities: buildLiveQualities(hls),
    repostsCount: countOf(map['reposts_count']),
    commentsCount: countOf(map['comments_count']),
    attitudesCount: countOf(map['attitudes_count']),
    following: boolOf(map['following']) || intOf(map['following']) == 1,
    liked: boolOf(map['liked']) || intOf(map['liked']) == 1,
    watchLimit: watchLimit,
    paid: paid,
    playSwitch: playSwitch,
  );
}

/// Combines `anchor/live` ([primary]) and `show_pc_live.json` ([secondary]) so we get accurate
/// HLS/replay URLs, verified reason, AND `play_switch` / `pay_live_status` / `endTime`.
LiveRoom? mergeLiveRoom(LiveRoom? primary, LiveRoom? secondary) {
  if (primary == null) return secondary;
  if (secondary == null) return primary;
  final hls = (primary.hlsUrl != null && primary.hlsUrl!.isNotEmpty) ? primary.hlsUrl : secondary.hlsUrl;
  final replay = (primary.replayUrl != null && primary.replayUrl!.isNotEmpty)
      ? primary.replayUrl
      : secondary.replayUrl;
  final playSwitch = secondary.playSwitch;
  final status = playSwitch == 0
      ? LiveStatus.ended
      : (primary.status != LiveStatus.unknown ? primary.status : secondary.status);
  return LiveRoom(
    liveId: primary.liveId,
    title: primary.title.isNotEmpty ? primary.title : secondary.title,
    coverUrl: primary.coverUrl ?? secondary.coverUrl,
    status: status,
    mid: primary.mid ?? secondary.mid,
    width: primary.width > 0 ? primary.width : secondary.width,
    height: primary.height > 0 ? primary.height : secondary.height,
    landscape: primary.width > 0 ? primary.landscape : secondary.landscape,
    host: primary.host.followersCount > 0 ? primary.host : secondary.host,
    verifiedReason: primary.verifiedReason ?? secondary.verifiedReason,
    startTime: primary.startTime ?? secondary.startTime,
    endTime: secondary.endTime ?? primary.endTime,
    hlsUrl: hls,
    flvUrl: primary.flvUrl ?? secondary.flvUrl,
    replayUrl: replay,
    qualities: buildLiveQualities(hls),
    viewerCount: primary.viewerCount ?? secondary.viewerCount,
    repostsCount: primary.repostsCount > secondary.repostsCount ? primary.repostsCount : secondary.repostsCount,
    commentsCount: primary.commentsCount > secondary.commentsCount ? primary.commentsCount : secondary.commentsCount,
    attitudesCount:
        primary.attitudesCount > secondary.attitudesCount ? primary.attitudesCount : secondary.attitudesCount,
    following: primary.following || secondary.following,
    liked: primary.liked || secondary.liked,
    watchLimit: secondary.watchLimit > 0 ? secondary.watchLimit : primary.watchLimit,
    paid: secondary.paid,
    playSwitch: playSwitch,
  );
}

/// Parses `weibo.com/l/lua/pc/room/status` `data` field.
LiveRoomStatus? parseLiveRoomStatus(dynamic data) {
  final map = asMap(data);
  if (map == null) return null;
  final status = LiveStatus.fromCode(intOf(map['status']), hasReplay: intOf(map['status']) == 3);
  final count = intOf(map['count']);
  return (status: status, viewerCount: count != null && count >= 0 ? count : null);
}
