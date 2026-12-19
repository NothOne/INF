import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/api.dart';
import 'package:inf_flutter/core/client_login_api.dart';

void main() {
  group('WeiboSign & RSA encryption', () {
    test('weiboSignFallback produces deterministic 8-char hex signature', () {
      final sig1 = weiboSignFallback('6067178131');
      final sig2 = weiboSignFallback('6067178131');
      expect(sig1.length, 8);
      expect(sig1, sig2);
      expect(RegExp(r'^[0-9a-f]{8}$').hasMatch(sig1), isTrue);
      expect(weiboSignFallback('6067178132'), isNot(sig1));
    });

    test('parseRsaSpkiPublicKey decodes both login and aid 1024-bit public keys', () {
      final loginKey = parseRsaSpkiPublicKey(ClientLoginApi.rsaLoginPubKey);
      expect(loginKey.modulusBytes, 128);
      expect(loginKey.e, BigInt.from(65537));

      final aidKey = parseRsaSpkiPublicKey(ClientLoginApi.rsaAidPubKey);
      expect(aidKey.modulusBytes, 128);
      expect(aidKey.e, BigInt.from(65537));
    });

    test('encryptRsaBase64 outputs 128-byte block for password and chunks > 117 bytes', () {
      final shortCipher = ClientLoginApi.encryptPassword('p@ssw0rd123!');
      expect(base64Decode(shortCipher).length, 128);

      final longPlain = Uint8List.fromList(utf8.encode('a' * 200));
      final longCipher = encryptRsaBase64(longPlain, ClientLoginApi.rsaAidPubKey, random: Random(42));
      expect(base64Decode(longCipher).length, 256);
    });
  });

  group('ClientLoginApi response parsing', () {
    test('parses 4-domain cookie table and strips cookie attributes', () {
      final raw = <String, dynamic>{
        'uid': '6067178131',
        'gsid': '_2A25H6H2gDeRxGeBO7VUQ9ybNyD2IHXVivPZorDV6PUJbkdAYLVilkWpNRciUayM',
        'sut': '_2A95H6H2gDeRxGeBO',
        'cookie': {
          'uid': '6067178131',
          'cookie': {
            '.sina.com.cn':
                'SUB=sub_sina; expires=Saturday, 05-Dec-2026 05:02:40 GMT; path=/; domain=.sina.com.cn; secure; httponly\n'
                    'SUBP=subp_sina; expires=Friday, 05-Nov-2027 05:03:52 GMT; path=/; domain=.sina.com.cn; secure',
            '.sina.cn': 'SUB=sub_sinacn; path=/; domain=.sina.cn',
            '.weibo.com': 'SUB=sub_com; path=/; domain=.weibo.com\nSUBP=subp_com; path=/; domain=.weibo.com',
            '.weibo.cn':
                'SUB=sub_cn; expires=Saturday, 05-Dec-2026 05:02:40 GMT; path=/; domain=.weibo.cn; httponly\n'
                    'SUBP=subp_cn; expires=Friday, 05-Nov-2027 05:03:52 GMT; path=/; domain=.weibo.cn',
          },
        },
        'oauth2.0': {
          'access_token': '2.00nLQbc',
          'expires': 2202935,
        },
      };

      final result = ClientLoginApi.parseLoginResult(raw);
      expect(result, isNotNull);
      expect(result!.uid, '6067178131');
      expect(result.gsid, startsWith('_2A25'));
      expect(result.accessToken, '2.00nLQbc');
      expect(result.expires, 2202935);
      expect(result.cookies.length, 4);
      expect(result.cookies['.weibo.cn'], {'SUB': 'sub_cn', 'SUBP': 'subp_cn'});
      expect(result.cookies['.weibo.com'], {'SUB': 'sub_com', 'SUBP': 'subp_com'});
      expect(result.cookies['.sina.com.cn'], {'SUB': 'sub_sina', 'SUBP': 'subp_sina'});
      expect(result.cookie, 'SUB=sub_cn; SUBP=subp_cn');
    });

    test('parses -1007 safety verify challenge with deduplicated phone list', () {
      final raw = <String, dynamic>{
        'errno': -1007,
        'errmsg': '需要短信验证',
        'retcode': 'rt_abc123',
        'phone': '13800138000',
        'code': '86',
        'phone_list': [
          {'phone': '13800138000', 'code': '86'},
          {'phone': '13900139001', 'code': '86'},
        ],
      };
      final outcome = ClientLoginApi.parseLoginResponse(raw);
      expect(outcome, isA<ClientLoginSafetyVerify>());
      final safety = (outcome as ClientLoginSafetyVerify).challenge;
      expect(safety.retcode, 'rt_abc123');
      expect(safety.phones.length, 2);
      expect(safety.phones[0].phone, '13800138000');
      expect(safety.phones[1].phone, '13900139001');
      expect(ClientLoginApi.maskPhone('13800138000'), '138*****000');
    });

    test('parses -1005 captcha, errurl web verify, and throws on plain error', () {
      final captchaOutcome = ClientLoginApi.parseLoginResponse({
        'errno': -1005,
        'errmsg': '请输入验证码',
        'annotations': {'pic': 'https://example.com/cpt.png', 'cpt': 'cpt_token', 'entry': 'client'},
      });
      expect(captchaOutcome, isA<ClientLoginCaptcha>());
      final captcha = (captchaOutcome as ClientLoginCaptcha).challenge;
      expect(captcha.picUrl, 'https://example.com/cpt.png');
      expect(captcha.cpt, 'cpt_token');

      final webOutcome = ClientLoginApi.parseLoginResponse({
        'errno': -200,
        'errmsg': '请完成安全验证',
        'errurl': 'https://passport.weibo.cn/verify?id=1',
      });
      expect(webOutcome, isA<ClientLoginWebVerify>());
      expect((webOutcome as ClientLoginWebVerify).url, 'https://passport.weibo.cn/verify?id=1');

      expect(
        () => ClientLoginApi.parseLoginResponse({'errno': -100, 'errmsg': '用户名或密码错误'}),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', -100)),
      );
    });
  });

  group('WebVerify redirect & JSBridge parsing', () {
    test('extracts alt from direct URL, nested scheme URL, and bridge item', () {
      expect(
        ClientLoginApi.parseVerifyRedirectAction('sinaweibo://login?alt=ALT-TOKEN-1'),
        isA<VerifySubmitAlt>().having((a) => a.alt, 'alt', 'ALT-TOKEN-1'),
      );
      expect(
        ClientLoginApi.extractAltFromUrl(
          'sinaweibo://browser?url=${Uri.encodeComponent('https://passport.weibo.cn/done?alt=ALT-NESTED')}',
        ),
        'ALT-NESTED',
      );
      expect(
        ClientLoginApi.extractAltFromBridgeItem({
          'action': 'loginWithALT',
          'params': '{"alt":"ALT-BRIDGE"}',
        }),
        'ALT-BRIDGE',
      );
    });

    test('parses bridge invoke, bridge transfer, and browser close schemes', () {
      expect(
        ClientLoginApi.parseVerifyRedirectAction('sinaweibo://bridge_invoke_message'),
        isA<VerifyBridgeInvoke>(),
      );
      final encoded = base64Encode(utf8.encode('[{"action":"getAid"}]'));
      final transfer = ClientLoginApi.parseVerifyRedirectAction(
        'sinaweibo://bridge_transfer_data/SCENE_MESSAGEQUEUE&$encoded',
      );
      expect(transfer, isA<VerifyBridgeTransfer>());
      expect((transfer as VerifyBridgeTransfer).scene, 'SCENE_MESSAGEQUEUE');
      expect(transfer.data, '[{"action":"getAid"}]');

      expect(
        ClientLoginApi.parseVerifyRedirectAction('sinaweibo://browser/close'),
        isA<VerifyCloseAndRetry>(),
      );
    });
  });
}
