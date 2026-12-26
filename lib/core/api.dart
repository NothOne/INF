import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show PlatformDispatcher;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'emoji.dart';
import 'cached_page.dart';
import 'cookie_vault.dart';
import 'image_url.dart';
import 'links.dart';
import 'models.dart';
import 'native.dart';
import 'parse.dart';
import 'prefs.dart';
import 'session.dart';
import 'weibo_com_session.dart';

part 'api_feeds.dart';
part 'api_statuses.dart';
part 'api_weibo_com.dart';
part 'api_search_topic.dart';
part 'api_notify_message.dart';
part 'api_relations.dart';
part 'api_comments.dart';
part 'api_writes.dart';
part 'api_live.dart';

class LoginRequiredException implements Exception {
  final String? loginUrl;

  /// The answer was not JSON. A signed-out client gets the passport page here, but so does one
  /// caught by risk control or a captive portal, so this alone does not prove the session ended.
  final bool unparsable;
  LoginRequiredException([this.loginUrl, this.unparsable = false]);
  @override
  String toString() => '需要登录微博';
}

class ApiException implements Exception {
  final String message;
  final int? code;

  /// Set where the transport already knows what went wrong, so [Failure.from] does not have to
  /// re-derive it from the message. Null for everything thrown by a caller, which leaves the
  /// classification to the envelope's code and wording.
  final FailureKind? kind;

  ApiException(this.message, {this.code, this.kind});

  @override
  String toString() => message;
}

/// What the transport can tell about a failure without guessing: it never reached the service, or
/// the service answered something that is not the shape this app reads.
enum FailureKind { network, parse }

/// A write Weibo will take only after its captcha; [captchaId] is what the puzzle is issued for.
class CaptchaRequiredException extends ApiException {
  final String captchaId;
  CaptchaRequiredException(super.message, {required this.captchaId});
}

/// Shared Dio transport error mapping used across m.weibo.cn, weibo.com, and api.weibo.com.
Exception dioError(DioException error) {
  final type = error.type;
  if (type == DioExceptionType.connectionTimeout ||
      type == DioExceptionType.sendTimeout ||
      type == DioExceptionType.receiveTimeout) {
    return ApiException('网络连接超时', kind: FailureKind.network);
  }
  if (type == DioExceptionType.connectionError || type == DioExceptionType.badCertificate) {
    return ApiException('网络连接失败', kind: FailureKind.network);
  }
  return ApiException(error.message ?? '网络请求失败', kind: FailureKind.network);
}

/// Calls the JSON endpoints used by m.weibo.cn, with the same paths, parameters and headers the
/// Compose app verified on-device. Only the HTTP engine changed (OkHttp -> Dio).
class WeiboApi {
  WeiboApi._(this.session)
      : _dio = Dio(BaseOptions(
          baseUrl: 'https://m.weibo.cn',
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 30),
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        )),
        _publicDio = Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 30),
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        )) {
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final headers = options.headers;
        headers['User-Agent'] = session.userAgent;
        headers['Accept'] = 'application/json, text/plain, */*';
        headers['X-Requested-With'] = 'XMLHttpRequest';
        headers['MWeibo-Pwa'] = '1';
        headers.putIfAbsent('Referer', () => '$_web/');
        if (session.cookieHeader.isNotEmpty && options.uri.host == 'm.weibo.cn') {
          headers['Cookie'] = session.cookieHeader;
        }
        if (options.method != 'GET' && session.xsrf != null) {
          headers.putIfAbsent('X-XSRF-TOKEN', () => session.xsrf!);
        }
        handler.next(options);
      },
      onResponse: (response, handler) {
        final setCookies = response.headers.map['set-cookie'];
        if (setCookies != null && response.requestOptions.uri.host == 'm.weibo.cn') {
          final reqCookie = response.requestOptions.headers['Cookie']?.toString();
          session.absorbSetCookies(
            setCookies,
            url: response.requestOptions.uri,
            hadAuthCookie: CookieVault.headerHasSignedInSub(reqCookie),
          );
        }
        handler.next(response);
      },
    ));
    // Non-m.weibo.cn hosts (weibo.com, passport, m.s.weibo.com) use a separate Dio with no
    // m.weibo.cn cookie/XSRF/PWA interceptor so credentials and site headers never leak across hosts.
    _publicDio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final headers = options.headers;
        headers.putIfAbsent('User-Agent', () => session.userAgent);
        headers.putIfAbsent('Accept', () => 'application/json, text/plain, */*');
        handler.next(options);
      },
      onResponse: (response, handler) {
        final setCookies = response.headers.map['set-cookie'];
        final uri = response.requestOptions.uri;
        if (setCookies != null && setCookies.isNotEmpty && CookieVault.isWeiboHost(uri.host)) {
          final reqCookie = response.requestOptions.headers['Cookie']?.toString();
          if (CookieVault.headerHasSignedInSub(reqCookie)) {
            session.absorbSetCookies(setCookies, url: uri, hadAuthCookie: true);
          }
        }
        handler.next(response);
      },
    ));
  }

  static final WeiboApi instance = WeiboApi._(Session.instance);
  static const _web = 'https://m.weibo.cn';

  final Session session;
  final Dio _dio;
  final Dio _publicDio;

  Future<WeiboConfig> config() async {
    final data = await _get('api/config');
    final json = asMap(data);
    final config = WeiboConfig(
      login: json?['login'] == true,
      uid: idOf(json?['uid']),
      st: textOf(json?['st']),
    );
    if (config.st != null) session.st = config.st;
    return config;
  }

  // ---- feeds --------------------------------------------------------------------------------

  Future<dynamic> _listFeed(String path, String? cursor, Map<String, dynamic>? params, _BodyParser parse) =>
      _get(path, query: {...?params, 'max_id': cursor}, emptyIsOk: true, parse: parse);

  Future<dynamic> _cardFeed(String containerId, int page, _BodyParser parse) => _get(
        'api/container/getIndex',
        query: {
          'containerid': containerId,
          if (page > 1) 'page': page.toString(),
        },
        emptyIsOk: true,
        parse: parse,
      );

  // ---- statuses -----------------------------------------------------------------------------

  /// weibo.com's `profile/feature` hands a visitor m.weibo.cn's profile containers, paged by number.
  Future<PageResult<Status>> _profileContainer(String uid, String containerId, String? cursor) async {
    final page = int.tryParse(cursor ?? '') ?? 1;
    final data = await _asVisitor((cookie) => _getPublic(
          'https://weibo.com/ajax/profile/feature',
          query: {'containerid': containerId, if (page > 1) 'page': '$page'},
          referer: 'https://weibo.com/u/$uid',
          cookie: cookie,
        ));
    return parseContainerStatuses(data, page);
  }

  /// A weibo.com request behind the visitor wall; a refused or [accept]-failing answer gets one
  /// more try with a new visitor cookie.
  Future<T> _asVisitor<T>(Future<T> Function(String cookie) request, {bool Function(T result)? accept}) async {
    for (var attempt = 0;; attempt++) {
      try {
        final result = await request(await _visitorCookie());
        if (attempt > 0 || (accept?.call(result) ?? true)) return result;
      } catch (_) {
        if (attempt > 0) rethrow;
      }
      _visitor = null;
    }
  }

  Future<String>? _visitor;

  Future<String> _visitorCookie() => _visitor ??= _newVisitor()..catchError((_) {
        _visitor = null;
        return '';
      });

  /// passport.weibo.com hands any client an anonymous SUB/SUBP pair, wrapped in a JSONP callback.
  Future<String> _newVisitor() async {
    final response = await _publicDio.post<String>(
      'https://passport.weibo.com/visitor/genvisitor2',
      data: {'cb': 'visitor_gray_callback', 'tid': '', 'from': 'weibo'},
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        responseType: ResponseType.plain,
        headers: {'Referer': 'https://passport.weibo.com/visitor/visitor'},
      ),
    );
    final body = response.data ?? '';
    final start = body.indexOf('(');
    final end = body.lastIndexOf(')');
    if (start < 0 || end <= start) throw ApiException('游客身份获取失败');
    final data = asMap(asMap(jsonDecode(body.substring(start + 1, end)))?['data']);
    final sub = textOf(data?['sub']);
    if (sub == null || sub.isEmpty) throw ApiException('游客身份获取失败');
    return 'SUB=$sub; SUBP=${textOf(data?['subp']) ?? ''}';
  }

  Future<dynamic> _searchPage(String query, int type, int page) => _get(
        'api/container/getIndex',
        query: {
          'containerid': '100103type=$type&q=$query',
          'page_type': 'searchall',
          if (page > 1) 'page': page.toString(),
        },
        emptyIsOk: true,
      );

  /// m.s.weibo.com only answers its own topic page.
  String _vtopic(String topic) => 'https://m.s.weibo.com/vtopic/detail_new?q=${Uri.encodeQueryComponent(topic)}';

  Future<PageResult<Status>> _containerStatuses(String containerId, String? cursor) async {
    final page = int.tryParse(cursor ?? '') ?? 1;
    final data = await _get(
      'api/container/getIndex',
      query: {
        'containerid': containerId,
        'page_type': 'searchall',
        if (page > 1) 'page': page.toString(),
      },
    );
    return parseContainerStatuses(data, page);
  }

  // ---- notifications and messages -----------------------------------------------------------

  /// [parse], when given, turns the answer's payload into what the call returns, on the same
  /// isolate that decoded it; see [_readBody].
  Future<dynamic> _get(
    String path, {
    Map<String, dynamic>? query,
    bool emptyIsOk = false,
    String? referer,
    bool returnRoot = false,
    _BodyParser? parse,
  }) async {
    try {
      final params = <String, String>{};
      query?.forEach((key, value) {
        if (value != null) params[key] = value.toString();
      });
      final response = await _dio.get(
        '/$path',
        queryParameters: params.isEmpty ? null : params,
        options: Options(headers: referer == null ? null : {'Referer': referer}),
      );
      return await _decodeEnvelope(response, emptyIsOk, returnRoot: returnRoot, parse: parse);
    } on DioException catch (error) {
      throw _dioError(error);
    }
  }

  /// An anonymous weibo.com endpoint: no m.weibo.cn cookie, and a refusal is just an error, never
  /// a sign the session ended.
  /// [whole] is for the endpoints that answer without a `data` wrapper.
  Future<dynamic> _getPublic(
    String url, {
    Map<String, String>? query,
    String? referer,
    String? cookie,
    String? xsrf,
    bool whole = false,
    _BodyParser? parse,
  }) async {
    try {
      final response = await _publicDio.get(
        url,
        queryParameters: query,
        options: Options(headers: {
          'Referer': referer ?? 'https://weibo.com/',
          'Cookie': ?cookie,
          'X-XSRF-TOKEN': ?xsrf,
        }),
      );
      return await _publicEnvelope(response, whole, parse: parse);
    } on DioException catch (error) {
      throw _dioError(error);
    }
  }

  Future<dynamic> _publicEnvelope(
    Response response,
    bool whole, {
    bool allowMissingOk = false,
    _BodyParser? parse,
  }) async {
    final status = response.statusCode ?? 0;
    final read = await _read(
      response.data as String,
      parse: parse == null || status >= 400 ? null : _publicPayload(parse, whole),
    );
    if (read.unparsable) {
      if (status >= 400) throw ApiException('HTTP $status');
      throw ApiException('接口返回格式错误', kind: FailureKind.parse);
    }
    if (read.parsed != null) return read.parsed;
    final map = asMap(read.root);
    // weibo.com refuses with the sentence in the body even when the status is 400 — the edit check
    // answers `{"ok":0,"message":"not your own weibo!"}` that way — so read the body first.
    if (status >= 400) {
      throw ApiException(
        textOf(map?['message']) ?? textOf(map?['msg']) ?? textOf(map?['error']) ?? 'HTTP $status',
      );
    }
    if (map != null && intOf(map['ok']) == -100) {
      throw LoginRequiredException(textOf(map['url']));
    }
    if (map == null || !_publicOk(map, allowMissingOk: allowMissingOk)) {
      throw ApiException(
        textOf(map?['msg']) ?? textOf(map?['message']) ?? textOf(map?['error']) ?? '接口返回格式错误',
      );
    }
    final data = whole ? map : map['data'];
    return parse == null ? data : parse(data);
  }

  /// weibo.com as the signed-in account: the WebView's weibo.com cookies, which the passport
  /// login set alongside m.weibo.cn's.
  Future<dynamic> _getWeiboCom(
    String path,
    Map<String, String> query, {
    required String referer,
    bool whole = false,
    _BodyParser? parse,
  }) async {
    final (cookie, xsrf) = await WeiboComSession.instance.cookie();
    return _getPublic(
      'https://weibo.com/ajax/$path',
      query: query,
      referer: referer,
      cookie: cookie,
      xsrf: xsrf,
      whole: whole,
      parse: parse,
    );
  }

  /// Uses the signed-in weibo.com cookie when present, otherwise falls back to a visitor cookie.
  Future<T> _getWeiboComOrVisitor<T>(
    Future<T> Function(String cookie, String? xsrf) request, {
    bool Function(T value)? accept,
  }) async {
    final (cookie, xsrf) = await WeiboComSession.instance.cookie();
    if (WeiboComSession.hasAuth(cookie)) {
      try {
        final value = await request(cookie, xsrf);
        if (accept == null || accept(value)) return value;
      } catch (_) {}
    }
    return _asVisitor((visitorCookie) => request(visitorCookie, null), accept: accept);
  }

  /// weibo.com's JSON writes check `X-XSRF-TOKEN` against the `XSRF-TOKEN` cookie.
  Future<dynamic> _postWeiboCom(
    String path,
    Map<String, Object> body, {
    required String referer,
    bool allowMissingOk = false,
  }) async {
    final (cookie, xsrf) = await WeiboComSession.instance.cookie();
    try {
      final response = await _publicDio.post(
        'https://weibo.com/ajax/$path',
        data: jsonEncode(body),
        options: Options(
          contentType: Headers.jsonContentType,
          headers: {
            'Referer': referer,
            'Origin': 'https://weibo.com',
            'X-Requested-With': 'XMLHttpRequest',
            'Cookie': cookie,
            'X-XSRF-TOKEN': xsrf,
          },
        ),
      );
      return await _publicEnvelope(response, true, allowMissingOk: allowMissingOk);
    } on DioException catch (error) {
      throw _dioError(error);
    }
  }

  /// weibo.com's form-encoded writes (`statuses/update`, `statuses/normal_repost`, etc.).
  Future<dynamic> _postWeiboComForm(
    String path,
    Map<String, String> fields, {
    required String referer,
  }) async {
    final (cookie, xsrf) = await WeiboComSession.instance.cookie();
    try {
      final response = await _publicDio.post(
        'https://weibo.com/ajax/$path',
        data: fields,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {
            'Referer': referer,
            'Origin': 'https://weibo.com',
            'X-Requested-With': 'XMLHttpRequest',
            'Cookie': cookie,
            'X-XSRF-TOKEN': xsrf,
          },
        ),
      );
      return await _publicEnvelope(response, true);
    } on DioException catch (error) {
      throw _dioError(error);
    }
  }

  /// Form POST to an anonymous public endpoint (such as `ai.s.weibo.com`) returning raw JSON.
  Future<dynamic> _postPublicForm(
    String url,
    Map<String, String> fields, {
    String? referer,
  }) async {
    try {
      final response = await _publicDio.post(
        url,
        data: fields,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {'Referer': ?referer},
        ),
      );
      final status = response.statusCode ?? 0;
      if (status >= 400) throw ApiException('HTTP $status');
      final body = response.data;
      try {
        return body is String ? jsonDecode(body) : body;
      } on FormatException {
        throw ApiException('接口返回格式错误', kind: FailureKind.parse);
      }
    } on DioException catch (error) {
      throw _dioError(error);
    }
  }

  /// GET against weibo.com's `ajax_proxy/*` super-topic endpoints.
  ///
  /// Works both signed in (attaching the weibo.com cookie + XSRF for personalised follow/check-in
  /// state) and anonymously. Responses do not use the `{ok: 1, data: ...}` envelope: `chaohua/page`
  /// returns `{items, header, channelInfo, moreInfo}` directly, while `chaohua/page/extend` returns
  /// `{code: 10000, ...}`. Large pages are decoded and parsed off the UI isolate via [_read].
  Future<dynamic> _getChaohua(
    String path,
    Map<String, String> query, {
    required String referer,
    _BodyParser? parse,
  }) async {
    final (cookie, xsrf) = await WeiboComSession.instance.cookie();
    final authed = WeiboComSession.hasAuth(cookie);
    try {
      final response = await _publicDio.get(
        'https://weibo.com/ajax_proxy/$path',
        queryParameters: query,
        options: Options(headers: {
          'Referer': referer,
          'X-Requested-With': 'XMLHttpRequest',
          'client-version': 'v2.47.42',
          if (authed) 'Cookie': cookie,
          if (authed && xsrf.isNotEmpty) 'X-XSRF-TOKEN': xsrf,
        }),
      );
      final status = response.statusCode ?? 0;
      final read = await _read(
        response.data as String,
        parse: parse == null || status >= 400 ? null : _chaohuaPayload(parse),
      );
      if (read.unparsable) {
        if (status >= 400) throw ApiException('HTTP $status');
        throw ApiException('接口返回格式错误', kind: FailureKind.parse);
      }
      if (read.parsed != null) return read.parsed;
      final map = asMap(read.root);
      if (status >= 400) {
        throw ApiException(textOf(map?['msg']) ?? textOf(map?['message']) ?? 'HTTP $status');
      }
      final code = intOf(map?['code']);
      if (code == 100003) throw LoginRequiredException(null);
      if (code != null && code != 10000 && code != 100000) {
        throw ApiException(textOf(map?['msg']) ?? textOf(map?['message']) ?? '超话接口错误（$code）', code: code);
      }
      return parse == null ? map : parse(map);
    } on DioException catch (error) {
      throw _dioError(error);
    }
  }

  /// Form-encoded POST against weibo.com's `ajax_proxy/*` super-topic write endpoints (check-in,
  /// follow, unfollow). Returns the raw JSON map so callers can inspect `code` (`100000`, `10000`,
  /// `382004`, `100003`).
  Future<Map<String, dynamic>?> _postChaohua(
    String path,
    Map<String, String> fields, {
    required String referer,
  }) async {
    final (cookie, xsrf) = await WeiboComSession.instance.cookie();
    if (!WeiboComSession.hasAuth(cookie)) {
      throw ApiException('该操作需要 weibo.com 登录态，请在「我的」重新登录一次微博');
    }
    try {
      final response = await _publicDio.post(
        'https://weibo.com/ajax_proxy/$path',
        data: fields,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {
            'Referer': referer,
            'Origin': 'https://weibo.com',
            'X-Requested-With': 'XMLHttpRequest',
            'client-version': 'v2.47.42',
            'Cookie': cookie,
            if (xsrf.isNotEmpty) 'X-XSRF-TOKEN': xsrf,
          },
        ),
      );
      final status = response.statusCode ?? 0;
      final read = await _read(response.data as String);
      if (read.unparsable) {
        if (status >= 400) throw ApiException('HTTP $status');
        throw ApiException('接口返回格式错误', kind: FailureKind.parse);
      }
      final map = asMap(read.root);
      if (status >= 400) {
        throw ApiException(textOf(map?['msg']) ?? textOf(map?['message']) ?? 'HTTP $status');
      }
      return map;
    } on DioException catch (error) {
      throw _dioError(error);
    }
  }

  /// The cookie header and its XSRF token. weibo.com sets the token on its first page load, which
  /// the WebView may never have made; it only has to match, so one is made up then.
  /// m.weibo.cn adds the screen size in CSS pixels to every post.
  String get _screen {
    final view = PlatformDispatcher.instance.implicitView;
    if (view == null) return 'screen:412x915';
    final size = view.physicalSize / view.devicePixelRatio;
    return 'screen:${size.width.round()}x${size.height.round()}';
  }

  /// Shows Weibo's captcha and completes with the fields to resend the refused write with, or
  /// null when the reader gave up. Set by the app, which owns the UI.
  static Future<Map<String, String>?> Function(String captchaId)? captchaSolver;

  Future<dynamic> _post(
    String path,
    Map<String, String?> fields, {
    String? referer,
  }) async {
    try {
      return await _postOnce(path, fields, referer: referer);
    } on CaptchaRequiredException catch (error) {
      final solve = captchaSolver;
      if (solve == null) rethrow;
      final passed = await solve(error.captchaId);
      if (passed == null) throw ApiException('没有完成安全验证，操作未执行');
      return _postOnce(path, {...fields, ...passed}, referer: referer);
    }
  }

  Future<dynamic> _postOnce(
    String path,
    Map<String, String?> fields, {
    String? referer,
  }) async {
    try {
      final st = await _token(refresh: true);
      final response = await _dio.post(
        '/$path',
        data: <String, String>{
          for (final entry in fields.entries)
            if (entry.value != null) entry.key: entry.value!,
          'st': st,
          '_spr': _screen,
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {
            'X-XSRF-TOKEN': st,
            'Origin': _web,
            'Referer': ?referer,
          },
        ),
      );
      return await _decodeEnvelope(response, false);
    } on DioException catch (error) {
      throw _dioError(error);
    }
  }

  Future<dynamic> _postMultipart(
    String path, {
    required Map<String, String> fields,
    required String fileField,
    required File file,
    String? referer,
  }) async {
    try {
      final st = await _token(refresh: true);
      final response = await _dio.post(
        '/$path',
        data: FormData.fromMap({
          'st': st,
          ...fields,
          fileField: await MultipartFile.fromFile(
            file.path,
            filename: file.path.split(Platform.pathSeparator).last,
            contentType: DioMediaType.parse(_imageType(file.path)),
          ),
        }),
        options: Options(headers: {
          'X-XSRF-TOKEN': st,
          'Origin': _web,
          'Referer': ?referer,
        }),
      );
      return await _decodeEnvelope(response, false);
    } on DioException catch (error) {
      throw _dioError(error);
    }
  }

  Future<dynamic> _decodeEnvelope(
    Response response,
    bool emptyIsOk, {
    bool returnRoot = false,
    _BodyParser? parse,
  }) async {
    final status = response.statusCode ?? 0;
    if (status >= 400) {
      throw ApiException('HTTP $status');
    }
    final read = await _read(
      response.data as String,
      emoji: true,
      parse: parse == null ? null : _weiboPayload(parse, returnRoot),
    );
    if (read.unparsable) throw LoginRequiredException(null, true);
    EmojiStore.instance.learn(read.emoji);
    if (read.parsed != null) return read.parsed;
    final map = asMap(read.root);
    if (map == null) throw ApiException('接口返回格式错误', kind: FailureKind.parse);
    final envelope = parseWeiboResult(map);
    if (envelope.isOk) {
      final data = returnRoot ? map : envelope.data;
      return parse == null ? data : parse(data);
    }
    if (envelope.needsLogin) {
      session.onLoginRequired();
      throw LoginRequiredException(envelope.loginUrl);
    }
    final captchaId = textOf(map['extra']);
    if (envelope.ok == 0 && textOf(map['error_type']) == 'captcha' && captchaId != null) {
      throw CaptchaRequiredException(envelope.message ?? '需要完成安全验证', captchaId: captchaId);
    }
    final code = envelope.errno ?? envelope.ok;
    if (emptyIsOk && (code == 0 || code == 100011)) return parse?.call(null);
    throw ApiException(envelope.message ?? '微博接口错误（$code）', code: code);
  }

  Future<String>? _tokenInFlight;

  Future<String> _token({bool refresh = false}) async {
    if (!refresh && session.st != null && session.st!.isNotEmpty) return session.st!;
    return _tokenInFlight ??= _fetchToken().whenComplete(() => _tokenInFlight = null);
  }

  Future<String> _fetchToken() async {
    final config = await this.config();
    final token = config.st;
    if (token == null || token.isEmpty) throw LoginRequiredException(null);
    session.st = token;
    return token;
  }

  /// Downloads a public media file (such as a CDN video) without leaking m.weibo.cn auth cookies
  /// to third-party hosts, supporting cancellation when the caller leaves the screen.
  Future<void> downloadMedia(
    String url,
    String savePath, {
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    final uri = Uri.tryParse(url);
    final isUploadWeibo = uri?.host == 'upload.api.weibo.com';
    final weiboCookie = isUploadWeibo ? (await WeiboComSession.instance.cookie()).$1 : '';
    final headers = <String, String>{
      'Referer': isUploadWeibo ? 'https://api.weibo.com/chat' : '$_web/',
      'User-Agent': session.userAgent,
      if (isUploadWeibo && weiboCookie.isNotEmpty)
        'Cookie': weiboCookie
      else if (uri?.host == 'm.weibo.cn' && session.cookieHeader.isNotEmpty)
        'Cookie': session.cookieHeader,
    };
    try {
      await _publicDio.download(
        url,
        savePath,
        cancelToken: cancelToken,
        onReceiveProgress: onReceiveProgress,
        options: Options(
          headers: headers,
          followRedirects: true,
          receiveTimeout: const Duration(minutes: 5),
        ),
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      throw _dioError(error);
    }
  }

  Exception _dioError(DioException error) => dioError(error);

  String _imageType(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  Future<PageResult<T>> _numberedPage<T>(
    String? cursor,
    Future<List<T>> Function(String page) fetch,
  ) async {
    final page = int.tryParse(cursor ?? '') ?? 1;
    final items = await fetch(page.toString());
    return PageResult(items, items.isEmpty ? null : (page + 1).toString());
  }
}

/// What a caller makes of an answer's payload. It runs on whichever isolate decoded the body, so it
/// has to be built where it captures only plain data — a top-level function or a [CachedPage]
/// method. A closure written inside a [WeiboApi] method can share a context with one that holds the
/// api, and the api's Dio cannot cross to another isolate.
typedef _BodyParser = Object? Function(dynamic data);

/// Below this a body is read where it arrived: starting an isolate costs more than it saves. A page
/// of posts or comments runs 30–300 KB; a write's answer, a few hundred bytes.
const _detachedBodyLength = 16 * 1024;

/// A body off the wire. [parsed] is the caller's parser's result for a successful answer, and then
/// [root] is left out, so a page coming back from the background isolate does not drag the whole
/// JSON tree with it. A refusal or a login wall comes back as [root] for the UI isolate to read.
typedef _Read = ({Object? root, Object? parsed, Map<String, String> emoji, bool unparsable});

typedef _ReadJob = ({String body, bool emoji, Object? Function(Object? root)? parse});

/// Decoding a page, walking it for emoji, parsing it and encoding it for the cache add up to tens
/// of milliseconds on a phone. On the UI isolate they land on whatever frame the answer arrives in:
/// mid-scroll for the next page of a feed, mid-push for a post's comments.
Future<_Read> _read(String body, {bool emoji = false, Object? Function(Object? root)? parse}) {
  final job = (body: body, emoji: emoji, parse: parse);
  if (body.length < _detachedBodyLength) return Future.value(_readBody(job));
  return Isolate.run(() => _readBody(job), debugName: 'read');
}

_Read _readBody(_ReadJob job) {
  final Object? root;
  try {
    root = jsonDecode(job.body);
  } on FormatException {
    return (root: null, parsed: null, emoji: const {}, unparsable: true);
  }
  final parsed = job.parse?.call(root);
  return (
    root: parsed == null ? root : null,
    parsed: parsed,
    emoji: job.emoji ? collectEmoji(root) : const {},
    unparsable: false,
  );
}

/// [parse] for an m.weibo.cn answer, run only on an `ok: 1` envelope so that anything else reaches
/// [WeiboApi._decodeEnvelope] whole.
Object? Function(Object? root) _weiboPayload(_BodyParser parse, bool returnRoot) => (root) {
      final envelope = parseWeiboResult(root);
      if (!envelope.isOk) return null;
      return parse(returnRoot ? asMap(root) : envelope.data);
    };

/// [parse] for a weibo.com answer, run only on one [_publicOk] accepts.
Object? Function(Object? root) _publicPayload(_BodyParser parse, bool whole) => (root) {
      final map = asMap(root);
      if (map == null || !_publicOk(map)) return null;
      return parse(whole ? map : map['data']);
    };

/// [parse] for an `ajax_proxy/chaohua/*` answer, run only when there is no error `code`.
Object? Function(Object? root) _chaohuaPayload(_BodyParser parse) => (root) {
      final map = asMap(root);
      if (map == null) return null;
      final code = intOf(map['code']);
      if (code != null && code != 10000 && code != 100000) return null;
      return parse(map);
    };

/// weibo.com answers {ok: 1}, m.s.weibo.com {code: "100000"}; passport's {retcode} is read by its
/// parser, since a QR code still waiting for its scan is an answer too.
bool _publicOk(Map<String, dynamic> map, {bool allowMissingOk = false}) {
  if (intOf(map['ok']) == -100) return false;
  if (map.containsKey('retcode')) return true;
  // `statuses/destroy` on weibo.com may return HTTP 200 with the deleted status object and omit `ok`.
  if (allowMissingOk && !map.containsKey('ok') && (map.containsKey('id') || map.containsKey('idstr'))) {
    return true;
  }
  return intOf(map['ok']) == 1 || textOf(map['code']) == '100000';
}

/// The containerid for a topic search. A blank keyword asks for the hashtag stream; a keyword
/// switches to the space-separated AND search, the only way m.weibo.cn narrows a topic.
String topicQuery(String name, String? keyword) {
  final topic = name.trim().replaceAll('#', '');
  final needle = (keyword ?? '').trim().replaceAll('#', '');
  if (needle.isEmpty) return '231522type=1&t=10&q=#$topic#';
  return '231522type=1&t=10&q=$topic $needle';
}
