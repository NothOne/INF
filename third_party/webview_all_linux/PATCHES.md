# webview_all_linux 1.5.7 patches

Source: <https://pub.dev/packages/webview_all_linux> (MIT, see `LICENSE`).

Two local changes in `linux/src/webview/webview_environment.cc`:

1. `webkit_cookie_manager_set_accept_policy(..., WEBKIT_COOKIE_POLICY_ACCEPT_ALWAYS)` — Weibo's
   SSO chain writes cookies on several registrable domains while the login page is on another.
   Android's WebView needs `setAcceptThirdPartyCookies(true)` for the same reason (see
   `MainActivity` and `login_page.dart`); WebKitGTK's default rejects those.
2. `webkit_cookie_manager_set_persistent_storage(..., "<data>/cookies.sqlite", SQLITE)` when the
   app passes explicit data/cache paths via `ensureEnvironment` — otherwise cookies set in the
   WebView would not survive a restart.

`test/` and `example/` were left out when vendoring.
