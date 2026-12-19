import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/widgets/common.dart';
import 'package:inf_flutter/core/widgets/refresh.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Detail-page shape: a scrolling header directly over a list (inner depth 1).
Widget nestedHarness({
  required Future<Object?> Function() onRefresh,
  ScrollNotificationPredicate? predicate,
}) {
  return MaterialApp(
    home: Scaffold(
      body: InfRefreshIndicator(
        onRefresh: onRefresh,
        notificationPredicate: predicate ?? defaultScrollNotificationPredicate,
        child: NestedScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          headerSliverBuilder: (context, _) => const [
            SliverToBoxAdapter(child: SizedBox(height: 220, child: Center(child: Text('header')))),
          ],
          body: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: 40,
            itemBuilder: (context, index) => SizedBox(height: 48, child: Text('row-$index')),
          ),
        ),
      ),
    ),
  );
}

/// Profile / hot-topic shape: NestedScrollView → TabBarView (depth 1) → inner list (depth 2).
Widget tabbedNestedHarness({
  required Future<Object?> Function() onRefresh,
}) {
  return MaterialApp(
    home: DefaultTabController(
      length: 2,
      child: Scaffold(
        body: InfRefreshIndicator(
          onRefresh: onRefresh,
          notificationPredicate: nestedScrollRefreshPredicate,
          child: NestedScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            headerSliverBuilder: (context, _) => const [
              SliverToBoxAdapter(child: SizedBox(height: 200, child: Center(child: Text('profile-header')))),
            ],
            body: TabBarView(
              children: [
                ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: 40,
                  itemBuilder: (context, index) => SizedBox(height: 48, child: Text('tab0-$index')),
                ),
                ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: 40,
                  itemBuilder: (context, index) => SizedBox(height: 48, child: Text('tab1-$index')),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
  });

  test('commitDistance caps at min(120dp, 20% viewport)', () {
    expect(InfRefreshIndicator.commitDistance(800), 120.0);
    expect(InfRefreshIndicator.commitDistance(600), 120.0);
    expect(InfRefreshIndicator.commitDistance(500), 100.0);
    expect(InfRefreshIndicator.commitDistance(400), 80.0);
  });

  testWidgets('standard list commits at min(120dp, 20%) and ignores shorter drags', (tester) async {
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InfRefreshIndicator(
            onRefresh: () async {
              refreshes++;
              return true;
            },
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: 40,
              itemBuilder: (context, index) => SizedBox(height: 48, child: Text('item-$index')),
            ),
          ),
        ),
      ),
    );

    // Default test viewport is 800x600 -> commitDistance = min(120, 120) = 120dp.
    await tester.drag(find.byType(ListView), const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(refreshes, 0);

    await tester.drag(find.byType(ListView), const Offset(0, 140));
    await tester.pumpAndSettle();
    expect(refreshes, 1);
  });

  testWidgets('a pull on the inner list refreshes once the predicate accepts its depth', (tester) async {
    var refreshes = 0;
    await tester.pumpWidget(nestedHarness(
      onRefresh: () async {
        refreshes++;
        return true;
      },
      predicate: nestedScrollRefreshPredicate,
    ));

    await tester.drag(find.byType(ListView), const Offset(0, 160));
    await tester.pumpAndSettle();

    expect(refreshes, 1);
  });

  testWidgets('pulling the NestedScrollView header itself also refreshes', (tester) async {
    var refreshes = 0;
    await tester.pumpWidget(nestedHarness(
      onRefresh: () async {
        refreshes++;
        return true;
      },
      predicate: nestedScrollRefreshPredicate,
    ));

    await tester.drag(find.text('header'), const Offset(0, 160));
    await tester.pumpAndSettle();

    expect(refreshes, 1);
  });

  testWidgets('the depth-0 default predicate misses the inner list', (tester) async {
    var refreshes = 0;
    await tester.pumpWidget(nestedHarness(
      onRefresh: () async {
        refreshes++;
        return true;
      },
    ));

    await tester.drag(find.byType(ListView), const Offset(0, 200));
    await tester.pumpAndSettle();

    expect(refreshes, 0);
  });

  testWidgets('NestedScrollView with TabBarView (depth 2) refreshes from top and after pulling back to top', (tester) async {
    var refreshes = 0;
    await tester.pumpWidget(tabbedNestedHarness(
      onRefresh: () async {
        refreshes++;
        return true;
      },
    ));

    // Direct pull on the depth-2 inner list inside TabBarView.
    await tester.drag(find.byType(ListView), const Offset(0, 160));
    await tester.pumpAndSettle();
    expect(refreshes, 1);

    // Scroll down into the header, then pull back to the top without overscrolling past threshold.
    await tester.drag(find.byType(ListView), const Offset(0, -160));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 160));
    await tester.pumpAndSettle();
    expect(refreshes, 1);

    // Scroll slightly down, then pull past the top in one continuous stroke.
    await tester.drag(find.byType(ListView), const Offset(0, -80));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 240));
    await tester.pumpAndSettle();
    expect(refreshes, 2);

    // Swiping horizontally between tabs must never trigger a pull-to-refresh.
    await tester.drag(find.byType(TabBarView), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(refreshes, 2);
  });

  testWidgets('a tall header does not shorten the pull the detail page needs', (tester) async {
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InfRefreshIndicator(
            onRefresh: () async {
              refreshes++;
              return true;
            },
            notificationPredicate: nestedScrollRefreshPredicate,
            child: NestedScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              headerSliverBuilder: (context, _) => const [
                SliverToBoxAdapter(child: SizedBox(height: 300)),
              ],
              body: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: 20,
                itemBuilder: (context, index) => SizedBox(height: 48, child: Text('row-$index')),
              ),
            ),
          ),
        ),
      ),
    );

    // The inner list's own viewport is 600 - 300 = 300, which used to make the commit 60dp while
    // the home list needed 120dp for the same gesture.
    await tester.drag(find.byType(ListView), const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(refreshes, 0);

    await tester.drag(find.byType(ListView), const Offset(0, 140));
    await tester.pumpAndSettle();
    expect(refreshes, 1);
  });

  testWidgets('programmatic show() triggers onRefresh and false shows error feedback', (tester) async {
    final key = GlobalKey<InfRefreshIndicatorState>();
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InfRefreshIndicator(
            key: key,
            onRefresh: () async {
              refreshes++;
              return false;
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [SizedBox(height: 100)],
            ),
          ),
        ),
      ),
    );

    final future = key.currentState!.show();
    await tester.pumpAndSettle();
    await future;

    expect(refreshes, 1);
    expect(find.text('刷新失败'), findsOneWidget);
  });

  testWidgets('scrolling up in a deep KeepAlive tab does not trigger refresh from hidden tabs at top', (tester) async {
    var refreshes = 0;
    var locked = false;
    late TabController controller;
    final outer = ScrollController();

    await tester.pumpWidget(
      MaterialApp(
        home: _LockedProfileHarness(
          outer: outer,
          locked: () => locked,
          onController: (c) => controller = c,
          onRefresh: () async {
            refreshes++;
            return true;
          },
        ),
      ),
    );

    // Tab 0 starts mounted (empty/short, maxScrollExtent == 0) and kept alive.
    // Switch to Tab 1 (tall album grid), fold the header and lock it just like UserPage.
    controller.index = 1;
    await tester.pumpAndSettle();

    await tester.drag(find.byKey(const ValueKey('album-grid')), const Offset(0, -400));
    await tester.pumpAndSettle();
    locked = true;
    await tester.drag(find.byKey(const ValueKey('album-grid')), const Offset(0, -400));
    await tester.pumpAndSettle();

    // Dragging downward to scroll back up inside the album grid must NOT trigger refresh
    // even though hidden kept-alive Tab 0 sits at pixels == 0.
    await tester.drag(find.byKey(const ValueKey('album-grid')), const Offset(0, 180));
    await tester.pumpAndSettle();
    expect(refreshes, 0);

    // Scroll back to the top of Tab 1 (without overscrolling past commitDistance), then pull to refresh.
    await tester.drag(find.byKey(const ValueKey('album-grid')), const Offset(0, 420));
    await tester.pumpAndSettle();
    expect(refreshes, 0);

    await tester.drag(find.byKey(const ValueKey('album-grid')), const Offset(0, 160));
    await tester.pumpAndSettle();
    expect(refreshes, 1);

    outer.dispose();
  });

  testWidgets('multiple kept-alive tabs at top do not multiply overscroll drag distance', (tester) async {
    var refreshes = 0;
    late TabController controller;
    final outer = ScrollController();

    await tester.pumpWidget(
      MaterialApp(
        home: _LockedProfileHarness(
          outer: outer,
          locked: () => false,
          onController: (c) => controller = c,
          onRefresh: () async {
            refreshes++;
            return true;
          },
        ),
      ),
    );

    // Mount both Tab 0 and Tab 1 at pixels == 0.
    controller.index = 1;
    await tester.pumpAndSettle();

    // 90dp < 120dp commitDistance: must not commit (2x multiplication would reach 180dp).
    await tester.drag(find.byKey(const ValueKey('album-grid')), const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(refreshes, 0);

    await tester.drag(find.byKey(const ValueKey('album-grid')), const Offset(0, 140));
    await tester.pumpAndSettle();
    expect(refreshes, 1);

    outer.dispose();
  });
}

class _TestHeaderLockPhysics extends ScrollPhysics {
  const _TestHeaderLockPhysics({required this.locked, super.parent});

  final ValueGetter<bool> locked;

  @override
  _TestHeaderLockPhysics applyTo(ScrollPhysics? ancestor) =>
      _TestHeaderLockPhysics(locked: locked, parent: buildParent(ancestor));

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    final end = position.maxScrollExtent;
    if (locked() && end > 0 && value < position.pixels && position.pixels >= end - 0.5) {
      return value - position.pixels;
    }
    return super.applyBoundaryConditions(position, value);
  }
}

class _LockedProfileHarness extends StatefulWidget {
  const _LockedProfileHarness({
    required this.outer,
    required this.locked,
    required this.onController,
    required this.onRefresh,
  });

  final ScrollController outer;
  final ValueGetter<bool> locked;
  final ValueChanged<TabController> onController;
  final Future<Object?> Function() onRefresh;

  @override
  State<_LockedProfileHarness> createState() => _LockedProfileHarnessState();
}

class _LockedProfileHarnessState extends State<_LockedProfileHarness> with TickerProviderStateMixin {
  late final TabController _controller = TabController(length: 2, vsync: this);

  @override
  void initState() {
    super.initState();
    widget.onController(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: InfRefreshIndicator(
        onRefresh: widget.onRefresh,
        notificationPredicate: nestedScrollRefreshPredicate,
        child: NestedScrollView(
          controller: widget.outer,
          physics: _TestHeaderLockPhysics(locked: widget.locked, parent: const AlwaysScrollableScrollPhysics()),
          headerSliverBuilder: (context, _) => const [
            SliverToBoxAdapter(child: SizedBox(height: 200, child: Center(child: Text('profile-header')))),
          ],
          body: TabBarView(
            controller: _controller,
            children: [
              KeepAlivePage(
                child: NestedTabScrollGate(
                  controller: _controller,
                  index: 0,
                  child: const CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(child: SizedBox(height: 80, child: Text('empty-tab'))),
                    ],
                  ),
                ),
              ),
              KeepAlivePage(
                child: NestedTabScrollGate(
                  controller: _controller,
                  index: 1,
                  child: CustomScrollView(
                    key: const ValueKey('album-grid'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverGrid.builder(
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3),
                        itemCount: 60,
                        itemBuilder: (_, index) => Center(child: Text('photo-$index')),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
