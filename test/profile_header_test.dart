import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/page_cache.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/session.dart';
import 'package:inf_flutter/core/widgets/avatar.dart';
import 'package:inf_flutter/features/profile/profile_page.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestPaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _TestPaths(this.root);

  final Directory root;

  @override
  Future<String?> getApplicationSupportPath() async => '${root.path}/support';

  @override
  Future<String?> getApplicationDocumentsPath() async => '${root.path}/documents';

  @override
  Future<String?> getTemporaryPath() async => '${root.path}/cache';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('inf-profile-header-test');
    await Directory('${root.path}/support').create(recursive: true);
    await Directory('${root.path}/documents').create(recursive: true);
    await Directory('${root.path}/cache').create(recursive: true);
    PathProviderPlatform.instance = _TestPaths(root);
    SharedPreferences.setMockInitialValues({'last_uid': 'self-1'});
    await Prefs.instance.init();
    await PageCache.instance.init();
    Session.instance.uid = 'self-1';
  });

  tearDown(() async {
    Session.instance.uid = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  void seedProfile({required String name, required String description}) {
    PageCache.instance.write('self-1', 'profile', {
      'userInfo': {
        'id': 'self-1',
        'screen_name': name,
        'description': description,
        'followers_count': 120,
        'follow_count': 34,
        'statuses_count': 56,
      },
    });
  }

  Future<void> pumpProfile(WidgetTester tester, {Key? key}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 390,
          height: 844,
          child: ProfilePage(key: key),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('nickname vertical centerline aligns with avatar center with 0, 1, and 2 line bios', (tester) async {
    for (final bio in [
      '',
      '一句简短签名',
      '这是一条比较长的两行个人简介签名内容，用来验证在折成两行显示的情况下昵称依然居中对齐头像',
    ]) {
      seedProfile(name: '我的昵称', description: bio);
      await pumpProfile(tester, key: ValueKey(bio));

      final avatarCenterY = tester.getCenter(find.byType(Avatar)).dy;
      final headerName = find.byWidgetPredicate(
        (w) => w is Text && w.data == '我的昵称' && w.style?.fontWeight == FontWeight.w700,
      );
      final nameCenterY = tester.getCenter(headerName).dy;
      expect(
        (nameCenterY - avatarCenterY).abs(),
        lessThanOrEqualTo(1.0),
        reason: 'nickname centerline should align with avatar for bio="$bio"',
      );
      if (bio.isEmpty) {
        expect(find.text('一句简短签名'), findsNothing);
      } else {
        // One visible bio + one hidden Visibility.maintain mirror for centering.
        expect(find.text(bio, skipOffstage: false), findsAtLeastNWidgets(1));
      }
    }
  });

  testWidgets('custom cover menu shows 更换封面 and adds 恢复默认封面 once a local cover is set', (tester) async {
    seedProfile(name: '我的昵称', description: '');
    await pumpProfile(tester, key: const ValueKey('cover-test'));

    expect(find.byTooltip('自定义封面'), findsOneWidget);
    await tester.tap(find.byTooltip('自定义封面'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('更换封面'), findsOneWidget);
    expect(find.text('仅自己可见'), findsOneWidget);
    expect(find.text('恢复默认封面'), findsNothing);

    // Dismiss menu.
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // Create a local 1x1 PNG cover file synchronously (avoid FakeAsync I/O deadlock) and register it in Prefs.
    final coverFile = File('${root.path}/documents/custom-cover.png');
    coverFile.writeAsBytesSync(const [
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
      0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
      0x42, 0x60, 0x82,
    ]);
    await Prefs.instance.setCustomCover('self-1', coverFile.path);
    await tester.pump();

    await tester.tap(find.byTooltip('自定义封面'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('更换封面'), findsOneWidget);
    expect(find.text('恢复默认封面'), findsOneWidget);
  });
}
