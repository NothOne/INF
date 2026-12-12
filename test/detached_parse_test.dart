import 'dart:convert';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/api.dart';
import 'package:inf_flutter/core/models.dart';

import 'fixtures/fixture.dart';

/// A page of comments or of the feed is parsed on the isolate that decoded the answer, with the
/// parser its cache was built with. If that parser captured anything that cannot be sent, every
/// load of the list would fail on the device; these send the real ones over and compare.
void main() {
  test('a page of comments parses on a background isolate as it does here', () async {
    final payload = Fixture.load('comments_hotflow').payload;
    final cache = commentsCache('5246969136287056', byTime: false);
    final job = cache.detacher(isFirstPage: true);

    final accepted = await Isolate.run(() => job(payload));
    final here = cache.parse(payload);

    expect(accepted.page.items, isNotEmpty);
    expect([for (final c in accepted.page.items) c.id], [for (final c in here.items) c.id]);
    expect(accepted.page.nextCursor, here.nextCursor);
    expect(jsonDecode(accepted.stored!), payload);
  });

  test('a page of the feed parses on a background isolate and is stored with its source', () async {
    final payload = Fixture.load('profile_feature').payload;
    const source = FeedSource(FeedKind.card, '精选', '102803');
    final cache = feedCache(source);
    final job = cache.detacher(isFirstPage: true);

    final accepted = await Isolate.run(() => job(payload));
    final here = cache.parse(payload);

    expect(accepted.page.items, isNotEmpty);
    expect([for (final s in accepted.page.items) s.id], [for (final s in here.items) s.id]);
    expect(jsonDecode(accepted.stored!), {'source': source.key, 'name': source.name, 'data': payload});
  });

  test('a later page is parsed but nothing is encoded for the cache', () async {
    final payload = Fixture.load('comments_hotflow').payload;
    final job = commentsCache('5246969136287056', byTime: false).detacher(isFirstPage: false);

    final accepted = await Isolate.run(() => job(payload));
    expect(accepted.page.items, isNotEmpty);
    expect(accepted.stored, isNull);
  });

  test('single status responses parse on a background isolate without capturing WeiboApi', () async {
    final payload = Fixture.load('status_show').payload;
    final mWeibo = await Isolate.run(() => parseMWeiboStatus(payload));
    final weiboCom = await Isolate.run(() => parseWeiboComStatus(payload));

    expect(mWeibo.status, isNotNull);
    expect(mWeibo.status!.id, isNotEmpty);
    expect(weiboCom.status?.id, mWeibo.status!.id);
  });
}
