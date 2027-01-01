part of 'api.dart';

/// One post, a person's page and its tabs, and the audio behind a voice post.
///
/// Part of [WeiboApi] as an extension in a part file: the methods stay on the one singleton every
/// caller already holds, while this file says which domain they belong to. The transport (`_get`,
/// `_post`, `_dio`, `session`) stays in `api.dart`, because an extension cannot call another
/// extension's private members.
/// Detached parser for `m.weibo.cn/statuses/show` so `toStatus()` and the weibo.com supplement
/// check run on the decoding isolate rather than returning the raw JSON tree to the UI isolate.
({Status? status, bool needsSupplement}) parseMWeiboStatus(dynamic data) {
  final parsed = toStatus(data);
  if (parsed == null) return (status: null, needsSupplement: false);
  final map = asMap(data);
  return (status: parsed, needsSupplement: map != null && _needsWeiboComSupplement(map, parsed));
}

/// Detached parser for `weibo.com/ajax/statuses/show`.
({Status? status}) parseWeiboComStatus(dynamic data) => (status: toStatus(asMap(data)));

bool _needsWeiboComSupplement(Map<String, dynamic> raw, Status status) {
  bool hasMixedOrExtra(Map<String, dynamic>? json) {
    if (json == null) return false;
    return (intOf(json['pic_num']) ?? 0) > 9 ||
        asList(json['pic_ids']).length > 9 ||
        asList(json['mix_media_ids']).isNotEmpty ||
        boolOf(json['is_show_mixed']) ||
        (intOf(json['mixed_count']) ?? 0) > 0;
  }

  bool hasInlinePicture(Status? s) =>
      s != null && inlineSinaimgUrls(s.text).any((url) => (s.links[url]?.images.length ?? 0) <= 1);

  bool needsVote(Status? s) => s != null && s.hasVote && s.vote == null;

  bool hasVideo(Status? s) => s != null && s.media.any((m) => m.kind == MediaKind.video);

  return hasMixedOrExtra(raw) ||
      hasMixedOrExtra(asMap(raw['retweeted_status'])) ||
      hasInlinePicture(status) ||
      hasInlinePicture(status.repostOf) ||
      needsVote(status) ||
      needsVote(status.repostOf) ||
      hasVideo(status) ||
      hasVideo(status.repostOf);
}

extension WeiboApiStatuses on WeiboApi {

  Future<Status?> status(String id) async {
    final result = (await _get(
      'statuses/show',
      query: {'id': id},
      parse: parseMWeiboStatus,
    )) as ({Status? status, bool needsSupplement});
    final parsed = result.status;
    if (parsed == null) return null;
    if (result.needsSupplement) {
      final extra = await _weiboComStatus(id).catchError((Object _) => null);
      if (extra != null) return mergeStatusDetails(parsed, extra);
    }
    return parsed;
  }

  /// Public access to weibo.com's fuller status payload (e.g. `playback_list` HDR streams).
  Future<Status?> weiboComStatus(String id) => _weiboComStatus(id);

  /// Fetches weibo.com's fuller copy of a post: m.weibo.cn drops mixed-media videos, caps `pics`
  /// at 9 on mixed posts, omits `page_info.card_info.vote_object`, and collapses multi-picture
  /// 「查看图片」 links in repost chains to one URL. Uses the signed-in cookie when present so
  /// personal poll state (`parted`/`selected`) and non-public posts work too.
  Future<Status?> _weiboComStatus(String id) async {
    final parsed = await _getWeiboComOrVisitor(
      (cookie, xsrf) async => (await _getPublic(
        'https://weibo.com/ajax/statuses/show',
        query: {'id': id, 'isGetLongText': 'true'},
        cookie: cookie,
        xsrf: xsrf,
        whole: true,
        parse: parseWeiboComStatus,
      )) as ({Status? status}),
    );
    return parsed.status;
  }

  /// Hydrates a poll card for an m.weibo.cn status stub that only carried `is_vote: 1`.
  Future<Vote?> statusVote(String statusId) async => (await _weiboComStatus(statusId))?.vote;

  /// Resolves every picture bundled behind a 「查看图片」 link (e.g. a repost chain carrying 2+
  /// pictures) when m.weibo.cn only included the first picture's URL in the feed text.
  Future<List<Media>> resolveInlineImages(String statusId, String imageUrl) async {
    final pid = picIdOfUrl(imageUrl);
    if (pid == null) return const [];
    final extra = await _weiboComStatus(statusId).catchError((Object _) => null);
    if (extra == null) return const [];
    for (final post in [extra, if (extra.repostOf != null) extra.repostOf!]) {
      for (final link in post.links.values) {
        if (link.images.length <= 1) continue;
        if (link.images.any((m) => picIdOfUrl(m.url) == pid || picIdOfUrl(m.previewUrl) == pid)) {
          return link.images;
        }
      }
    }
    return const [];
  }

  Future<({String text, Map<String, WeiboLink> links})?> longText(String id) async {
    final data = await _get('statuses/extend', query: {'id': id});
    final raw = textOf(asMap(data)?['longTextContent']);
    if (raw == null) return null;
    final rich = weiboHtmlToRichText(raw);
    final text = rich.text.trim();
    return text.isEmpty ? null : (text: text, links: rich.links);
  }

  static final _selfTimelineCache = CachedPage<Status>(
    key: 'self_posts',
    parse: parseUserTimeline,
  );

  Future<PageResult<Status>> userTimeline(String uid, String? cursor) async {
    final isSelfFirst = cursor == null && uid == session.uid;
    final query = {
      'type': 'uid',
      'value': uid,
      'containerid': '107603$uid',
      'since_id': cursor,
    };
    if (isSelfFirst) {
      final accepted = (await _get(
        'api/container/getIndex',
        query: query,
        parse: _selfTimelineCache.detacher(isFirstPage: true),
      )) as Accepted<Status>;
      return _selfTimelineCache.attach(accepted);
    }
    return parseUserTimeline(await _get('api/container/getIndex', query: query));
  }

  PageResult<Status>? cachedSelfTimeline() => _selfTimelineCache.read();

  /// 搜他的微博. m.weibo.cn's own search box searches the whole site; weibo.com's profile search
  /// narrows to the account, but answers only the signed-in weibo.com cookie, never a visitor.
  Future<PageResult<Status>> searchUserStatuses(String uid, String query, String? cursor) => _numberedPage(
        cursor,
        (page) async => parseStatusList(await _getWeiboCom(
          'profile/searchblog',
          {'uid': uid, 'page': page, 'feature': '0', 'q': query},
          referer: 'https://weibo.com/u/$uid',
        )),
      );

  /// 按时间筛选 TA 的微博 (weibo.com 的「高级搜索」). 只有 weibo.com 登录态能用；一次最多 50 条，
  /// 列表按时间倒序，`page` 又在服务端时灵时不灵，所以总取第 1 页、用 `endtime` 往前退。
  Future<PageResult<Status>> searchUserStatusesByTime(
    String uid, {
    required int start,
    required int end,
    String? cursor,
  }) async {
    final until = int.tryParse(cursor ?? '') ?? end;
    return parseUserTimeStatuses(
      await _getWeiboCom(
        'statuses/searchProfile',
        {'uid': uid, 'page': '1', 'starttime': '$start', 'endtime': '$until'},
        referer: 'https://weibo.com/u/$uid',
      ),
      start: start,
    );
  }

  static final _profileCache = CachedValue<UserProfile>(
    key: 'profile',
    wrap: (data) => {'userInfo': asMap(data)?['userInfo']},
    parse: parseUserProfile,
  );

  Future<UserProfile?> userProfile(String uid) async {
    final data = await _get('api/container/getIndex', query: {'type': 'uid', 'value': uid});
    final profile = parseUserProfile(data);
    if (profile != null && uid == session.uid) {
      _profileCache.write(data);
    }
    return profile;
  }

  UserProfile? cachedSelfProfile() => _profileCache.read();

  Future<User?> user(String uid) async => (await userProfile(uid))?.user;

  static final _profileExtrasCache = CachedValue<ProfileExtras>(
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

  /// The sections weibo.com shows on someone's page; the usual four when it does not answer.
  Future<ProfileExtras> profileExtras(String uid) async {
    Future<dynamic> visit(String path) => _asVisitor((cookie) => _getPublic(
          'https://weibo.com/ajax/profile/$path',
          query: {'uid': uid},
          referer: 'https://weibo.com/u/$uid',
          cookie: cookie,
        ));
    final detailFuture = visit('detail').then<dynamic>((data) => data, onError: (_) => null);
    dynamic infoData;
    try {
      infoData = await visit('info');
    } catch (_) {
      infoData = null;
    }
    final detailData = await detailFuture;
    final extras = parseProfileExtras(infoData, detailData);
    if (uid == session.uid && (infoData != null || detailData != null)) {
      _profileExtrasCache.write({'info': infoData, 'detail': detailData});
    }
    return extras;
  }

  ProfileExtras? cachedSelfProfileExtras() => _profileExtrasCache.read();

  /// 精选: what weibo.com calls the account's 热门内容.
  Future<PageResult<Status>> profileFeatured(String uid, String? cursor) =>
      _profileContainer(uid, '231002${uid}_-_HOTMBLOG', cursor);

  /// The 微博 tab narrowed to originals, pictures, videos or articles; [ProfilePostFilter.all] is
  /// [userTimeline].
  Future<PageResult<Status>> profilePosts(String uid, String suffix, String? cursor) =>
      _profileContainer(uid, '230413${uid}_-_WEIBO_SECOND_PROFILE_WEIBO${suffix.isEmpty ? '' : '_$suffix'}', cursor);

  Future<PageResult<Status>> profileVideos(String uid, String? cursor) async => parseCursorStatuses(await _asVisitor(
        (cookie) => _getPublic(
          'https://weibo.com/ajax/profile/getWaterFallContent',
          query: {'uid': uid, 'cursor': cursor ?? '0'},
          referer: 'https://weibo.com/u/$uid',
          cookie: cookie,
        ),
      ));

  Future<PageResult<Status>> profileAudio(String uid, String? cursor) async => parseCursorStatuses(await _asVisitor(
        (cookie) => _getPublic(
          'https://weibo.com/ajax/profile/getAudioList',
          query: {'profile_uid': uid, 'cursor': cursor ?? ''},
          referer: 'https://weibo.com/u/$uid',
          cookie: cookie,
        ),
      ));

  Future<PageResult<ProfilePhoto>> profilePhotos(String uid, String? cursor) async => parseImageWall(await _asVisitor(
        (cookie) => _getPublic(
          'https://weibo.com/ajax/profile/getImageWall',
          query: {'uid': uid, 'sinceid': cursor ?? '0', 'has_album': cursor == null ? 'true' : 'false'},
          referer: 'https://weibo.com/u/$uid',
          cookie: cookie,
        ),
      ));

  /// Where a post's card goes when the feed left the address out: weibo.com's copy of the post
  /// still has it. Null when it does not either.
  Future<String?> cardUrl(String statusId) async {
    final json = await _asVisitor((cookie) async => asMap(await _getPublic(
          'https://weibo.com/ajax/statuses/show',
          query: {'id': statusId},
          cookie: cookie,
          whole: true,
        )));
    final pageUrl = textOf(asMap(json?['page_info'])?['page_url']);
    if (pageUrl != null && pageUrl.isNotEmpty) return pageUrl;
    for (final entry in asList(json?['url_struct'])) {
      final url = textOf(asMap(entry)?['h5_target_url']);
      if (url != null && url.isNotEmpty) return url;
    }
    return null;
  }

  /// A post's sound with a signed address and its transcript: m.weibo.cn leaves voice posts'
  /// audio out or unsigned, and weibo.com omits `blog_audio` for visitors on many posts, so this
  /// tries the signed-in weibo.com cookie first before falling back to a visitor identity.
  Future<AudioClip?> audioClip(String statusId) => _getWeiboComOrVisitor(
        (cookie, xsrf) async => audioClipOf(await _getPublic(
          'https://weibo.com/ajax/statuses/show',
          query: {'id': statusId},
          referer: 'https://weibo.com/',
          cookie: cookie,
          xsrf: xsrf,
          whole: true,
        )),
        accept: (clip) => clip != null && clip.url.isNotEmpty,
      );

  /// Refreshes an expired or 403-rejected Weibo media URL via weibo.com's official two-step flow:
  /// `POST /ajax/multimedia/createCert` → `GET /ajax/multimedia/getSsigUrl?url=...`.
  ///
  /// Returns `null` when the account is not signed in to weibo.com or the server declines.
  Future<String?> refreshMediaUrl(String url, {String? type}) async {
    final target = secureUrl(url);
    if (target.isEmpty) return null;
    final (cookie, _) = await WeiboComSession.instance.cookie();
    if (!WeiboComSession.hasAuth(cookie)) return null;
    final cert = await _postWeiboCom(
      'multimedia/createCert',
      const {},
      referer: 'https://weibo.com/',
    );
    if (!parseMultimediaCertOk(cert)) return null;
    final data = await _getWeiboCom(
      'multimedia/getSsigUrl',
      {
        'url': target,
        if (type != null && type.isNotEmpty) 'type': type,
      },
      referer: 'https://weibo.com/',
    );
    return parseRefreshedMediaUrl(data);
  }
}
