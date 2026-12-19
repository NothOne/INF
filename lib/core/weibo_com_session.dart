import 'cookie_vault.dart';
import 'session.dart';

/// What a weibo.com request needs and an m.weibo.cn one does not: the `.weibo.com` cookie pair
/// from [Session]'s unified [CookieVault] and an XSRF token that matches it.
class WeiboComSession {
  WeiboComSession._();
  static final WeiboComSession instance = WeiboComSession._();

  /// The current `weibo.com` Cookie header from [Session]'s in-memory vault, for synchronous image
  /// and video headers (such as `upload.api.weibo.com/2/mss/msget`).
  String get cachedCookie => Session.instance.weiboComCookieHeader;

  /// Whether [cookie] carries a signed-in weibo.com session (non-empty, non-visitor `SUB=`).
  static bool hasAuth(String cookie) => CookieVault.headerHasSignedInSub(cookie);

  /// The cookie header and its XSRF token, read from [Session]'s persistent [CookieVault] without
  /// blocking on native WebView `CookieManager` IPC.
  Future<(String, String)> cookie() async => Session.instance.weiboComCookiePair();
}
