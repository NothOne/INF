import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/cookie_vault.dart';
import 'package:inf_flutter/core/models.dart';
import 'package:inf_flutter/core/page_cache.dart';
import 'package:inf_flutter/core/paging.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/session.dart';
import 'package:inf_flutter/core/theme.dart';
import 'package:inf_flutter/features/profile/accounts_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Multi-account VaultData', () {
    test('transparently migrates v1 single-account JSON into v2 accounts map', () {
      final migrated = VaultData.fromJson({
        'v': 1,
        'uid': '10001',
        'gsid': '_2A25gsid1',
        'gsidAtMs': 1700000000000,
        'savedAtMs': 1700000005000,
        'heartbeatAtMs': 1700000006000,
        'clientAid': 'aid-dev',
        'clientDid': 'did-dev',
        'cookies': {
          '.weibo.cn': {'SUB': '_2A25sub1', 'SUBP': 'subp1'},
          '.weibo.com': {'SUB': '_2A25sub1'},
        },
      });

      expect(migrated.activeUid, '10001');
      expect(migrated.uid, '10001');
      expect(migrated.gsid, '_2A25gsid1');
      expect(migrated.accounts.keys, ['10001']);
      expect(migrated.cookies['.weibo.cn']?['SUB'], '_2A25sub1');
      expect(migrated.clientAid, 'aid-dev');
      expect(migrated.clientDid, 'did-dev');
    });

    test('round-trips multiple accounts with ordering, activation, profile update and removal', () async {
      final tmp = await Directory.systemTemp.createTemp('inf_multi_vault_');
      addTearDown(() => tmp.delete(recursive: true));

      final accountA = AccountVault(
        uid: '10001',
        screenName: 'Alice',
        avatarUrl: 'https://example.com/a.jpg',
        cookies: {
          '.weibo.cn': {'SUB': '_2A25subA'},
        },
        gsid: '_2A25gsidA',
        gsidAtMs: 1000,
        savedAtMs: 1000,
        lastUsedAtMs: 1000,
      );
      final accountB = AccountVault(
        uid: '20002',
        screenName: 'Bob',
        avatarUrl: 'https://example.com/b.jpg',
        cookies: {
          '.weibo.cn': {'SUB': '_2A25subB'},
          '.sina.com.cn': {'ALC': 'alcB'},
        },
        savedAtMs: 2000,
        lastUsedAtMs: 2000,
      );

      var vault = VaultData(clientAid: 'aid-1', clientDid: 'did-1')
          .upsertAccount(accountA, activate: true)
          .upsertAccount(accountB, activate: false);

      expect(vault.activeUid, '10001');
      expect(vault.summaries.map((a) => a.uid), ['10001', '20002']);
      expect(vault.summaries.first.active, isTrue);
      expect(vault.summaries.first.hasClientCredential, isTrue);
      expect(vault.summaries.last.hasClientCredential, isFalse);
      expect(vault.summaries.last.hasRecoverableTicket, isTrue);

      // Re-upserting with empty profile fields preserves existing screenName & avatarUrl.
      vault = vault.upsertAccount(
        AccountVault(
          uid: '10001',
          cookies: {
            '.weibo.cn': {'SUB': '_2A25subA2'},
          },
          gsid: '_2A25gsidA2',
          savedAtMs: 3000,
        ),
        activate: true,
      );
      expect(vault.accounts['10001']?.screenName, 'Alice');
      expect(vault.accounts['10001']?.avatarUrl, 'https://example.com/a.jpg');
      expect(vault.cookies['.weibo.cn']?['SUB'], '_2A25subA2');

      // Activate account B and persist to disk.
      vault = vault.activateAccount('20002', nowMs: 4000);
      expect(vault.activeUid, '20002');
      expect(vault.cookies['.weibo.cn']?['SUB'], '_2A25subB');
      expect(vault.summaries.map((a) => a.uid), ['20002', '10001']);

      final storage = VaultStorage(directoryProvider: () async => tmp);
      storage.save(vault);
      await storage.flush();

      final reloaded = await VaultStorage(directoryProvider: () async => tmp).load();
      expect(reloaded, isNotNull);
      expect(reloaded!.activeUid, '20002');
      expect(reloaded.accounts.length, 2);
      expect(reloaded.accounts['10001']?.screenName, 'Alice');
      expect(reloaded.accounts['10001']?.gsid, '_2A25gsidA2');
      expect(reloaded.accounts['20002']?.screenName, 'Bob');
      expect(reloaded.clientAid, 'aid-1');

      // Removing a non-active account keeps active account intact.
      final afterRemoveA = reloaded.removeAccount('10001');
      expect(afterRemoveA.activeUid, '20002');
      expect(afterRemoveA.accounts.keys, ['20002']);

      // Removing the active account clears activeUid while preserving device metadata.
      final afterRemoveB = afterRemoveA.removeAccount('20002');
      expect(afterRemoveB.activeUid, isNull);
      expect(afterRemoveB.accounts, isEmpty);
      expect(afterRemoveB.clientAid, 'aid-1');
    });
  });

  group('Session multi-account API', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      Session.instance.resetForTest();
    });

    tearDown(() {
      Session.instance.resetForTest();
    });

    VaultData twoAccountVault() => VaultData(
          activeUid: '10001',
          accounts: {
            '10001': AccountVault(
              uid: '10001',
              screenName: 'Alice',
              avatarUrl: 'https://example.com/a.jpg',
              cookies: {
                '.weibo.cn': {'SUB': '_2A25subA'},
              },
              gsid: '_2A25gsidA',
              lastUsedAtMs: 2000,
            ),
            '20002': AccountVault(
              uid: '20002',
              screenName: 'Bob',
              avatarUrl: 'https://example.com/b.jpg',
              cookies: {
                '.weibo.cn': {'SUB': '_2A25subB'},
              },
              lastUsedAtMs: 1000,
            ),
          },
          clientAid: 'aid-keep',
          clientDid: 'did-keep',
        );

    test('exposes saved accounts, activeAccount, and rememberAccountProfile', () {
      final session = Session.instance;
      session.seedVaultForTest(twoAccountVault());

      expect(session.hasMultipleAccounts, isTrue);
      expect(session.hasAccount('10001'), isTrue);
      expect(session.hasAccount('20002'), isTrue);
      expect(session.hasAccount('99999'), isFalse);
      expect(session.activeAccount?.uid, '10001');
      expect(session.activeAccount?.displayName, 'Alice');
      expect(session.accounts.map((a) => a.uid), ['10001', '20002']);

      session.rememberAccountProfile(
        uid: '20002',
        screenName: 'Bobby',
        avatarUrl: 'https://example.com/b2.jpg',
      );
      final bob = session.accounts.firstWhere((a) => a.uid == '20002');
      expect(bob.screenName, 'Bobby');
      expect(bob.avatarUrl, 'https://example.com/b2.jpg');
    });

    test('switchAccount returns notFound for unknown uid and alreadyActive for active uid', () async {
      final session = Session.instance;
      session.seedVaultForTest(twoAccountVault());

      expect(await session.switchAccount('99999'), AccountSwitchOutcome.notFound);
      expect(await session.switchAccount('10001'), AccountSwitchOutcome.alreadyActive);
      expect(session.uid, '10001');
    });

    test('removeAccount removes non-active account without disturbing active session', () async {
      final session = Session.instance;
      session.seedVaultForTest(twoAccountVault());

      var resetCount = 0;
      void onReset() => resetCount++;
      session.registerAccountReset(onReset);
      addTearDown(() => session.unregisterAccountReset(onReset));

      final outcome = await session.removeAccount('20002');
      expect(outcome, isNull);
      expect(resetCount, 0);
      expect(session.state, SessionState.loggedIn);
      expect(session.uid, '10001');
      expect(session.accounts.map((a) => a.uid), ['10001']);
      expect(session.hasMultipleAccounts, isFalse);
    });

    test('logout removes active account only by default, or all accounts when allAccounts is true', () async {
      final session = Session.instance;
      session.seedVaultForTest(twoAccountVault());

      await session.logout();
      expect(session.state, SessionState.loggedOut);
      expect(session.uid, isNull);
      expect(session.accounts.map((a) => a.uid), ['20002']);

      session.seedVaultForTest(twoAccountVault());
      await session.logout(allAccounts: true);
      expect(session.state, SessionState.loggedOut);
      expect(session.accounts, isEmpty);
    });
  });

  group('Per-account cleanup helpers', () {
    test('PagingController.clear clears items and ignores stale in-flight fetches', () async {
      final gate = Completer<PageResult<String>>();
      final pager = PagingController<String>(
        fetch: (_) => gate.future,
        id: (item) => item,
      );
      addTearDown(pager.dispose);

      pager.seed(const PageResult<String>(['a1', 'a2'], null));
      expect(pager.items, ['a1', 'a2']);

      final pending = pager.refresh(background: true);
      pager.clear();
      expect(pager.items, isEmpty);
      expect(pager.refreshedAt, isNull);

      // Completing the pre-switch request must not repopulate the cleared pager.
      gate.complete(const PageResult<String>(['stale_a'], null));
      await pending;
      expect(pager.items, isEmpty);
    });

    test('PageCache.clearScope only clears the target account scope', () async {
      final cache = PageCache.instance;
      cache.write('10001', 'feed', {'owner': 'A'});
      cache.write('20002', 'feed', {'owner': 'B'});

      expect(cache.read('10001', 'feed'), {'owner': 'A'});
      expect(cache.read('20002', 'feed'), {'owner': 'B'});

      await cache.clearScope('10001');
      expect(cache.read('10001', 'feed'), isNull);
      expect(cache.read('20002', 'feed'), {'owner': 'B'});

      await cache.clearScope('20002');
      expect(cache.read('20002', 'feed'), isNull);
    });
  });

  group('AccountsPage UI', () {
    const nativeChannel = MethodChannel('app.inf.flutter/native');

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      await Prefs.instance.init();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (_) async => true);
      Session.instance.resetForTest();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, null);
      Session.instance.resetForTest();
    });

    Widget host() => MaterialApp(
          theme: infTheme(Brightness.light, AccentTheme.brand),
          home: const AccountsPage(),
        );

    VaultData multiVault() => VaultData(
          activeUid: '10001',
          accounts: {
            '10001': AccountVault(
              uid: '10001',
              screenName: 'Alice',
              cookies: {
                '.weibo.cn': {'SUB': '_2A25subA'},
              },
              gsid: '_2A25gsidA',
              lastUsedAtMs: 2000,
            ),
            '20002': AccountVault(
              uid: '20002',
              screenName: 'Bob',
              cookies: {
                '.weibo.cn': {'SUB': '_2A25subB'},
              },
              lastUsedAtMs: 1000,
            ),
          },
        );

    testWidgets('shows empty hint and login entry when no accounts are saved', (tester) async {
      await tester.pumpWidget(host());

      expect(find.text('账号管理'), findsOneWidget);
      expect(find.text('当前还没有已保存的账号'), findsOneWidget);
      expect(find.text('登录账号'), findsOneWidget);
      expect(find.text('退出登录'), findsNothing);
      expect(find.text('退出当前账号'), findsNothing);
      expect(find.text('退出全部账号'), findsNothing);
    });

    testWidgets('renders single-account logout action', (tester) async {
      Session.instance.seedVaultForTest(
        VaultData(
          activeUid: '10001',
          accounts: {
            '10001': AccountVault(
              uid: '10001',
              screenName: 'Alice',
              cookies: {
                '.weibo.cn': {'SUB': '_2A25subA'},
              },
              gsid: '_2A25gsidA',
            ),
          },
        ),
      );
      await tester.pumpWidget(host());

      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('UID 10001 · 当前使用'), findsOneWidget);
      expect(find.text('长效'), findsOneWidget);
      expect(find.text('添加账号'), findsOneWidget);
      expect(find.text('退出登录'), findsOneWidget);
      expect(find.text('退出全部账号'), findsNothing);
    });

    testWidgets('renders multiple accounts and supports removing inactive account via menu', (tester) async {
      Session.instance.seedVaultForTest(multiVault());
      await tester.pumpWidget(host());

      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('退出当前账号'), findsOneWidget);
      expect(find.text('退出全部账号'), findsOneWidget);

      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      expect(find.text('切换至此账号'), findsOneWidget);
      expect(find.text('移除此账号'), findsOneWidget);

      await tester.tap(find.text('移除此账号'));
      await tester.pumpAndSettle();
      expect(find.text('移除账号'), findsOneWidget);

      await tester.tap(find.text('移除'));
      await tester.pumpAndSettle();

      expect(Session.instance.accounts.map((a) => a.uid), ['10001']);
      expect(Session.instance.state, SessionState.loggedIn);
      expect(find.text('Bob'), findsNothing);
      expect(find.text('退出登录'), findsOneWidget);
      expect(find.text('退出全部账号'), findsNothing);
    });

    testWidgets('logout current account keeps other saved account available', (tester) async {
      Session.instance.seedVaultForTest(multiVault());
      await tester.pumpWidget(host());

      await tester.tap(find.text('退出当前账号'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('退出'));
      await tester.pumpAndSettle();

      expect(Session.instance.state, SessionState.loggedOut);
      expect(Session.instance.accounts.map((a) => a.uid), ['20002']);
      expect(find.text('Alice'), findsNothing);
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('UID 20002 · 轻触切换'), findsOneWidget);
      expect(find.text('退出当前账号'), findsNothing);
      expect(find.text('退出登录'), findsNothing);
    });

    testWidgets('logout all accounts clears every saved account', (tester) async {
      Session.instance.seedVaultForTest(multiVault());
      await tester.pumpWidget(host());

      await tester.tap(find.text('退出全部账号'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部退出'));
      await tester.pumpAndSettle();

      expect(Session.instance.state, SessionState.loggedOut);
      expect(Session.instance.accounts, isEmpty);
      expect(find.text('当前还没有已保存的账号'), findsOneWidget);
    });
  });
}
