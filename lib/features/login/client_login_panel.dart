import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/client_login_api.dart';
import '../../core/error_text.dart';
import '../../core/haptics.dart';
import '../../core/layout.dart';
import '../../core/session.dart';
import '../../core/widgets/smart_image.dart';
import '../../core/widgets/web_view.dart';

enum ClientLoginMode { sms, password }

sealed class _Stage {
  const _Stage();
}

class _StageCredentials extends _Stage {
  const _StageCredentials();
}

class _StageCaptcha extends _Stage {
  final ClientCaptchaChallenge challenge;
  const _StageCaptcha(this.challenge);
}

class _StageSafetyVerify extends _Stage {
  final ClientSafetyChallenge challenge;
  const _StageSafetyVerify(this.challenge);
}

class _StageWebVerify extends _Stage {
  final String url;
  const _StageWebVerify(this.url);
}

/// Native Android client login (`api.weibo.cn/2/account/login`) obtaining a long-lived `gsid`
/// that silently rotates all four Weibo cookie domains every 6 hours.
///
/// Supports direct SMS code, account + RSA password, `-1005` graphic captcha, `-1007` login-
/// protection SMS, and `errurl` H5 verification (`WeiboJSBridge` -> `alt`).
class ClientLoginPanel extends StatefulWidget {
  const ClientLoginPanel({
    super.key,
    required this.initialMode,
    required this.onSuccess,
    required this.onFallbackWeb,
    this.addAccount = false,
  });

  final ClientLoginMode initialMode;
  final VoidCallback onSuccess;
  final VoidCallback onFallbackWeb;
  final bool addAccount;

  @override
  State<ClientLoginPanel> createState() => _ClientLoginPanelState();
}

class _ClientLoginPanelState extends State<ClientLoginPanel> {
  late ClientLoginMode _mode = widget.initialMode;
  _Stage _stage = const _StageCredentials();

  final _phoneController = TextEditingController();
  final _smsCodeController = TextEditingController();
  final _accountController = TextEditingController();
  final _passwordController = TextEditingController();
  final _captchaController = TextEditingController();
  final _safetyCodeController = TextEditingController();

  bool _obscurePassword = true;
  bool _sending = false;
  bool _submitting = false;
  int _cooldown = 0;
  Timer? _cooldownTimer;

  int _selectedPhoneIndex = 0;
  String _safetyNumber = '';
  String? _hint;
  bool _hintIsError = false;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _phoneController.dispose();
    _smsCodeController.dispose();
    _accountController.dispose();
    _passwordController.dispose();
    _captchaController.dispose();
    _safetyCodeController.dispose();
    super.dispose();
  }

  void _setHint(String? text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _hint = text;
      _hintIsError = error;
    });
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldown = 60);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldown <= 1) {
        timer.cancel();
        setState(() => _cooldown = 0);
      } else {
        setState(() => _cooldown--);
      }
    });
  }

  Future<void> _completeResult(ClientLoginResult result) async {
    await Session.instance.finishClientLogin(result);
    if (!mounted) return;
    _passwordController.clear();
    widget.onSuccess();
  }

  Future<void> _handleOutcome(ClientLoginOutcome outcome) async {
    switch (outcome) {
      case ClientLoginSuccess(:final result):
        await _completeResult(result);
      case ClientLoginCaptcha(:final challenge):
        _captchaController.clear();
        setState(() => _stage = _StageCaptcha(challenge));
        _setHint(challenge.message.isNotEmpty ? challenge.message : '请输入图形验证码');
      case ClientLoginSafetyVerify(:final challenge):
        _safetyCodeController.clear();
        _selectedPhoneIndex = 0;
        _safetyNumber = '';
        _cooldownTimer?.cancel();
        setState(() {
          _cooldown = 0;
          _stage = _StageSafetyVerify(challenge);
        });
        _setHint(challenge.message.isNotEmpty ? challenge.message : '需要登录保护短信验证');
        if (challenge.phones.length == 1) {
          _sendSafetySms(challenge);
        }
      case ClientLoginWebVerify(:final url, :final message):
        setState(() => _stage = _StageWebVerify(url));
        _setHint(message.isNotEmpty ? message : '请在页面中完成安全验证');
    }
  }

  Future<void> _sendDirectSms() async {
    final phone = _phoneController.text.trim();
    if (phone.length < 11 || _sending || _cooldown > 0) return;
    setState(() => _sending = true);
    _setHint('正在发送验证码…');
    try {
      await ClientLoginApi.instance.sendSmsCode(phone);
      if (!mounted) return;
      Haptic.selection.play();
      _startCooldown();
      _setHint('验证码已发送，请查收短信');
    } catch (error) {
      Haptic.error.play();
      _setHint(friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _submitDirectSms() async {
    final phone = _phoneController.text.trim();
    final code = _smsCodeController.text.trim();
    if (phone.length < 11 || code.isEmpty || _submitting) return;
    setState(() => _submitting = true);
    _setHint('正在登录…');
    try {
      final result = await ClientLoginApi.instance.loginWithSms(phone, code);
      await _completeResult(result);
    } catch (error) {
      Haptic.error.play();
      final msg = friendlyError(error);
      _setHint(
        msg.contains('客户端') ? '当前通道被服务端拒绝，可改用账号密码或网页登录' : msg,
        error: true,
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _submitPassword({String? cpt, String? cptCode, String? alt}) async {
    final account = _accountController.text.trim();
    final password = _passwordController.text;
    if (alt == null && (account.isEmpty || password.isEmpty)) return;
    if (_submitting) return;
    setState(() => _submitting = true);
    _setHint('正在登录…');
    try {
      final outcome = await ClientLoginApi.instance.loginWithPassword(
        account: account,
        password: password,
        cpt: cpt,
        cptCode: cptCode,
        alt: alt,
      );
      if (!mounted) return;
      await _handleOutcome(outcome);
    } catch (error) {
      Haptic.error.play();
      _setHint(friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _sendSafetySms(ClientSafetyChallenge challenge) async {
    if (challenge.phones.isEmpty || _sending || _cooldown > 0) return;
    final target = challenge.phones[_selectedPhoneIndex.clamp(0, challenge.phones.length - 1)];
    setState(() => _sending = true);
    _setHint('正在向 ${ClientLoginApi.maskPhone(target.phone)} 发送验证码…');
    try {
      final sent = await ClientLoginApi.instance.sendSafetyVerifyCode(target, challenge.retcode);
      if (!mounted) return;
      Haptic.selection.play();
      _safetyNumber = sent.number;
      _startCooldown();
      _setHint(sent.message.isNotEmpty ? sent.message : '验证码已发送，请查收短信');
    } catch (error) {
      Haptic.error.play();
      _setHint(friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _submitSafetySms(ClientSafetyChallenge challenge) async {
    if (challenge.phones.isEmpty || _submitting) return;
    final sms = _safetyCodeController.text.trim();
    if (sms.isEmpty) return;
    final target = challenge.phones[_selectedPhoneIndex.clamp(0, challenge.phones.length - 1)];
    setState(() => _submitting = true);
    _setHint('正在验证并登录…');
    try {
      final outcome = await ClientLoginApi.instance.submitSafetyVerifyCode(
        account: _accountController.text.trim(),
        password: _passwordController.text,
        phone: target,
        retcode: challenge.retcode,
        number: _safetyNumber.isNotEmpty ? _safetyNumber : target.phone,
        smsCode: sms,
      );
      if (!mounted) return;
      await _handleOutcome(outcome);
    } catch (error) {
      Haptic.error.play();
      _setHint(friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _finishFromWebVerifyLanding() async {
    if (_submitting) return;
    setState(() {
      _stage = const _StageCredentials();
      _submitting = true;
    });
    _setHint('验证完成，正在登录…');
    try {
      // Retry password login first so we obtain a long-lived client `gsid` if Weibo cleared the risk gate.
      if (_accountController.text.trim().isNotEmpty && _passwordController.text.isNotEmpty) {
        try {
          final outcome = await ClientLoginApi.instance.loginWithPassword(
            account: _accountController.text.trim(),
            password: _passwordController.text,
          );
          if (outcome is ClientLoginSuccess) {
            await _completeResult(outcome.result);
            return;
          }
        } catch (_) {}
      }
      // Fall back to capturing the WebView session cookies landed after verification.
      if (await Session.instance.completeWebViewLogin(isolateFromActive: widget.addAccount)) {
        if (mounted) widget.onSuccess();
        return;
      }
      _setHint('验证已完成，请点击登录重试');
    } catch (error) {
      _setHint(friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (_stage) {
      _StageWebVerify(:final url) => _WebVerifyView(
          key: ValueKey(url),
          url: url,
          onAlt: (alt) {
            setState(() => _stage = const _StageCredentials());
            _submitPassword(alt: alt);
          },
          onCloseAndRetry: () {
            setState(() => _stage = const _StageCredentials());
            _submitPassword();
          },
          onLandedWithCookies: _finishFromWebVerifyLanding,
        ),
      _StageCaptcha(:final challenge) => _buildCaptcha(context, challenge),
      _StageSafetyVerify(:final challenge) => _buildSafetyVerify(context, challenge),
      _StageCredentials() => _buildCredentials(context),
    };
  }

  Widget _buildCredentials(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final gutter = contentGutter(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(20 + gutter, 16, 20 + gutter, 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        SegmentedButton<ClientLoginMode>(
          segments: const [
            ButtonSegment(value: ClientLoginMode.sms, icon: Icon(Icons.sms_outlined), label: Text('短信验证码')),
            ButtonSegment(value: ClientLoginMode.password, icon: Icon(Icons.password_rounded), label: Text('账号密码')),
          ],
          selected: {_mode},
          onSelectionChanged: (selection) {
            Haptic.selection.play();
            setState(() {
              _mode = selection.first;
              _hint = null;
            });
          },
        ),
        const SizedBox(height: 20),
        if (_mode == ClientLoginMode.sms) ...[
          TextField(
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(11)],
            decoration: const InputDecoration(
              labelText: '手机号',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _smsCodeController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                  decoration: const InputDecoration(
                    labelText: '短信验证码',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.tonal(
                onPressed: _phoneController.text.trim().length >= 11 && !_sending && _cooldown == 0
                    ? _sendDirectSms
                    : null,
                child: Text(_sending
                    ? '发送中…'
                    : _cooldown > 0
                        ? '${_cooldown}s'
                        : '获取验证码'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _phoneController.text.trim().length >= 11 &&
                    _smsCodeController.text.trim().isNotEmpty &&
                    !_submitting
                ? _submitDirectSms
                : null,
            child: Text(_submitting ? '登录中…' : '登录'),
          ),
        ] else ...[
          TextField(
            controller: _accountController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: '手机号或邮箱',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: '登录密码',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                icon: Icon(_obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
              ),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submitPassword(),
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _accountController.text.trim().isNotEmpty &&
                    _passwordController.text.isNotEmpty &&
                    !_submitting
                ? () => _submitPassword()
                : null,
            child: Text(_submitting ? '登录中…' : '登录'),
          ),
        ],
        if (_hint != null && _hint!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            _hint!,
            style: text.bodySmall?.copyWith(color: _hintIsError ? scheme.error : scheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          '通过客户端通道获取长效会话凭证（gsid），每 6 小时后台静默续签四域 Cookie，避免网页版定期掉登录。密码仅用于本次 RSA 加密提交，不在本地保存。',
          style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: widget.onFallbackWeb,
            child: const Text('遇到通道限制？改用官方网页登录'),
          ),
        ),
      ],
    );
  }

  Widget _buildCaptcha(BuildContext context, ClientCaptchaChallenge challenge) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final gutter = contentGutter(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(20 + gutter, 16, 20 + gutter, 24),
      children: [
        Text('请输入下图验证码后继续登录。', style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: 14),
        Row(
          children: [
            if (challenge.picUrl.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 140,
                  height: 48,
                  child: SmartImage(url: challenge.picUrl, fit: BoxFit.contain),
                ),
              ),
            const SizedBox(width: 12),
            TextButton(onPressed: _submitting ? null : () => _submitPassword(), child: const Text('换一张')),
          ],
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _captchaController,
          decoration: const InputDecoration(labelText: '图形验证码', border: OutlineInputBorder()),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _captchaController.text.trim().isNotEmpty && !_submitting
              ? () => _submitPassword(cpt: challenge.cpt, cptCode: _captchaController.text.trim())
              : null,
          child: Text(_submitting ? '提交中…' : '继续登录'),
        ),
        if (_hint != null && _hint!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(_hint!, style: text.bodySmall?.copyWith(color: _hintIsError ? scheme.error : scheme.onSurfaceVariant)),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _stage = const _StageCredentials()),
            child: const Text('返回账号密码'),
          ),
        ),
      ],
    );
  }

  Widget _buildSafetyVerify(BuildContext context, ClientSafetyChallenge challenge) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final gutter = contentGutter(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(20 + gutter, 16, 20 + gutter, 24),
      children: [
        Text(
          '当前账号开启了登录保护，请用绑定手机号接收一次短信验证码。',
          style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < challenge.phones.length; i++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: challenge.phones.length > 1
                ? Icon(
                    i == _selectedPhoneIndex ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                    color: i == _selectedPhoneIndex ? scheme.primary : scheme.onSurfaceVariant,
                  )
                : const Icon(Icons.phone_android_rounded),
            title: Text('验证手机：${ClientLoginApi.maskPhone(challenge.phones[i].phone)}'),
            onTap: challenge.phones.length > 1 ? () => setState(() => _selectedPhoneIndex = i) : null,
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _safetyCodeController,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                decoration: const InputDecoration(labelText: '短信验证码', border: OutlineInputBorder()),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton.tonal(
              onPressed: !_sending && _cooldown == 0 ? () => _sendSafetySms(challenge) : null,
              child: Text(_sending
                  ? '发送中…'
                  : _cooldown > 0
                      ? '${_cooldown}s'
                      : '发送验证码'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _safetyCodeController.text.trim().isNotEmpty && !_submitting
              ? () => _submitSafetySms(challenge)
              : null,
          child: Text(_submitting ? '验证中…' : '验证并登录'),
        ),
        if (_hint != null && _hint!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(_hint!, style: text.bodySmall?.copyWith(color: _hintIsError ? scheme.error : scheme.onSurfaceVariant)),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _stage = const _StageCredentials()),
            child: const Text('返回账号密码'),
          ),
        ),
      ],
    );
  }
}

/// H5 security verification WebView for client login `errurl`, injecting `assets/wbjs.js` and
/// forwarding `WeiboJSBridge` actions (`loginWithALT` -> `alt`, `closeBrowser` -> retry).
class _WebVerifyView extends StatefulWidget {
  const _WebVerifyView({
    super.key,
    required this.url,
    required this.onAlt,
    required this.onCloseAndRetry,
    required this.onLandedWithCookies,
  });

  final String url;
  final ValueChanged<String> onAlt;
  final VoidCallback onCloseAndRetry;
  final VoidCallback onLandedWithCookies;

  @override
  State<_WebVerifyView> createState() => _WebVerifyViewState();
}

class _WebVerifyViewState extends State<_WebVerifyView> {
  late final WebViewController _web;
  String _wbjsBody = '';
  Map<String, String> _env = const {};
  double _progress = 0;
  String? _loadError;
  bool _handled = false;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..addJavaScriptChannel('INFWeiboBridge', onMessageReceived: _onBridgeChannel)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) {
          if (mounted) setState(() => _loadError = null);
        },
        onProgress: (p) {
          if (mounted) setState(() => _progress = p / 100);
          if (p >= 10) _injectWbjs();
        },
        onPageFinished: (finishedUrl) {
          if (mounted) setState(() => _progress = 1);
          if (_handleRedirect(finishedUrl)) return;
          _injectWbjs();
          if (ClientLoginApi.isPostVerifyLandingUrl(finishedUrl) && !_handled) {
            _handled = true;
            widget.onLandedWithCookies();
          }
        },
        onWebResourceError: (error) {
          if (!(error.isForMainFrame ?? true)) return;
          if (mounted) setState(() => _loadError = '验证页面加载异常（${error.errorCode}）：${error.description}');
        },
        onNavigationRequest: (request) {
          if (_handleRedirect(request.url)) return NavigationDecision.prevent;
          final scheme = Uri.tryParse(request.url)?.scheme.toLowerCase();
          if (scheme == 'http' || scheme == 'https') return NavigationDecision.navigate;
          return NavigationDecision.prevent;
        },
      ));
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final results = await Future.wait([
      rootBundle.loadString('assets/wbjs.js').catchError((_) => ''),
      ClientLoginApi.instance.webVerifyEnv(),
    ]);
    if (!mounted) return;
    _wbjsBody = (results[0] as String).trim().replaceFirst(RegExp(r'^!'), '');
    _env = results[1] as Map<String, String>;
    final baseUa = Session.instance.userAgent;
    final clientUa = _env['ua'] ?? '';
    await _web.setUserAgent(clientUa.isEmpty ? baseUa : '$baseUa Weibo ($clientUa)');
    final platform = _web.platform;
    if (platform is AndroidWebViewController) {
      try {
        await AndroidWebViewCookieManager(const PlatformWebViewCookieManagerCreationParams())
            .setAcceptThirdPartyCookies(platform, true);
      } catch (_) {}
    }
    await _web.loadRequest(Uri.parse(widget.url));
  }

  void _injectWbjs() {
    if (_wbjsBody.isEmpty) return;
    final envJson = jsonEncode({
      'aid': _env['aid'] ?? '',
      'initTextPercent': 100,
    });
    final script = '''
if(!window.WeiboJSBridgeDataTransfer){
  window.WeiboJSBridgeDataTransfer={
    invoke:function(){INFWeiboBridge.postMessage(JSON.stringify({op:'invoke'}));},
    transferData:function(r){INFWeiboBridge.postMessage(JSON.stringify({op:'transferData',raw:String(r||'')}));},
    processHTML:function(){}
  };
}
if(!window.WeiboJSBridge){($_wbjsBody)($envJson);}
''';
    _web.runJavaScript(script).catchError((_) {});
  }

  void _onBridgeChannel(JavaScriptMessage message) {
    try {
      final decoded = jsonDecode(message.message);
      if (decoded is! Map) return;
      final op = decoded['op'] as String?;
      if (op == 'invoke') {
        _web.runJavaScript('window.__WeiboJSBridge && window.__WeiboJSBridge._messageQueue();').catchError((_) {});
      } else if (op == 'transferData') {
        _dispatchTransfer(decoded['raw']?.toString() ?? '');
      }
    } catch (_) {}
  }

  void _replyBridge(String cbId, String eventName, {Map<String, Object?> params = const {}, bool ok = true, int? status}) {
    if (cbId.isEmpty) return;
    final payload = jsonEncode({
      '__msg_type': 'callback',
      '__callback_id': cbId,
      '__event_name': eventName,
      'status': status ?? (ok ? 200 : 500),
      'failed': !ok,
      'params': params,
    });
    _web.runJavaScript('window.__WeiboJSBridge && window.__WeiboJSBridge._handleMessage($payload);').catchError((_) {});
  }

  void _dispatchTransfer(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final map = Map<String, dynamic>.from(decoded);
      if (map['scene'] == 'SCENE_MESSAGEQUEUE') {
        final items = jsonDecode(map['data']?.toString() ?? '[]');
        if (items is List) {
          for (final entry in items) {
            if (entry is Map) _handleBridgeAction(Map<String, dynamic>.from(entry));
          }
        }
      } else {
        final alt = ClientLoginApi.extractAltFromBridgeItem(map);
        if (alt != null && alt.isNotEmpty) _submitAltOnce(alt);
      }
    } catch (_) {}
  }

  void _handleBridgeAction(Map<String, dynamic> item) {
    final action = item['action']?.toString() ?? '';
    final cbId = item['__callback_id']?.toString() ?? '';
    switch (action) {
      case 'getAid':
        _replyBridge(cbId, action, params: {'aid': _env['aid'] ?? ''});
      case 'getWM':
        _replyBridge(cbId, action, params: {'wm': _env['wm'] ?? '2468_1001'});
      case 'getNetworkType':
        final net = switch (_env['networktype']) {
          'wifi' => 'wifi',
          'none' => 'fail',
          _ => 'wwan',
        };
        _replyBridge(cbId, action, params: {'network_type': net});
      case 'CheckCanOpenUrl':
        _replyBridge(cbId, action, params: {'canOpenUrl': false});
      case 'getBrowserInfo':
        _replyBridge(cbId, action, params: {
          'clientVersion': '11.6.3',
          'browserType': 'normal',
          'from': _env['from'] ?? ClientLoginApi.fromChannel,
          'wm': _env['wm'] ?? '2468_1001',
          'oldwm': _env['oldwm'] ?? '3333_1001',
          'ua': _env['ua'] ?? '',
          'c': 'android',
          'uid': '',
          'lang': 'zh_CN',
          'networktype': _env['networktype'] ?? 'wifi',
        });
      case 'loginWithALT':
        final alt = ClientLoginApi.extractAltFromBridgeItem(item) ?? '';
        _replyBridge(cbId, action, ok: alt.isNotEmpty, status: alt.isNotEmpty ? 200 : 400);
        if (alt.isNotEmpty) _submitAltOnce(alt);
      case 'loginWeiboAccount':
        // Must report failure so passport.weibo.cn falls back cleanly instead of stalling.
        _replyBridge(cbId, action, ok: false, status: 500);
      case 'closeBrowser':
      case 'close':
      case 'closeWebView':
      case 'dismiss':
        final alt = ClientLoginApi.extractAltFromBridgeItem(item) ?? '';
        _replyBridge(cbId, action);
        if (alt.isNotEmpty) {
          _submitAltOnce(alt);
        } else {
          _closeAndRetryOnce();
        }
      case 'openURL':
      case 'openBrowser':
      case 'openScheme':
      case 'openWindow':
        final target = ClientLoginApi.extractBridgeTargetUrl(item) ?? '';
        _replyBridge(cbId, action);
        if (target.isNotEmpty && !_handleRedirect(target)) {
          final resolved = ClientLoginApi.extractFallbackHttpUrl(target) ?? target;
          if (resolved.startsWith('http://') || resolved.startsWith('https://')) {
            _web.loadRequest(Uri.parse(resolved));
          }
        }
      case 'setBrowserTitle':
      case 'setImmersiveStyle':
      case 'setBrowserGestureBackEnable':
      case 'setTopNavigationOptionItems':
      case 'privateChangeFont':
      case 'visibilityChange':
        _replyBridge(cbId, action);
      default:
        _replyBridge(cbId, action, ok: false, status: 501);
    }
  }

  bool _handleRedirect(String target) {
    return switch (ClientLoginApi.parseVerifyRedirectAction(target)) {
      VerifySubmitAlt(:final alt) => () {
          _submitAltOnce(alt);
          return true;
        }(),
      VerifyCloseAndRetry() => () {
          _closeAndRetryOnce();
          return true;
        }(),
      VerifyLoadUrl(:final url) => () {
          _web.loadRequest(Uri.parse(url));
          return true;
        }(),
      VerifyBridgeInvoke() => () {
          _web.runJavaScript('window.__WeiboJSBridge && window.__WeiboJSBridge._messageQueue();').catchError((_) {});
          return true;
        }(),
      VerifyBridgeTransfer(:final scene, :final data) => () {
          _dispatchTransfer(jsonEncode({'scene': scene, 'data': data}));
          return true;
        }(),
      VerifyIgnore() => false,
    };
  }

  void _submitAltOnce(String alt) {
    if (_handled || alt.isEmpty) return;
    _handled = true;
    widget.onAlt(alt);
  }

  void _closeAndRetryOnce() {
    if (_handled) return;
    _handled = true;
    widget.onCloseAndRetry();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        if (_progress > 0 && _progress < 1)
          LinearProgressIndicator(value: _progress, minHeight: 2, backgroundColor: scheme.surfaceContainerHigh),
        Expanded(child: InfWebView(controller: _web)),
        Material(
          color: scheme.surfaceContainerLow,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_loadError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(_loadError!, style: text.bodySmall?.copyWith(color: scheme.error)),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TextButton(
                        onPressed: () {
                          setState(() => _loadError = null);
                          _web.reload();
                        },
                        child: const Text('重新加载'),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.tonal(
                        onPressed: _closeAndRetryOnce,
                        child: const Text('已完成验证，继续登录'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
