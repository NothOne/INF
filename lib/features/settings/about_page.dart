import 'package:flutter/material.dart';

import '../../core/version.dart';
import 'settings_widgets.dart';

class SettingsAboutPage extends StatelessWidget {
  const SettingsAboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const SettingsScaffold(
      title: '关于',
      children: [
        SettingsSectionTitle('版本'),
        ListTile(
          title: Text('INF $appVersion'),
          subtitle: Text('个人学习用的微博第三方客户端，通过网页版接口访问你自己的账号，与新浪微博官方无关。'),
        ),
      ],
    );
  }
}
