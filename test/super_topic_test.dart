import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/api.dart';
import 'package:inf_flutter/core/links.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/parse.dart';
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
}
