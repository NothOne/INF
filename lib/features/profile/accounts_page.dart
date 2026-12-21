import 'package:flutter/material.dart';

import '../../core/cookie_vault.dart';
import '../../core/haptics.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/navigation.dart';
import '../../core/session.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/status_actions.dart';
import '../../core/widgets/status_menu_route.dart';

/// Multi-account management: switch between saved accounts, add a new account without losing the
/// current session, remove dormant accounts, or sign out of the current / all accounts.
class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key});

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  String? _switchingUid;

  bool get _busy => _switchingUid != null || Session.instance.switchingAccount;

  Future<void> _switchTo(AccountSummary account) async {
    if (_busy) return;
    final session = Session.instance;
    if (account.active && session.state == SessionState.loggedIn) return;
    if (account.active && session.state == SessionState.loggedOut) {
      await openLogin(context, addAccount: session.accounts.isNotEmpty);
      return;
    }

    Haptic.selection.play();
    setState(() => _switchingUid = account.uid);
    final outcome = await session.switchAccount(account.uid);
    if (!mounted) return;
    setState(() => _switchingUid = null);

    switch (outcome) {
      case AccountSwitchOutcome.switched:
        Haptic.success.play();
        final messenger = ScaffoldMessenger.maybeOf(context);
        final bar = infSnackBar(context, Text('已切换至「${account.displayName}」'));
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop(true);
        }
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(bar);
      case AccountSwitchOutcome.alreadyActive:
        break;
      case AccountSwitchOutcome.needsReauth:
        Haptic.error.play();
        showMessage(context, '「${account.displayName}」登录已过期，请重新登录');
      case AccountSwitchOutcome.unreachable:
        Haptic.error.play();
        showMessage(context, '已切换至「${account.displayName}」，但暂时无法连接微博验证');
      case AccountSwitchOutcome.notFound:
        Haptic.error.play();
        showMessage(context, '未找到该账号信息');
    }
  }

  Future<void> _addAccount() async {
    if (_busy) return;
    Haptic.selection.play();
    await openLogin(context, addAccount: Session.instance.accounts.isNotEmpty);
  }

  void _showAccountMenu(BuildContext anchor, AccountSummary account) {
    showGlassActions(
      context,
      anchor: anchor,
      originRadius: 20,
      placement: StatusMenuPlacement.anchored,
      actions: [
        StatusAction(
          icon: Icons.swap_horiz_rounded,
          label: '切换至此账号',
          run: () => _switchTo(account),
        ),
        StatusAction(
          icon: Icons.delete_outline_rounded,
          label: '移除此账号',
          destructive: true,
          run: () => _confirmRemove(account),
        ),
      ],
    );
  }

  Future<void> _confirmRemove(AccountSummary account) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('移除账号'),
        content: Text('确定移除「${account.displayName}」吗？将清除该账号在本机的登录凭证和页面缓存，不影响当前正在使用的账号。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(dialogContext).colorScheme.error),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await Session.instance.removeAccount(account.uid);
    if (!mounted) return;
    Haptic.toggleOff.play();
    showMessage(context, '已移除「${account.displayName}」');
  }

  Future<void> _confirmLogout({required bool allAccounts}) async {
    if (_busy) return;
    final session = Session.instance;
    final multiple = session.hasMultipleAccounts;
    final activeName = session.activeAccount?.displayName;
    final count = session.accounts.length;

    final title = allAccounts
        ? '退出全部账号'
        : multiple
            ? '退出当前账号'
            : '退出登录';
    final content = allAccounts
        ? '确定退出全部 $count 个已保存账号吗？这将清除所有账号的本机登录凭证和页面缓存。'
        : multiple
            ? '确定退出${activeName == null ? '当前账号' : '「$activeName」'}吗？将清除该账号的本机凭证和页面缓存，其他已保存账号仍保留在本机。'
            : '退出后需要重新登录微博，确定退出吗？';
    final confirmLabel = allAccounts ? '全部退出' : '退出';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(dialogContext).colorScheme.error),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final shouldPop = allAccounts || !multiple;
    await session.logout(allAccounts: allAccounts);
    if (!mounted) return;
    Haptic.toggleOff.play();

    if (shouldPop && Navigator.of(context).canPop()) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final bar = infSnackBar(context, Text(allAccounts ? '已退出全部账号' : '已退出登录'));
      Navigator.of(context).pop();
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(bar);
    } else {
      showMessage(context, '已退出当前账号，可在上方切换其他账号');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AnimatedBuilder(
      animation: Session.instance,
      builder: (context, _) {
        final session = Session.instance;
        final accounts = session.accounts;
        final activeAccount = session.activeAccount;
        final hasActiveSession = activeAccount != null || session.state == SessionState.loggedIn;
        final multiple = session.hasMultipleAccounts;
        final busy = _busy;

        return Scaffold(
          backgroundColor: scheme.surface,
          extendBodyBehindAppBar: InfChrome.of(context).extendsBehindBars,
          appBar: AppBar(
            title: const Text('账号管理'),
            flexibleSpace: lookBarBackground(context),
          ),
          body: Builder(
            builder: (bodyContext) => ListView(
              padding: EdgeInsets.only(
                top: MediaQuery.paddingOf(bodyContext).top,
                bottom: 28 + MediaQuery.paddingOf(bodyContext).bottom,
                left: contentGutter(bodyContext),
                right: contentGutter(bodyContext),
              ),
              children: [
                if (accounts.isNotEmpty) ...[
                  const _SectionTitle('已保存账号'),
                  for (var i = 0; i < accounts.length; i++) ...[
                    if (i > 0) const Divider(indent: 72, height: 1),
                    _AccountTile(
                      account: accounts[i],
                      sessionState: session.state,
                      switching: _switchingUid == accounts[i].uid ||
                          (session.switchingAccount && accounts[i].active),
                      enabled: !busy,
                      onTap: () => _switchTo(accounts[i]),
                      onMore: accounts[i].active
                          ? null
                          : (anchor) => _showAccountMenu(anchor, accounts[i]),
                    ),
                  ],
                  const Divider(indent: 72, height: 1),
                ] else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                    child: Text(
                      '当前还没有已保存的账号',
                      style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
                _ActionTile(
                  icon: Icons.person_add_alt_1_rounded,
                  title: accounts.isEmpty ? '登录账号' : '添加账号',
                  subtitle: accounts.isEmpty ? '支持长效登录、扫码或网页登录' : '保留当前账号，登录后可直接切换',
                  enabled: !busy,
                  onTap: _addAccount,
                ),
                if (hasActiveSession || multiple) ...[
                  const SizedBox(height: 8),
                  const Divider(height: 1),
                  const _SectionTitle('账号操作'),
                  if (hasActiveSession)
                    _ActionTile(
                      icon: Icons.logout_rounded,
                      title: multiple ? '退出当前账号' : '退出登录',
                      subtitle: multiple
                          ? '退出「${activeAccount?.displayName ?? session.uid ?? ''}」，其他账号仍保留在本机'
                          : '退出后需要重新登录微博',
                      destructive: true,
                      enabled: !busy,
                      onTap: () => _confirmLogout(allAccounts: false),
                    ),
                  if (multiple) ...[
                    const Divider(indent: 68, height: 1),
                    _ActionTile(
                      icon: Icons.no_accounts_outlined,
                      title: '退出全部账号',
                      subtitle: '清除全部 ${accounts.length} 个账号的本机凭证和页面缓存',
                      destructive: true,
                      enabled: !busy,
                      onTap: () => _confirmLogout(allAccounts: true),
                    ),
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({
    required this.account,
    required this.sessionState,
    required this.switching,
    required this.enabled,
    required this.onTap,
    this.onMore,
  });

  final AccountSummary account;
  final SessionState sessionState;
  final bool switching;
  final bool enabled;
  final VoidCallback onTap;
  final ValueChanged<BuildContext>? onMore;

  String _statusLabel() {
    if (switching) return '切换中…';
    if (account.active) {
      return switch (sessionState) {
        SessionState.loggedIn => '当前使用',
        SessionState.checking => '验证中…',
        SessionState.unreachable => '网络异常，点此重试',
        SessionState.loggedOut => '登录已过期，点此重新登录',
      };
    }
    if (account.hasClientCredential) return '轻触切换 · 长效登录';
    if (account.hasRecoverableTicket) return '轻触切换';
    return '凭证可能已过期';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final status = _statusLabel();
    final needsAttention = account.active && sessionState == SessionState.loggedOut;
    final subtitle = account.displayName != account.uid ? 'UID ${account.uid} · $status' : status;

    final Widget? trailing;
    if (switching) {
      trailing = const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else if (account.active) {
      trailing = switch (sessionState) {
        SessionState.loggedIn => Icon(Icons.check_circle_rounded, color: scheme.primary),
        SessionState.loggedOut => Icon(Icons.error_outline_rounded, color: scheme.error),
        SessionState.unreachable => Icon(Icons.cloud_off_rounded, color: scheme.onSurfaceVariant),
        SessionState.checking => const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
      };
    } else {
      trailing = Builder(
        builder: (buttonContext) => IconButton(
          tooltip: '更多操作',
          icon: const Icon(Icons.more_horiz_rounded),
          onPressed: enabled ? () => onMore?.call(buttonContext) : null,
        ),
      );
    }

    return ListTile(
      contentPadding: EdgeInsets.fromLTRB(16, 4, account.active ? 20 : 8, 4),
      enabled: enabled,
      leading: Avatar(
        url: account.avatarUrl.isEmpty ? null : account.avatarUrl,
        size: 44,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              account.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (account.active && account.hasClientCredential) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: InfChrome.of(context).fill(scheme, scheme.primary, 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '长效',
                style: textTheme.labelSmall?.copyWith(
                  color: scheme.primary,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: needsAttention ? scheme.error : scheme.onSurfaceVariant),
      ),
      trailing: trailing,
      onTap: enabled ? onTap : null,
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.destructive = false,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool destructive;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chrome = InfChrome.of(context);
    final color = destructive ? scheme.error : scheme.primary;
    return ListTile(
      enabled: enabled,
      leading: Container(
        width: 38,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: chrome.fill(scheme, color, 0.1),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(icon, size: 20, color: color),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w500,
          color: destructive ? scheme.error : null,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: destructive ? null : const Icon(Icons.chevron_right_rounded),
      onTap: enabled ? onTap : null,
    );
  }
}
