part of 'api.dart';

/// Search, and a topic's own page.
///
/// Part of [WeiboApi] as an extension in a part file: the methods stay on the one singleton every
/// caller already holds, while this file says which domain they belong to. The transport (`_get`,
/// `_post`, `_dio`, `session`) stays in `api.dart`, because an extension cannot call another
/// extension's private members.
extension WeiboApiSearchTopic on WeiboApi {

  Future<SearchSuggestions> searchSuggestions(String query) async {
    final data = await _getPublic('https://weibo.com/ajax/side/search', query: {'q': query});
    return parseSearchSuggestions(data);
  }

  /// Topic autocomplete for `#` in the composer and comment sheet (`weibo.com/ajax/mblog/topic`).
  Future<List<String>> topicSuggestions(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    return _getWeiboComOrVisitor(
      (cookie, xsrf) async => parseTopicSuggestions(await _getPublic(
        'https://weibo.com/ajax/mblog/topic',
        query: {'q': q},
        referer: 'https://weibo.com/',
        cookie: cookie,
        xsrf: xsrf,
      )),
    );
  }

  /// 微博智搜 (`ai.s.weibo.com/api/wis/show.json`), polled with incrementing [loopNum] while
  /// `result.isGenerating` is true.
  Future<AiSearchResult> aiSearch(
    String query, {
    required String requestId,
    int loopNum = 1,
    String? model,
  }) async {
    final data = await _postPublicForm(
      'https://ai.s.weibo.com/api/wis/show.json',
      {
        'query': query,
        'content_type': 'loop',
        'request_id': requestId,
        'cot': '1',
        'loop_num': '$loopNum',
        if (model != null && model.isNotEmpty) 'model': model,
      },
      referer: 'https://s.weibo.com/',
    );
    return parseAiSearchResult(data, query);
  }

  /// One page of a search channel's posts, and on the first page the channels the search offers.
  Future<(PageResult<Status>, List<SearchChannel>?)> searchStatuses(String query, int type, String? cursor) async {
    final page = int.tryParse(cursor ?? '') ?? 1;
    final data = await _searchPage(query, type, page);
    return (parseContainerStatuses(data, page), page == 1 ? parseSearchChannels(data) : null);
  }

  /// A channel whose cards are not posts: topics, super topics, places …
  Future<PageResult<SearchEntry>> searchEntries(String query, int type, String? cursor) async {
    final page = int.tryParse(cursor ?? '') ?? 1;
    final entries = parseSearchEntries(await _searchPage(query, type, page));
    return PageResult(entries, entries.isEmpty ? null : '${page + 1}');
  }

  Future<PageResult<Status>> topicStatuses(String name, String? keyword, String? cursor) =>
      _containerStatuses(topicQuery(name, keyword), cursor);

  /// The card m.s.weibo.com keeps for a hashtag: counts, host, boards, contributors, media.
  Future<TopicInfo?> topicDetail(String topic) async =>
      parseTopicDetail(await _getPublic('https://m.s.weibo.com/ajax_topic/detail', query: {'q': topic}, referer: _vtopic(topic)));

  Future<List<TopicTrendPoint>> topicTrend(String topic) async => parseTopicTrend(await _getPublic(
        'https://m.s.weibo.com/ajax_topic/trend',
        query: {'q': topic, 'time': '24h', 'type': 'read'},
        referer: _vtopic(topic),
      ));

  /// One page of a topic or hot-search page, and on the first page whatever its head says about
  /// it. [query] is sent as is: `#话题#` for a hashtag, the bare words otherwise.
  Future<(PageResult<Status>, TopicInfo?)> hotTopicPage(String query, HotTopicTab tab, String? cursor) async {
    final page = int.tryParse(cursor ?? '') ?? 1;
    final data = await _get(
      'api/container/getIndex',
      query: {
        'containerid': '100103type=${tab.type}&q=$query',
        'page_type': 'searchall',
        if (page > 1) 'page': page.toString(),
      },
      emptyIsOk: true,
    );
    return (parseContainerStatuses(data, page), page == 1 ? parseTopicInfo(data) : null);
  }

  /// Searches posts inside one super topic.
  ///
  /// On page 1 of `综合` (`type == 1`), tries Weibo's super-topic search channel (`type=563` with
  /// `extparam.topicid=1022:<id>`). If m.weibo.cn returns empty or unfiltered global results,
  /// falls back to searching `#超话名[超话]# <keyword>`.
  Future<PageResult<Status>> searchSuperTopicStatuses({
    required String containerId,
    required String name,
    required String query,
    int type = 1,
    String? cursor,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const PageResult([], null);
    final id = canonicalSuperTopicId(containerId);

    final bool useSg;
    final int page;
    if (cursor != null && cursor.startsWith('sg:')) {
      useSg = true;
      page = int.tryParse(cursor.substring(3)) ?? 2;
    } else if (cursor != null && cursor.startsWith('q:')) {
      useSg = false;
      page = int.tryParse(cursor.substring(2)) ?? 2;
    } else {
      useSg = type == 1 && id.isNotEmpty;
      page = int.tryParse(cursor ?? '') ?? 1;
    }

    if (useSg) {
      try {
        final data = await _get(
          'api/container/getIndex',
          query: {
            'containerid': '100103type=563&q=$trimmed',
            'extparam': superTopicSearchExtParam(id),
            'page_type': 'searchall',
            if (page > 1) 'page': page.toString(),
          },
          emptyIsOk: true,
        );
        final res = parseContainerStatuses(data, page);
        if (page > 1) {
          return PageResult(res.items, res.nextCursor == null ? null : 'sg:${res.nextCursor}');
        }
        if (res.items.isNotEmpty &&
            res.items.any((s) => statusMatchesSuperTopic(s, containerId: id, name: name))) {
          return PageResult(res.items, res.nextCursor == null ? null : 'sg:${res.nextCursor}');
        }
      } on ApiException catch (e) {
        if (page > 1 || e.kind == FailureKind.network) rethrow;
      }
    }

    final data = await _searchPage(superTopicSearchQuery(name, trimmed), type, page);
    final res = parseContainerStatuses(data, page);
    return PageResult(res.items, res.nextCursor == null ? null : 'q:${res.nextCursor}');
  }

  /// One page of a super topic (`weibo.com/ajax_proxy/chaohua/page`), including its header,
  /// dynamic section channels, sub-sort filter pills (`最新评论` / `最新发帖`), and cursor-paged
  /// feed posts. [flowId] can be the bare `100808…` id or a channel/sort flow id such as
  /// `100808…_-_feed`, `100808…_-_sort_time`, `100808…_-_soul`, or a custom section flow id.
  Future<SuperTopicPageData> superTopicPage(String flowId, {String? cursor}) async {
    final id = canonicalSuperTopicId(flowId);
    final query = <String, String>{
      'flowId': flowId,
      ...decodeSuperTopicCursor(cursor),
    };
    final result = await _getChaohua(
      'chaohua/page',
      query,
      referer: 'https://weibo.com/p/$id/super_index',
      parse: _superTopicPageParser(id),
    );
    return result as SuperTopicPageData;
  }

  /// Extended super-topic metadata (`weibo.com/ajax_proxy/chaohua/page/extend`): follow and
  /// check-in status (when signed in to weibo.com), PC banner cover image, and related topics.
  Future<SuperTopicDetail?> superTopicExtend(String containerId, {bool showRecommend = true}) async {
    final id = canonicalSuperTopicId(containerId);
    final data = await _getChaohua(
      'chaohua/page/extend',
      {'page_id': id, 'show_recommend': showRecommend ? '1' : '0'},
      referer: 'https://weibo.com/p/$id/super_index',
    );
    return parseSuperTopicExtend(data, containerId: id);
  }

  /// Frequently visited super topics (`weibo.com/ajax_proxy/chaohua/pcmain/objs`). Falls back to
  /// `stopic/list?sort_id=123333` (`最近使用`) when `pcmain/objs` returns empty.
  Future<PageResult<SuperTopic>> visitedSuperTopics({int count = 20, String? cursor}) async {
    if (cursor != null && cursor.isNotEmpty) {
      return superTopicList(sortId: 123333, cursor: cursor);
    }
    final data = await _getChaohua(
      'chaohua/pcmain/objs',
      {'count': '$count'},
      referer: 'https://weibo.com/',
    );
    final visited = parseVisitedSuperTopics(data);
    if (visited.isNotEmpty) return PageResult(visited, null);
    return superTopicList(sortId: 123333);
  }

  /// Categories for the super-topic discovery directory (`weibo.com/ajax/stopic/cates`).
  Future<List<SuperTopicCategory>> superTopicCates() => _getWeiboComOrVisitor(
        (cookie, xsrf) async => parseSuperTopicCates(await _getPublic(
          'https://weibo.com/ajax/stopic/cates',
          referer: 'https://weibo.com/',
          cookie: cookie,
          xsrf: xsrf,
          whole: true,
        )),
      );

  /// Super topics in one discovery category (`sortId > 0`) or matching a keyword (`sortId == 0`).
  Future<PageResult<SuperTopic>> superTopicList({
    required int sortId,
    String? keyword,
    String? cursor,
  }) async {
    final page = int.tryParse(cursor ?? '') ?? 1;
    final trimmed = keyword?.trim() ?? '';
    return _getWeiboComOrVisitor(
      (cookie, xsrf) async => parseSuperTopicList(
        await _getPublic(
          'https://weibo.com/ajax/stopic/list',
          query: {
            'sort_id': trimmed.isNotEmpty ? '0' : '$sortId',
            if (trimmed.isNotEmpty) 'keyword': trimmed,
            'page': '$page',
          },
          referer: 'https://weibo.com/',
          cookie: cookie,
          xsrf: xsrf,
          whole: true,
        ),
        page,
      ),
    );
  }
}

/// Top-level parser builder so it captures only [fallbackId] and can run on `_read`'s isolate.
_BodyParser _superTopicPageParser(String fallbackId) =>
    (data) => parseSuperTopicPage(data, fallbackId: fallbackId);

/// Strips `#`, `[超话]`, and a trailing `超话` from a super-topic title.
String cleanSuperTopicName(String raw) {
  final trimmed = raw.trim().replaceAll('#', '');
  if (trimmed.endsWith('[超话]')) return trimmed.substring(0, trimmed.length - 4).trim();
  if (trimmed.endsWith('超话') && trimmed.length > 2) return trimmed.substring(0, trimmed.length - 2).trim();
  return trimmed;
}

/// Builds a `m.weibo.cn` search query scoped to one super topic: `#超话名[超话]# 关键词`.
String superTopicSearchQuery(String name, String keyword) {
  final clean = cleanSuperTopicName(name);
  final q = keyword.trim();
  if (clean.isEmpty) return q;
  final tag = '#$clean[超话]#';
  return q.isEmpty ? tag : '$tag $q';
}

/// `extparam` matching Weibo's super-topic search scheme (`search_scheme`, `type=563`).
String superTopicSearchExtParam(String containerId) {
  final id = canonicalSuperTopicId(containerId);
  return jsonEncode({
    'pagetype': 'index',
    'dfp': '564',
    'topicid': '1022:$id',
  });
}

/// Whether [status] (or the post it reposts) carries the target super topic's id or tag.
bool statusMatchesSuperTopic(
  Status status, {
  required String containerId,
  required String name,
}) {
  final id = canonicalSuperTopicId(containerId);
  final clean = cleanSuperTopicName(name);
  final tag = clean.isEmpty ? null : '#$clean[超话]#';

  bool matchesOne(Status s) {
    for (final link in s.links.values) {
      if (id.isNotEmpty && link.url.contains(id)) return true;
      if (link.kind == LinkKind.superTopic && clean.isNotEmpty) {
        if (cleanSuperTopicName(link.label) == clean) return true;
      }
    }
    final card = s.card;
    if (card != null) {
      if (id.isNotEmpty && card.url.contains(id)) return true;
      if (card.kind == LinkKind.superTopic && clean.isNotEmpty && cleanSuperTopicName(card.title) == clean) {
        return true;
      }
    }
    if (clean.isNotEmpty) {
      for (final topic in s.topics) {
        if (cleanSuperTopicName(topic.name) == clean) return true;
      }
      if (tag != null && s.text.contains(tag)) return true;
    }
    return false;
  }

  return matchesOne(status) || (status.repostOf != null && matchesOne(status.repostOf!));
}
