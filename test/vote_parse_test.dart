import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/entities.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/parse.dart';
import 'package:inf_flutter/core/widgets/vote_card.dart';

void main() {
  tearDown(() => Entities.instance.clear());

  Map<String, dynamic> voteStatusJson({
    int parted = 0,
    int selectedFirst = 0,
    int voteType = 0,
    int state = 1,
    int expireSec = 1797497290,
  }) =>
      {
        'id': '5374618982416571',
        'idstr': '5374618982416571',
        'text': '你现在主要用哪个AI IDE？',
        'text_raw': '你现在主要用哪个AI IDE？',
        'created_at': 'Fri Dec 11 10:00:00 +0800 2026',
        'user': {'id': '100', 'idstr': '100', 'screen_name': '快乐肥宅庆先森'},
        'page_info': {
          'object_type': 'hudongvote',
          'type': 'hudongvote',
          'page_title': '#',
          'card_info': {
            'card_type': 122,
            'vote_object': {
              'id': '2026_12083422_-_0e94f2',
              'target_url': 'https://vote.weibo.com/h5/index/index?vote_id=2026_12083422_-_0e94f2',
              'content': '#',
              'user_nick': '快乐肥宅庆先森',
              'vote_type': voteType,
              'state': state,
              'expire_date': expireSec,
              'is_multi_select': 1,
              'minimum': 1,
              'maximum': 12,
              'participant_type_desc': '可选1~12项',
              'part_num_unitname': '票',
              'part_info': 571,
              'parted': parted,
              'choice_count': 4,
              'vote_list': [
                {
                  'id': '31968220',
                  'content': 'Antigravity',
                  'pic': '',
                  'selected': selectedFirst,
                  'part_num': '199',
                  'part_ratio': '0.17',
                },
                {
                  'id': '31968221',
                  'content': 'Cursor',
                  'pic': 'https://wx1.sinaimg.cn/thumb/cursor.jpg',
                  'selected': 0,
                  'part_num': '260',
                  'part_ratio': '0.46',
                },
              ],
            },
          },
        },
      };

  test('parses weibo.com hudongvote into Status.vote and suppresses duplicate LinkCard', () {
    final status = toStatus(voteStatusJson());
    expect(status, isNotNull);
    expect(status!.hasVote, isTrue);
    expect(status.card, isNull);

    final vote = status.vote!;
    expect(vote.id, '2026_12083422_-_0e94f2');
    expect(vote.title, isEmpty);
    expect(vote.multiSelect, isTrue);
    expect(vote.minChoices, 1);
    expect(vote.maxChoices, 2); // clamped to options.length
    expect(vote.choiceHint, '可选1~12项');
    expect(vote.participants, 571);
    expect(vote.initialShown, 4);
    expect(vote.voted, isFalse);
    expect(vote.isPictureVote, isTrue);
    expect(vote.options, hasLength(2));
    expect(vote.options[0].id, '31968220');
    expect(vote.options[0].label, 'Antigravity');
    expect(vote.options[0].votes, 199);
    expect(vote.options[0].ratio, closeTo(0.17, 1e-6));
    expect(vote.options[1].picUrl, 'https://wx1.sinaimg.cn/thumb/cursor.jpg');
  });

  test('marks m.weibo.cn is_vote stub with hasVote and folds weibo.com vote via mergeStatusDetails', () {
    final mStub = toStatus({
      'id': '5374618982416571',
      'idstr': '5374618982416571',
      'text': '你现在主要用哪个AI IDE？',
      'created_at': 'Fri Dec 11 10:00:00 +0800 2026',
      'user': {'id': '100', 'screen_name': '快乐肥宅庆先森'},
      'is_vote': 1,
    })!;
    expect(mStub.hasVote, isTrue);
    expect(mStub.vote, isNull);

    final extra = toStatus(voteStatusJson(parted: 1, selectedFirst: 1))!;
    final merged = mergeStatusDetails(mStub, extra);
    expect(merged.hasVote, isTrue);
    expect(merged.vote, isNotNull);
    expect(merged.vote!.voted, isTrue);
    expect(merged.vote!.options.first.selected, isTrue);
  });

  test('unsupported vote_type falls back to LinkCard instead of returning broken Vote', () {
    final status = toStatus(voteStatusJson(voteType: 99))!;
    expect(status.vote, isNull);
    expect(status.card, isNotNull);
    expect(status.card!.kind, LinkKind.vote);
  });

  test('Entities merges vote updates and preserves vote across poorer feed refreshes', () {
    final initial = toStatus(voteStatusJson(parted: 0, selectedFirst: 0))!;
    Entities.instance.put(initial);

    // Feed refresh from m.weibo.cn without vote_object must keep stored vote.
    final stub = toStatus({
      'id': '5374618982416571',
      'idstr': '5374618982416571',
      'text': '你现在主要用哪个AI IDE？',
      'created_at': 'Fri Dec 11 10:00:00 +0800 2026',
      'user': {'id': '100', 'screen_name': '快乐肥宅庆先森'},
      'is_vote': 1,
    })!;
    final kept = Entities.instance.put(stub);
    expect(kept.vote?.id, '2026_12083422_-_0e94f2');

    // Submitting a vote replaces the vote object with new counts/selection.
    final afterVote = toStatus(voteStatusJson(parted: 1, selectedFirst: 1))!;
    final updated = Entities.instance.put(afterVote);
    expect(identical(updated, kept), isFalse);
    expect(updated.vote!.voted, isTrue);
    expect(updated.vote!.options.first.selected, isTrue);
  });

  test('voteRemainingText formats ended, days (>50h), hours, minutes, and <1m', () {
    final now = DateTime(2026, 12, 12, 12, 0);
    Vote make({int state = 1, DateTime? expireAt}) => Vote(id: 'v1', state: state, expireAt: expireAt);

    expect(voteRemainingText(make(state: 0, expireAt: now.add(const Duration(days: 3))), now: now), '投票已结束');
    expect(voteRemainingText(make(expireAt: now.subtract(const Duration(seconds: 1))), now: now), '投票已结束');
    expect(voteRemainingText(make(expireAt: now.add(const Duration(hours: 60))), now: now), '还有3天结束');
    expect(voteRemainingText(make(expireAt: now.add(const Duration(hours: 12))), now: now), '还有12小时结束');
    expect(voteRemainingText(make(expireAt: now.add(const Duration(minutes: 25))), now: now), '还有25分钟结束');
    expect(voteRemainingText(make(expireAt: now.add(const Duration(seconds: 30))), now: now), '即将结束');
  });
}
