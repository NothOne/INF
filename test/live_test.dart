import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/links.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/parse.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/video_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('live links', () {
    test('extractLiveId parses web show URLs and app schemes', () {
      const id = '1022:2321325380483503751172';
      expect(extractLiveId('https://weibo.com/l/wblive/p/show/$id'), id);
      expect(extractLiveId('https://m.weibo.cn/l/wblive/p/show/$id?foo=1'), id);
      expect(extractLiveId('https://weibo.com/l/wblive/p/show/${Uri.encodeComponent(id)}'), id);
      expect(extractLiveId('sinaweibo://wblive?live_id=${Uri.encodeQueryComponent(id)}'), id);
      expect(extractLiveId('sinaweibo://chatroom?live_id=$id'), id);
      expect(extractLiveId('https://weibo.com/l/wblive/m/show/$id'), id);
      expect(extractLiveId('https://example.com/foo'), isNull);
    });

    test('isLiveSquareUrl detects live directory URLs', () {
      expect(isLiveSquareUrl('https://weibo.com/l/wblive/p'), isTrue);
      expect(isLiveSquareUrl('https://weibo.com/l/wblive/p/'), isTrue);
      expect(isLiveSquareUrl('https://weibo.com/l/wblive/m/index'), isTrue);
      expect(isLiveSquareUrl('https://weibo.com/l/wblive/p/show/1022:2321325380483503751172'), isFalse);
    });

    test('linkTargetOf and linkKindOf route live links', () {
      const id = '1022:2321325380483503751172';
      final showTarget = linkTargetOf('https://weibo.com/l/wblive/p/show/$id');
      expect(showTarget, isA<LiveTarget>());
      expect((showTarget as LiveTarget).liveId, id);

      final appTarget = linkTargetOf('sinaweibo://wblive?live_id=${Uri.encodeQueryComponent(id)}');
      expect(appTarget, isA<LiveTarget>());
      expect((appTarget as LiveTarget).liveId, id);

      expect(linkTargetOf('https://weibo.com/l/wblive/p'), isA<LiveSquareTarget>());
      expect(linkKindOf('https://weibo.com/l/wblive/p/show/$id'), LinkKind.live);
      expect(linkKindOf('https://weibo.com/l/wblive/p'), LinkKind.live);
      expect(linkKindOf('https://example.com', iconUrl: 'https://h5.sinaimg.cn/card_small_live_default.png'), LinkKind.live);
      expect(linkKindLabel(LinkKind.live), '直播');
    });
  });

  group('live stream qualities', () {
    test('buildLiveQualities expands alicdn origin HLS into four variants', () {
      const origin = 'https://plwb1.live.weibo.com/alicdn/123456.m3u8?txSecret=abc';
      final qualities = buildLiveQualities(origin);
      expect(qualities.map((q) => q.label).toList(), ['原画', '1080P', '720P', '480P']);
      expect(qualities[0].url, origin);
      expect(qualities[1].url, 'https://plwb1.live.weibo.com/alicdn/123456_wb1080avc.m3u8?txSecret=abc');
      expect(qualities[2].url, 'https://plwb1.live.weibo.com/alicdn/123456_wb720avc.m3u8?txSecret=abc');
      expect(qualities[3].url, 'https://plwb1.live.weibo.com/alicdn/123456_wb480avc.m3u8?txSecret=abc');
    });

    test('buildLiveQualities returns single item for non-origin URL', () {
      const custom = 'https://cdn.example.com/live/stream.m3u8';
      final qualities = buildLiveQualities(custom);
      expect(qualities, hasLength(1));
      expect(qualities.first.url, custom);
    });

    test('buildLiveQualities expands transcoded _wb720avc HLS URL into all four variants', () {
      const transcoded = 'https://plwb00.live.weibo.com/alicdn/5380444905538720_wb720avc.m3u8';
      final qualities = buildLiveQualities(transcoded);
      expect(qualities.map((q) => q.label).toList(), ['原画', '1080P', '720P', '480P']);
      expect(qualities[0].url, 'https://plwb00.live.weibo.com/alicdn/5380444905538720.m3u8');
      expect(qualities[1].url, 'https://plwb00.live.weibo.com/alicdn/5380444905538720_wb1080avc.m3u8');
      expect(qualities[2].url, transcoded);
      expect(qualities[3].url, 'https://plwb00.live.weibo.com/alicdn/5380444905538720_wb480avc.m3u8');
    });
  });

  group('live API parsers', () {
    test('parseLiveRecommendList extracts summaries', () {
      final rooms = parseLiveRecommendList({
        'data': [
          {
            'liveid': '1022:2321325380483503751172',
            'nickname': '测试主播',
            'cover': '//wx1.sinaimg.cn/large/abc.jpg',
            'uid': 12345,
          },
        ],
      });
      expect(rooms, hasLength(1));
      expect(rooms.first.liveId, '1022:2321325380483503751172');
      expect(rooms.first.host.screenName, '测试主播');
      expect(rooms.first.host.id, '12345');
      expect(rooms.first.coverUrl, 'https://wx1.sinaimg.cn/large/abc.jpg');
      expect(rooms.first.status, LiveStatus.live);
    });

    test('parseLiveShowPc rewrites mistaken .flv inside live_origin_hls_url to .m3u8', () {
      final room = parseLiveShowPc({
        'liveId': '1022:2321325380483503751172',
        'status': 1,
        'title': 'PC 详情标题',
        'live_origin_hls_url': 'https://plwb1.live.weibo.com/alicdn/999.flv',
        'live_origin_flv_url': 'https://plwb1.live.weibo.com/alicdn/999.flv',
        'user': {
          'idstr': '12345',
          'screen_name': '主播甲',
        },
        'play_switch': 1,
      });
      expect(room, isNotNull);
      expect(room!.hlsUrl, 'https://plwb1.live.weibo.com/alicdn/999.m3u8');
      expect(room.qualities, hasLength(4));
      expect(room.status, LiveStatus.live);
    });

    test('mergeLiveRoom keeps anchor HLS and enriches from PC detail', () {
      final primary = parseLiveAnchorDetail({
        'item': {
          'live_id': '1022:2321325380483503751172',
          'status': 1,
          'desc': '主标题',
          'mid': '500001',
          'landscape': 1,
          'width': 1280,
          'height': 720,
          'stream_info': {
            'pull': {
              'live_origin_hls_url': 'https://plwb1.live.weibo.com/alicdn/777.m3u8',
              'live_origin_flv_url': 'https://plwb1.live.weibo.com/alicdn/777.flv',
            },
          },
        },
        'user_info': {
          'idstr': '888',
          'screen_name': 'Anchor',
          'followers_count': 4200,
          'verified': true,
          'verified_type': 0,
        },
      });
      final secondary = parseLiveShowPc({
        'liveId': '1022:2321325380483503751172',
        'status': 1,
        'title': '补充标题',
        'watch_limit': 0,
        'pay_live_status': 1,
        'play_switch': 1,
        'attitudes_count': 99,
      });
      final merged = mergeLiveRoom(primary, secondary);
      expect(merged, isNotNull);
      expect(merged!.hlsUrl, 'https://plwb1.live.weibo.com/alicdn/777.m3u8');
      expect(merged.mid, '500001');
      expect(merged.title, '主标题');
      expect(merged.attitudesCount, 99);
      expect(merged.host.followersCount, 4200);
    });

    test('parseLiveRoomStatus parses status and viewer count', () {
      final s = parseLiveRoomStatus({'status': 1, 'count': 9759});
      expect(s, isNotNull);
      expect(s!.status, LiveStatus.live);
      expect(s.viewerCount, 9759);
    });

    test('LiveStatus.fromCode respects playSwitch and replay URL', () {
      expect(LiveStatus.fromCode(0), LiveStatus.scheduled);
      expect(LiveStatus.fromCode(1), LiveStatus.live);
      expect(LiveStatus.fromCode(3, hasReplay: true), LiveStatus.replay);
      expect(LiveStatus.fromCode(3, hasReplay: false), LiveStatus.ended);
      expect(LiveStatus.fromCode(1, playSwitch: 0), LiveStatus.ended);
    });
  });

  group('toStatus live page_info', () {
    test('m.weibo.cn live page_info populates Status.live and skips video/link card', () {
      final status = toStatus({
        'id': '500100',
        'idstr': '500100',
        'text': '正在直播',
        'created_at': 'Sat Dec 26 20:00:00 +0800 2026',
        'user': {'id': 1, 'screen_name': '测试号'},
        'page_info': {
          'type': 'live',
          'object_type': 11,
          'page_url': 'https://weibo.com/l/wblive/p/show/1022:2321325380483503751172',
          'content1': '主播正在播',
          'content2': '1.2万 人看过',
          'page_pic': {
            'url': 'https://wx1.sinaimg.cn/large/cover.jpg',
            'width': 1280,
            'height': 720,
          },
          'media_info': {
            'stream_url': 'https://plwb1.live.weibo.com/alicdn/123.m3u8',
          },
        },
      });
      expect(status, isNotNull);
      expect(status!.live, isNotNull);
      expect(status.live!.liveId, '1022:2321325380483503751172');
      expect(status.live!.coverUrl, 'https://wx1.sinaimg.cn/large/cover.jpg');
      expect(status.media, isEmpty);
      expect(status.card, isNull);
    });

    test('weibo.com live page_info (type 26) populates Status.live', () {
      final status = toStatus({
        'id': '500101',
        'idstr': '500101',
        'text': '回放',
        'created_at': 'Sat Dec 26 20:00:00 +0800 2026',
        'user': {'id': 2, 'screen_name': '测试号B'},
        'page_info': {
          'type': '26',
          'object_type': 'live',
          'page_id': '1022:2321325380483503751172',
          'page_url': 'sinaweibo://chatroom?live_id=1022:2321325380483503751172',
          'page_pic': 'https://wx2.sinaimg.cn/large/cover2.jpg',
          'media_info': {
            'live_id': '1022:2321325380483503751172',
            'live_status': 3,
            'replay_hd': 'https://replay.live.weibo.com/test.mp4',
            'real_chatroom_users': 888,
          },
        },
      });
      expect(status, isNotNull);
      expect(status!.live, isNotNull);
      expect(status.live!.liveId, '1022:2321325380483503751172');
      expect(status.live!.status, LiveStatus.replay);
      expect(status.live!.viewerCount, 888);
      expect(status.media, isEmpty);
      expect(status.card, isNull);
    });
  });

  group('live preferences, history, and mini-window clip', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.instance.init();
    });

    test('LiveRoomSummary JSON round-trip preserves fields', () {
      final original = LiveRoomSummary(
        liveId: '1022:2321325380444903571723',
        title: '测试直播间',
        coverUrl: 'https://wx3.sinaimg.cn/large/cover.jpg',
        host: const User(id: '7845622711', screenName: '主播测试'),
        status: LiveStatus.live,
        mid: '5380445145664116',
        viewerCount: 1234,
        startTime: DateTime.fromMillisecondsSinceEpoch(1798284601000),
        width: 720,
        height: 1280,
      );
      final restored = LiveRoomSummary.fromJson(original.toJson());
      expect(restored.liveId, original.liveId);
      expect(restored.title, original.title);
      expect(restored.coverUrl, original.coverUrl);
      expect(restored.host.id, original.host.id);
      expect(restored.host.screenName, original.host.screenName);
      expect(restored.status, LiveStatus.live);
      expect(restored.mid, original.mid);
      expect(restored.viewerCount, original.viewerCount);
      expect(restored.width, 720);
      expect(restored.height, 1280);
    });

    test('Prefs persists danmaku settings, quality, fit, and watch history', () async {
      final prefs = Prefs.instance;
      await prefs.setLiveDanmakuEnabled(false);
      await prefs.setLiveDanmakuOpacity(0.55);
      await prefs.setLiveDanmakuFontSize(18.0);
      await prefs.setLiveDanmakuSpeed(1.3);
      await prefs.setLiveDanmakuArea(0.85);
      await prefs.setLiveCoverVideo(false);
      await prefs.setLivePreferredQuality('720P');

      expect(prefs.liveDanmakuEnabled, isFalse);
      expect(prefs.liveDanmakuOpacity, closeTo(0.55, 0.001));
      expect(prefs.liveDanmakuFontSize, closeTo(18.0, 0.001));
      expect(prefs.liveDanmakuSpeed, closeTo(1.3, 0.001));
      expect(prefs.liveDanmakuArea, closeTo(0.85, 0.001));
      expect(prefs.liveCoverVideo, isFalse);
      expect(prefs.livePreferredQuality, '720P');

      final r1 = const LiveRoomSummary(
        liveId: '1022:1',
        title: '房间一',
        host: User(id: '1', screenName: '甲'),
        status: LiveStatus.live,
      );
      final r2 = const LiveRoomSummary(
        liveId: '1022:2',
        title: '房间二',
        host: User(id: '2', screenName: '乙'),
        status: LiveStatus.replay,
      );
      await prefs.recordLiveHistory(r1);
      await prefs.recordLiveHistory(r2);
      await prefs.recordLiveHistory(r1);
      expect(prefs.liveHistory.map((e) => e.liveId).toList(), ['1022:1', '1022:2']);

      await prefs.removeLiveHistory('1022:1');
      expect(prefs.liveHistory.map((e) => e.liveId).toList(), ['1022:2']);

      await prefs.clearLiveHistory();
      expect(prefs.liveHistory, isEmpty);
    });

    test('VideoClip distinguishes live streams from replays', () {
      const liveClip = VideoClip(
        url: 'https://plwb00.live.weibo.com/alicdn/123.m3u8',
        liveId: '1022:123',
        liveSeed: LiveRoomSummary(
          liveId: '1022:123',
          title: 'Live',
          host: User(id: '1', screenName: 'A'),
          status: LiveStatus.live,
        ),
      );
      const replayClip = VideoClip(
        url: 'https://replay.live.weibo.com/123.mp4',
        liveId: '1022:123',
        liveSeed: LiveRoomSummary(
          liveId: '1022:123',
          title: 'Replay',
          host: User(id: '1', screenName: 'A'),
          status: LiveStatus.replay,
        ),
      );
      expect(liveClip.isLiveStream, isTrue);
      expect(liveClip.key, 'live:1022:123');
      expect(replayClip.isLiveStream, isFalse);
    });
  });
}
