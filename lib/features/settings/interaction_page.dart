import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../core/native.dart';
import '../../core/prefs.dart';
import '../../core/widgets/common.dart';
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
            if (Native.isAndroid) ...[
              ListTile(
                title: const Text('微博链接默认打开'),
                subtitle: const Text('前往系统「默认打开」勾选微博域名，之后点微博链接直接用 INF 打开'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  Haptic.selection.play();
                  final opened = await Native.openDefaultLinkSettings();
                  if (!opened && context.mounted) {
                    showMessage(context, '无法打开系统设置，请在应用详情 → 默认打开中配置');
                  }
                },
              ),
              const SettingsHint(
                '支持 weibo.com、m.weibo.cn、weibo.cn、s.weibo.com、huati.weibo.com、live.weibo.com、share.api.weibo.cn、t.cn 等链接及 sinaweibo:// 内容链接',
              ),
            ],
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
            SwitchListTile(
              value: prefs.hdrDisplay,
              onChanged: (enabled) async {
                if (!enabled) {
                  Haptic.toggleOff.play();
                  await prefs.setHdrDisplay(false);
                  return;
                }
                final supported = await Native.isHdrSupported();
                if (!context.mounted) return;
                if (!supported) {
                  Haptic.error.play();
                  showMessage(context, '当前设备不支持 HDR 显示');
                  return;
                }
                Haptic.toggleOn.play();
                await prefs.setHdrDisplay(true);
              },
              title: const Text('HDR 显示'),
              subtitle: const Text('仅在全屏查看图片（Android 14+ / 鸿蒙 / iOS 17+ / macOS 14+）和播放视频（Android / 鸿蒙 / iOS）时启用 HDR，信息流保持 SDR'),
            ),
            const SettingsHint('全屏播放时点左上角的缩小按钮，视频会飘在角落里继续播；拖到两侧松手会吸附到最近的一边'),
          ],
        );
      },
    );
  }
}
