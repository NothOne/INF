part of 'api.dart';

/// A post's comments, the replies under one comment, and its reposts.
///
/// Part of [WeiboApi] as an extension in a part file: the methods stay on the one singleton every
/// caller already holds, while this file says which domain they belong to. The transport (`_get`,
/// `_post`, `_dio`, `session`) stays in `api.dart`, because an extension cannot call another
/// extension's private members.
extension WeiboApiComments on WeiboApi {

  Future<PageResult<Status>> reposts(String statusId, String? cursor) {
    return _numberedPage(cursor, (page) async {
      final data = await _get(
        'api/statuses/repostTimeline',
        query: {'id': statusId, 'page': page},
        emptyIsOk: true,
        referer: '${WeiboApi._web}/detail/$statusId',
      );
      return parseReposts(data);
    });
  }

  /// [byTime] asks the first page to come back newest-first: the hot flow with
  /// `max_id_type=1` and no cursor is the same list in reverse chronological order, and its own
  /// cursor continues paging it. When `m.weibo.cn/comments/hotflow` returns empty, fails, or forces
  /// `max_id_type=0` back for a newest-first request, fall back to `weibo.com`'s
  /// `statuses/buildComments?flow=1` (tagged with a `wc:` cursor so later pages stay on it).
  Future<PageResult<Comment>> comments(String statusId, String? cursor, {bool byTime = false}) async {
    if (byTime && cursor != null && cursor.startsWith('wc:')) {
      return _commentsByTimeWeiboCom(statusId, maxId: cursor.substring(3));
    }
    final parts = cursor?.split(':');
    final maxId = (parts != null && parts.length == 2) ? parts[0] : null;
    final maxIdType = (parts != null && parts.length == 2) ? parts[1] : (byTime ? '1' : '0');
    final cache = commentsCache(statusId, byTime: byTime, maxIdType: maxIdType);
    if (byTime && maxId == null) {
      try {
        final accepted = await _get(
          'comments/hotflow',
          query: {
            'id': statusId,
            'mid': statusId,
            'max_id_type': '1',
            'flow': '1',
          },
          emptyIsOk: true,
          parse: cache.detacher(isFirstPage: true),
        );
        final page = cache.attach(accepted as Accepted<Comment>);
        final forcedHot = page.nextCursor != null && page.nextCursor!.endsWith(':0');
        if (page.items.isNotEmpty && !forcedHot) return page;
        final fallback = await _tryCommentsByTimeWeiboCom(statusId);
        if (fallback != null && fallback.items.isNotEmpty) return fallback;
        return page;
      } on LoginRequiredException {
        rethrow;
      } catch (_) {
        final fallback = await _tryCommentsByTimeWeiboCom(statusId);
        if (fallback != null) return fallback;
        rethrow;
      }
    }
    final accepted = await _get(
      'comments/hotflow',
      query: {
        'id': statusId,
        'mid': statusId,
        'max_id': maxId,
        'max_id_type': maxIdType,
        if (byTime) 'flow': '1',
      },
      emptyIsOk: true,
      parse: cache.detacher(isFirstPage: maxId == null),
    );
    return cache.attach(accepted as Accepted<Comment>);
  }

  Future<PageResult<Comment>?> _tryCommentsByTimeWeiboCom(String statusId) async {
    try {
      return await _commentsByTimeWeiboCom(statusId);
    } catch (_) {
      return null;
    }
  }

  Future<PageResult<Comment>> _commentsByTimeWeiboCom(String statusId, {String? maxId}) async {
    final isFirst = maxId == null || maxId.isEmpty || maxId == '0';
    final root = await _getWeiboComOrVisitor((cookie, xsrf) => _getPublic(
          'https://weibo.com/ajax/statuses/buildComments',
          query: {
            if (isFirst) 'is_reload': '1',
            'id': statusId,
            'is_show_bulletin': '2',
            'is_mix': '0',
            'count': '20',
            'flow': '1',
            if (!isFirst) 'max_id': maxId,
          },
          referer: 'https://weibo.com/detail/$statusId',
          cookie: cookie,
          xsrf: xsrf,
          whole: true,
        ));
    final map = asMap(root);
    final parsed = parseCommentPage(map, statusId, maxIdType: '1');
    final rawMaxId = parsed.nextCursor?.split(':').first;
    final next = (rawMaxId != null && rawMaxId.isNotEmpty && rawMaxId != '0' && parsed.items.isNotEmpty)
        ? 'wc:$rawMaxId'
        : null;
    final result = PageResult(parsed.items, next);
    if (isFirst && map != null && result.items.isNotEmpty) {
      commentsCache(statusId, byTime: true, maxIdType: '1').write(map, isFirstPage: true);
    }
    return result;
  }

  /// The first page last seen of a post's comments, read and parsed off the UI isolate.
  Future<PageResult<Comment>?> cachedComments(String statusId, {bool byTime = false}) =>
      commentsCache(statusId, byTime: byTime).readDetached();

  Future<PageResult<Comment>> replies(String statusId, String commentId, String? cursor) async =>
      (await replyThread(statusId, commentId, cursor)).$1;

  /// A page of replies, and the comment they answer.
  Future<(PageResult<Comment>, Comment?)> replyThread(String statusId, String commentId, String? cursor) async {
    final parts = cursor?.split(':');
    final maxId = (parts != null && parts.length == 2) ? parts[0] : '0';
    final maxIdType = (parts != null && parts.length == 2) ? parts[1] : '0';
    final root = await _get(
      'comments/hotFlowChild',
      returnRoot: true,
      query: {
        'cid': commentId,
        'max_id': maxId,
        'max_id_type': maxIdType,
      },
      emptyIsOk: true,
    );
    final map = asMap(root);
    return (parseCommentPage(map, statusId, maxIdType: maxIdType), parseRootComment(map, statusId));
  }

  // ---- writes -------------------------------------------------------------------------------
}

/// The cache a post's comments are kept under: one per post and sort order. Top-level, like
/// [feedCache], so its parser captures nothing of [WeiboApi] and can run off the UI isolate.
CachedPage<Comment> commentsCache(String statusId, {required bool byTime, String? maxIdType}) => CachedPage<Comment>(
      key: 'comments-$statusId-${byTime ? 1 : 0}',
      parse: (data) => parseCommentPage(asMap(data), statusId, maxIdType: maxIdType ?? (byTime ? '1' : '0')),
    );
