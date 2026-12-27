import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/features/search/search_channel_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
  });

  group('resolveSearchChannels', () {
    test('reorders, hides, and keeps new server channels after ordered ones', () {
      const all = [
        SearchChannel('综合', 1),
        SearchChannel('实时', 61),
        SearchChannel('热门', 60),
        SearchChannel('用户', 3),
        SearchChannel('视频', 64),
      ];
      final resolved = resolveSearchChannels(
        all,
        order: const ['61', '3', '1'],
        hidden: const {'60'},
      );
      expect(resolved.map((c) => c.type).toList(), [61, 3, 1, 64]);
    });

    test('falls back to ordered list when every channel is hidden', () {
      const all = [
        SearchChannel('综合', 1),
        SearchChannel('实时', 61),
      ];
      final resolved = resolveSearchChannels(
        all,
        order: const ['61', '1'],
        hidden: const {'1', '61'},
      );
      expect(resolved.map((c) => c.type).toList(), [61, 1]);
    });
  });

  group('initialSearchChannelIndex', () {
    const channels = [
      SearchChannel('综合', 1),
      SearchChannel('实时', 61),
      SearchChannel('用户', 3),
    ];

    test('returns 0 when no default is set or default is absent', () {
      expect(initialSearchChannelIndex(channels, null), 0);
      expect(initialSearchChannelIndex(channels, 64), 0);
    });

    test('returns the index of the configured default channel', () {
      expect(initialSearchChannelIndex(channels, 3), 2);
    });
  });

  test('Prefs persists and resets search channel customization', () async {
    final prefs = Prefs.instance;
    var ticks = 0;
    void listener() => ticks++;
    prefs.searchChannelsPrefsNotifier.addListener(listener);
    addTearDown(() => prefs.searchChannelsPrefsNotifier.removeListener(listener));

    await prefs.setSearchChannelOrder(const ['61', '3', '61']);
    await prefs.setHiddenSearchChannels(const {'60'});
    await prefs.setDefaultSearchChannel(3);

    expect(prefs.searchChannelOrder, ['61', '3']);
    expect(prefs.hiddenSearchChannels, {'60'});
    expect(prefs.defaultSearchChannel, 3);
    expect(ticks, 3);

    await prefs.resetSearchChannelPrefs();
    expect(prefs.searchChannelOrder, isEmpty);
    expect(prefs.hiddenSearchChannels, isEmpty);
    expect(prefs.defaultSearchChannel, isNull);
    expect(ticks, 4);
  });
}
