import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A code confirmed in the Weibo app is worth exactly one more check, and that check may only happen
/// after the system has killed the process — so the whole pending state has to come back from disk.
/// These pin what the next launch reads.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
  });

  QrLogin code([String qrid = 'q1']) => QrLogin(
        qrid: qrid,
        imageUrl: 'https://v2.qr.weibo.cn/inf/gen?data=x',
        scanUrl: 'https://passport.weibo.cn/signin/qrcode/scan?qr=$qrid&sinainternalbrowser=topnav',
      );

  test('nothing pending reads as nothing', () {
    expect(Prefs.instance.pendingQr, isNull);
  });

  test('a fresh code comes back with its image, its age, and no login URL yet', () async {
    final at = DateTime.fromMillisecondsSinceEpoch(1795834400000);
    await Prefs.instance.setPendingQr((qr: code(), at: at, url: null));

    final pending = Prefs.instance.pendingQr;
    expect(pending, isNotNull);
    expect(pending!.qr.qrid, 'q1');
    expect(pending.qr.imageUrl, startsWith('https://v2.qr.weibo.cn/'));
    expect(pending.qr.scanUrl, contains('qr=q1'));
    expect(pending.at, at);
    expect(pending.url, isNull);
  });

  test('the one-shot login URL survives once Weibo has confirmed the code', () async {
    final at = DateTime.fromMillisecondsSinceEpoch(1795834400000);
    const url = 'https://passport.weibo.com/sso/v2/login?alt=ALT-1&url=https%3A%2F%2Fm.weibo.cn%2F';
    await Prefs.instance.setPendingQr((qr: code(), at: at, url: url));

    final pending = Prefs.instance.pendingQr!;
    expect(pending.url, url);
    expect(pending.at, at);
  });

  test('a newer code replaces the old one instead of piling up', () async {
    await Prefs.instance.setPendingQr((qr: code('old'), at: DateTime.now(), url: null));
    await Prefs.instance.setPendingQr((qr: code('new'), at: DateTime.now(), url: null));

    expect(Prefs.instance.pendingQr!.qr.qrid, 'new');
  });

  test('clearing forgets the code', () async {
    await Prefs.instance.setPendingQr((qr: code(), at: DateTime.now(), url: null));
    await Prefs.instance.setPendingQr(null);

    expect(Prefs.instance.pendingQr, isNull);
  });
}
