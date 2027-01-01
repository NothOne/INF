import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/parse.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/theme.dart';
import 'package:inf_flutter/core/widgets/avatar.dart';
import 'package:inf_flutter/core/widgets/comment_tile.dart';
import 'package:inf_flutter/core/widgets/hot_search_row.dart';
import 'package:inf_flutter/core/widgets/inf_icons.dart';
import 'package:inf_flutter/core/widgets/smart_image.dart';
import 'package:inf_flutter/core/widgets/status_card.dart';
import 'package:inf_flutter/core/widgets/user_marks.dart';

void main() {
  testWidgets('all vector glyphs and offline VIP badges paint cleanly in light and dark themes', (tester) async {
    const vips = [
      VipIcon('', 1.6, kind: 'vip', level: 4),
      VipIcon('', 1.6, kind: 'svip', level: 9),
      VipIcon('', 1.6, kind: 'vvip', level: 2),
      VipIcon('', 1.6, kind: 'vip', level: 0),
    ];
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: infTheme(brightness, AccentTheme.brand),
          home: Scaffold(
            body: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final badge in VerifiedBadge.values) VerifiedMark(badge: badge),
                for (final badge in VerifiedBadge.values)
                  Avatar(size: 36, verified: true, verifiedBadge: badge),
                for (final vip in vips) VipMark(vip: vip),
                const GenderMark(female: true),
                const GenderMark(female: false),
                const InfLiveGlyph(),
                const InfTopPinGlyph(),
                const InfPinBadge(),
                const InfPinBadge(outlined: true),
                for (final dest in InfNavDest.values) InfNavIcon(dest: dest, active: false),
                for (final dest in InfNavDest.values) InfNavIcon(dest: dest, active: true),
                const InfComposeIcon(),
                const InfRepostIcon(),
                const InfCommentIcon(active: false),
                const InfCommentIcon(active: true),
                const InfLikeIcon(liked: false),
                const InfLikeIcon(liked: true),
                const InfFavoriteIcon(favorited: false),
                const InfFavoriteIcon(favorited: true),
                const InfSuperTopicIcon(),
                const InfImageGlyph(),
                for (final kind in LinkKind.values) InfLinkIcon(kind: kind),
                HotSearchRow(
                  entry: const HotSearch(word: '测试热搜', query: '测试热搜', rank: 1, label: '热', heat: '123万'),
                  onTap: () {},
                ),
              ],
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    }

    // VipMark must render offline vector glyphs with no SmartImage network fetch.
    await tester.pumpWidget(
      MaterialApp(
        theme: infTheme(Brightness.light, AccentTheme.brand),
        home: const Scaffold(
          body: Row(
            children: [
              VipMark(vip: VipIcon('', 1.6, kind: 'vip', level: 5)),
              VipMark(vip: VipIcon('', 1.6, kind: 'svip', level: 8)),
              VipMark(vip: VipIcon('', 1.6, kind: 'vvip', level: 3)),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(SmartImage), findsNothing);
    expect(find.text('VIP'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('SVIP'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
    expect(find.text('VVIP'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  test('User json round-trip preserves verifiedBadge, gender, and vip and stays backward compatible', () {
    const user = User(
      id: '42',
      screenName: '测试用户',
      verified: true,
      verifiedBadge: VerifiedBadge.blue,
      gender: 'f',
      vip: VipIcon('https://example.com/vip.png', 2.0, kind: 'svip', level: 7),
    );
    final decoded = User.fromJson(user.toJson());
    expect(decoded.verifiedBadge, VerifiedBadge.blue);
    expect(decoded.gender, 'f');
    expect(decoded.vip?.kind, 'svip');
    expect(decoded.vip?.level, 7);
    expect(decoded.vip?.aspect, 2.0);

    final legacy = User.fromJson({'id': '9', 'screen_name': '老数据', 'verified': true});
    expect(legacy.verified, isTrue);
    expect(legacy.verifiedBadge, isNull);
    expect(legacy.gender, isNull);
    expect(legacy.vip, isNull);
  });

  test('toUser parses verifiedBadge, gender, and active vip (excluding expired mbtype 2)', () {
    final active = toUser({
      'id': '100',
      'screen_name': '活跃会员',
      'verified': true,
      'verified_type': 0,
      'verified_type_ext': 1,
      'gender': 'm',
      'mbrank': 6,
      'mbtype': 12,
      'svip': 1,
    })!;
    expect(active.verifiedBadge, VerifiedBadge.gold);
    expect(active.gender, 'm');
    expect(active.vip?.kind, 'svip');
    expect(active.vip?.level, 6);

    final expired = toUser({
      'id': '101',
      'screen_name': '过期会员',
      'gender': 'n',
      'mbrank': 3,
      'mbtype': 2,
    })!;
    expect(expired.gender, isNull);
    expect(expired.vip, isNull);
  });

  testWidgets('StatusCard shows V badge + VIP without gender and includes favorite button; CommentTile reply/like icons match size',
      (tester) async {
    const author = User(
      id: '7',
      screenName: '发博人',
      verified: true,
      verifiedBadge: VerifiedBadge.blue,
      gender: 'f',
      vip: VipIcon('', 1.6, kind: 'vvip', level: 2),
    );
    final now = DateTime(2026, 12, 19);
    final status = Status(id: '1', author: author, text: 'hello', createdAt: now, pinned: true);
    final comment = Comment(id: 'c1', statusId: status.id, author: author, text: 'nice', createdAt: now);

    await tester.pumpWidget(
      MaterialApp(
        theme: infTheme(Brightness.light, AccentTheme.brand),
        home: Scaffold(
          body: Column(
            children: [
              StatusCard(status: status),
              CommentTile(
                comment: comment,
                onOpenUser: (_) {},
                onOpenTopic: (_) {},
                onOpenUrl: (_) {},
                onOpenFloor: () {},
                onReply: (_) {},
                onOpenImage: (_, _, _) {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);

    final card = find.byType(StatusCard);
    expect(find.descendant(of: card, matching: find.byType(VipMark)), findsOneWidget);
    expect(find.descendant(of: card, matching: find.byType(GenderMark)), findsNothing);
    expect(find.descendant(of: card, matching: find.byType(InfPinBadge)), findsOneWidget);
    expect(find.descendant(of: card, matching: find.byType(InfFavoriteIcon)), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('收藏')), findsOneWidget);
    final cardAvatar = tester.widget<Avatar>(find.descendant(of: card, matching: find.byType(Avatar)));
    expect(cardAvatar.verifiedBadge, VerifiedBadge.blue);

    final tile = find.byType(CommentTile);
    expect(find.descendant(of: tile, matching: find.byType(GenderMark)), findsOneWidget);
    final tileAvatar = tester.widget<Avatar>(find.descendant(of: tile, matching: find.byType(Avatar)));
    expect(tileAvatar.verifiedBadge, VerifiedBadge.blue);
    final commentIconSize = tester.getSize(find.descendant(of: tile, matching: find.byType(InfCommentIcon)));
    final likeIconSize = tester.getSize(find.descendant(of: tile, matching: find.byType(InfLikeIcon)));
    expect(commentIconSize, const Size(14, 14));
    expect(likeIconSize, const Size(14, 14));
  });

  testWidgets('InfVipGlyph uses bright Weibo yellow for regular VIP', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: infTheme(Brightness.light, AccentTheme.brand),
        home: const Scaffold(
          body: VipMark(vip: VipIcon('', 1.6, kind: 'vip', level: 4)),
        ),
      ),
    );
    final box = tester.widget<Container>(find.descendant(of: find.byType(InfVipGlyph), matching: find.byType(Container)));
    final decoration = box.decoration as BoxDecoration;
    expect(decoration.color, const Color(0xFFFFC21A));
  });

  testWidgets('InfVipGlyph centers uppercase text by cap-height baseline without trailing letterSpacing or border inset',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: infTheme(Brightness.light, AccentTheme.brand),
        home: const Scaffold(
          body: Row(
            children: [
              VipMark(vip: VipIcon('', 1.6, kind: 'vvip', level: 2), height: 18),
              GenderMark(female: true, size: 19),
              VerifiedMark(badge: VerifiedBadge.blue, size: 20),
            ],
          ),
        ),
      ),
    );
    final box = tester.widget<Container>(find.descendant(of: find.byType(InfVipGlyph), matching: find.byType(Container)));
    expect((box.decoration as BoxDecoration).border, isNull);
    expect((box.foregroundDecoration as BoxDecoration).border, isNotNull);

    final labelText = tester.widget<Text>(find.text('VVIP'));
    expect(labelText.style?.letterSpacing, 0);
    expect(labelText.textScaler, TextScaler.noScaling);

    final baselines = tester.widgetList<Baseline>(find.descendant(of: find.byType(InfVipGlyph), matching: find.byType(Baseline))).toList();
    final fontSize = 18 * 0.62;
    final expectedBaseline = (18 + fontSize * (1490.0 / 2048.0)) / 2;
    expect(baselines, hasLength(2));
    for (final b in baselines) {
      expect(b.baseline, closeTo(expectedBaseline, 0.001));
    }

    expect(tester.getSize(find.byType(GenderMark)), const Size(19, 19));
    expect(tester.getSize(find.byType(VerifiedMark)), const Size(20, 20));
  });

  test('infDisplayStyle applies InfDisplay font family and tabular figures', () {
    final style = infDisplayStyle(const TextStyle(fontSize: 16), fontWeight: FontWeight.w800);
    expect(style.fontFamily, 'InfDisplay');
    expect(style.fontWeight, FontWeight.w800);
    expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));
  });
}
