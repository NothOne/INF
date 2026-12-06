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
}
