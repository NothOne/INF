import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/widgets/popup_anchor.dart';
import 'package:inf_flutter/core/widgets/status_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
  });

  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [child],
          ),
          body: const SizedBox.expand(),
        ),
      );

  testWidgets('tap opens menu and keeps it open until an item is tapped', (tester) async {
    String? picked;
    await tester.pumpWidget(
      wrap(
        InfPopupAnchor<String>(
          onSelected: (value) => picked = value,
          actionsBuilder: (_) => const [
            StatusAction(label: 'Alpha', returns: 'a'),
            StatusAction(label: 'Beta', returns: 'b', checked: true),
          ],
          targetBuilder: (_, open) => IconButton(
            onPressed: open,
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(picked, isNull);

    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();

    expect(picked, 'a');
    expect(find.text('Alpha'), findsNothing);
  });

  testWidgets('press-and-drag selects and activates the row under the finger on release', (tester) async {
    String? picked;
    await tester.pumpWidget(
      wrap(
        InfPopupAnchor<String>(
          onSelected: (value) => picked = value,
          actionsBuilder: (_) => const [
            StatusAction(label: 'First', returns: 'first'),
            StatusAction(label: 'Second', returns: 'second'),
          ],
          targetBuilder: (_, open) => IconButton(
            onPressed: open,
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(tester.getCenter(find.byIcon(Icons.more_horiz_rounded)));
    await tester.pumpAndSettle();

    final secondCenter = tester.getCenter(find.text('Second'));
    await gesture.moveTo(secondCenter);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(picked, 'second');
    expect(find.text('Second'), findsNothing);
  });

  testWidgets('InfPopupAnchorState.open triggers programmatically and calls onOpened', (tester) async {
    final key = GlobalKey<InfPopupAnchorState<String>>();
    var opened = 0;

    await tester.pumpWidget(
      wrap(
        InfPopupAnchor<String>(
          key: key,
          onOpened: () => opened++,
          actionsBuilder: (_) => const [
            StatusAction(label: 'Item', returns: 'item'),
          ],
          targetBuilder: (_, _) => const SizedBox(width: 48, height: 48, child: Text('Anchor')),
        ),
      ),
    );

    key.currentState!.open();
    await tester.pumpAndSettle();

    expect(opened, 1);
    expect(find.text('Item'), findsOneWidget);
  });

  testWidgets('disabled anchor ignores taps and presses', (tester) async {
    var opened = 0;

    await tester.pumpWidget(
      wrap(
        InfPopupAnchor<String>(
          enabled: false,
          onOpened: () => opened++,
          actionsBuilder: (_) => const [
            StatusAction(label: 'Hidden', returns: 'hidden'),
          ],
          targetBuilder: (_, open) => IconButton(
            onPressed: open,
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();

    expect(opened, 0);
    expect(find.text('Hidden'), findsNothing);
  });

  testWidgets('secondary mouse button press does not open menu', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      wrap(
        InfPopupAnchor<String>(
          onOpened: () => opened++,
          actionsBuilder: (_) => const [
            StatusAction(label: 'Item', returns: 'item'),
          ],
          targetBuilder: (_, open) => IconButton(
            onPressed: open,
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.more_horiz_rounded)),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(opened, 0);
    expect(find.text('Item'), findsNothing);
  });

  testWidgets('InfPopupValueText transitions to the new text', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: InfPopupValueText('1.0×'),
          ),
        ),
      ),
    );

    expect(find.text('1.0×'), findsOneWidget);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: InfPopupValueText('2.0×'),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(find.text('2.0×'), findsOneWidget);
    expect(find.text('1.0×'), findsNothing);
  });

  testWidgets('source button stays visible at opacity 1 after open and dismiss', (tester) async {
    await tester.pumpWidget(
      wrap(
        InfPopupAnchor<String>(
          actionsBuilder: (_) => const [
            StatusAction(label: 'Alpha', returns: 'a'),
          ],
          targetBuilder: (_, open) => IconButton(
            onPressed: open,
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ),
      ),
    );

    final opacityFinder = find.ancestor(
      of: find.byIcon(Icons.more_horiz_rounded),
      matching: find.byType(Opacity),
    );
    expect(tester.widget<Opacity>(opacityFinder.first).opacity, 1.0);

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);

    await tester.tapAt(const Offset(10, 200));
    await tester.pumpAndSettle();

    expect(find.text('Alpha'), findsNothing);
    expect(tester.widget<Opacity>(opacityFinder.first).opacity, 1.0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('drag-to-select dwell opens submenu after 400ms and keeps it open on release',
      (tester) async {
    String? picked;
    await tester.pumpWidget(
      wrap(
        InfPopupAnchor<String>(
          onSelected: (value) => picked = value,
          actionsBuilder: (_) => const [
            StatusAction(label: 'Plain', returns: 'plain'),
            StatusAction(
              label: 'Nested',
              subActions: [
                StatusAction(label: 'Child A', returns: 'child_a'),
                StatusAction(label: 'Child B', returns: 'child_b'),
              ],
            ),
          ],
          targetBuilder: (_, open) => IconButton(
            onPressed: open,
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ),
      ),
    );

    final gesture =
        await tester.startGesture(tester.getCenter(find.byIcon(Icons.more_horiz_rounded)));
    await tester.pumpAndSettle();

    final nestedCenter = tester.getCenter(find.text('Nested'));
    await gesture.moveTo(nestedCenter);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Child A'), findsNothing, reason: 'should not open before 400ms dwell');

    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('Child A'), findsOneWidget);

    // Releasing immediately on the header that appeared under the finger leaves the submenu open.
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('Child A'), findsOneWidget);
    expect(picked, isNull);

    await tester.tap(find.text('Child B'));
    await tester.pumpAndSettle();
    expect(picked, 'child_b');
    expect(find.text('Child B'), findsNothing);
  });
}
