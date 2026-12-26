import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/comment_store.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/parse.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/share.dart';
import 'package:inf_flutter/core/widgets/comment_sheet.dart';
import 'package:inf_flutter/core/widgets/copy_text_page.dart';
import 'package:inf_flutter/features/media/video_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status({
  required String id,
  required String authorName,
  required String text,
  Status? repostOf,
}) =>
    Status(
      id: id,
      author: User(id: 'u-$id', screenName: authorName),
      text: text,
      createdAt: DateTime(2026),
      repostOf: repostOf,
    );

void main() {
  group('VideoSpeedBoostController', () {
    testWidgets('slide down while holding locks 2x and slide down again unlocks', (tester) async {
      final ctrl = VideoSpeedBoostController();
      addTearDown(ctrl.dispose);

      expect(ctrl.pill, isNull);
      expect(ctrl.start(), 2.0);
      expect(ctrl.pill?.label, contains('下滑锁定'));

      expect(ctrl.update(20), isFalse);
      expect(ctrl.armed, isFalse);

      expect(ctrl.update(60), isTrue);
      expect(ctrl.armed, isTrue);
      expect(ctrl.pill?.label, contains('松手锁定'));

      final lockedEnd = ctrl.end(baseSpeed: 1.25);
      expect(lockedEnd, (speed: 2.0, toggled: true));
      expect(ctrl.locked, isTrue);
      expect(ctrl.pill?.label, '已锁定 2×');

      await tester.pump(const Duration(milliseconds: 1500));
      expect(ctrl.pill?.label, '2× 已锁定');

      // Holding again without sliding keeps the lock.
      expect(ctrl.start(), 2.0);
      expect(ctrl.pill?.label, contains('下滑解除'));
      expect(ctrl.end(baseSpeed: 1.25), (speed: 2.0, toggled: false));
      expect(ctrl.locked, isTrue);

      // Sliding down past threshold while locked unlocks on release.
      ctrl.start();
      expect(ctrl.update(64), isTrue);
      expect(ctrl.pill?.label, contains('松手解除'));
      expect(ctrl.end(baseSpeed: 1.25), (speed: 1.25, toggled: true));
      expect(ctrl.locked, isFalse);
      expect(ctrl.pill?.label, '已解除锁定');

      await tester.pump(const Duration(milliseconds: 1500));
      expect(ctrl.pill, isNull);
    });

    test('cancel restores speed without toggling lock', () {
      final ctrl = VideoSpeedBoostController();
      addTearDown(ctrl.dispose);
      ctrl.start();
      ctrl.update(80);
      expect(ctrl.cancel(baseSpeed: 1.0), 1.0);
      expect(ctrl.locked, isFalse);
      expect(ctrl.pill, isNull);
    });
  });

  group('statusRepostText', () {
    test('returns null for original posts or placeholder repost text', () {
      final original = _status(id: '1', authorName: '甲', text: '原博内容');
      expect(statusRepostText(original), isNull);

      final emptyRepost = _status(id: '2', authorName: '乙', text: '  ', repostOf: original);
      expect(statusRepostText(emptyRepost), isNull);

      final plainRepost = _status(id: '3', authorName: '乙', text: '转发微博', repostOf: original);
      expect(statusRepostText(plainRepost), isNull);
    });

    test('preserves intermediate forwarding chain when reposting a repost', () {
      final original = _status(id: '1', authorName: '甲', text: '原博内容');
      final middle = _status(
        id: '2',
        authorName: '乙',
        text: '说得对 //@丙:上一层评论',
        repostOf: original,
      );
      expect(statusRepostText(middle), '//@乙:说得对 //@丙:上一层评论');
      expect(statusRepostText(middle, fullText: '完整长文 //@丙:上一层评论'), '//@乙:完整长文 //@丙:上一层评论');
    });
  });

  group('parseNotifications floor routing', () {
    test('extracts rootCommentId and targetStatus for comment and @comment replies', () {
      final items = parseNotifications({
        'data': [
          {
            'id': '2001',
            'created_at': 'Sat Dec 26 20:00:00 +0800 2026',
            'text': '回复你一下',
            'rootid': '1001',
            'user': {'id': 'u2', 'screen_name': '乙方'},
            'status': {
              'id': '9001',
              'text': '原博内容',
              'user': {'id': 'u1', 'screen_name': '甲方'},
            },
          },
          {
            'id': '2002',
            'created_at': 'Sat Dec 26 20:01:00 +0800 2026',
            'text': '顶层评论',
            'rootid': '0',
            'user': {'id': 'u3', 'screen_name': '丙方'},
            'status': {
              'id': '9002',
              'text': '另一条原博',
              'user': {'id': 'u1', 'screen_name': '甲方'},
            },
          },
        ],
      }, NotificationKind.comment);

      expect(items, hasLength(2));
      expect(items[0].isFloorReply, isTrue);
      expect(items[0].rootCommentId, '1001');
      expect(items[0].commentId, '2001');
      expect(items[0].targetStatus?.id, '9001');

      expect(items[1].isFloorReply, isFalse);
      expect(items[1].rootCommentId, isNull);
      expect(items[1].commentId, '2002');

      final mentionItems = parseNotifications({
        'data': [
          {
            'id': '3002',
            'created_at': 'Sat Dec 26 20:02:00 +0800 2026',
            'text': '@我 看看这个',
            'reply_comment': {'id': '3001', 'rootid': '3000'},
            'user': {'id': 'u4', 'screen_name': '丁方'},
            'status': {
              'id': '9003',
              'text': '微博正文',
              'user': {'id': 'u1', 'screen_name': '甲方'},
            },
          },
        ],
      }, NotificationKind.mentionInComment);

      expect(mentionItems, hasLength(1));
      expect(mentionItems.first.isFloorReply, isTrue);
      expect(mentionItems.first.rootCommentId, '3000');
      expect(mentionItems.first.commentId, '3002');
    });
  });

  group('CopyTextPage', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.instance.init();
    });

    testWidgets('shows selectable text and 复制全文 button that copies full text', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: CopyTextPage(text: '这是一段可以自由划选复制的正文内容。', title: '复制正文'),
        ),
      );

      expect(find.byType(SelectableText), findsOneWidget);
      final selectable = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(selectable.textAlign, TextAlign.center);
      final center = tester.getCenter(find.byType(SelectableText));
      expect(center.dx, closeTo(400, 1.0));
      expect(center.dy, closeTo(300, 60.0));
      expect(find.text('复制全文'), findsOneWidget);
      expect(find.text('复制选中'), findsNothing);

      await tester.tap(find.text('复制全文'));
      await tester.pump();
      expect(copied, '这是一段可以自由划选复制的正文内容。');
    });
  });

  group('Comment drafts', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.instance.init();
      CommentStore.instance.reset();
    });

    test('isolates post and reply drafts, persists in Prefs, and clears on reset', () {
      CommentStore.instance.saveDraft(statusId: 's1', text: '顶层评论草稿');
      CommentStore.instance.saveDraft(statusId: 's1', commentId: 'c1', rootId: 'r1', text: '楼中楼回复草稿');

      expect(CommentStore.instance.draftFor(statusId: 's1'), '顶层评论草稿');
      expect(CommentStore.instance.draftFor(statusId: 's1', commentId: 'c1', rootId: 'r1'), '楼中楼回复草稿');
      expect(CommentStore.instance.draftFor(statusId: 's2'), isNull);
      expect(Prefs.instance.commentDrafts, hasLength(2));

      CommentStore.instance.saveDraft(statusId: 's1', text: '   ');
      expect(CommentStore.instance.draftFor(statusId: 's1'), isNull);
      expect(Prefs.instance.commentDrafts, hasLength(1));

      CommentStore.instance.reset();
      expect(CommentStore.instance.draftFor(statusId: 's1', commentId: 'c1', rootId: 'r1'), isNull);
      expect(Prefs.instance.commentDrafts, isEmpty);
    });

    testWidgets('CommentSheet preserves unsent text across close and reopen', (tester) async {
      final status = _status(id: 'draft-post', authorName: '甲', text: '原博');
      Widget host() => MaterialApp(
            home: Scaffold(
              body: CommentSheet(status: status, onSent: () {}),
            ),
          );

      await tester.pumpWidget(host());
      await tester.enterText(find.byType(TextField), '还没发出的评论草稿');
      await tester.pump();

      // Dismiss and reopen.
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
      await tester.pumpWidget(host());
      await tester.pump();

      expect(find.text('还没发出的评论草稿'), findsOneWidget);
      expect(find.text('已恢复草稿'), findsOneWidget);
      expect(find.text('清除'), findsOneWidget);

      await tester.tap(find.text('清除'));
      await tester.pump();
      expect(CommentStore.instance.draftFor(statusId: 'draft-post'), isNull);
      expect(find.text('已恢复草稿'), findsNothing);
    });
  });
}
