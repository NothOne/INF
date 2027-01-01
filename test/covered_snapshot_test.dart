import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:inf_flutter/core/fade_safe_backdrop.dart';
import 'package:inf_flutter/core/liquid_glass.dart';
import 'package:inf_flutter/core/look.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/widgets/covered_snapshot.dart';
import 'package:inf_flutter/features/media/image_viewer_page.dart';

class _LifecycleSpy extends StatefulWidget {
  const _LifecycleSpy({required this.label, required this.onInit, required this.onDispose});

  final String label;
  final VoidCallback onInit;
  final VoidCallback onDispose;

  @override
  State<_LifecycleSpy> createState() => _LifecycleSpyState();
}

class _LifecycleSpyState extends State<_LifecycleSpy> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(widget.label);
}

void main() {
  bool snapshotted(WidgetTester tester, String text) => tester
      .widget<SnapshotWidget>(
        find.ancestor(of: find.text(text, skipOffstage: false), matching: find.byType(SnapshotWidget)),
      )
      .controller
      .allowSnapshotting;

  testWidgets('a page is a snapshot only while a full page moves over it', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const CoveredSnapshot(child: Text('home')),
    ));
    expect(snapshotted(tester, 'home'), isFalse);

    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const CoveredSnapshot(child: Text('next'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(snapshotted(tester, 'home'), isTrue);
    expect(snapshotted(tester, 'next'), isFalse, reason: 'the page opening stays live');

    await tester.pumpAndSettle();
    expect(snapshotted(tester, 'next'), isFalse);

    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(snapshotted(tester, 'home'), isTrue);
    expect(snapshotted(tester, 'next'), isFalse, reason: 'the leaving page stays live instead of snapshotting');

    await tester.pumpAndSettle();
    expect(snapshotted(tester, 'home'), isFalse);
  });

  testWidgets('liquid glass pages stay live during transitions instead of snapshotting', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      theme: ThemeData(extensions: const [InfLook(VisualStyle.liquid)]),
      home: const CoveredSnapshot(child: Text('home')),
    ));
    expect(snapshotted(tester, 'home'), isFalse);

    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const CoveredSnapshot(child: Text('next'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(snapshotted(tester, 'home'), isFalse);
    expect(snapshotted(tester, 'next'), isFalse);

    await tester.pumpAndSettle();
    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(snapshotted(tester, 'home'), isFalse);
    expect(snapshotted(tester, 'next'), isFalse);

    await tester.pumpAndSettle();
  });

  testWidgets('liquid glass transitions preserve underlying page state without remounting', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    var homeInits = 0;
    var homeDisposes = 0;
    var detailInits = 0;
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      theme: ThemeData(extensions: const [InfLook(VisualStyle.liquid, liquidTier: LiquidTier.ultra)]),
      home: CoveredSnapshot(
        child: _LifecycleSpy(
          label: 'home',
          onInit: () => homeInits++,
          onDispose: () => homeDisposes++,
        ),
      ),
    ));
    expect(homeInits, 1);
    expect(homeDisposes, 0);

    navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => CoveredSnapshot(
        child: _LifecycleSpy(
          label: 'detail',
          onInit: () => detailInits++,
          onDispose: () {},
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(homeInits, 1);
    expect(homeDisposes, 0);
    expect(detailInits, 1);

    await tester.pumpAndSettle();
    expect(homeInits, 1);
    expect(homeDisposes, 0);
    expect(detailInits, 1);

    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(homeInits, 1);
    expect(homeDisposes, 0);

    await tester.pumpAndSettle();
    expect(homeInits, 1);
    expect(homeDisposes, 0);
  });

  testWidgets('GlassDuring caps quality without remounting its child', (tester) async {
    var inits = 0;
    GlassQuality? seenQuality;

    Widget buildTree(bool active) => GlassQualityCap(
          maxQuality: GlassQuality.premium,
          child: GlassDuring(
            active: active,
            child: _LifecycleSpy(
              label: 'child',
              onInit: () => inits++,
              onDispose: () {},
            ),
          ),
        );

    Widget buildReader(bool active) => Directionality(
          textDirection: TextDirection.ltr,
          child: GlassQualityCap(
            maxQuality: GlassQuality.premium,
            child: GlassDuring(
              active: active,
              child: Builder(
                builder: (context) {
                  seenQuality = GlassAdaptiveScopeData.maybeOf(context)?.effectiveQuality;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: buildTree(false)));
    expect(inits, 1);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: buildTree(true)));
    expect(inits, 1);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: buildTree(false)));
    expect(inits, 1);

    await tester.pumpWidget(buildReader(false));
    expect(seenQuality, GlassQuality.premium);
    await tester.pumpWidget(buildReader(true));
    expect(seenQuality, GlassQuality.standard);
    await tester.pumpWidget(buildReader(false));
    expect(seenQuality, GlassQuality.premium);
  });

  testWidgets('liquid glass transitions pause frost and group backdrops without tearing down quality', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    bool? homeFrost;
    bool? detailFrost;
    BackdropKey? homeGroup;
    BackdropKey? detailGroup;

    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      theme: ThemeData(extensions: const [InfLook(VisualStyle.liquid, liquidTier: LiquidTier.ultra)]),
      home: CoveredSnapshot(
        groupBackdrop: false,
        child: Builder(
          builder: (context) {
            homeFrost = GlassFrostBudget.frostEnabledOf(context);
            homeGroup = GlassBackdropGroup.keyOf(context);
            return const Text('home');
          },
        ),
      ),
    ));
    expect(homeFrost, isTrue);
    expect(homeGroup, isNull, reason: 'groupBackdrop: false leaves grouping to RootShell');

    navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => CoveredSnapshot(
        child: Builder(
          builder: (context) {
            detailFrost = GlassFrostBudget.frostEnabledOf(context);
            detailGroup = GlassBackdropGroup.keyOf(context);
            return const Text('detail');
          },
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(homeFrost, isFalse, reason: 'covered liquid page pauses frost during transition');
    expect(detailFrost, isFalse, reason: 'moving liquid page pauses frost during transition');
    expect(detailGroup, isNotNull, reason: 'pushed liquid page shares one GlassBackdropGroup');

    await tester.pumpAndSettle();
    expect(detailFrost, isTrue, reason: 'frost resumes once settled');

    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(homeFrost, isFalse);
    expect(detailFrost, isFalse);

    await tester.pumpAndSettle();
    expect(homeFrost, isTrue);
  });

  testWidgets('a sheet over the page does not freeze it', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: CoveredSnapshot(child: Text('home'))),
    ));
    showModalBottomSheet<void>(context: navigator.currentContext!, builder: (_) => const Text('sheet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(snapshotted(tester, 'home'), isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('setOccluded pauses tickers and skips paint without remounting state', (tester) async {
    var inits = 0;
    var disposes = 0;
    bool? tickerEnabled;
    final token = Object();
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: const [InfLook(VisualStyle.liquid, liquidTier: LiquidTier.ultra)]),
      home: CoveredSnapshot(
        child: Builder(
          builder: (context) {
            tickerEnabled = TickerMode.valuesOf(context).enabled;
            return _LifecycleSpy(
              label: 'home',
              onInit: () => inits++,
              onDispose: () => disposes++,
            );
          },
        ),
      ),
    ));
    expect(inits, 1);
    expect(disposes, 0);
    expect(tickerEnabled, isTrue);

    CoveredSnapshot.setOccluded(token, true);
    await tester.pump();
    expect(inits, 1);
    expect(disposes, 0);
    expect(tickerEnabled, isFalse);

    CoveredSnapshot.setOccluded(token, false);
    await tester.pump();
    expect(inits, 1);
    expect(disposes, 0);
    expect(tickerEnabled, isTrue);
  });

  testWidgets('pushing ImageViewerPage with Hero does not occlude the underlying page on offstage Frame 0',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
    final navigator = GlobalKey<NavigatorState>();
    bool? tickerEnabled;
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: CoveredSnapshot(
        child: Scaffold(
          body: Builder(
            builder: (context) {
              tickerEnabled = TickerMode.valuesOf(context).enabled;
              return const Center(
                child: Hero(tag: 'img-offstage-0', child: SizedBox(width: 80, height: 80)),
              );
            },
          ),
        ),
      ),
    ));
    expect(tickerEnabled, isTrue);

    navigator.currentState!.push(PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, _, _) => const ImageViewerPage(
        images: [Media.image('')],
        initialIndex: 0,
        heroTags: ['img-offstage-0'],
      ),
    ));

    // Frame 0 lays out ImageViewerPage offstage for Hero measurement (animation temporarily reports
    // completed); underlying page must NOT be occluded on Frame 0 or mid-flight.
    await tester.pump();
    expect(tickerEnabled, isTrue, reason: 'offstage Hero measurement must not occlude underlying page');
    await tester.pump(const Duration(milliseconds: 100));
    expect(tickerEnabled, isTrue, reason: 'opening flight must keep underlying page visible');

    // Once settled, opaque viewer occludes the underlying page.
    await tester.pumpAndSettle();
    expect(tickerEnabled, isFalse);

    // Popping restores the underlying page immediately on reverse.
    navigator.currentState!.pop();
    await tester.pump();
    expect(tickerEnabled, isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('GlassBarBackground skips FadeSafeBackdrop at rest and adds it when scrolled under', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [InfLook(VisualStyle.glass)]),
        home: Scaffold(
          body: ScrollNotificationObserver(
            child: Stack(
              children: [
                ListView.builder(
                  itemCount: 40,
                  itemBuilder: (_, i) => SizedBox(height: 40, child: Text('$i')),
                ),
                const Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 80,
                  child: GlassBarBackground(),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.byType(FadeSafeBackdrop), findsNothing);
    expect(find.byType(GlassSurface), findsNothing);

    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(find.byType(GlassSurface), findsOneWidget);
    expect(find.byType(FadeSafeBackdrop), findsOneWidget);
  });
}
