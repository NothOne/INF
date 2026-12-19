import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'api.dart' show ApiException, dioError;
import 'cookie_vault.dart';
import 'native.dart';
import 'parse.dart';

/// Pure-Dart fallback for Weibo container `s` parameter (`WeiboSign.kt`), matching `from=10EA095010`.
String weiboSignFallback(String info) {
  const salt = '10EA095010';
  const key = '5l0WXnhiY4pJ794KIJ7Rw5F45VXg9sjo';
  String md5Hex(String s) => md5.convert(utf8.encode(s)).toString();
  String sha512Hex(String s) => sha512.convert(utf8.encode(s)).toString();

  final first = ascii.encode(sha512Hex(md5Hex(key) + md5Hex(salt) + md5Hex(info)));
  final second = ascii.encode(sha512Hex(md5Hex(salt) + md5Hex(info)));
  final out = List<int>.filled(8, 0);
  var index = 0;
  for (var i = 0; i < 8; i++) {
    index = second[15 * i + index] & 0xF;
    out[i] = first[index + 15 * i] & 0xFF;
  }
  return ascii.decode(out);
}

/// Parses an X.509 SubjectPublicKeyInfo RSA public key (Base64 DER) into `(modulus, exponent)`.
({BigInt n, BigInt e, int modulusBytes}) parseRsaSpkiPublicKey(String base64Der) {
  final bytes = base64Decode(base64Der.replaceAll(RegExp(r'\s+'), ''));
  var offset = 0;

  int readLength() {
    final first = bytes[offset++];
    if ((first & 0x80) == 0) return first;
    final count = first & 0x7F;
    var len = 0;
    for (var i = 0; i < count; i++) {
      len = (len << 8) | bytes[offset++];
    }
    return len;
  }

  void expectTag(int tag) {
    if (bytes[offset] != tag) {
      throw FormatException('Unexpected ASN.1 tag 0x${bytes[offset].toRadixString(16)}');
    }
    offset++;
  }

  BigInt readInteger() {
    expectTag(0x02);
    final len = readLength();
    var value = BigInt.zero;
    for (var i = 0; i < len; i++) {
      value = (value << 8) | BigInt.from(bytes[offset++]);
    }
    return value;
  }

  // Outer SEQUENCE
  expectTag(0x30);
  readLength();
  // AlgorithmIdentifier SEQUENCE (skip)
  expectTag(0x30);
  final algLen = readLength();
  offset += algLen;
  // subjectPublicKey BIT STRING
  expectTag(0x03);
  readLength();
  offset++; // unused bits byte (0x00)
  // RSAPublicKey SEQUENCE
  expectTag(0x30);
  readLength();
  final n = readInteger();
  final e = readInteger();
  final modulusBytes = (n.bitLength + 7) ~/ 8;
  return (n: n, e: e, modulusBytes: modulusBytes);
}

/// Chunked RSA/ECB/PKCS1Padding encryption matching Share / Mibo's `ClientLogin.encryptRsaBase64`.
String encryptRsaBase64(Uint8List plain, String spkiBase64, {Random? random}) {
  final key = parseRsaSpkiPublicKey(spkiBase64);
  final k = key.modulusBytes;
  final maxChunk = k - 11;
  final rng = random ?? Random.secure();
  final out = BytesBuilder(copy: false);

  var offset = 0;
  do {
    final end = min(offset + maxChunk, plain.length);
    final chunkLen = end - offset;
    final psLen = k - chunkLen - 3;
    final em = Uint8List(k);
    em[0] = 0x00;
    em[1] = 0x02;
    for (var i = 0; i < psLen; i++) {
      var b = 0;
      while (b == 0) {
        b = rng.nextInt(255) + 1;
      }
      em[2 + i] = b;
    }
    em[2 + psLen] = 0x00;
    em.setRange(3 + psLen, k, plain, offset);

    var m = BigInt.zero;
    for (final byte in em) {
      m = (m << 8) | BigInt.from(byte);
    }
    final c = m.modPow(key.e, key.n);
    final block = Uint8List(k);
    var temp = c;
    for (var i = k - 1; i >= 0; i--) {
      block[i] = (temp & BigInt.from(0xFF)).toInt();
      temp >>= 8;
    }
    out.add(block);
    offset = end;
  } while (offset < plain.length);

  return base64Encode(out.toBytes());
}

class ClientLoginResult {
  final String uid;
  final String gsid;
  final String sut;
  final String cookie;
  final String accessToken;
  final int expires;
  final CookieTable cookies;

  const ClientLoginResult({
    required this.uid,
    required this.gsid,
    required this.sut,
    required this.cookie,
    required this.accessToken,
    required this.expires,
    required this.cookies,
  });
}

class ClientVerifyPhone {
  final String phone;
  final String code;
  const ClientVerifyPhone({required this.phone, required this.code});
}

class ClientCaptchaChallenge {
  final String picUrl;
  final String cpt;
  final String entry;
  final String message;
  const ClientCaptchaChallenge({
    required this.picUrl,
    required this.cpt,
    required this.entry,
    required this.message,
  });
}

class ClientSafetyChallenge {
  final String retcode;
  final List<ClientVerifyPhone> phones;
  final String message;
  const ClientSafetyChallenge({
    required this.retcode,
    required this.phones,
    required this.message,
  });
}

class ClientSafetySmsSent {
  final String number;
  final String message;
  const ClientSafetySmsSent({required this.number, required this.message});
}

sealed class ClientLoginOutcome {
  const ClientLoginOutcome();
}

class ClientLoginSuccess extends ClientLoginOutcome {
  final ClientLoginResult result;
  const ClientLoginSuccess(this.result);
}

class ClientLoginCaptcha extends ClientLoginOutcome {
  final ClientCaptchaChallenge challenge;
  const ClientLoginCaptcha(this.challenge);
}

class ClientLoginSafetyVerify extends ClientLoginOutcome {
  final ClientSafetyChallenge challenge;
  const ClientLoginSafetyVerify(this.challenge);
}

class ClientLoginWebVerify extends ClientLoginOutcome {
  final String url;
  final String message;
  const ClientLoginWebVerify({required this.url, required this.message});
}

/// Actions parsed from `errurl` H5 verify redirects (`sinaweibo://...` or `alt=` parameters).
sealed class VerifyRedirectAction {
  const VerifyRedirectAction();
}

class VerifySubmitAlt extends VerifyRedirectAction {
  final String alt;
  const VerifySubmitAlt(this.alt);
}

class VerifyLoadUrl extends VerifyRedirectAction {
  final String url;
  const VerifyLoadUrl(this.url);
}

class VerifyCloseAndRetry extends VerifyRedirectAction {
  const VerifyCloseAndRetry();
}

class VerifyBridgeInvoke extends VerifyRedirectAction {
  const VerifyBridgeInvoke();
}

class VerifyBridgeTransfer extends VerifyRedirectAction {
  final String scene;
  final String data;
  const VerifyBridgeTransfer({required this.scene, required this.data});
}

class VerifyIgnore extends VerifyRedirectAction {
  const VerifyIgnore();
}

/// Client login & long-lived `gsid` renewal over `https://api.weibo.cn/2/`.
///
/// Kept isolated from [WeiboApi] (different host, signing, and credential lifecycle).
/// Uses Android's bundled `libwbutil.so` via [Native] for `s`, `i`, and `cum` signatures.
class ClientLoginApi {
  ClientLoginApi._()
      : _dio = Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 25),
          sendTimeout: const Duration(seconds: 25),
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ));

  static final ClientLoginApi instance = ClientLoginApi._();

  static const fromChannel = '10B6395010';
  static const fallbackSmsFrom = '1885396090';
  static const _sendChannels = [fromChannel, fallbackSmsFrom, '10EA095060'];
  static const _refreshChannels = [fromChannel, fallbackSmsFrom];
  static const _retryableChannelErrnos = {8513, 8517, 8599, -105};

  static const _wm = '2468_1001';
  static const _vp = '89';
  static const _wbVersion = '5005';
  static const _skin = 'default';
  static const _vf = '2';
  static const _shareAppKey = '7501641714';
  static const _shareKeyHash = '18da2bf10352443a00a5e046d9fca6bd';

  static const rsaLoginPubKey =
      'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQC46y69c1rmEk6btBLCPgxJ'
      'kCxdDcAH9k7kBLffgG1KWqUErjdv+aMkEZmBaprEW846YEwBn60gyBih3KU518fL3F+sv2b6xEeOxgjWO+NPgSWmT3q1up95HmmLHlgVwqTKqRUHd8+Tr43D5h+J8T69etX0YNdT5ACvm+Ar0HdarwIDAQAB';

  static const rsaAidPubKey =
      'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDHHM0Fi2Z6+QYKXqFUX2Cy6AaW'
      'q3cPi+GSn9oeAwQbPZR75JB7Netm0HtBVVbtPhzT7UO2p1JhFUKWqrqoYuAjkgMVPmA0sFrQohns5EE44Y86XQopD4ZO+dE5KjUZFE6vrPO3rWW3np2BqlgKpjnYZri6TJApmIpGcQg9/G/3zQIDAQAB';

  static const _cookieAttrs = {
    'expires',
    'path',
    'domain',
    'max-age',
    'samesite',
    'priority',
    'partitioned',
  };

  final Dio _dio;
  String _smsChannel = fallbackSmsFrom;
  Map<String, Object?>? _deviceInfoCache;

  /// Hooked by [Session] so `aid`, `did`, and `X-Validator` persist in `session_vault.json`
  /// without creating an import cycle.
  String? Function()? readAid;
  void Function(String aid)? writeAid;
  String Function()? readOrCreateDid;
  String? Function()? readValidator;
  void Function(String validator)? writeValidator;
  String? Function()? readCurrentUid;

  /// Whether native `libwbutil.so` signing is available on this device (Android arm64).
  Future<bool> isSupported() async {
    final info = await _deviceInfo();
    return info?['supported'] == true;
  }

  Future<Map<String, Object?>?> _deviceInfo() async {
    return _deviceInfoCache ??= await Native.clientDeviceInfo();
  }

  String _manufacturer(Map<String, Object?>? info) => (info?['manufacturer'] as String?) ?? 'Android';
  String _model(Map<String, Object?>? info) => (info?['model'] as String?) ?? 'Pixel';
  String _brand(Map<String, Object?>? info) => (info?['brand'] as String?) ?? _manufacturer(info);
  String _release(Map<String, Object?>? info) => (info?['release'] as String?) ?? '14';
  String _androidId(Map<String, Object?>? info) => (info?['androidId'] as String?) ?? '';
  String _networkType(Map<String, Object?>? info) => (info?['networkType'] as String?) ?? 'wifi';
  String _abi(Map<String, Object?>? info) => (info?['abi'] as String?) ?? 'arm64-v8a';
  int _width(Map<String, Object?>? info) => (info?['width'] as num?)?.toInt() ?? 1080;
  int _height(Map<String, Object?>? info) => (info?['height'] as num?)?.toInt() ?? 2400;

  String clientUa(Map<String, Object?>? info) =>
      '${_manufacturer(info)}-${_model(info)}__weibo__11.6.3__android__android${_release(info)}';

  String clientHeaderUa(Map<String, Object?>? info) =>
      '${_model(info)}_${_release(info)}_weibo_11.6.3_android';

  String deviceName(Map<String, Object?>? info) => '${_manufacturer(info)}-${_model(info)}';

  String oldWm(Map<String, Object?>? info) => switch (_manufacturer(info).toUpperCase()) {
        'ONEPLUS' => '14038_0004',
        'MEIZU' => '9848_0009',
        'OPPO' => '9847_0002',
        'VIVO' => '9856_0004',
        'SMARTISAN' => '14010_0013',
        'ZUK' => '20003_0002',
        'SONY' => '9982_90002',
        'XIAOMI' => '20005_0002',
        _ => '3333_1001',
      };

  static String encryptPassword(String password) =>
      encryptRsaBase64(Uint8List.fromList(utf8.encode(password)), rsaLoginPubKey);

  static String maskPhone(String raw) =>
      raw.length >= 7 ? '${raw.substring(0, 3)}*****${raw.substring(raw.length - 3)}' : '*****';

  /// Obtains and caches a device `aid` from `guest/login`.
  Future<String> ensureAid() async {
    final cached = readAid?.call();
    if (cached != null && cached.isNotEmpty) return cached;
    try {
      final info = await _deviceInfo();
      final did = readOrCreateDid?.call() ?? _randomHex(32);
      final checkToken = md5.convert(utf8.encode('/$did/obiew')).toString();
      final sdkUa =
          '${_manufacturer(info)}-${_model(info)}__weibosdk__0041005000__android__android${_release(info)}';
      final mfpMap = <String, String>{
        '1': 'Android ${_release(info)}',
        if (_androidId(info).isNotEmpty) '10': _androidId(info),
        '13': _abi(info),
        '14': _model(info),
        '15': '137438953472',
        '16': '${_width(info)}*${_height(info)}',
        '17': '<unknown ssid>',
        '18': _brand(info),
        '19': _networkType(info),
        '20': sdkUa,
      };
      final mfp = '01${encryptRsaBase64(Uint8List.fromList(utf8.encode(jsonEncode(mfpMap))), rsaAidPubKey)}';
      final query = <String, String>{};
      _putCommonParams(query, fromChannel, info);
      final form = <String, String>{
        'did': did,
        'device_name': deviceName(info),
        'checktoken': checkToken,
        'key_hash': _shareKeyHash,
        'appkey': _shareAppKey,
        'mfp': mfp,
        'packagename': 'com.sina.weibo',
      };
      final resp = await _signedPost('guest/login', query, form, aid: '', info: info);
      final aid = textOf(resp.json['aid']) ?? '';
      if (aid.isNotEmpty) writeAid?.call(aid);
      return aid;
    } catch (_) {
      return '';
    }
  }

  /// Password (or `alt` callback token) login via `POST /2/account/login`.
  Future<ClientLoginOutcome> loginWithPassword({
    required String account,
    required String password,
    String? cpt,
    String? cptCode,
    String? alt,
  }) async {
    final info = await _deviceInfo();
    final aid = await ensureAid();
    final query = <String, String>{};
    if (alt != null && alt.isNotEmpty) {
      query['alt'] = alt;
    } else {
      query['s'] = await _signInfo('$account$password');
      query['u'] = account;
      query['p'] = encryptPassword(password);
    }
    final iVal = await _iValue();
    if (iVal.isNotEmpty) query['i'] = iVal;
    if (cpt != null && cpt.isNotEmpty && cptCode != null && cptCode.isNotEmpty) {
      query['cpt'] = cpt;
      query['cptcode'] = cptCode;
    }
    _putCommonParams(query, fromChannel, info);
    final resp = await _signedPost('account/login', query, _commonForm(info), aid: aid, info: info);
    return _resolveOutcome(parseLoginResponse(resp.json, resp.setCookies));
  }

  /// Sends login-protection (`-1007`) SMS verification code.
  Future<ClientSafetySmsSent> sendSafetyVerifyCode(ClientVerifyPhone phone, String retcode) async {
    final info = await _deviceInfo();
    final aid = await ensureAid();
    final query = <String, String>{
      'c': 'android',
      'from': fromChannel,
      'i': await _iValue(),
      'phone': phone.phone,
      'retcode': retcode,
      'code': phone.code,
    };
    final form = <String, String>{
      'phone': phone.phone,
      'retcode': retcode,
      'code': phone.code,
    };
    final resp = await _signedPost('account/login_smsverify', query, form, aid: aid, info: info);
    final errno = errorCodeOf(resp.json);
    if (errno != null && errno != '0') {
      throw ApiException(errorMessageOf(resp.json), code: int.tryParse(errno));
    }
    return ClientSafetySmsSent(
      number: textOf(resp.json['number']) ?? phone.phone,
      message: textOf(resp.json['msg']) ?? '验证码已发送',
    );
  }

  /// Submits login-protection (`-1007`) SMS code.
  Future<ClientLoginOutcome> submitSafetyVerifyCode({
    required String account,
    required String password,
    required ClientVerifyPhone phone,
    required String retcode,
    required String number,
    required String smsCode,
  }) async {
    final info = await _deviceInfo();
    final aid = await ensureAid();
    final query = <String, String>{
      'c': 'android',
      'from': fromChannel,
      'i': await _iValue(),
      'u': account,
      'p': encryptPassword(password),
      's': await _signInfo('$account$password'),
      'phone': phone.phone,
      'number': number,
      'code': phone.code,
      'retcode': retcode,
      'smsverifycode': smsCode,
    };
    _putCommonParams(query, fromChannel, info);
    final resp = await _signedPost('account/login', query, _commonForm(info), aid: aid, info: info);
    return _resolveOutcome(parseLoginResponse(resp.json, resp.setCookies));
  }

  /// Direct SMS login: requests a verification code for [phone].
  Future<void> sendSmsCode(String phone, {String area = ''}) async {
    final info = await _deviceInfo();
    final aid = await ensureAid();
    final reqPhone = (area.isEmpty || area == '86' || area == '0086') ? phone : '$area$phone';
    final reqArea = area == '86' ? '' : area;
    Exception? failure;

    for (final from in _sendChannels) {
      final query = <String, String>{'c': 'android', 'from': from};
      _putCommonParams(query, from, info);
      query['phone'] = reqPhone;
      query['area'] = reqArea;
      query['getuser'] = '1';
      query['getoauth'] = '1';
      query['getcookie'] = '1';
      final form = <String, String>{
        'aid': aid,
        'pwd': '',
        'flag': '1',
        'phone': reqPhone,
      };
      ({Map<String, dynamic> json, List<String> setCookies}) resp;
      try {
        resp = await _signedPost('account/login_sendcode', query, form, aid: aid, info: info);
      } on Exception catch (e) {
        failure = e;
        continue;
      }
      final sendsms = resp.json['sendsms'] == true || resp.json['sendsms'] == 1 || resp.json['sendsms'] == '1';
      if (sendsms) {
        _smsChannel = from;
        return;
      }
      final errno = int.tryParse(errorCodeOf(resp.json) ?? '') ?? 0;
      final err = ApiException(errorMessageOf(resp.json), code: errno == 0 ? null : errno);
      if (!_retryableChannelErrnos.contains(errno)) throw err;
      failure = err;
    }
    throw failure ?? ApiException('验证码发送失败');
  }

  /// Direct SMS login: verifies [code] and returns the client session + 4-domain cookies.
  Future<ClientLoginResult> loginWithSms(String phone, String code, {String area = ''}) async {
    final info = await _deviceInfo();
    final aid = await ensureAid();
    final reqPhone = (area.isEmpty || area == '86' || area == '0086') ? phone : '$area$phone';
    final reqArea = area == '86' ? '' : area;
    final query = <String, String>{
      'c': 'android',
      'from': _smsChannel,
      'i': await _iValue(),
      'phone': reqPhone,
      'number': reqPhone,
      'code': reqArea,
      'smscode': code,
    };
    _putCommonParams(query, _smsChannel, info);
    final resp = await _signedPost('account/login', query, _commonForm(info), aid: aid, info: info);
    final outcome = await _resolveOutcome(parseLoginResponse(resp.json, resp.setCookies));
    return switch (outcome) {
      ClientLoginSuccess(:final result) => result,
      ClientLoginCaptcha(:final challenge) => throw ApiException(challenge.message),
      ClientLoginSafetyVerify(:final challenge) => throw ApiException(challenge.message),
      ClientLoginWebVerify(:final message) => throw ApiException(message),
    };
  }

  /// Exchanges a persisted `gsid` for a brand-new 4-domain cookie table (`.weibo.cn`,
  /// `.weibo.com`, `.sina.com.cn`, `.sina.cn`).
  Future<ClientLoginResult> refresh(String uid, String gsid) async {
    final info = await _deviceInfo();
    final aid = await ensureAid();
    Exception? failure;

    for (final from in _refreshChannels) {
      final s = from == fromChannel ? await _signInfo(uid) : weiboSignFallback(uid);
      final query = <String, String>{
        'c': 'android',
        's': s,
        'i': await _iValue(),
        'gsid': gsid,
        'uid': uid,
      };
      _putCommonParams(query, from, info);
      final resp = await _signedPost('account/login', query, _commonForm(info), aid: aid, info: info);
      final errnoStr = errorCodeOf(resp.json);
      final errno = int.tryParse(errnoStr ?? '') ?? 0;
      if (errno != 0) {
        final err = ApiException(errorMessageOf(resp.json), code: errno);
        if (errno == -105 || errno == 8599) {
          failure = err;
          continue;
        }
        throw err;
      }
      final parsed = parseLoginResult(resp.json, resp.setCookies);
      if (parsed != null && parsed.cookie.isNotEmpty) return parsed;
      failure = ApiException('续签响应缺少 Cookie');
    }
    throw failure ?? ApiException('续签失败');
  }

  /// Builds the WebView User-Agent + `getBrowserInfo` metadata needed by `errurl` H5 verify.
  Future<Map<String, String>> webVerifyEnv() async {
    final info = await _deviceInfo();
    return {
      'aid': readAid?.call() ?? '',
      'from': fromChannel,
      'wm': _wm,
      'oldwm': oldWm(info),
      'ua': clientUa(info),
      'networktype': _networkType(info),
    };
  }

  Future<ClientLoginOutcome> _resolveOutcome(ClientLoginOutcome outcome) async {
    if (outcome is! ClientLoginSuccess) return outcome;
    final res = outcome.result;
    if (res.cookie.isEmpty && res.gsid.isNotEmpty && res.uid.isNotEmpty) {
      final refreshed = await refresh(res.uid, res.gsid);
      return ClientLoginSuccess(ClientLoginResult(
        uid: refreshed.uid.isNotEmpty ? refreshed.uid : res.uid,
        gsid: refreshed.gsid.isNotEmpty ? refreshed.gsid : res.gsid,
        sut: refreshed.sut.isNotEmpty ? refreshed.sut : res.sut,
        cookie: refreshed.cookie,
        accessToken: refreshed.accessToken.isNotEmpty ? refreshed.accessToken : res.accessToken,
        expires: refreshed.expires > 0 ? refreshed.expires : res.expires,
        cookies: refreshed.cookies.isNotEmpty ? refreshed.cookies : res.cookies,
      ));
    }
    return outcome;
  }

  Future<String> _signInfo(String info) async =>
      await Native.weiboSign(info) ?? weiboSignFallback(info);

  Future<String> _iValue() async => await Native.weiboI() ?? '';

  void _putCommonParams(Map<String, String> query, String from, Map<String, Object?>? info) {
    query.putIfAbsent('lang', () => 'zh_CN');
    query.putIfAbsent('networktype', () => _networkType(info));
    query.putIfAbsent('c', () => 'android');
    query['from'] = from;
    query.putIfAbsent('wm', () => _wm);
    query.putIfAbsent('oldwm', () => oldWm(info));
    query.putIfAbsent('ua', () => clientUa(info));
    query.putIfAbsent('v_p', () => _vp);
    query.putIfAbsent('android_id', () => _androidId(info));
    query.putIfAbsent('wb_version', () => _wbVersion);
    query.putIfAbsent('skin', () => _skin);
    query.putIfAbsent('v_f', () => _vf);
  }

  Map<String, String> _commonForm(Map<String, Object?>? info) => {
        'getuser': '1',
        'getoauth': '1',
        'getcookie': '1',
        'device_name': deviceName(info),
      };

  Future<({Map<String, dynamic> json, List<String> setCookies})> _signedPost(
    String path,
    Map<String, String> query,
    Map<String, String> form, {
    required String aid,
    required Map<String, Object?>? info,
  }) async {
    if (aid.isNotEmpty) query.putIfAbsent('aid', () => aid);
    final unsignedUri = Uri.https('api.weibo.cn', '/2/$path', query);
    final unsignedPath = '${unsignedUri.path}${unsignedUri.hasQuery ? '?${unsignedUri.query}' : ''}';
    final cum = await Native.weiboCum(unsignedPath);
    if (cum != null && cum.isNotEmpty) query['cum'] = cum;

    final headers = <String, String>{
      'User-Agent': clientHeaderUa(info),
    };
    final validator = readValidator?.call();
    if (validator != null && validator.isNotEmpty) {
      headers['X-Log-Uid'] = readCurrentUid?.call() ?? '';
      headers['X-Sessionid'] = _uuidV4();
      headers['X-Validator'] = validator;
    }

    try {
      final response = await _dio.post<String>(
        'https://api.weibo.cn/2/$path',
        queryParameters: query,
        data: form,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: headers,
        ),
      );
      final respValidator = response.headers.value('x-validator')?.trim();
      if (respValidator != null && respValidator.isNotEmpty) {
        writeValidator?.call(respValidator);
      }
      final body = (response.data ?? '').trim();
      final setCookies = response.headers.map['set-cookie'] ?? const <String>[];
      if (body.startsWith('{')) {
        final decoded = jsonDecode(body);
        if (decoded is Map) {
          return (json: Map<String, dynamic>.from(decoded), setCookies: setCookies);
        }
      }
      final status = response.statusCode ?? 0;
      if (status >= 400) throw ApiException('HTTP $status');
      throw ApiException('登录接口返回格式错误');
    } on DioException catch (error) {
      throw dioError(error);
    }
  }

  // ---- Pure response parsers (unit-tested) ------------------------------------------------

  static String? errorCodeOf(Map<String, dynamic> root) {
    final errno = idOf(root['errno']);
    if (errno != null && errno.isNotEmpty && errno != '0') return errno;
    final errorCode = idOf(root['error_code']);
    if (errorCode != null && errorCode.isNotEmpty && errorCode != '0') return errorCode;
    return null;
  }

  static String errorMessageOf(Map<String, dynamic> root) {
    final text = textOf(root['errmsg']) ?? textOf(root['error']) ?? textOf(root['msg']);
    if (text != null && text.isNotEmpty) return text;
    final code = errorCodeOf(root);
    return code != null ? '请求失败（$code）' : '请求失败';
  }

  static ClientLoginOutcome parseLoginResponse(
    Map<String, dynamic> root, [
    List<String> setCookies = const [],
  ]) {
    final code = errorCodeOf(root);
    final errUrl = textOf(root['errurl']) ?? textOf(root['error_url']) ?? '';
    final msg = errorMessageOf(root);

    if (code == null || code == '0') {
      final parsed = parseLoginResult(root, setCookies);
      if (parsed != null) return ClientLoginSuccess(parsed);
      if (errUrl.isNotEmpty) return ClientLoginWebVerify(url: errUrl, message: msg);
      throw ApiException(msg);
    }
    if (errUrl.isNotEmpty) {
      return ClientLoginWebVerify(url: errUrl, message: msg);
    }
    if (code == '-1005') {
      final ann = asMap(root['annotations']);
      final pic = textOf(ann?['pic']) ?? '';
      final cpt = textOf(ann?['cpt']) ?? '';
      final entry = textOf(ann?['entry']) ?? '';
      if (pic.isNotEmpty || cpt.isNotEmpty) {
        return ClientLoginCaptcha(ClientCaptchaChallenge(
          picUrl: pic,
          cpt: cpt,
          entry: entry,
          message: msg,
        ));
      }
    }
    if (code == '-1007') {
      final phones = parseSafetyPhones(root);
      final retcode = textOf(root['retcode']) ?? '';
      if (phones.isNotEmpty && retcode.isNotEmpty) {
        return ClientLoginSafetyVerify(ClientSafetyChallenge(
          retcode: retcode,
          phones: phones,
          message: msg,
        ));
      }
    }
    throw ApiException(msg, code: int.tryParse(code));
  }

  static List<ClientVerifyPhone> parseSafetyPhones(Map<String, dynamic> root) {
    final out = <ClientVerifyPhone>[];
    final seen = <String>{};
    void add(String? phone, String? code) {
      if (phone == null || phone.isEmpty) return;
      final c = code ?? '';
      if (seen.add('$c:$phone')) out.add(ClientVerifyPhone(phone: phone, code: c));
    }

    final list = root['phone_list'];
    if (list is List) {
      for (final item in list) {
        final map = asMap(item);
        if (map != null) add(textOf(map['phone']), textOf(map['code']));
      }
    }
    add(textOf(root['phone']), textOf(root['code']));
    return out;
  }

  static ClientLoginResult? parseLoginResult(
    Map<String, dynamic> root, [
    List<String> setCookies = const [],
  ]) {
    final gsid = textOf(root['gsid']) ?? '';
    final cookies = domainTableFromClientCookie(root['cookie'], setCookies);
    final header = CookieVault.authHeaderFor(cookies, 'm.weibo.cn');
    if (gsid.isEmpty && header.isEmpty) return null;
    final oauth = asMap(root['oauth2.0']);
    return ClientLoginResult(
      uid: idOf(root['uid']) ?? '',
      gsid: gsid,
      sut: textOf(root['sut']) ?? '',
      cookie: header,
      accessToken: textOf(oauth?['access_token']) ?? '',
      expires: intOf(oauth?['expires']) ?? 0,
      cookies: cookies,
    );
  }

  /// Parses `account/login`'s multi-domain `cookie` object into a [CookieTable].
  static CookieTable domainTableFromClientCookie(
    dynamic raw, [
    List<String> setCookies = const [],
  ]) {
    final out = <String, Map<String, String>>{};

    void put(String domain, Map<String, String> pairs) {
      if (pairs.isEmpty) return;
      (out[domain] ??= <String, String>{}).addAll(pairs);
    }

    if (raw is String) {
      put(CookieVault.weiboCn, splitCookiePairs(raw));
    } else if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final inner = map['cookie'];
      Map<String, dynamic>? table;
      if (inner is String) {
        put(CookieVault.weiboCn, splitCookiePairs(inner));
      } else if (inner is Map) {
        table = Map<String, dynamic>.from(inner);
      } else {
        table = map;
      }
      if (table != null) {
        for (final entry in table.entries) {
          final key = entry.key;
          final val = entry.value?.toString() ?? '';
          if (val.isEmpty) continue;
          if (key.contains('.')) {
            put(key, splitCookiePairs(val));
          } else if (val.contains('=')) {
            put(CookieVault.weiboCn, splitCookiePairs(val));
          } else if (key != 'uid') {
            put(CookieVault.weiboCn, {key: val});
          }
        }
      }
    }

    if (setCookies.isNotEmpty) {
      final pairs = <String, String>{};
      for (final header in setCookies) {
        final pair = header.split(';').first.trim();
        final eq = pair.indexOf('=');
        if (eq > 0) pairs[pair.substring(0, eq).trim()] = pair.substring(eq + 1).trim();
      }
      put(CookieVault.weiboCn, pairs);
    }
    return out;
  }

  static Map<String, String> splitCookiePairs(String text) {
    final out = <String, String>{};
    for (final line in text.split('\n')) {
      for (final segment in line.split(';')) {
        final trimmed = segment.trim();
        final eq = trimmed.indexOf('=');
        if (eq <= 0) continue;
        final name = trimmed.substring(0, eq).trim();
        if (_cookieAttrs.contains(name.toLowerCase())) continue;
        out[name] = trimmed.substring(eq + 1).trim();
      }
    }
    return out;
  }

  // ---- errurl WebVerify redirect / JSBridge parsers ---------------------------------------

  static VerifyRedirectAction parseVerifyRedirectAction(String target) {
    final trimmed = target.trim();
    if (trimmed.isEmpty) return const VerifyIgnore();
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('sinaweibo://bridge_invoke_message')) {
      return const VerifyBridgeInvoke();
    }
    if (lower.startsWith('sinaweibo://bridge_transfer_data/')) {
      final payload = trimmed.substring('sinaweibo://bridge_transfer_data/'.length);
      final sep = payload.indexOf('&');
      if (sep > 0) {
        final scene = payload.substring(0, sep);
        final encoded = payload.substring(sep + 1);
        String decoded;
        try {
          decoded = utf8.decode(base64Decode(encoded));
        } catch (_) {
          decoded = encoded;
        }
        return VerifyBridgeTransfer(scene: scene, data: decoded);
      }
    }
    final alt = extractAltFromUrl(trimmed);
    if (alt != null) return VerifySubmitAlt(alt);
    if (lower.startsWith('sinaweibo://browser/close') ||
        lower.startsWith('sinaweibo://close') ||
        lower.startsWith('sinaweibo://finish') ||
        (lower.startsWith('sinaweibo://') && _urlParam(trimmed, 'type')?.toLowerCase() == 'close')) {
      return const VerifyCloseAndRetry();
    }
    final inner = extractFallbackHttpUrl(trimmed);
    if (inner != null) {
      final nestedAlt = extractAltFromUrl(inner);
      if (nestedAlt != null) return VerifySubmitAlt(nestedAlt);
      return VerifyLoadUrl(inner);
    }
    return const VerifyIgnore();
  }

  static String? extractAltFromUrl(String raw, [int depth = 0]) {
    if (raw.isEmpty || depth > 3) return null;
    final direct = _urlParam(raw, 'alt');
    if (direct != null && direct.isNotEmpty) return direct;
    for (final key in const ['scheme', 'url', 'r', 'backurl']) {
      final nested = _urlParam(raw, key);
      if (nested == null) continue;
      final found = extractAltFromUrl(nested, depth + 1);
      if (found != null && found.isNotEmpty) return found;
    }
    return null;
  }

  static String? extractAltFromBridgeItem(Map<String, dynamic> item) {
    final direct = textOf(item['alt']);
    if (direct != null && direct.isNotEmpty) return direct;
    final params = _asJsonMap(item['params']);
    if (params != null) {
      final pAlt = textOf(params['alt']);
      if (pAlt != null && pAlt.isNotEmpty) return pAlt;
      final pDataAlt = textOf(_asJsonMap(params['data'])?['alt']);
      if (pDataAlt != null && pDataAlt.isNotEmpty) return pDataAlt;
      for (final key in const ['url', 'scheme']) {
        final candidate = textOf(params[key]);
        if (candidate != null) {
          final found = extractAltFromUrl(candidate);
          if (found != null) return found;
        }
      }
    }
    final dataAlt = textOf(_asJsonMap(item['data'])?['alt']);
    if (dataAlt != null && dataAlt.isNotEmpty) return dataAlt;
    return null;
  }

  static String? extractBridgeTargetUrl(Map<String, dynamic> item) {
    final params = _asJsonMap(item['params']);
    for (final source in [?params, item]) {
      for (final key in const ['url', 'scheme', 'href']) {
        final val = textOf(source[key])?.trim();
        if (val != null && val.isNotEmpty) return val;
      }
    }
    return null;
  }

  static String? extractFallbackHttpUrl(String raw) {
    if (!raw.toLowerCase().startsWith('sinaweibo://')) return null;
    for (final key in const ['url', 'r', 'backurl']) {
      final val = _urlParam(raw, key);
      if (val != null && (val.startsWith('https://') || val.startsWith('http://'))) {
        return val;
      }
    }
    return null;
  }

  static bool isPostVerifyLandingUrl(String raw) {
    final host = Uri.tryParse(raw.trim())?.host.toLowerCase() ?? '';
    return host == 'm.weibo.cn' || host == 'weibo.com' || host == 'www.weibo.com';
  }

  static Map<String, dynamic>? _asJsonMap(dynamic value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    if (value is String && value.trimLeft().startsWith('{')) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  static String? _urlParam(String raw, String name) {
    final sections = <String>[];
    final qIdx = raw.indexOf('?');
    final hIdx = raw.indexOf('#');
    if (qIdx >= 0) {
      final queryEnd = hIdx > qIdx ? hIdx : raw.length;
      sections.add(raw.substring(qIdx + 1, queryEnd));
    }
    if (hIdx >= 0 && hIdx + 1 < raw.length) {
      final frag = raw.substring(hIdx + 1);
      final fq = frag.indexOf('?');
      sections.add(fq >= 0 ? frag.substring(fq + 1) : frag);
    }
    final target = name.toLowerCase();
    for (final section in sections) {
      for (final part in section.split('&')) {
        final eq = part.indexOf('=');
        if (eq <= 0) continue;
        if (part.substring(0, eq).toLowerCase() != target) continue;
        final encoded = part.substring(eq + 1);
        String decoded;
        try {
          decoded = Uri.decodeQueryComponent(encoded).trim();
        } catch (_) {
          decoded = encoded.trim();
        }
        if (decoded.isNotEmpty) return decoded;
      }
    }
    return null;
  }

  static String _randomHex(int length) {
    final rng = Random.secure();
    const chars = '0123456789abcdef';
    return List.generate(length, (_) => chars[rng.nextInt(16)]).join();
  }

  static String _uuidV4() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int from, int to) =>
        bytes.sublist(from, to).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }
}
