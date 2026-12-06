import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/session.dart';
import 'package:inf_flutter/features/login/silent_login.dart';

/// What counts as「登录掉了，但还能救」: the signed-in SUB is gone (or rejected by the server) while
/// the ticket passport needs to mint a new one is still in the jar. Measured on 2026-11-28: Weibo
/// deleted only `.weibo.cn`'s SUB/SUBP, ALF stayed, and a hidden SSO hop signed the account back in.
void main() {
  final session = Session.instance;

  setUp(session.cookies.clear);

  test('the visitor system also writes a SUB on .weibo.cn, and it is not a session', () {
    session.cookies['SUB'] = '_2AkMflLZ7fN8';
    expect(session.hasSignedInCookie, isFalse);
    expect(session.hasAutoLoginCookie, isFalse);
  });

  test('signed in with no ticket left: nothing for a silent hop to use', () {
    session.cookies['SUB'] = '_2A25GBEl3De';
    expect(session.hasSignedInCookie, isTrue);
    expect(session.hasAutoLoginCookie, isFalse);
  });

  test('SUB deleted while ALF and SSOLoginState stay: that is the hole a silent hop fills', () {
    final future = (DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch ~/ 1000).toString();
    session.cookies
      ..['ALF'] = future
      ..['SSOLoginState'] = '1795831990';
    expect(session.hasSignedInCookie, isFalse);
    expect(session.hasAutoLoginCookie, isTrue);
  });

  test('an empty ALF is no ticket', () {
    session.cookies['ALF'] = '';
    expect(session.hasAutoLoginCookie, isFalse);
  });

  test('an expired ALF timestamp is not treated as a live ticket', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1798423990 * 1000);
    expect(Session.isLiveAutoLoginCookie('1798423989', now: now), isFalse);
    expect(Session.isLiveAutoLoginCookie('1798423990', now: now), isFalse);
    expect(Session.isLiveAutoLoginCookie('1798423991', now: now), isTrue);
  });

  test('signed in and still holding a ticket: the session itself is fine', () {
    final future = (DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch ~/ 1000).toString();
    session.cookies
      ..['SUB'] = '_2A25GBEl3De'
      ..['ALF'] = future;
    expect(session.hasSignedInCookie, isTrue);
    expect(session.hasAutoLoginCookie, isTrue);
  });

  group('nextCrossdomainUrl', () {
    test('extracts cdurl and forwards the target url', () {
      const failed =
          'https://login.sina.com.cn/sso/v2/crossdomain?cdurl=https%3A%2F%2Fpassport.weibo.cn%2Fsso%2Fcrossdomain%3Fticket%3Dabc&url=https%3A%2F%2Fm.weibo.cn%2F';
      expect(
        nextCrossdomainUrl(failed),
        'https://passport.weibo.cn/sso/crossdomain?ticket=abc&url=https%3A%2F%2Fm.weibo.cn%2F',
      );
    });

    test('ignores non-crossdomain URLs and non-https targets', () {
      expect(nextCrossdomainUrl('https://m.weibo.cn/'), isNull);
      expect(
        nextCrossdomainUrl('https://login.sina.com.cn/sso/v2/crossdomain?cdurl=javascript%3Aalert(1)'),
        isNull,
      );
    });
  });
}
