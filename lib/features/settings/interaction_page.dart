import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../core/prefs.dart';
import 'settings_widgets.dart';

class SettingsInteractionPage extends StatelessWidget {
  const SettingsInteractionPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Prefs.instance,
      builder: (context, _) {
        final prefs = Prefs.instance;
        return SettingsScaffold(
          title: '操作与视频',
          children: [
            const SettingsSectionTitle('操作'),
            SettingsChoiceRow<HapticLevel>(
              title: '触感反馈',
              options: [for (final level in HapticLevel.values) (level, level.label)],
              selected: prefs.hapticLevel,
              feedback: false,
              onSelect: (level) {
                switch (level) {
                  case HapticLevel.standard:
                    Haptic.selection.playAt(level);
                  case HapticLevel.subtle:
                    Haptic.toggleOn.playAt(level);
                  case HapticLevel.off:
                    break;
                }
                prefs.setHapticLevel(level);
              },
            ),
            SettingsHint(
              switch (prefs.hapticLevel) {
                HapticLevel.standard => '点赞、长按、下拉到位、发送结果时震动，切换标签时轻点一下',
                HapticLevel.subtle => '只在点赞、长按、下拉到位和发送结果这些关键时刻震动',
                HapticLevel.off => '完全不震动',
              },
            ),
            const Divider(),
            const SettingsSectionTitle('视频'),
            SwitchListTile(
              value: prefs.inlineVideo,
              onChanged: (enabled) {
                (enabled ? Haptic.toggleOn : Haptic.toggleOff).play();
                prefs.setInlineVideo(enabled);
              },
              title: const Text('信息流内联播放'),
              subtitle: const Text('单条视频在信息流里点一下就地播放，再点画面开全屏；多视频微博照旧开播放页'),
            ),
            const SettingsHint('全屏播放时点左上角的缩小按钮，视频会飘在角落里继续播；拖到两侧松手会吸附到最近的一边'),
          ],
        );
      },
    );
  }
}
