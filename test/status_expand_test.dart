import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/entities.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/parse.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/status_store.dart';
import 'package:inf_flutter/core/widgets/status_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _post({
  required String id,
  required String text,
  bool isLongText = true,
  Status? repostOf,
}) =>
    Status(
      id: id,
      author: User(id: 'u-$id', screenName: '用户$id'),
      text: text,
      createdAt: DateTime(2026),
      isLongText: isLongText,
      repostOf: repostOf,
    );

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
    Entities.instance.clear();
    StatusStore.instance.reset();
    StatusStore.instance.longTextLoader = null;
  });

  tearDown(() {
    StatusStore.instance.longTextLoader = null;
  });

  test('toStatus marks isLongText when HTML carries 全文 or 展开 markers', () {
    final fromAnchor = toStatus({
      'id': '101',
      'text': '截断的正文...<a href="/status/101">全文</a>',
      'user': {'id': 'u1', 'screen_name': '甲'},
    });
    final fromExpand = toStatus({
      'id': '102',
      'text': '截断的正文...<span class="expand">展开</span>',
      'user': {'id': 'u1', 'screen_name': '甲'},
    });
    expect(fromAnchor?.isLongText, isTrue);
    expect(fromExpand?.isLongText, isTrue);
  });

  testWidgets('tapping 全文 on StatusCard expands full text inline without opening detail and toggles to 收起',
      (tester) async {
    String? openedId;
    StatusStore.instance.longTextLoader = (id) async => (
          text: '这是完整展开后的长微博正文内容，在首页直接展开查看，无需进入正文页。',
          links: const <String, WeiboLink>{},
        );

    final status = _post(id: 'long-1', text: '这是首页截断的前六行预览…');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatusCard(
              status: status,
              heroScope: 'feed-long-1',
              onOpenStatus: (id) => openedId = id,
              onToggleLike: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('全文'), findsOneWidget);
    expect(find.text('收起'), findsNothing);

    await tester.tap(find.text('全文'));
    await tester.pumpAndSettle();

    expect(openedId, isNull);
    expect(find.textContaining('完整展开后的长微博正文内容'), findsOneWidget);
    expect(find.text('收起'), findsOneWidget);
    expect(find.text('全文'), findsNothing);

    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();

    expect(openedId, isNull);
    expect(find.text('全文'), findsOneWidget);
    expect(find.text('收起'), findsNothing);
  });

  testWidgets('tapping 全文 on StatusRepostBlock expands reposted status inline and toggles to 收起', (tester) async {
    String? openedId;
    StatusStore.instance.longTextLoader = (id) async => (
          text: '这是原微博被截断之后展开的完整内容，转发卡片内即可直接查看。',
          links: const <String, WeiboLink>{},
        );

    final original = _post(id: 'orig-1', text: '原微博较长被截断的预览…', isLongText: true);
    final repost = _post(id: 'rep-1', text: '转发来看看', isLongText: false, repostOf: original);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatusCard(
              status: repost,
              heroScope: 'feed-rep-1',
              onOpenStatus: (id) => openedId = id,
              onToggleLike: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('全文'), findsOneWidget);

    await tester.tap(find.text('全文'));
    await tester.pumpAndSettle();

    expect(openedId, isNull);
    expect(find.textContaining('原微博被截断之后展开的完整内容'), findsOneWidget);
    expect(find.text('收起'), findsOneWidget);

    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();

    expect(openedId, isNull);
    expect(find.text('全文'), findsOneWidget);
  });

  testWidgets('reposted long status also offers 全文 inside detail page and hides it when non-interactive',
      (tester) async {
    StatusStore.instance.longTextLoader = (id) async => (
          text: '详情页里展开的原微博完整正文。',
          links: const <String, WeiboLink>{},
        );

    final original = _post(id: 'orig-2', text: '原微博截断预览…', isLongText: true);
    final repost = _post(id: 'rep-2', text: '转发评价', isLongText: false, repostOf: original);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatusCard(
              status: repost,
              detail: true,
              heroScope: 'detail-rep-2',
              onOpenStatus: (_) {},
              onToggleLike: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('全文'), findsOneWidget);
    await tester.tap(find.text('全文'));
    await tester.pumpAndSettle();
    expect(find.textContaining('详情页里展开的原微博完整正文'), findsOneWidget);
    expect(find.text('收起'), findsOneWidget);

    // Long-image rendering (non-interactive) must not draw 全文 / 收起 controls.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatusCard(
              status: repost,
              detail: true,
              interactive: false,
              heroScope: 'longimg-rep-2',
              onOpenStatus: (_) {},
              onToggleLike: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('全文'), findsNothing);
    expect(find.text('收起'), findsNothing);
  });

  testWidgets('collapsing a scrolled expanded post shrinks from top downward and anchors the toggle',
      (tester) async {
    final fullText = List.generate(40, (i) => '第${i + 1}行：这是一段用于测试从上往下收起锚定效果的长微博正文内容。').join('\n');
    StatusStore.instance.longTextLoader = (id) async => (
          text: fullText,
          links: const <String, WeiboLink>{},
        );

    final status = _post(id: 'long-scroll', text: '预览第一行\n预览第二行\n预览第三行\n预览第四行\n预览第五行\n预览第六行');
    final trailing = _post(id: 'tail-1', text: '下一条微博', isLongText: false);
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: ListView(
              controller: controller,
              children: [
                const SizedBox(height: 300),
                StatusCard(status: status, heroScope: 's-long', onToggleLike: () {}),
                StatusCard(status: trailing, heroScope: 's-tail', onToggleLike: () {}),
                const SizedBox(height: 600),
              ],
            ),
          ),
        ),
      ),
    );

    final topBeforeExpand = tester.getTopLeft(find.byType(StatusCard).first).dy;
    await tester.tap(find.text('全文'));
    await tester.pumpAndSettle();

    // Expanding keeps the top pinned and grows downward.
    expect(tester.getTopLeft(find.byType(StatusCard).first).dy, closeTo(topBeforeExpand, 0.5));
    expect(find.text('收起'), findsOneWidget);

    // Scroll down until the 收起 toggle sits near the lower half of the 600px viewport.
    final toggleTopBeforeScroll = tester.getTopLeft(find.text('收起')).dy;
    controller.jumpTo(toggleTopBeforeScroll - 400);
    await tester.pumpAndSettle();
    final offsetBeforeCollapse = controller.offset;
    final toggleYBeforeCollapse = tester.getTopLeft(find.text('收起')).dy;
    expect(offsetBeforeCollapse, greaterThan(200));

    await tester.tap(find.text('收起'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    // Mid-collapse: scroll offset has moved back and the toggle stays anchored in place.
    expect(controller.offset, lessThan(offsetBeforeCollapse));
    expect(tester.getTopLeft(find.text('全文')).dy, closeTo(toggleYBeforeCollapse, 1.0));

    await tester.pumpAndSettle();
    expect(find.text('全文'), findsOneWidget);
    expect(controller.offset, lessThan(offsetBeforeCollapse));
    expect(tester.getTopLeft(find.text('全文')).dy, closeTo(toggleYBeforeCollapse, 1.5));
  });

  testWidgets('expanding a post in a reverse sliver (feed above center) pins top and grows downward',
      (tester) async {
    final fullText = List.generate(24, (i) => '第${i + 1}行：反向 sliver 中展开长微博正文应该向下展开而不是把顶部顶出屏幕。').join('\n');
    StatusStore.instance.longTextLoader = (id) async => (
          text: fullText,
          links: const <String, WeiboLink>{},
        );

    final abovePost = _post(id: 'above-long', text: '预览1\n预览2\n预览3\n预览4\n预览5\n预览6');
    final belowPost = _post(id: 'below-anchor', text: '中心锚点微博', isLongText: false);
    final belowKey = UniqueKey();
    final controller = ScrollController(initialScrollOffset: -420);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 640,
            child: CustomScrollView(
              controller: controller,
              center: belowKey,
              slivers: [
                SliverList(
                  delegate: SliverChildListDelegate([
                    StatusCard(status: abovePost, heroScope: 'rev-above', onToggleLike: () {}),
                  ]),
                ),
                SliverList(
                  key: belowKey,
                  delegate: SliverChildListDelegate([
                    StatusCard(status: belowPost, heroScope: 'rev-below', onToggleLike: () {}),
                    const SizedBox(height: 800),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final topBefore = tester.getTopLeft(find.byType(StatusCard).first).dy;
    final bottomBefore = tester.getBottomLeft(find.byType(StatusCard).first).dy;

    await tester.tap(find.text('全文'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    final topMid = tester.getTopLeft(find.byType(StatusCard).first).dy;
    expect(topMid, closeTo(topBefore, 1.5));

    await tester.pumpAndSettle();

    final topAfter = tester.getTopLeft(find.byType(StatusCard).first).dy;
    final bottomAfter = tester.getBottomLeft(find.byType(StatusCard).first).dy;
    expect(topAfter, closeTo(topBefore, 1.5));
    expect(bottomAfter, greaterThan(bottomBefore + 100));
    expect(find.text('收起'), findsOneWidget);

    await tester.ensureVisible(find.text('收起'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('全文'), findsOneWidget);
  });
}
