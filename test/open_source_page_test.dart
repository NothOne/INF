import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inf_flutter/core/look.dart';
import 'package:inf_flutter/core/prefs.dart';
import 'package:inf_flutter/core/theme.dart';
import 'package:inf_flutter/features/settings/about_page.dart';
import 'package:inf_flutter/features/settings/open_source_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.instance.init();
  });
  test('openSourceGroups entries are complete and have valid https URLs', () {
    final allProjects = [
      for (final group in openSourceGroups) ...group.projects,
    ];
    expect(allProjects, isNotEmpty);

    for (final project in allProjects) {
      expect(project.name.trim(), isNotEmpty);
      expect(project.license.trim(), isNotEmpty);
      expect(project.role.trim(), isNotEmpty);
      final uri = Uri.tryParse(project.url);
      expect(uri, isNotNull, reason: '${project.name} has invalid URL: ${project.url}');
      expect(uri!.scheme, 'https', reason: '${project.name} URL should use https');
      expect(uri.host, isNotEmpty, reason: '${project.name} URL should have a host');
    }
  });

  test('openSourceGroups documents every vendored upstream package in third_party/', () {
    const localStubs = {'material_ui', 'cupertino_ui'};
    final mentioned = [
      for (final group in openSourceGroups)
        for (final project in group.projects) '${project.name} ${project.role} ${project.note ?? ''}',
    ].join('\n');

    final vendored = [
      for (final entity in Directory('third_party').listSync())
        if (entity is Directory) entity.path.split(Platform.pathSeparator).last,
    ]..sort();

    final missing = [
      for (final pkg in vendored)
        if (!localStubs.contains(pkg) && !mentioned.contains(pkg)) pkg,
    ];
    expect(missing, isEmpty, reason: 'missing third_party attributions: $missing');
  });

  testWidgets('SettingsAboutPage opens SettingsOpenSourcePage', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: infTheme(Brightness.light, AccentTheme.brand),
        home: const SettingsAboutPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('许可协议'), findsOneWidget);
    expect(find.text('开源项目与引用说明'), findsOneWidget);
    expect(find.text('第三方完整许可证'), findsOneWidget);

    await tester.tap(find.text('开源项目与引用说明'));
    await tester.pumpAndSettle();

    expect(find.byType(SettingsOpenSourcePage), findsOneWidget);
    expect(find.text('开源说明'), findsOneWidget);
    expect(find.text('核心框架与界面'), findsOneWidget);
    expect(find.text('liquid_glass_widgets'), findsOneWidget);
  });

  testWidgets('SettingsOpenSourcePage opens Flutter LicensePage', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: infTheme(Brightness.light, AccentTheme.brand),
        home: const SettingsOpenSourcePage(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('第三方完整许可证'));
    await tester.pumpAndSettle();

    expect(find.byType(LicensePage), findsOneWidget);
  });

  testWidgets('SettingsOpenSourcePage scrolls through all groups cleanly', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: infTheme(Brightness.dark, AccentTheme.brand, const InfLook(VisualStyle.glass)),
        home: const SettingsOpenSourcePage(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('mdk-sdk'), 400);
    await tester.pumpAndSettle();
    expect(find.text('mdk-sdk'), findsOneWidget);
  });
}
