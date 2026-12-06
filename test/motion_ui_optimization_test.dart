import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:inf_flutter/core/liquid_glass.dart';
import 'package:inf_flutter/core/look.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/motion.dart';
import 'package:inf_flutter/core/paging.dart';
import 'package:inf_flutter/core/parse.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/status_store.dart';
import 'package:inf_flutter/core/theme.dart';
import 'package:inf_flutter/core/widgets/comment_tile.dart';
import 'package:inf_flutter/core/widgets/rich_text.dart';
import 'package:inf_flutter/core/widgets/status_card_blocks.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
    InfMotion.speedFactor = MotionSpeed.normal.factor;
  });

  tearDown(() {
    InfMotion.speedFactor = MotionSpeed.normal.factor;
    RouteTransitionGate.reset();
    StatusStore.instance.longTextLoader = null;
    StatusStore.instance.reset();
  });

  test('MotionSpeed scales InfMotion durations and persists in Prefs', () async {
    expect(Prefs.instance.motionSpeed, MotionSpeed.normal);
    // Default "标准" (1.2x) is slightly slower than "稍快" (1.0x).
    expect(MotionSpeed.normal.factor, 1.2);
    expect(MotionSpeed.fast.factor, 1.0);
    expect(InfMotion.scale(const Duration(milliseconds: 400)), const Duration(milliseconds: 480));

    await Prefs.instance.setMotionSpeed(MotionSpeed.fast);
    expect(Prefs.instance.motionSpeed, MotionSpeed.fast);
    InfMotion.speedFactor = Prefs.instance.motionSpeed.factor;
    expect(InfMotion.scale(const Duration(milliseconds: 400)), const Duration(milliseconds: 400));

    InfMotion.speedFactor = MotionSpeed.slow.factor;
    expect(InfMotion.scale(const Duration(milliseconds: 400)), const Duration(milliseconds: 580));

    InfMotion.speedFactor = MotionSpeed.instant.factor;
    expect(InfMotion.scale(const Duration(milliseconds: 400)), const Duration(milliseconds: 260));
    expect(InfMotion.scale(Duration.zero), Duration.zero);

    final style = InfMotion.scaleStyle(const AnimationStyle(
      duration: Duration(milliseconds: 400),
      reverseDuration: Duration(milliseconds: 200),
    ));
    expect(style?.duration, const Duration(milliseconds: 260));
    expect(style?.reverseDuration, const Duration(milliseconds: 130));
  });

  test('DarkTone tiers configure dark palettes, glass tint floor and Prefs persistence', () async {
    expect(Prefs.instance.darkTone, DarkTone.deep);
    await Prefs.instance.setDarkTone(DarkTone.oled);
    expect(Prefs.instance.darkTone, DarkTone.oled);

    final accent = AccentTheme.values.first;
    final oledTheme = infTheme(
      Brightness.dark,
      accent,
      const InfLook(VisualStyle.liquid, darkTone: DarkTone.oled),
    );
    final deepTheme = infTheme(
      Brightness.dark,
      accent,
      const InfLook(VisualStyle.liquid, darkTone: DarkTone.deep),
    );
    final slateTheme = infTheme(
      Brightness.dark,
      accent,
      const InfLook(VisualStyle.liquid, darkTone: DarkTone.slate),
    );

    expect(oledTheme.colorScheme.surface, const Color(0xFF000000));
    expect(oledTheme.colorScheme.surfaceContainerLow, const Color(0xFF0D0E12));
    expect(deepTheme.colorScheme.surface, const Color(0xFF111218));
    expect(slateTheme.colorScheme.surface, const Color(0xFF1F2026));

    // OLED dark glass avoids a pitch-black tint base so glass panels keep contrast over #000000.
    expect(glassTintBase(oledTheme.colorScheme, DarkTone.oled), const Color(0xFF14151C));
    expect(glassTintBase(deepTheme.colorScheme, DarkTone.deep), deepTheme.colorScheme.surface);

    final oledGlass = liquidGlassTheme(const InfLook(VisualStyle.liquid, darkTone: DarkTone.oled));
    final deepGlass = liquidGlassTheme(const InfLook(VisualStyle.liquid, darkTone: DarkTone.deep));
    expect(oledGlass.dark.settings!.glassColor!.a, greaterThan(deepGlass.dark.settings!.glassColor!.a));
    expect(oledGlass.dark.settings!.rimLight!, greaterThan(deepGlass.dark.settings!.rimLight!));
  });

  test('mergeStatusDetails adopts full text from supplemental and clears isLongText', () {
    const author = User(id: 'u1', screenName: '甲');
    final base = Status(
      id: '100',
      author: author,
      text: '短截断正文…',
      createdAt: DateTime(2026),
      isLongText: true,
    );
    final supplemental = Status(
      id: '100',
      author: author,
      text: '这是一条非常完整的长微博正文，包含更多详细内容，不再截断。',
      createdAt: DateTime(2026),
      isLongText: false,
      links: const {'https://example.com': WeiboLink(url: 'https://example.com', label: '网页链接')},
    );
    final merged = mergeStatusDetails(base, supplemental);
    expect(merged.isLongText, isFalse);
    expect(merged.text, supplemental.text);
    expect(merged.links.containsKey('https://example.com'), isTrue);
  });

  test('StatusStore longText caches per editCount and clears on replaceEdited', () async {
    var calls = 0;
    StatusStore.instance.longTextLoader = (id) async {
      calls++;
      return (text: 'full-v$calls', links: const <String, WeiboLink>{});
    };

    final v1 = await StatusStore.instance.longText('s42', editCount: 0);
    expect(v1?.text, 'full-v1');
    expect(StatusStore.instance.longTextNow('s42', editCount: 0)?.text, 'full-v1');

    // Same editCount hits memory cache without another network call.
    final cached = await StatusStore.instance.longText('s42', editCount: 0);
    expect(cached?.text, 'full-v1');
    expect(calls, 1);

    // Higher editCount misses stale cache and fetches fresh text.
    expect(StatusStore.instance.longTextNow('s42', editCount: 1), isNull);
    final v2 = await StatusStore.instance.longText('s42', editCount: 1);
    expect(v2?.text, 'full-v2');
    expect(calls, 2);

    // Local edit wipes cached full text.
    StatusStore.instance.replaceEdited(Status(
      id: 's42',
      author: const User(id: 'u1', screenName: '甲'),
      text: 'edited',
      createdAt: DateTime(2026),
      editCount: 2,
    ));
    expect(StatusStore.instance.longTextNow('s42', editCount: 1), isNull);
  });

  test('GlassVerticalBarData exposes unified rail geometry and equality', () {
    const a = GlassVerticalBarData(
      edge: GlassVerticalBarEdge.leading,
      width: 88,
      top: 0,
      alwaysShowLabels: true,
      capsuleWidth: 64,
      itemExtent: 62,
    );
    const b = GlassVerticalBarData(
      edge: GlassVerticalBarEdge.leading,
      width: 88,
      top: 0,
      alwaysShowLabels: true,
      capsuleWidth: 64,
      itemExtent: 62,
    );
    const c = GlassVerticalBarData(
      edge: GlassVerticalBarEdge.leading,
      width: 88,
      top: 0,
      alwaysShowLabels: false,
      capsuleWidth: 64,
      itemExtent: 62,
    );
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(a, isNot(equals(c)));
  });

  test('RouteTransitionGate defers PagingController refresh commit until route settles', () async {
    expect(RouteTransitionGate.isAnimating, isFalse);
    expect(RouteTransitionGate.waitUntilIdle(), isNull);

    final token = Object();
    RouteTransitionGate.mark(token, true);
    expect(RouteTransitionGate.isAnimating, isTrue);

    var fetchStarted = false;
    final pager = PagingController<String>(
      fetch: (_) async {
        fetchStarted = true;
        return const PageResult(['a', 'b'], null);
      },
      id: (item) => item,
    );

    final refreshFuture = pager.refresh();
    // Network fetch runs immediately without waiting for the route animation.
    await Future<void>.delayed(Duration.zero);
    expect(fetchStarted, isTrue);
    // Commit is held while the route is still animating.
    expect(pager.items, isEmpty);

    // Once the route settles, the already-fetched items commit immediately.
    RouteTransitionGate.mark(token, false);
    final ok = await refreshFuture;
    expect(ok, isTrue);
    expect(pager.items, ['a', 'b']);
    expect(RouteTransitionGate.isAnimating, isFalse);
    pager.dispose();
  });

  testWidgets('CommentTile uses an icon button for reply and renders full-width sub-comments at 13.5pt', (tester) async {
    final reply = Comment(
      id: 'r1',
      statusId: 's1',
      author: const User(id: 'u2', screenName: '甲'),
      text: '好',
      createdAt: DateTime(2026),
    );
    final comment = Comment(
      id: 'c1',
      statusId: 's1',
      author: const User(id: 'u1', screenName: '乙'),
      text: '主评论',
      createdAt: DateTime(2026),
      repliesCount: 1,
      replies: [reply],
    );

    var replied = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: CommentTile(
              comment: comment,
              onOpenUser: (_) {},
              onOpenTopic: (_) {},
              onOpenUrl: (_) {},
              onOpenFloor: () {},
              onReply: (_) => replied++,
              onOpenImage: (_, _, _) {},
            ),
          ),
        ),
      ),
    );

    // Reply action is now an icon button matching the like icon, not a text label.
    expect(find.text('回复'), findsNothing);
    final replyBtn = find.byTooltip('回复');
    expect(replyBtn, findsOneWidget);
    expect(find.descendant(of: replyBtn, matching: find.byIcon(Icons.chat_bubble_outline_rounded)), findsOneWidget);
    await tester.tap(replyBtn);
    expect(replied, 1);

    // Short sub-comment shaded box stretches the full available width of the comment column
    // (400 - 16 left - 36 avatar - 12 gap - 16 right = 320).
    final subCommentMaterial = tester.getRect(
      find.ancestor(
        of: find.textContaining('甲', findRichText: true),
        matching: find.byType(Material),
      ).first,
    );
    expect(subCommentMaterial.width, closeTo(320, 1));

    // Sub-comment text size is 13.5.
    final replyRich = tester.widget<RichStatusText>(find.byType(RichStatusText).last);
    expect(replyRich.style?.fontSize, 13.5);
  });

  testWidgets('ArticleCard and StatusRepostBlock stretch full width for short content', (tester) async {
    final shortPost = Status(
      id: 's1',
      author: const User(id: 'u1', screenName: '甲'),
      text: '好',
      createdAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ArticleCard(
                  article: const Article(title: '短', url: 'https://example.com'),
                  onOpen: () {},
                ),
                const SizedBox(height: 8),
                StatusRepostBlock(
                  original: shortPost,
                  detail: false,
                  interactive: false,
                  heroEnabled: false,
                  onOpen: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final articleBox = tester.getRect(find.byType(ArticleCard));
    final repostBox = tester.getRect(find.byType(StatusRepostBlock));
    expect(articleBox.width, closeTo(400, 1));
    expect(repostBox.width, closeTo(400, 1));
  });
}
