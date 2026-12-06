import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:inf_flutter/core/widgets/surface_card_route.dart';

/// How a typed-in panel travels: always rising from the bottom edge of the available room (above
/// the keyboard or screen foot) and retracting straight back down to the bottom on exit, never
/// flying back to whichever button or comment row opened it.
void main() {
  Rect rest({required Size room, required double width, required double height, required double safeTop}) {
    final left = (room.width - width) / 2;
    final top = (room.height - height).clamp(safeTop + 8, room.height);
    return Rect.fromLTWH(left, top, width, height);
  }

  test('the resting panel is centred across the room', () {
    final rect = rest(room: const Size(400, 800), width: 368, height: 300, safeTop: 44);
    expect(rect.center.dx, closeTo(200, 0.001));
    expect(rect.left, closeTo(16, 0.001));
  });

  test('the resting panel sits against the bottom, so the keyboard decides its height', () {
    final withoutKeyboard = rest(room: const Size(400, 800), width: 368, height: 300, safeTop: 44);
    expect(withoutKeyboard.bottom, closeTo(800, 0.001));
    final withKeyboard = rest(room: const Size(400, 500), width: 368, height: 300, safeTop: 44);
    expect(withKeyboard.bottom, closeTo(500, 0.001));
  });

  test('a panel taller than the room stops under the status bar instead of going off the top', () {
    final rect = rest(room: const Size(400, 500), width: 368, height: 620, safeTop: 44);
    expect(rect.top, closeTo(52, 0.001));
    expect(rect.top, greaterThanOrEqualTo(44));
  });

  test('the panel is the full width of a phone, and keeps a margin only on a wide window', () {
    expect(panelWidthFor(const Size(347, 700)), closeTo(347, 0.001));
    expect(panelWidthFor(const Size(1024, 700)), closeTo(560, 0.001));
  });

  testWidgets('a panel rises from the bottom edge even when opened from a button near the top', (tester) async {
    const key = ValueKey('anchor');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (outer) => Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 60),
                child: SizedBox(
                  key: key,
                  width: 120,
                  height: 36,
                  child: FilledButton(
                    onPressed: () => showSurfaceCard<void>(
                      outer,
                      anchor: tester.element(find.byKey(key)),
                      builder: (context) => const SizedBox(height: 200, child: Text('panel')),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final screen = tester.getRect(find.byType(Scaffold));
    final anchor = tester.getRect(find.byKey(key));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final firstFrame = tester.getRect(find.byKey(const ValueKey('surface-card-window')));
    // Anchored at the bottom edge of the screen, far below the tapped top button.
    expect(firstFrame.bottom, closeTo(screen.bottom, 1));
    expect(firstFrame.top, greaterThan(anchor.bottom + 100));

    await tester.pumpAndSettle();
    final landed = tester.getRect(find.byKey(const ValueKey('surface-card-window')));
    expect(landed.bottom, closeTo(screen.bottom, 1));
    expect(landed.height, closeTo(200, 1));
    expect(landed.left, greaterThanOrEqualTo(screen.left));
    expect(landed.right, lessThanOrEqualTo(screen.right + 0.001));
  });

  testWidgets('opening keeps target width constant and rises smoothly from bottom', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (outer) => Center(
              child: SizedBox(
                key: const ValueKey('anchor'),
                width: 120,
                height: 30,
                child: FilledButton(
                  onPressed: () => showSurfaceCard<void>(
                    outer,
                    anchor: tester.element(find.byKey(const ValueKey('anchor'))),
                    builder: (context) => const SizedBox(
                      height: 260,
                      child: Text('panel', key: ValueKey('panel')),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final screen = tester.getRect(find.byType(Scaffold));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final window = find.byKey(const ValueKey('surface-card-window'));
    final early = tester.getRect(window);

    await tester.pump(const Duration(milliseconds: 120));
    final middle = tester.getRect(window);

    await tester.pumpAndSettle();
    final settled = tester.getRect(window);

    expect(early.width, closeTo(settled.width, 0.5));
    expect(middle.width, closeTo(settled.width, 0.5));
    expect(early.bottom, closeTo(screen.bottom, 1));
    expect(middle.bottom, closeTo(screen.bottom, 1));
    expect(middle.height, greaterThan(early.height));
    expect(settled.height, greaterThanOrEqualTo(middle.height));
  });

  testWidgets('closing retracts straight down to the bottom edge, not to the tapped button', (tester) async {
    const key = ValueKey('anchor');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (outer) => Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: SizedBox(
                  key: key,
                  width: 100,
                  height: 36,
                  child: FilledButton(
                    onPressed: () => showSurfaceCard<void>(
                      outer,
                      anchor: tester.element(find.byKey(key)),
                      builder: (context) => const SizedBox(height: 200, child: Text('panel')),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final screen = tester.getRect(find.byType(Scaffold));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final settled = tester.getRect(find.byKey(const ValueKey('surface-card-window')));
    expect(find.text('panel'), findsOneWidget);

    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final closing = tester.getRect(find.byKey(const ValueKey('surface-card-window')));
    expect(closing.bottom, closeTo(screen.bottom, 1));
    expect(closing.width, closeTo(settled.width, 0.5));
    expect(closing.height, lessThan(settled.height));

    await tester.pumpAndSettle();
    expect(find.text('panel'), findsNothing);
  });

  testWidgets('foldToAnchor expands from and folds back into the comment input pill', (tester) async {
    const key = ValueKey('comment-bar-pill');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (outer) => Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 120, 18),
                child: SizedBox(
                  key: key,
                  height: 40,
                  child: FilledButton(
                    onPressed: () => showSurfaceCard<void>(
                      outer,
                      anchor: tester.element(find.byKey(key)),
                      foldToAnchor: true,
                      originRadius: 20,
                      builder: (context) => const SizedBox(height: 220, child: Text('panel')),
                    ),
                    child: const Text('说点什么...'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final screen = tester.getRect(find.byType(Scaffold));
    final pill = tester.getRect(find.byKey(key));
    await tester.tap(find.text('说点什么...'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final early = tester.getRect(find.byKey(const ValueKey('surface-card-window')));
    // Early opening frame starts near the pill's width and bottom position, not the settled panel width.
    expect(early.width, lessThan(panelWidthFor(screen.size) - 20));
    expect((early.bottom - pill.bottom).abs(), lessThan(20));

    await tester.pumpAndSettle();
    final settled = tester.getRect(find.byKey(const ValueKey('surface-card-window')));
    expect(settled.width, closeTo(panelWidthFor(screen.size), 1));

    // Tap scrim to close: panel narrows and lifts its bottom edge toward the pill instead of dropping off-screen.
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));
    final closing = tester.getRect(find.byKey(const ValueKey('surface-card-window')));
    expect(closing.width, lessThan(settled.width - 10));
    expect(closing.width, greaterThanOrEqualTo(pill.width - 1));
    expect(closing.bottom, lessThan(settled.bottom));

    await tester.pumpAndSettle();
    expect(find.text('panel'), findsNothing);
  });
}
