import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/prefs.dart';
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
}
