import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../core/native.dart';
import '../../core/navigation.dart';
import '../../core/update_check.dart';
import '../../core/version.dart';
import '../../core/widgets/common.dart';
import 'settings_widgets.dart';

class SettingsAboutPage extends StatelessWidget {
  const SettingsAboutPage({super.key});

  Future<void> _openLicense(BuildContext context) async {
    Haptic.selection.play();
    final opened = await Native.openUrl('https://github.com/$updateRepo/blob/main/LICENSE');
    if (!context.mounted) return;
    if (!opened) showMessage(context, '未能打开浏览器');
  }

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: '关于',
      children: [
        const SettingsSectionTitle('版本'),
        const ListTile(
          title: Text('INF $appVersion'),
          subtitle: Text('个人学习用的微博第三方客户端，通过网页版接口访问你自己的账号，与新浪微博官方无关。'),
        ),
        ListTile(
          title: const Text('许可协议'),
          subtitle: const Text('MIT License · Copyright (c) 2026 NothOne'),
          trailing: const Icon(Icons.open_in_new_rounded, size: 18),
          onTap: () => _openLicense(context),
        ),
        const Divider(indent: 16, endIndent: 16),
        const SettingsSectionTitle('开源'),
        SettingsNavTile(
          icon: Icons.code_rounded,
          title: '开源项目与引用说明',
          subtitle: 'Flutter、liquid_glass_widgets 等核心依赖与本地补丁说明',
          onTap: () => openSettingsOpenSource(context),
        ),
        SettingsNavTile(
          icon: Icons.description_outlined,
          title: '第三方完整许可证',
          subtitle: '查看 Flutter 及全部依赖包的原始许可证文本',
          onTap: () => showLicensePage(
            context: context,
            applicationName: 'INF',
            applicationVersion: appVersion,
            applicationLegalese: 'MIT License · Copyright (c) 2026 NothOne',
          ),
        ),
      ],
    );
  }
}
