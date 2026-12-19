import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/session.dart';
import 'package:inf_flutter/core/sso_recover.dart';
import 'package:inf_flutter/core/weibo_com_session.dart';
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

  group('passport and weibo.com ticket detection', () {
    test('recognises ALC and SRT on passport.weibo.com', () {
      expect(hasPassportAutoLoginCookie('X-CSRF-TOKEN=abc'), isFalse);
      expect(hasPassportAutoLoginCookie('ALC=ALC-5xxx; X-CSRF-TOKEN=abc'), isTrue);
      expect(hasPassportAutoLoginCookie('SRF=123; SRT=D.QqHxxx'), isTrue);
    });

    test('WeiboComSession.hasAuth rejects visitor SUB and accepts signed-in SUB', () {
      expect(WeiboComSession.hasAuth(''), isFalse);
      expect(WeiboComSession.hasAuth('SUB=_2AkMflLZ7fN8; SUBP=0033WrSXqP'), isFalse);
      expect(WeiboComSession.hasAuth('ALF=123; SUB=_2A25GBEl3De; SUBP=0033WrSXqP'), isTrue);
    });
  });

  group('isSilentLoginRejectedUrl', () {
    test('detects gateway 6102 and interactive signin fallbacks', () {
      expect(isSilentLoginRejectedUrl('https://m.weibo.cn/?display=0&retcode=6102'), isTrue);
      expect(isSilentLoginRejectedUrl('https://passport.weibo.com/sso/signin?entry=sso'), isTrue);
      expect(isSilentLoginRejectedUrl('https://login.sina.com.cn/signup/signin.php?entry=sso'), isTrue);
    });

    test('does not reject healthy SSO hops or the signed-in destination', () {
      expect(isSilentLoginRejectedUrl('https://m.weibo.cn/'), isFalse);
      expect(
        isSilentLoginRejectedUrl('https://passport.weibo.com/sso/crossdomain?entry=sinawap&ticket=ST-1'),
        isFalse,
      );
      expect(isSilentLoginRejectedUrl(null), isFalse);
    });
  });

  test('primary silent-login entry hits passport.weibo.com gateway first', () {
    final first = Uri.parse(SilentLogin.entryPoints.first);
    expect(first.host, 'passport.weibo.com');
    expect(first.path, '/sso/login.php');
    expect(first.queryParameters['gateway'], '1');
    expect(first.queryParameters['service'], 'sinawap');
  });

  group('extractSsoNextUrl', () {
    test('extracts 302 Location, meta refresh, JS location.replace, and 403 cdurl', () {
      final base = Uri.parse('https://passport.weibo.com/sso/login.php');
      expect(
        extractSsoNextUrl(
          requestUri: base,
          statusCode: 302,
          locationHeader: 'https://passport.weibo.cn/sso/crossdomain?ticket=ST-1',
        ),
        'https://passport.weibo.cn/sso/crossdomain?ticket=ST-1',
      );
      expect(
        extractSsoNextUrl(
          requestUri: base,
          statusCode: 200,
          body: '<meta http-equiv="refresh" content="0;url=https://m.weibo.cn/?a=1&amp;b=2">',
        ),
        'https://m.weibo.cn/?a=1&b=2',
      );
      expect(
        extractSsoNextUrl(
          requestUri: base,
          statusCode: 200,
          body: r'<script>location.replace("https:\/\/passport.weibo.cn\/sso\/crossdomain?t=1")</script>',
        ),
        'https://passport.weibo.cn/sso/crossdomain?t=1',
      );
      expect(
        extractSsoNextUrl(
          requestUri: Uri.parse(
            'https://login.sina.com.cn/sso/v2/crossdomain?cdurl=https%3A%2F%2Fpassport.weibo.cn%2Fsso%2Fcrossdomain%3Ft%3D1&url=https%3A%2F%2Fm.weibo.cn%2F',
          ),
          statusCode: 403,
        ),
        'https://passport.weibo.cn/sso/crossdomain?t=1&url=https%3A%2F%2Fm.weibo.cn%2F',
      );
    });
  });
}
