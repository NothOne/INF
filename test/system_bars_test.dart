import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/system_bars.dart';

void main() {
  const live = MediaQueryData(
    size: Size(400, 800),
    devicePixelRatio: 3,
    padding: EdgeInsets.only(top: 0, bottom: 0),
    viewPadding: EdgeInsets.only(top: 0, bottom: 0),
  );

  test('a locked padding replaces the live insets while it is held', () {
    final locked = SystemBars.padded(live, const EdgeInsets.only(top: 24, bottom: 16));
    expect(locked.padding, const EdgeInsets.only(top: 24, bottom: 16));
    expect(locked.viewPadding, const EdgeInsets.only(top: 24, bottom: 16));
    expect(locked.size, live.size);
  });

  test('without a lock the live padding is left alone', () {
    expect(SystemBars.padded(live, null), same(live));
  });

  test('a stale release token does not unlock a newer lock', () {
    final bars = SystemBars.instance;
    final first = bars.lock(const EdgeInsets.only(top: 24));
    final second = bars.lock(const EdgeInsets.only(top: 32));
    bars.release(first);
    expect(bars.lockedPadding.value, const EdgeInsets.only(top: 32));
    bars.release(second);
    expect(bars.lockedPadding.value, isNull);
  });
}
