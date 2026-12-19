import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/api.dart';
import 'package:inf_flutter/core/links.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/parse.dart';
import 'package:inf_flutter/core/super_topic_store.dart';
import 'package:inf_flutter/features/topic/super_topics_page.dart';

void main() {
  const sampleId = '1008083da293788e69d1df81b6832c26b94d34';

  group('canonicalSuperTopicId and super-topic link parsing', () {
    test('strips 1022 prefix, flow suffixes and sub-channel ids', () {
      expect(canonicalSuperTopicId('1022:$sampleId'), sampleId);
      expect(canonicalSuperTopicId('${sampleId}_-_feed'), sampleId);
      expect(canonicalSuperTopicId('${sampleId}_-_sort_time'), sampleId);
      expect(canonicalSuperTopicId('${sampleId}__4625254059474969_-_tag_comment_sort'), sampleId);
      expect(canonicalSuperTopicId('https://weibo.com/p/$sampleId/super_index'), sampleId);
    });

    test('recognises weibo.com /page/ and sinaweibo://pageinfo?pageid= URLs', () {
      final web = linkTargetOf('https://weibo.com/page/$sampleId');
      expect(web, isA<SuperTopicTarget>());
      expect((web as SuperTopicTarget).containerId, sampleId);

      final app = linkTargetOf('sinaweibo://pageinfo?pageid=$sampleId&extparam=%E5%BC%A0%E9%9F%B6%E6%B6%B5');
      expect(app, isA<SuperTopicTarget>());
      expect((app as SuperTopicTarget).containerId, sampleId);
      expect(app.name, '张韶涵');
    });
  });

  group('parseSuperTopicCheckin', () {
    test('handles success (100000), idempotent already-checked (382004), and login wall (100003)', () {
      final ok = parseSuperTopicCheckin({'code': 100000, 'title': '签到成功', 'sub_title': '经验+4'});
      expect(ok.needsLogin, isFalse);
      expect(ok.result?.alreadyChecked, isFalse);
      expect(ok.result?.title, '签到成功');
      expect(ok.result?.subtitle, '经验+4');

      final already = parseSuperTopicCheckin({'code': '382004', 'msg': '今天已签到'});
      expect(already.needsLogin, isFalse);
      expect(already.result?.alreadyChecked, isTrue);

      final login = parseSuperTopicCheckin({'code': 100003, 'msg': '请先登录'});
      expect(login.needsLogin, isTrue);
      expect(login.result, isNull);

      final fail = parseSuperTopicCheckin({'code': 99999, 'msg': '操作频繁'});
      expect(fail.result, isNull);
      expect(fail.error, '操作频繁');
    });
  });

  group('parseSuperTopicFollowResult', () {
    test('handles follow (100000) and unfollow (10000) envelopes', () {
      expect(
        parseSuperTopicFollowResult({'code': 100000, 'follow_btn_text': '已关注'}, follow: true).ok,
        isTrue,
      );
      expect(
        parseSuperTopicFollowResult({'code': 100000, 'follow_btn_text': '关注', 'msg': '关注上限'}, follow: true).ok,
        isFalse,
      );
      expect(parseSuperTopicFollowResult({'code': 10000}, follow: false).ok, isTrue);
      expect(parseSuperTopicFollowResult({'code': 100003}, follow: true).needsLogin, isTrue);
    });
  });

  group('SuperTopicDetail.merge and parseSuperTopics enhancements', () {
    test('merge keeps non-empty values from both page and extend snapshots', () {
      const fromPage = SuperTopicDetail(
        containerId: sampleId,
        oid: '1022:$sampleId',
        name: '张韶涵',
        avatarUrl: 'https://example.com/a.jpg',
        stats: [SuperTopicStat(value: '54万', label: '帖子')],
      );
      const fromExtend = SuperTopicDetail(
        containerId: sampleId,
        oid: '1022:$sampleId',
        name: '',
        coverUrl: 'https://example.com/bg.jpg',
        followed: true,
        checkedIn: false,
      );
      final merged = fromExtend.merge(fromPage);
      expect(merged.name, '张韶涵');
      expect(merged.avatarUrl, 'https://example.com/a.jpg');
      expect(merged.coverUrl, 'https://example.com/bg.jpg');
      expect(merged.followed, isTrue);
      expect(merged.checkedIn, isFalse);
      expect(merged.stats, hasLength(1));
    });

    test('parseSuperTopics extracts level badge, subtitle and check-in state', () {
      final page = parseSuperTopics({
        'cards': [
          {
            'card_type': 11,
            'title': '我关注的超话',
            'card_group': [
              {
                'card_type': 8,
                'title_sub': 'DOTA2',
                'pic': 'https://example.com/dota.jpg',
                'desc1': 'LV.9 信仰刀友',
                'desc2': '73万粉丝',
                'followed': 1,
                'scheme': 'https://m.weibo.cn/p/index?containerid=${sampleId}_-_feed',
                'buttons': [
                  {'name': '已签'},
                ],
              },
              {
                'card_type': 8,
                'title_sub': '未关注项',
                'followed': 0,
                'scheme': 'https://m.weibo.cn/p/index?containerid=100808unfollowed',
              },
            ],
          },
          {
            'card_type': 11,
            'card_group': [
              {'card_type': 42, 'desc': '热门超话推荐'},
              {
                'card_type': 8,
                'title_sub': '霸王茶姬',
                'desc1': '美食超话No.4',
                'scheme': 'https://m.weibo.cn/p/index?containerid=100808rec1',
              },
            ],
          },
        ],
      });
      expect(page.items, hasLength(1));
      final item = page.items.first;
      expect(item.containerId, sampleId);
      expect(item.level, 'LV.9');
      expect(item.desc, '信仰刀友');
      expect(item.checkedIn, isTrue);
    });

    test('parseWeiboComFollowedSuperTopics reads strictly data.list and ignores fixedData', () {
      final page = parseWeiboComFollowedSuperTopics({
        'name': '关注的超话',
        'max_page': 2,
        'fixedData': [
          {
            'name': '推荐超话',
            'list': [
              {'title': 'GTA6', 'oid': '1022:100808rec', 'following': false},
            ],
          },
        ],
        'list': [
          {
            'title': '云图计划',
            'oid': '1022:$sampleId',
            'pic': '//wx1.sinaimg.cn/yt.jpg',
            'content1': 'LV.7 少女前线：云图计划',
            'content2': '粉丝数：221604',
            'following': true,
          },
          {
            'title': '未关注占位',
            'oid': '1022:100808nope',
            'following': false,
          },
        ],
      }, 1);
      expect(page.items, hasLength(1));
      expect(page.items.first.name, '云图计划');
      expect(page.items.first.containerId, sampleId);
      expect(page.items.first.iconUrl, 'https://wx1.sinaimg.cn/yt.jpg');
      expect(page.items.first.level, 'LV.7');
      expect(page.items.first.desc, '少女前线：云图计划');
      expect(page.items.first.followersLabel, '粉丝数：221604');
      expect(page.nextCursor, 'w:2');
    });

    test('parseSuperTopicPage handles star ratings and pinned notice card', () {
      final parsed = parseSuperTopicPage(
        {
          'header': {
            'data': {
              'nick': '王者荣耀',
              'oid': '1022:$sampleId',
              'desc_more': [
                {'desc_num': '7.3', 'left_icon': 'https://n.sinaimg.cn/icon_star.png'},
                {'desc_num': '835万', 'desc': '帖子'},
              ],
            },
          },
          'items': [
            {
              'category': 'card',
              'data': {
                'card_type': 4,
                'itemid': 'page_activity_puttop',
                'desc': '超话置顶公告',
              },
            },
          ],
        },
        fallbackId: sampleId,
      );
      expect(parsed.detail?.stats, hasLength(2));
      expect(parsed.detail?.stats.first.isRating, isTrue);
      expect(parsed.detail?.stats.first.value, '7.3');
      expect(parsed.pinnedNotice, '超话置顶公告');
    });
  });

  group('buildWeiboComPostFields for super-topic posting', () {
    test('attaches topic_id and sync_mblog when posting inside a super topic', () {
      final synced = buildWeiboComPostFields(
        content: '#张韶涵[超话]# 演唱会加油',
        superTopicId: sampleId,
        syncMblog: true,
      );
      expect(synced['topic_id'], '1022:$sampleId');
      expect(synced['sync_mblog'], '1');

      final onlySuper = buildWeiboComPostFields(
        content: '#张韶涵[超话]# 仅超话可见',
        superTopicId: '1022:$sampleId',
        syncMblog: false,
      );
      expect(onlySuper['topic_id'], '1022:$sampleId');
      expect(onlySuper['sync_mblog'], '0');
    });
  });

  group('batch super-topic check-in', () {
    final topics = [
      const SuperTopic(name: 'A', containerId: '100808aaa_-_feed'),
      const SuperTopic(name: 'B', containerId: '100808bbb', checkedIn: true),
      const SuperTopic(name: 'C', containerId: '100808ccc'),
      const SuperTopic(name: 'D', containerId: '100808ddd'),
      const SuperTopic(name: 'NoId'),
    ];

    test('skips already checked topics and reports succeeded / already / failed counts', () async {
      final called = <String>[];
      final checked = <String>{};
      var sleeps = 0;

      final report = await runBatchSuperTopicCheckIn(
        topics: topics,
        alreadyCheckedIds: checked,
        isCancelled: () => false,
        wait: (_) async => sleeps++,
        onChecked: (id, _) => checked.add(id),
        checkIn: (id) async {
          called.add(id);
          if (id == '100808ccc') {
            return const SuperTopicCheckinResult(title: '今日已签到', alreadyChecked: true);
          }
          if (id == '100808ddd') {
            throw ApiException('超话不存在');
          }
          return const SuperTopicCheckinResult(title: '签到成功', subtitle: '经验+4');
        },
      );

      expect(called, ['100808aaa', '100808ccc', '100808ddd']);
      expect(sleeps, 2);
      expect(report.succeeded, 1);
      expect(report.alreadyChecked, 1);
      expect(report.failed, 1);
      expect(report.abortedReason, isNull);
      expect(report.summary(), '签到完成：成功 1 个，已签 1 个，失败 1 个');
    });

    test('stops immediately on Weibo risk-control / rate-limit errors without retrying', () async {
      final called = <String>[];
      final report = await runBatchSuperTopicCheckIn(
        topics: topics,
        alreadyCheckedIds: const {},
        isCancelled: () => false,
        wait: (_) async {},
        checkIn: (id) async {
          called.add(id);
          if (id == '100808ccc') {
            throw ApiException('操作频繁，请稍后再试', code: 20000);
          }
          return const SuperTopicCheckinResult(title: '签到成功');
        },
      );

      expect(called, ['100808aaa', '100808ccc']);
      expect(report.succeeded, 1);
      expect(report.failed, 0);
      expect(report.abortedReason, contains('频率'));
    });

    test('respects cancellation mid-run', () async {
      var cancel = false;
      final called = <String>[];
      final report = await runBatchSuperTopicCheckIn(
        topics: topics,
        alreadyCheckedIds: const {},
        isCancelled: () => cancel,
        wait: (_) async {},
        checkIn: (id) async {
          called.add(id);
          cancel = true;
          return const SuperTopicCheckinResult(title: '签到成功');
        },
      );

      expect(called, ['100808aaa']);
      expect(report.succeeded, 1);
      expect(report.cancelled, isTrue);
      expect(report.summary(), '已停止：成功 1 个');
    });
  });

  group('SuperTopicStore daily check-in sync and hydration', () {
    test('beijingDateKey rolls over at UTC+8 midnight', () {
      // 2026-12-12 15:59 UTC == 2026-12-12 23:59 CST
      expect(beijingDateKey(DateTime.utc(2026, 12, 12, 15, 59)), '2026-12-12');
      // 2026-12-12 16:00 UTC == 2026-12-13 00:00 CST
      expect(beijingDateKey(DateTime.utc(2026, 12, 12, 16, 0)), '2026-12-13');
    });

    test('hydrates unknown check-in states, skips already known ones, and clears on Beijing midnight', () async {
      var now = DateTime.utc(2026, 12, 12, 10, 0);
      final store = SuperTopicStore.forTest(clock: () => now);
      final probed = <String>[];

      final list = [
        const SuperTopic(name: 'A', containerId: '100808aaa_-_feed'),
        const SuperTopic(name: 'B', containerId: '100808bbb'),
        const SuperTopic(name: 'C', containerId: '100808ccc', checkedIn: true),
      ];

      await store.hydrateCheckInStates(
        list,
        fetchExtend: (id) async {
          probed.add(id);
          return SuperTopicDetail(
            containerId: id,
            oid: '1022:$id',
            name: id,
            checkedIn: id == '100808aaa',
            followed: true,
          );
        },
      );

      expect(probed, ['100808aaa', '100808bbb']);
      expect(store.checkedIn('100808aaa'), isTrue);
      expect(store.checkedIn('100808bbb'), isFalse);
      expect(store.checkedIn('100808ccc'), isTrue);
      expect(store.isCheckedIn(list[0]), isTrue);
      expect(store.isCheckedIn(list[1]), isFalse);

      // Re-hydrating immediately does not re-fetch already known IDs.
      await store.hydrateCheckInStates(list, fetchExtend: (id) async {
        probed.add('second:$id');
        return null;
      });
      expect(probed, ['100808aaa', '100808bbb']);

      // Clearing unchecked cache re-probes only `false` rows (not confirmed `true` rows).
      store.clearUncheckedCache();
      await store.hydrateCheckInStates(
        list,
        fetchExtend: (id) async {
          probed.add('refresh:$id');
          return SuperTopicDetail(containerId: id, oid: '1022:$id', name: id, checkedIn: true);
        },
      );
      expect(probed, ['100808aaa', '100808bbb', 'refresh:100808bbb']);
      expect(store.checkedIn('100808bbb'), isTrue);

      // Crossing Beijing midnight clears yesterday's check-ins automatically.
      now = DateTime.utc(2026, 12, 12, 16, 1);
      expect(store.checkedIn('100808aaa'), isNull);
      expect(store.checkedIn('100808bbb'), isNull);
    });

    test('togglePin and applyPins promote pinned topics to top and deduplicate with fresher server copy', () {
      final store = SuperTopicStore.forTest();
      const cachedPin = SuperTopic(name: 'GTA6', containerId: '100808gta_-_feed', desc: '旧简介');
      const otherPin = SuperTopic(name: '原神', containerId: '100808ys');

      expect(store.togglePin(cachedPin), isTrue);
      expect(store.togglePin(otherPin), isTrue);
      expect(store.isPinned('100808gta'), isTrue);
      expect(store.pinnedTopics.map((t) => t.containerId), ['100808ys', '100808gta']);

      final serverItems = [
        const SuperTopic(name: '帝吧', containerId: '100808db'),
        const SuperTopic(name: 'GTA6', containerId: '100808gta', desc: '新简介', followersLabel: '10万粉丝'),
        const SuperTopic(name: '云图计划', containerId: '100808yt'),
      ];
      final merged = store.applyPins(serverItems);
      expect(merged.map((t) => t.name), ['原神', 'GTA6', '帝吧', '云图计划']);
      // Pinned entry matching a server item uses the fresher server metadata.
      expect(merged[1].desc, '新简介');
      expect(merged[1].followersLabel, '10万粉丝');

      expect(store.togglePin(cachedPin), isFalse);
      expect(store.isPinned('100808gta'), isFalse);
      store.reset();
      expect(store.pinnedTopics, isEmpty);
    });
  });

  group('parseVisitedSuperTopics', () {
    test('parses chaohua/pcmain/objs payload variants and normalizes ids', () {
      final parsed = parseVisitedSuperTopics({
        'code': 10000,
        'data': {
          'objs': [
            {
              'page_id': '100808abc123_-_feed',
              'object_name': 'DOTA2',
              'avatar_img': '//wx1.sinaimg.cn/dota.jpg',
              'description': '73万粉丝 信仰刀友',
              'is_checked': true,
            },
            {
              'url': 'https://weibo.com/p/100808def456/super_index',
              'title': '王者荣耀',
              'pic': 'https://wx2.sinaimg.cn/wz.jpg',
              'desc': '手机游戏超话No.1',
            },
            // Duplicate of first item should be dropped.
            {
              'page_id': '100808abc123',
              'name': 'DOTA2',
            },
          ],
        },
      });
      expect(parsed, hasLength(2));
      expect(parsed[0].name, 'DOTA2');
      expect(parsed[0].containerId, '100808abc123');
      expect(parsed[0].iconUrl, 'https://wx1.sinaimg.cn/dota.jpg');
      expect(parsed[0].followersLabel, '73万粉丝');
      expect(parsed[0].desc, '信仰刀友');
      expect(parsed[0].checkedIn, isTrue);
      expect(parsed[1].name, '王者荣耀');
      expect(parsed[1].containerId, '100808def456');
      expect(parsed[1].desc, '手机游戏超话No.1');
    });
  });

  group('super-topic search helpers', () {
    test('cleanSuperTopicName and superTopicSearchQuery format scoped queries', () {
      expect(cleanSuperTopicName('#周杰伦[超话]#'), '周杰伦');
      expect(cleanSuperTopicName('周杰伦超话'), '周杰伦');
      expect(cleanSuperTopicName('超话'), '超话');
      expect(superTopicSearchQuery('周杰伦超话', '演唱会'), '#周杰伦[超话]# 演唱会');
      expect(superTopicSearchQuery('#周杰伦[超话]#', '  晴天  '), '#周杰伦[超话]# 晴天');
      expect(superTopicSearchQuery('周杰伦', ''), '#周杰伦[超话]#');
    });

    test('superTopicSearchExtParam encodes canonical 1022: topicid', () {
      final raw = superTopicSearchExtParam('https://weibo.com/p/$sampleId/super_index');
      expect(raw, '{"pagetype":"index","dfp":"564","topicid":"1022:$sampleId"}');
    });

    test('statusMatchesSuperTopic matches links, cards, topics, text tags, and reposts', () {
      const author = User(id: '1', screenName: 'tester');
      final now = DateTime(2026);
      final byLinkUrl = Status(
        id: '1',
        author: author,
        text: 'hello',
        createdAt: now,
        links: {
          'u': WeiboLink(url: 'https://m.weibo.cn/p/index?containerid=$sampleId', label: '某超话', kind: LinkKind.superTopic),
        },
      );
      final byTopic = Status(
        id: '2',
        author: author,
        text: 'hello',
        createdAt: now,
        topics: const [Topic('周杰伦[超话]')],
      );
      final byRepost = Status(
        id: '3',
        author: author,
        text: '转发微博',
        createdAt: now,
        repostOf: Status(id: '4', author: author, text: '#周杰伦[超话]# 新专辑', createdAt: now),
      );
      final unrelated = Status(id: '5', author: author, text: '完全不相关的微博', createdAt: now);

      expect(statusMatchesSuperTopic(byLinkUrl, containerId: sampleId, name: '周杰伦'), isTrue);
      expect(statusMatchesSuperTopic(byTopic, containerId: sampleId, name: '周杰伦超话'), isTrue);
      expect(statusMatchesSuperTopic(byRepost, containerId: sampleId, name: '周杰伦'), isTrue);
      expect(statusMatchesSuperTopic(unrelated, containerId: sampleId, name: '周杰伦'), isFalse);
    });
  });
}
