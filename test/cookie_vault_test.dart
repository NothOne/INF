import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/cookie_vault.dart';

void main() {
  group('CookieVault header resolution', () {
    final table = <String, Map<String, String>>{
      '.weibo.cn': {'SCF': 'scf-value', '_T_WM': '21620658152', 'MLOGIN': '0'},
      'passport.weibo.cn': {'SUB': '_2A25sub-value', 'SUBP': 'subp-value', 'MLOGIN': '1'},
      'm.weibo.cn': {'XSRF-TOKEN': 'xsrf-mobile'},
      '.weibo.com': {'WBPSESS': 'wbpsess', 'XSRF-TOKEN': 'xsrf-desktop'},
    };

    test('authHeaderFor falls back ONLY for SUB/SUBP when m.weibo.cn has none', () {
      final header = CookieVault.authHeaderFor(table, 'm.weibo.cn');
      expect(header, contains('SUB=_2A25sub-value'));
      expect(header, contains('SUBP=subp-value'));
      expect(header, contains('_T_WM=21620658152'));
      expect(header, contains('XSRF-TOKEN=xsrf-mobile'));
      expect(header, isNot(contains('WBPSESS')));
      expect(header, isNot(contains('xsrf-desktop')));
    });

    test('authHeaderFor keeps m.weibo.cn own signed-in SUB without overriding', () {
      final own = CookieVault.clone(table);
      own['.weibo.cn']!['SUB'] = '_2A25own-sub';
      own['.weibo.cn']!['SUBP'] = 'own-subp';
      final header = CookieVault.authHeaderFor(own, 'm.weibo.cn');
      expect(header, contains('SUB=_2A25own-sub'));
      expect(header, contains('SUBP=own-subp'));
      expect(header, isNot(contains('_2A25sub-value')));
    });

    test('desktopAuthHeaderFor preserves .weibo.com XSRF-TOKEN while filling missing SUB/SUBP', () {
      final header = CookieVault.desktopAuthHeaderFor(table, 'weibo.com');
      expect(header, contains('WBPSESS=wbpsess'));
      expect(header, contains('XSRF-TOKEN=xsrf-desktop'));
      expect(header, contains('SUB=_2A25sub-value'));
      expect(header, contains('SUBP=subp-value'));
      expect(header, isNot(contains('xsrf-mobile')));
    });

    test('visitor _2AkM SUB is rejected as signed-in auth and replaced by fallback signed-in SUB', () {
      final withVisitor = CookieVault.clone(table);
      withVisitor['.weibo.cn']!['SUB'] = '_2AkMvisitor';
      final header = CookieVault.authHeaderFor(withVisitor, 'm.weibo.cn');
      expect(header, contains('SUB=_2A25sub-value'));
      expect(header, isNot(contains('_2AkMvisitor')));
    });
  });

  group('CookieVault.absorbSetCookies', () {
    final signedInVault = <String, Map<String, String>>{
      '.weibo.cn': {'SUB': '_2A25live', 'SUBP': 'subp-live', 'MLOGIN': '1'},
      '.weibo.com': {'SUB': '_2A25com', 'XSRF-TOKEN': 'old-xsrf'},
    };

    test('blocks unauthenticated/visitor responses from polluting signed-in vault', () {
      final res = CookieVault.absorbSetCookies(
        signedInVault,
        Uri.parse('https://weibo.com/ajax/statuses/hot_band'),
        [
          'SUB=_2AkMvisitor; Domain=.weibo.com; Path=/',
          'MLOGIN=0; Domain=.weibo.com; Path=/',
        ],
        hadAuthCookie: false,
      );
      expect(res.changed, isFalse);
      expect(res.table['.weibo.com']?['SUB'], '_2A25com');
    });

    test('never downgrades a signed-in SUB to a visitor _2AkM SUB even if hadAuthCookie is true', () {
      final res = CookieVault.absorbSetCookies(
        signedInVault,
        Uri.parse('https://m.weibo.cn/api/config'),
        [
          'SUB=_2AkMvisitor; Domain=.weibo.cn; Path=/',
          'MLOGIN=0; Domain=.weibo.cn; Path=/',
          'XSRF-TOKEN=fresh-xsrf; Path=/',
        ],
        hadAuthCookie: true,
      );
      expect(res.changed, isTrue);
      expect(res.table['.weibo.cn']?['SUB'], '_2A25live');
      expect(res.table['.weibo.cn']?['MLOGIN'], '1');
      expect(res.table['m.weibo.cn']?['XSRF-TOKEN'], 'fresh-xsrf');
    });

    test('deletes cookie on Max-Age=0 or deleted value', () {
      final res = CookieVault.absorbSetCookies(
        signedInVault,
        Uri.parse('https://m.weibo.cn/api/config'),
        ['SUB=deleted; Domain=.weibo.cn; Max-Age=0; Path=/'],
        hadAuthCookie: true,
      );
      expect(res.changed, isTrue);
      expect(res.table['.weibo.cn']?.containsKey('SUB'), isFalse);
      expect(res.table['.weibo.com']?['SUB'], '_2A25com');
    });

    test('captures cross-domain ALC/ALF rotated by passport.weibo.com on SSO hops', () {
      final res = CookieVault.absorbSetCookies(
        signedInVault,
        Uri.parse('https://passport.weibo.com/sso/login.php'),
        [
          'ALC=ALC-fresh-token; domain=login.sina.com.cn; path=/; secure; httponly',
          'ALF=1890000000; domain=.sina.com.cn; path=/',
        ],
        hadAuthCookie: true,
        allowCrossDomain: true,
      );
      expect(res.changed, isTrue);
      expect(res.table['.passport.weibo.com']?['ALC'], 'ALC-fresh-token');
      expect(res.table['.sina.com.cn']?['ALC'], 'ALC-fresh-token');
      expect(res.table['.passport.weibo.com']?['ALF'], '1890000000');
      expect(res.table['.sina.com.cn']?['ALF'], '1890000000');
      expect(CookieVault.hasAutoLoginTicket(res.table), isTrue);
    });

    test('ignores cross-domain Set-Cookie on normal non-SSO requests', () {
      final res = CookieVault.absorbSetCookies(
        signedInVault,
        Uri.parse('https://m.weibo.cn/api/config'),
        ['SUB=spoofed; Domain=.weibo.com; Path=/'],
        hadAuthCookie: true,
        allowCrossDomain: false,
      );
      expect(res.changed, isFalse);
      expect(res.table['.weibo.com']?['SUB'], '_2A25com');
    });
  });

  group('VaultData & VaultStorage persistence', () {
    test('round-trips cookies, gsid, and device metadata atomically on disk', () async {
      final tmp = await Directory.systemTemp.createTemp('inf_vault_test_');
      addTearDown(() => tmp.delete(recursive: true));

      final storage = VaultStorage(directoryProvider: () async => tmp);
      expect(await storage.load(), isNull);

      final original = VaultData(
        cookies: {
          '.weibo.cn': {'SUB': '_2A25cn', 'SUBP': 'p1'},
          '.weibo.com': {'SUB': '_2A25com', 'XSRF-TOKEN': 'tok'},
        },
        uid: '123456',
        gsid: '_2A25gsid',
        gsidAtMs: 1700000000000,
        savedAtMs: 1700000001000,
        heartbeatAtMs: 1700000002000,
        clientAid: '01A-aid',
        clientDid: 'deadbeef',
        clientValidator: 'val-1',
      );
      storage.save(original);
      await storage.flush();

      final reloaded = await VaultStorage(directoryProvider: () async => tmp).load();
      expect(reloaded, isNotNull);
      expect(reloaded!.uid, '123456');
      expect(reloaded.gsid, '_2A25gsid');
      expect(reloaded.hasClientCredential, isTrue);
      expect(reloaded.gsidAtMs, 1700000000000);
      expect(reloaded.heartbeatAtMs, 1700000002000);
      expect(reloaded.clientAid, '01A-aid');
      expect(reloaded.clientDid, 'deadbeef');
      expect(reloaded.clientValidator, 'val-1');
      expect(reloaded.cookies['.weibo.cn']?['SUB'], '_2A25cn');
      expect(reloaded.cookies['.weibo.com']?['XSRF-TOKEN'], 'tok');
    });
  });
}
