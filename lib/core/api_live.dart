part of 'api.dart';

/// Weibo Live (`weibo.com/l/*`) endpoints: recommended live directory, room detail & stream URLs,
/// and lightweight live status / viewer count polling.
///
/// Works with a signed-in weibo.com cookie when present and falls back to a visitor identity,
/// matching the rest of `weibo.com` reads.
extension WeiboApiLive on WeiboApi {
  /// Curated snapshot of currently live rooms (~50 entries) from Weibo Live PC recommendations.
  Future<List<LiveRoomSummary>> liveRecommend({int count = 100}) => _getWeiboComOrVisitor(
        (cookie, xsrf) async => parseLiveRecommendList(await _getPublic(
          'https://weibo.com/l/!/2/wblive/pc_recommend/list.json',
          query: {'count': '$count'},
          referer: 'https://weibo.com/l/wblive/p',
          cookie: cookie,
          xsrf: xsrf,
        )),
        accept: (list) => list.isNotEmpty,
      );

  /// Fetches full room metadata, host info, and HLS/FLV/replay URLs for [liveId].
  ///
  /// Uses `l/pc/anchor/live` as the primary source (its `stream_info.pull.live_origin_hls_url` is
  /// a real `.m3u8`, unlike `show_pc_live.json` which often puts a `.flv` URL in that field), and
  /// enriches it with `show_pc_live.json` for `play_switch`, `pay_live_status`, and `endTime` (or
  /// falls back to it if the primary endpoint fails).
  Future<LiveRoom> liveRoom(String liveId) async {
    final normalized = extractLiveId(liveId) ?? liveId.trim();
    if (normalized.isEmpty) throw ApiException('无效的直播间 ID');
    final referer = 'https://weibo.com/l/wblive/p/show/$normalized';

    final anchorFuture = _getWeiboComOrVisitor(
      (cookie, xsrf) async => parseLiveAnchorDetail(
        await _getPublic(
          'https://weibo.com/l/pc/anchor/live',
          query: {'live_id': normalized},
          referer: referer,
          cookie: cookie,
          xsrf: xsrf,
        ),
        fallbackLiveId: normalized,
      ),
      accept: (room) => room != null,
    ).catchError((Object _) => null);

    final pcFuture = _getWeiboComOrVisitor(
      (cookie, xsrf) async => parseLiveShowPc(
        await _getPublic(
          'https://weibo.com/l/!/2/wblive/room/show_pc_live.json',
          query: {'live_id': normalized},
          referer: referer,
          cookie: cookie,
          xsrf: xsrf,
        ),
        fallbackLiveId: normalized,
      ),
      accept: (room) => room != null,
    ).catchError((Object _) => null);

    final results = await Future.wait<LiveRoom?>([anchorFuture, pcFuture]);
    final primary = results[0];
    final secondary = results[1];
    final merged = mergeLiveRoom(primary, secondary);
    if (merged == null) throw ApiException('没有找到这个直播间');
    return merged;
  }

  /// Lightweight live status and real-time viewer count poller used during playback.
  Future<LiveRoomStatus?> liveRoomStatus(String liveId) async {
    final normalized = extractLiveId(liveId) ?? liveId.trim();
    if (normalized.isEmpty) return null;
    return _getWeiboComOrVisitor(
      (cookie, xsrf) async => parseLiveRoomStatus(await _getPublic(
        'https://weibo.com/l/lua/pc/room/status',
        query: {'live_id': normalized},
        referer: 'https://weibo.com/l/wblive/p/show/$normalized',
        cookie: cookie,
        xsrf: xsrf,
      )),
    );
  }
}
