import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/widgets/comment_tile.dart';

/// One comment, drawn on its own. The reply preview under it is a 2-line summary, but its links
/// are links: a tap on one used to fall through to the preview's own InkWell and open the floor.
void main() {
  Comment reply(String id, String text) => Comment(
        id: id,
        statusId: '1',
        author: const User(id: 'u2', screenName: '乙'),
        text: text,
        createdAt: DateTime(2026),
      );

  Comment root(List<Comment> replies) => Comment(
        id: 'c1',
        statusId: '1',
        author: const User(id: 'u1', screenName: '甲'),
        text: '看看这个',
        createdAt: DateTime(2026),
        replies: replies,
        repliesCount: replies.length,
      );

  testWidgets('a link in the reply preview opens the link, not the floor', (tester) async {
    const url = 'https://example.com/a';
    var openedUrl = '';
    var floorOpened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommentTile(
            comment: root([reply('r1', '链接 $url 很好')]),
            onOpenUser: (_) {},
            onOpenTopic: (_) {},
            onOpenUrl: (value) => openedUrl = value,
            onOpenFloor: () => floorOpened++,
            onReply: (_) {},
            onOpenImage: (_, _, _) {},
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('网页链接', findRichText: true));
    await tester.pumpAndSettle();

    expect(openedUrl, url);
    expect(floorOpened, 0);
  });
}
