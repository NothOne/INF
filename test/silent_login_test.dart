import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/session.dart';

/// What counts as「登录掉了，但还能救」: the signed-in SUB is gone while the ticket passport needs to
/// mint a new one is still in the jar. Measured on 2026-11-28: Weibo deleted only `.weibo.cn`'s
/// SUB/SUBP, ALF stayed, and a hidden SSO hop signed the account back in.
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
    session.cookies
      ..['ALF'] = '1798423990'
      ..['SSOLoginState'] = '1795831990';
    expect(session.hasSignedInCookie, isFalse);
    expect(session.hasAutoLoginCookie, isTrue);
  });

  test('an empty ALF is no ticket', () {
    session.cookies['ALF'] = '';
    expect(session.hasAutoLoginCookie, isFalse);
  });

  test('signed in and still holding a ticket: the session itself is fine', () {
    session.cookies
      ..['SUB'] = '_2A25GBEl3De'
      ..['ALF'] = '1798423990';
    expect(session.hasSignedInCookie, isTrue);
    expect(session.hasAutoLoginCookie, isTrue);
  });
}
