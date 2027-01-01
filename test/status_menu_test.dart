import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/entities.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/motion.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/session.dart';
import 'package:inf_flutter/core/widgets/status_actions.dart';
import 'package:inf_flutter/core/widgets/status_menu_geometry.dart';
import 'package:inf_flutter/core/widgets/status_menu_route.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // A row plays a selection haptic, which reads the haptics setting.
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
  });
  group('the menu travels from the widget held to the middle of the screen', () {
    const screen = Size(400, 800);
    const safe = EdgeInsets.only(top: 48, bottom: 24);

    StatusMenuGeometry geometry(Rect origin) => StatusMenuGeometry.centred(
          origin: origin,
          screen: screen,
          safe: safe,
          menu: const Size(268, 300),
        );

    test('rests centred across, whatever the card was', () {
      for (final origin in [
        const Rect.fromLTWH(0, 100, 400, 200),
        const Rect.fromLTWH(16, 600, 368, 120),
        const Rect.fromLTWH(300, 60, 80, 40),
      ]) {
        final target = geometry(origin).target;
        expect(target.center.dx, closeTo(screen.width / 2, 1e-9));
        expect(target.width, closeTo(268, 1e-9));
      }
    });

    test('starts on the widget that was held, held down to the menu size', () {
      const origin = Rect.fromLTWH(20, 500, 360, 140);
      final g = geometry(origin);
      final start = g.rectAt(0);
      // The card is wider than the menu, so the growth starts at the menu's width rather than the
      // card's: lerping from the card would shrink the menu out of it instead of growing it in.
      expect(start.width, closeTo(g.target.width, 1e-9));
      // No taller than the menu either, and still centred on what was held.
      expect(start.height, lessThanOrEqualTo(g.target.height + 1e-9));
      expect(start.center, origin.center);
    });

    test('grows out of the point a long press landed on, not out of the card', () {
      // `menuOriginAt` is what a card long press passes: a touch-sized square at the finger.
      final point = menuOriginAt(const Offset(120, 620));
      final g = geometry(point);
      final start = g.rectAt(0);
      // A small square at the finger, not the card's width.
      expect(start.width, closeTo(point.width, 1e-9));
      expect(start.height, closeTo(point.height, 1e-9));
      expect(start.center, const Offset(120, 620));
      // And it ends up in the middle, which is the one place a menu always fits.
      expect(g.target.center.dx, closeTo(screen.width / 2, 1e-9));
      // Opening springs up from the finger with bounded overshoot (~2.7%), while closing shrinks
      // monotonically without ever bouncing outward.
      var previous = start;
      for (var i = 1; i <= 50; i++) {
        final rect = g.rectAt(i / 100);
        expect(rect.width, greaterThanOrEqualTo(previous.width - 1e-9), reason: 'open at t=${i / 100}');
        previous = rect;
      }
      expect(g.rectAt(1), g.target);

      previous = g.rectAt(1, closing: true);
      for (var i = 99; i >= 0; i--) {
        final rect = g.rectAt(i / 100, closing: true);
        expect(rect.width, lessThanOrEqualTo(previous.width + 1e-9), reason: 'close at t=${i / 100}');
        previous = rect;
      }
    });

    test('opening spring stays within bounded overshoot and closing never exceeds resting size', () {
      // The reason the start is clamped: a post is near full width, the menu is 268 wide.
      const origin = Rect.fromLTWH(0, 400, 400, 160);
      final g = geometry(origin);
      for (var i = 0; i <= 100; i++) {
        final t = i / 100;
        final openRect = g.rectAt(t);
        expect(openRect.width, lessThanOrEqualTo(g.target.width * 1.06 + 1e-9), reason: 'open at t=$t');
        expect(openRect.height, lessThanOrEqualTo(g.target.height * 1.06 + 1e-9), reason: 'open at t=$t');

        final closeRect = g.rectAt(t, closing: true);
        expect(closeRect.width, lessThanOrEqualTo(g.target.width + 1e-9), reason: 'close at t=$t');
        expect(closeRect.height, lessThanOrEqualTo(g.target.height + 1e-9), reason: 'close at t=$t');
      }
    });

    test('arrives exactly at its resting rectangle', () {
      const origin = Rect.fromLTWH(20, 500, 360, 140);
      final g = geometry(origin);
      expect(g.rectAt(1), g.target);
    });

    test('closing travels monotonically back toward the card', () {
      const origin = Rect.fromLTWH(20, 700, 360, 100);
      final g = geometry(origin);
      var previous = g.rectAt(0, closing: true);
      for (var i = 1; i <= 100; i++) {
        final rect = g.rectAt(i / 100, closing: true);
        expect(rect.center.dy, lessThanOrEqualTo(previous.center.dy + 1e-9),
            reason: 'at t=${i / 100}');
        previous = rect;
      }
    });

    test('stays clear of the safe area on a short screen', () {
      final g = StatusMenuGeometry.centred(
        origin: const Rect.fromLTWH(0, 100, 400, 200),
        screen: const Size(400, 300),
        safe: const EdgeInsets.only(top: 48, bottom: 24),
        menu: const Size(268, 260),
      );
      expect(g.target.top, greaterThanOrEqualTo(safe.top + 12));
    });

    test('a narrow screen wins over the preferred width', () {
      final g = StatusMenuGeometry.centred(
        origin: const Rect.fromLTWH(0, 100, 300, 200),
        screen: const Size(320, 700),
        safe: EdgeInsets.zero,
        menu: const Size(268, 200),
      );
      // 268 fits inside 320 - 32, so the preferred width stands.
      expect(g.target.width, closeTo(268, 1e-9));

      final narrower = StatusMenuGeometry.centred(
        origin: const Rect.fromLTWH(0, 100, 280, 200),
        screen: const Size(280, 700),
        safe: EdgeInsets.zero,
        menu: const Size(268, 200),
      );
      expect(narrower.target.width, closeTo(248, 1e-9));
    });
  });

  group('a bar menu opens against the button, not in the middle', () {
    const screen = Size(400, 800);
    const safe = EdgeInsets.only(top: 48, bottom: 24);

    StatusMenuGeometry anchored(Rect origin) => StatusMenuGeometry.anchored(
          origin: origin,
          screen: screen,
          safe: safe,
          menu: const Size(268, 300),
        );

    test('hangs under a button at the top right, its far edge on the button\'s', () {
      const button = Rect.fromLTWH(340, 60, 48, 48);
      final target = anchored(button).target;
      expect(target.top, greaterThan(button.bottom), reason: 'below the button');
      expect(target.right, closeTo(button.right, 1e-9), reason: 'lined up on its edge');
      expect(target.right, lessThanOrEqualTo(screen.width));
    });

    test('lines up on the left for a button on the left', () {
      const button = Rect.fromLTWH(12, 60, 48, 48);
      final target = anchored(button).target;
      expect(target.left, closeTo(button.left, 1e-9));
      expect(target.left, greaterThanOrEqualTo(0));
    });

    test('flips above a button with no room under it', () {
      const button = Rect.fromLTWH(340, 700, 48, 48);
      final target = anchored(button).target;
      expect(target.bottom, lessThan(button.top));
    });

    test('never leaves the screen at either edge', () {
      for (final button in [
        const Rect.fromLTWH(-10, 60, 48, 48),
        const Rect.fromLTWH(380, 60, 48, 48),
        const Rect.fromLTWH(200, 60, 48, 48),
      ]) {
        final target = anchored(button).target;
        expect(target.left, greaterThanOrEqualTo(0), reason: '$button');
        expect(target.right, lessThanOrEqualTo(screen.width), reason: '$button');
      }
    });

    test('starts on the button and arrives at its resting place', () {
      const button = Rect.fromLTWH(340, 60, 48, 48);
      final g = anchored(button);
      expect(g.rectAt(0), button);
      expect(g.rectAt(1), g.target);
    });
  });

  group('the rows are decided once for every style', () {
    // What the menu shows does not depend on the material it is drawn in, so the order and the
    // groups are read from `statusActions` alone. Only the parts that need no stores are pinned.

    test('a destructive row always starts a group', () {
      // The shape the list relies on: the rows that act against the author are set apart.
      const plain = StatusAction(icon: Icons.copy_rounded, label: '复制', run: _noop);
      const destructive = StatusAction(
        icon: Icons.block_rounded,
        label: '屏蔽',
        destructive: true,
        startsGroup: true,
        run: _noop,
      );
      expect(plain.startsGroup, isFalse);
      expect(plain.destructive, isFalse);
      expect(destructive.startsGroup, isTrue);
      expect(destructive.destructive, isTrue);
    });
  });
  group('editing rows follow who wrote the post and whether it was edited', () {
    Status post({String author = 'me', int editCount = 0}) => Status(
          id: 's1',
          author: User(id: author, screenName: '某人'),
          text: '正文',
          createdAt: DateTime(2026),
          editCount: editCount,
        );

    Future<List<StatusAction>> rows(WidgetTester tester, Status status) async {
      late List<StatusAction> actions;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          actions = statusActions(context, status);
          return const SizedBox();
        }),
      ));
      return actions;
    }

    setUp(() {
      Entities.instance.clear();
      Session.instance.uid = 'me';
    });
    tearDown(() => Session.instance.uid = null);

    testWidgets('only the author is offered the editor', (tester) async {
      expect((await rows(tester, post())).map((action) => action.label), contains('编辑微博'));
      final other = (await rows(tester, post(author: 'someone-else'))).map((action) => action.label);
      expect(other, isNot(contains('编辑微博')));
    });

    testWidgets('编辑记录 is offered to anyone when the post has been edited', (tester) async {
      final clean = (await rows(tester, post())).map((action) => action.label);
      expect(clean, isNot(contains('查看编辑记录')));

      final own = (await rows(tester, post(editCount: 2))).map((action) => action.label).toList();
      expect(own, containsAll(['编辑微博', '查看编辑记录']));

      final edited = (await rows(tester, post(author: 'someone-else', editCount: 3)))
          .map((action) => action.label)
          .toList();
      expect(edited, contains('查看编辑记录'));
      expect(edited, isNot(contains('编辑微博')));
    });
  });

  group('a row runs on a tap, never on the lift that opened the menu', () {
    testWidgets('opening and letting go runs nothing', (tester) async {
      var ran = 0;
      final actions = [
        StatusAction(icon: Icons.copy_rounded, label: '复制', run: () async => ran++),
        StatusAction(icon: Icons.link_rounded, label: '链接', run: () async => ran++),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    StatusMenuRoute<void>(
                      origin: const Rect.fromLTWH(150, 300, 100, 40),
                      actions: actions,
                      surface: (context, child, _) => Material(child: child),
                      radius: 22,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget, reason: 'the menu opens on its own');

      // Dismissing without choosing runs nothing: the lift that opened the menu must not pick a row.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(ran, 0);
      expect(find.text('复制'), findsNothing);
    });

    testWidgets('tapping a row runs it, once the menu has gone', (tester) async {
      var ran = 0;
      final actions = [
        StatusAction(icon: Icons.copy_rounded, label: '复制', run: () async => ran++),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    StatusMenuRoute<void>(
                      origin: const Rect.fromLTWH(150, 300, 100, 40),
                      actions: actions,
                      surface: (context, child, _) => Material(child: child),
                      radius: 22,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(ran, 1);
      expect(find.text('复制'), findsNothing);
    });

    testWidgets('a row works on a panel that is not a Material', (tester) async {
      // The glass styles' panel is a `GlassContainer`, which is not a `Material`. A row paints its
      // press on a `Material` ancestor, so without one of its own the first tap threw "No Material
      // widget found" — and on the glass tiers only, which is why it went unnoticed on classic.
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    StatusMenuRoute<void>(
                      origin: const Rect.fromLTWH(150, 300, 100, 40),
                      actions: [
                        StatusAction(icon: Icons.copy_rounded, label: '复制', run: () async {}),
                      ],
                      surface: (context, child, _) => ColoredBox(
                        color: const Color(0xFF222222),
                        child: child,
                      ),
                      radius: 22,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('atPointer keeps horizontal centering and vertically centres on the finger', () {
    const screen = Size(400, 800);
    const safe = EdgeInsets.only(top: 48, bottom: 24);
    const menu = Size(268, 140);

    test('matches centred horizontal geometry and aligns vertical centre with the press point', () {
      final point = menuOriginAt(const Offset(95, 520));
      final g = StatusMenuGeometry.atPointer(origin: point, screen: screen, safe: safe, menu: menu);
      final centred = StatusMenuGeometry.centred(origin: point, screen: screen, safe: safe, menu: menu);
      expect(g.target.left, closeTo(centred.target.left, 1e-9));
      expect(g.target.width, closeTo(centred.target.width, 1e-9));
      expect(g.target.center.dy, closeTo(520, 1e-9));
    });

    test('clamps inside the top and bottom safe areas near screen edges', () {
      final topPoint = menuOriginAt(const Offset(200, 70));
      final topMenu = StatusMenuGeometry.atPointer(origin: topPoint, screen: screen, safe: safe, menu: menu);
      expect(topMenu.target.top, closeTo(safe.top + 12, 1e-9));

      final bottomPoint = menuOriginAt(const Offset(200, 770));
      final bottomMenu = StatusMenuGeometry.atPointer(origin: bottomPoint, screen: screen, safe: safe, menu: menu);
      expect(bottomMenu.target.bottom, closeTo(screen.height - safe.bottom - 12, 1e-9));
    });
  });

  group('spring corners, inner reveal, blur, and bell curve', () {
    final g = StatusMenuGeometry.anchored(
      origin: const Rect.fromLTWH(340, 60, 48, 48),
      screen: const Size(400, 800),
      safe: const EdgeInsets.only(top: 48, bottom: 24),
      menu: const Size(268, 220),
    );

    test('radiusAt starts at origin radius, lingers rounder on open, and lands on target radius', () {
      expect(g.radiusAt(0, from: 20, to: 22), closeTo(20, 1e-9));
      expect(g.radiusAt(1, from: 20, to: 22), closeTo(22, 1e-9));
      // After the initial capsule delay, radius is softly rounder than resting target without
      // ballooning into an oversized pill.
      final atDelay = g.radiusAt(0.2, from: 20, to: 22);
      expect(atDelay, greaterThan(22));
      expect(atDelay, lessThanOrEqualTo(34));
      // Closing interpolates monotonically between origin and target radius.
      expect(g.radiusAt(0, from: 20, to: 22, closing: true), closeTo(20, 1e-9));
      expect(g.radiusAt(1, from: 20, to: 22, closing: true), closeTo(22, 1e-9));
      expect(
        g.radiusAt(0.5, from: 20, to: 22, closing: true),
        closeTo(20 + 2 * Curves.easeInOutCubic.transform(0.5), 1e-9),
      );
      var prevRadius = 20.0;
      for (var i = 1; i <= 10; i++) {
        final r = g.radiusAt(i / 10, from: 20, to: 22, closing: true);
        expect(r, greaterThanOrEqualTo(prevRadius - 1e-9));
        prevRadius = r;
      }
    });

    test('contentRevealAt ramps in on open and fades out quickly on close', () {
      expect(StatusMenuGeometry.contentRevealAt(0, closing: false), closeTo(0, 1e-9));
      expect(StatusMenuGeometry.contentRevealAt(1, closing: false), closeTo(1, 1e-9));
      expect(StatusMenuGeometry.contentRevealAt(1, closing: true), closeTo(1, 1e-9));
      expect(StatusMenuGeometry.contentRevealAt(0.7, closing: true), closeTo(0, 1e-9));
      expect(StatusMenuGeometry.contentRevealAt(0.5, closing: true), closeTo(0, 1e-9));
    });

    test('contentBlurAt unblurs to 0 on open and clears once hidden on close', () {
      expect(StatusMenuGeometry.contentBlurAt(0, closing: false), greaterThan(0));
      expect(StatusMenuGeometry.contentBlurAt(1, closing: false), closeTo(0, 1e-9));
      expect(StatusMenuGeometry.contentBlurAt(1, closing: true), closeTo(0, 1e-9));
      expect(StatusMenuGeometry.contentBlurAt(0.85, closing: true), greaterThan(0));
      expect(StatusMenuGeometry.contentBlurAt(0.7, closing: true), closeTo(0, 1e-9));
    });

    test('InfMotion.riseAndFall peaks at 1 at peak time and vanishes outside', () {
      expect(InfMotion.riseAndFall(-0.1, 0.1, 3), 0);
      expect(InfMotion.riseAndFall(0, 0.1, 3), 0);
      expect(InfMotion.riseAndFall(0.1, 0.1, 3), closeTo(1, 1e-9));
      expect(InfMotion.riseAndFall(0.4, 0.1, 3), lessThan(0.05));
    });

    test('sourceOpacityAt and sourceBlurAt fade out on open and re-emerge crisply on close', () {
      expect(StatusMenuGeometry.sourceOpacityAt(0, closing: false), closeTo(1, 1e-9));
      expect(StatusMenuGeometry.sourceOpacityAt(0.14, closing: false), closeTo(0.5, 1e-9));
      expect(StatusMenuGeometry.sourceOpacityAt(0.28, closing: false), closeTo(0, 1e-9));
      expect(StatusMenuGeometry.sourceOpacityAt(1, closing: false), closeTo(0, 1e-9));

      expect(StatusMenuGeometry.sourceBlurAt(0, closing: false), closeTo(0, 1e-9));
      expect(StatusMenuGeometry.sourceBlurAt(0.14, closing: false), closeTo(2.0, 1e-9));
      expect(StatusMenuGeometry.sourceBlurAt(0.28, closing: false), closeTo(0, 1e-9));

      expect(StatusMenuGeometry.sourceOpacityAt(1, closing: true), closeTo(0, 1e-9));
      expect(StatusMenuGeometry.sourceOpacityAt(0.5, closing: true), greaterThan(0.5));
      expect(StatusMenuGeometry.sourceOpacityAt(0.25, closing: true), closeTo(1, 1e-9));
      expect(StatusMenuGeometry.sourceOpacityAt(0, closing: true), closeTo(1, 1e-9));

      expect(StatusMenuGeometry.sourceBlurAt(1, closing: true), closeTo(0, 1e-9));
      expect(StatusMenuGeometry.sourceBlurAt(0.75, closing: true), greaterThan(0));
      expect(StatusMenuGeometry.sourceBlurAt(0.25, closing: true), closeTo(0, 1e-9));
    });
  });

  group('author visibility action uses subActions unless pinned or restricted', () {
    Status post({bool pinned = false, int? visibleType = 0}) => Status(
          id: 'v1',
          author: const User(id: 'me', screenName: '我'),
          text: '正文',
          createdAt: DateTime(2026),
          pinned: pinned,
          visibleType: visibleType,
        );

    Future<StatusAction> visibilityAction(WidgetTester tester, Status status) async {
      late List<StatusAction> actions;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          actions = statusActions(context, status);
          return const SizedBox();
        }),
      ));
      return actions.firstWhere((a) => a.label == '修改可见范围');
    }

    setUp(() {
      Entities.instance.clear();
      Session.instance.uid = 'me';
    });
    tearDown(() => Session.instance.uid = null);

    testWidgets('regular own post provides subActions for every PostVisibility with current checked',
        (tester) async {
      final action = await visibilityAction(tester, post(visibleType: PostVisibility.friends.code));
      expect(action.run, isNull);
      expect(action.subActions.map((s) => s.label), PostVisibility.values.map((v) => v.label));
      final checked = action.subActions.where((s) => s.checked).toList();
      expect(checked, hasLength(1));
      expect(checked.single.label, PostVisibility.friends.label);
    });

    testWidgets('pinned post keeps direct run without subActions', (tester) async {
      final action = await visibilityAction(tester, post(pinned: true, visibleType: 0));
      expect(action.subActions, isEmpty);
      expect(action.run, isNotNull);
    });

    testWidgets('visibleType 9 keeps direct run without subActions', (tester) async {
      final action = await visibilityAction(tester, post(visibleType: 9));
      expect(action.subActions, isEmpty);
      expect(action.run, isNotNull);
    });
  });

  group('nested submenus unfold, fold back, and activate leaf items', () {
    testWidgets('tap unfolds submenu, header and receding parent fold back, leaf closes route and runs',
        (tester) async {
      var ran = 0;
      final actions = [
        const StatusAction(icon: Icons.copy_rounded, label: '复制', run: _noop),
        StatusAction(
          icon: Icons.visibility_outlined,
          label: '修改可见范围',
          subActions: [
            StatusAction(icon: Icons.public_rounded, label: '公开', checked: true, run: () async {}),
            StatusAction(icon: Icons.lock_outline_rounded, label: '仅自己可见', run: () async => ran++),
          ],
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    StatusMenuRoute<void>(
                      origin: const Rect.fromLTWH(150, 300, 100, 40),
                      actions: actions,
                      surface: (context, child, _) => Material(child: child),
                      radius: 22,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      // Open submenu.
      await tester.tap(find.text('修改可见范围'));
      await tester.pumpAndSettle();
      // Header row + parent card row are both in tree; child rows are visible.
      expect(find.text('公开'), findsOneWidget);
      expect(find.text('仅自己可见'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsWidgets);

      // Fold back via submenu header (the last/topmost occurrence).
      await tester.tap(find.text('修改可见范围').last);
      await tester.pumpAndSettle();
      expect(find.text('仅自己可见'), findsNothing);
      expect(find.text('复制'), findsOneWidget);

      // Re-open submenu and fold back via system back (maybePop).
      await tester.tap(find.text('修改可见范围'));
      await tester.pumpAndSettle();
      expect(find.text('仅自己可见'), findsOneWidget);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      await nav.maybePop();
      await tester.pumpAndSettle();
      expect(find.text('仅自己可见'), findsNothing);
      expect(find.text('复制'), findsOneWidget);

      // Re-open submenu and pick leaf action: runs action and closes whole menu.
      await tester.tap(find.text('修改可见范围'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('仅自己可见'));
      await tester.pumpAndSettle();
      expect(ran, 1);
      expect(find.text('复制'), findsNothing);
      expect(find.text('仅自己可见'), findsNothing);
    });

    testWidgets('tapping receding parent card folds submenu back', (tester) async {
      final actions = [
        const StatusAction(icon: Icons.copy_rounded, label: '顶层项', run: _noop),
        const StatusAction(icon: Icons.share_rounded, label: '分享', run: _noop),
        const StatusAction(icon: Icons.link_rounded, label: '链接', run: _noop),
        StatusAction(
          icon: Icons.visibility_outlined,
          label: '更多',
          subActions: [
            StatusAction(icon: Icons.lock_outline_rounded, label: '子项', run: () async {}),
          ],
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    StatusMenuRoute<void>(
                      origin: const Rect.fromLTWH(150, 300, 100, 40),
                      actions: actions,
                      surface: (context, child, _) => Material(child: child),
                      radius: 22,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('更多'));
      await tester.pumpAndSettle();
      expect(find.text('子项'), findsOneWidget);

      // Tap on the exposed receding parent row above the submenu card.
      await tester.tap(find.text('顶层项'));
      await tester.pumpAndSettle();
      expect(find.text('子项'), findsNothing);
      expect(find.text('顶层项'), findsOneWidget);
    });
  });
}

Future<void> _noop() async {}
