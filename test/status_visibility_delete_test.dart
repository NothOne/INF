import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/api.dart';
import 'package:inf_flutter/core/comment_store.dart';
import 'package:inf_flutter/core/entities.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/status_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(String id, {int? visibleType, int commentsCount = 5}) => Status(
      id: id,
      author: const User(id: 'u1', screenName: 'Me'),
      text: 'hello',
      createdAt: DateTime(2026, 12, 12),
      commentsCount: commentsCount,
      visibleType: visibleType,
    );

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
  });

  setUp(() {
    Entities.instance.clear();
    StatusStore.instance.reset();
    CommentStore.instance.reset();
  });

  test('buildWeiboComModifyVisibleFields maps friends (6) to 2 and other visibilities accurately', () {
    expect(
      buildWeiboComModifyVisibleFields(statusId: '100', visibility: PostVisibility.public),
      {'ids': '100', 'visible': '0'},
    );
    expect(
      buildWeiboComModifyVisibleFields(statusId: '100', visibility: PostVisibility.self),
      {'ids': '100', 'visible': '1'},
    );
    expect(
      buildWeiboComModifyVisibleFields(statusId: '100', visibility: PostVisibility.friends),
      {'ids': '100', 'visible': '2'},
    );
    expect(
      buildWeiboComModifyVisibleFields(statusId: '100', visibility: PostVisibility.fans),
      {'ids': '100', 'visible': '10'},
    );
  });

  test('visibilityLabelOf covers editable and read-only Weibo visible.type codes', () {
    expect(visibilityLabelOf(0), '公开');
    expect(visibilityLabelOf(1), '仅自己可见');
    expect(visibilityLabelOf(3), '指定分组可见');
    expect(visibilityLabelOf(6), '好友圈');
    expect(visibilityLabelOf(9), '仅会员可见');
    expect(visibilityLabelOf(10), '粉丝可见');
    expect(visibilityLabelOf(null), isNull);
  });

  test('StatusStore.updateVisibility updates Entities and wakes scoped listeners', () {
    final s = _status('s1', visibleType: 0);
    StatusStore.instance.remember(s);

    var wakes = 0;
    final listener = StatusStore.instance.of(['s1']);
    void onWake() => wakes++;
    listener.addListener(onWake);
    addTearDown(() => listener.removeListener(onWake));

    StatusStore.instance.updateVisibility(s, PostVisibility.self.code);
    expect(wakes, 1);
    expect(StatusStore.instance.apply(s).visibleType, 1);
    expect(Entities.instance.status('s1')?.visibleType, 1);
  });

  test('StatusStore.markDeleted removes from Entities, bumps deletedRevision, and clears on reset', () {
    final s = _status('s-del');
    StatusStore.instance.remember(s);
    final revBefore = StatusStore.instance.deletedRevision.value;

    StatusStore.instance.markDeleted('s-del');
    expect(StatusStore.instance.isDeleted('s-del'), isTrue);
    expect(Entities.instance.status('s-del'), isNull);
    expect(StatusStore.instance.deletedRevision.value, revBefore + 1);

    StatusStore.instance.reset();
    expect(StatusStore.instance.isDeleted('s-del'), isFalse);
  });

  test('StatusStore.addComment supports negative deltas when a comment is deleted', () {
    final s = _status('s-cnt', commentsCount: 3);
    StatusStore.instance.remember(s);

    StatusStore.instance.addComment(s, by: -1);
    expect(StatusStore.instance.apply(s).commentsCount, 2);

    // Server refresh confirming the decremented count does not subtract twice.
    StatusStore.instance.remember(s.copyWith(commentsCount: 2));
    expect(StatusStore.instance.apply(s).commentsCount, 2);

    // Clamps cleanly at 0.
    final zero = _status('s-zero', commentsCount: 0);
    StatusStore.instance.remember(zero);
    StatusStore.instance.addComment(zero, by: -1);
    expect(StatusStore.instance.apply(zero).commentsCount, 0);
  });

  test('CommentStore.markDeleted hides both loaded and pending comments/replies', () {
    final c = Comment(
      id: 'c1',
      statusId: 's1',
      author: const User(id: 'u1', screenName: 'Me'),
      text: 'hi',
      createdAt: DateTime(2026, 12, 12),
    );
    CommentStore.instance.addPosted('s1', c);
    expect(CommentStore.instance.pendingFor('s1'), hasLength(1));

    CommentStore.instance.markDeleted('c1', statusId: 's1');
    expect(CommentStore.instance.isDeleted('c1'), isTrue);
    expect(CommentStore.instance.pendingFor('s1'), isEmpty);

    CommentStore.instance.reset();
    expect(CommentStore.instance.isDeleted('c1'), isFalse);
  });
}
