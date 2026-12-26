import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/look.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/widgets/shell_top_bar.dart';
import 'package:inf_flutter/features/history/drafts_page.dart';
import 'package:inf_flutter/features/history/viewed_page.dart';
import 'package:inf_flutter/features/settings/settings_page.dart';
import 'package:inf_flutter/features/shell/inbox_page.dart';
import 'package:inf_flutter/features/topic/super_topics_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
  });

  group('layout customization normalizers', () {
    test('normalizeNavTabs deduplicates, falls back when empty or shortcut-only', () {
      expect(
        normalizeNavTabs([InfNavDest.inbox, InfNavDest.home, InfNavDest.inbox]),
        [InfNavDest.inbox, InfNavDest.home],
      );
      expect(
        normalizeNavTabs([InfNavDest.home, InfNavDest.search, InfNavDest.settings]),
        [InfNavDest.home, InfNavDest.search, InfNavDest.settings],
      );
      expect(normalizeNavTabs([InfNavDest.search, InfNavDest.compose]), kDefaultNavTabs);
      expect(normalizeNavTabs(const []), kDefaultNavTabs);
    });

    test('normalizeHomeTabs deduplicates and falls back when empty', () {
      expect(
        normalizeHomeTabs([HomeTab.board, HomeTab.feed, HomeTab.board]),
        [HomeTab.board, HomeTab.feed],
      );
      expect(normalizeHomeTabs(const []), kDefaultHomeTabs);
    });

    test('normalizeHomeTopActions preserves empty list, deduplicates, and accepts tab destinations', () {
      expect(normalizeHomeTopActions(const []), isEmpty);
      expect(
        normalizeHomeTopActions([InfNavDest.search, InfNavDest.notify, InfNavDest.search, InfNavDest.profile]),
        [InfNavDest.search, InfNavDest.notify, InfNavDest.profile],
      );
    });

    test('applyOrderAndHidden sorts known items, preserves unknown order, and hides selected', () {
      final items = ['a', 'b', 'c', 'd', 'e'];
      expect(
        applyOrderAndHidden(
          items,
          keyOf: (s) => s,
          order: ['d', 'b'],
          hidden: {'c'},
        ),
        ['d', 'b', 'a', 'e'],
      );
    });

    test('applyOrderAndHidden falls back to ordered full list when everything is hidden', () {
      final items = ['a', 'b', 'c'];
      expect(
        applyOrderAndHidden(
          items,
          keyOf: (s) => s,
          order: ['c', 'a'],
          hidden: {'a', 'b', 'c'},
        ),
        ['c', 'a', 'b'],
      );
    });
  });

  group('Prefs customization persistence', () {
    test('nav customization defaults and inbox preset update default tab safely', () async {
      final prefs = Prefs.instance;
      expect(prefs.navTabs, kDefaultNavTabs);
      expect(prefs.defaultNavTab, InfNavDest.home);
      expect(prefs.railAlign, RailAlign.center);
      expect(prefs.railPositionY, 0.5);
      expect(prefs.railDragEnabled, isTrue);
      expect(prefs.railComposePinnedBottom, isTrue);

      await prefs.setDefaultNavTab(InfNavDest.notify);
      expect(prefs.defaultNavTab, InfNavDest.notify);

      await prefs.setNavTabs(kInboxNavTabs);
      expect(prefs.navTabs, kInboxNavTabs);
      expect(prefs.defaultNavTab, InfNavDest.home);

      await prefs.setNavTabs([InfNavDest.search, InfNavDest.notify, InfNavDest.profile]);
      await prefs.setDefaultNavTab(InfNavDest.search);
      expect(prefs.defaultNavTab, InfNavDest.notify);

      await prefs.setRailPositionY(0.82, markCustom: true);
      expect(prefs.railAlign, RailAlign.custom);
      expect(prefs.railPositionY, closeTo(0.82, 1e-6));

      await prefs.resetNavCustomization();
      expect(prefs.navTabs, kDefaultNavTabs);
      expect(prefs.railAlign, RailAlign.center);
    });

    test('home layout and FAB preferences notify scoped notifier only', () async {
      final prefs = Prefs.instance;
      var homeCalls = 0;
      var globalCalls = 0;
      void onHome() => homeCalls++;
      void onGlobal() => globalCalls++;
      prefs.homeLayoutNotifier.addListener(onHome);
      prefs.addListener(onGlobal);
      addTearDown(() {
        prefs.homeLayoutNotifier.removeListener(onHome);
        prefs.removeListener(onGlobal);
      });

      await prefs.setHomeTabs([HomeTab.recommend, HomeTab.board]);
      await prefs.setDefaultHomeTab(HomeTab.board);
      await prefs.setHomeTopActions([InfNavDest.settings, InfNavDest.notify, InfNavDest.search]);
      await prefs.setFabScope(FabScope.allTabs);
      await prefs.setFabAction(FabAction.scrollToTop);

      expect(prefs.homeTabs, [HomeTab.recommend, HomeTab.board]);
      expect(prefs.defaultHomeTab, HomeTab.board);
      expect(prefs.homeTopActions, [InfNavDest.settings, InfNavDest.notify, InfNavDest.search]);
      expect(prefs.fabScope, FabScope.allTabs);
      expect(prefs.fabAction, FabAction.scrollToTop);
      expect(homeCalls, 5);
      expect(globalCalls, 0);
    });

    test('feed source and recommend channel local ordering persist independently', () async {
      final prefs = Prefs.instance;
      var feedCalls = 0;
      var channelCalls = 0;
      void onFeed() => feedCalls++;
      void onChannel() => channelCalls++;
      prefs.feedSourcesPrefsNotifier.addListener(onFeed);
      prefs.recommendChannelsPrefsNotifier.addListener(onChannel);
      addTearDown(() {
        prefs.feedSourcesPrefsNotifier.removeListener(onFeed);
        prefs.recommendChannelsPrefsNotifier.removeListener(onChannel);
      });

      await prefs.setFeedSourceOrder(['g2', 'g1', 'g2']);
      await prefs.setHiddenFeedSources({'g3'});
      await prefs.setRecommendChannelOrder(['c2', 'c1']);
      await prefs.setHiddenRecommendChannels({'c9'});

      expect(prefs.feedSourceOrder, ['g2', 'g1']);
      expect(prefs.hiddenFeedSources, {'g3'});
      expect(prefs.recommendChannelOrder, ['c2', 'c1']);
      expect(prefs.hiddenRecommendChannels, {'c9'});
      expect(feedCalls, 2);
      expect(channelCalls, 2);
    });
  });

  group('embedded shell tabs and bar transitions', () {
    test('page destinations are real tabs while search and compose stay shortcuts', () {
      for (final dest in [
        InfNavDest.home,
        InfNavDest.notify,
        InfNavDest.mail,
        InfNavDest.inbox,
        InfNavDest.profile,
        InfNavDest.superTopics,
        InfNavDest.live,
        InfNavDest.liked,
        InfNavDest.viewed,
        InfNavDest.drafts,
        InfNavDest.settings,
      ]) {
        expect(dest.isTab, isTrue, reason: '$dest should use root tab switching');
      }
      expect(InfNavDest.search.isTab, isFalse);
      expect(InfNavDest.compose.isTab, isFalse);
    });

    testWidgets('SuperTopicsPage, ViewedPage, DraftsPage and SettingsPage use ShellTopBar when embedded',
        (tester) async {
      final superKey = GlobalKey<SuperTopicsPageState>();
      var searchingFlag = false;

      Widget wrap(Widget child) => MaterialApp(home: child);

      await tester.pumpWidget(wrap(SuperTopicsPage(
        key: superKey,
        onSearchingChanged: (value) => searchingFlag = value,
      )));
      expect(find.byType(ShellTopBar), findsOneWidget);
      await tester.tap(find.byTooltip('搜索超话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(searchingFlag, isTrue);
      expect(superKey.currentState!.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(searchingFlag, isFalse);
      expect(superKey.currentState!.handleBack(), isFalse);

      await tester.pumpWidget(wrap(const ViewedPage()));
      expect(find.byType(ShellTopBar), findsOneWidget);

      await tester.pumpWidget(wrap(const DraftsPage()));
      expect(find.byType(ShellTopBar), findsOneWidget);

      await tester.pumpWidget(wrap(const SettingsPage()));
      expect(find.byType(ShellTopBar), findsOneWidget);
    });

    testWidgets('InboxPage animates between 通知 and 私信 instead of snapping', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: InboxPage()));
      await tester.pump();

      await tester.tap(find.text('私信'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      // Mid-transition both tab groups cross-fade inside the bar and both layers stay mounted.
      expect(find.byKey(const ValueKey('inbox-notify-tabs')), findsOneWidget);
      expect(find.byKey(const ValueKey('inbox-message-tabs')), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('inbox-message-tabs')), findsOneWidget);
      expect(find.byKey(const ValueKey('inbox-notify-tabs')), findsNothing);
    });

    testWidgets('InboxPage keeps liquid glass barTabs capsule outside FadeTransition', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [InfLook(VisualStyle.liquid)]),
        home: const InboxPage(),
      ));
      await tester.pump();

      await tester.tap(find.text('私信'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      final notifyTabs = find.byKey(const ValueKey('inbox-notify-tabs'));
      final messageTabs = find.byKey(const ValueKey('inbox-message-tabs'));
      expect(notifyTabs, findsOneWidget);
      expect(messageTabs, findsOneWidget);
      expect(
        find.ancestor(of: messageTabs, matching: find.byType(AnimatedSwitcher)),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('inbox-message-tabs')), findsOneWidget);
      expect(find.byKey(const ValueKey('inbox-notify-tabs')), findsNothing);
    });
  });
}
