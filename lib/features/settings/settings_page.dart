import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../core/look.dart';
import '../../core/navigation.dart';
import '../../core/prefs.dart';
import '../../core/update_check.dart';
import '../../core/version.dart';
import '../../core/widgets/common.dart';
import 'settings_widgets.dart';
import 'update_sheet.dart';

/// Top-level settings directory; each category opens its own focused sub-page.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.standalone = false});

  /// True when pushed as a standalone route; false when hosted as a root shell tab.
  final bool standalone;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String _navSummary(Prefs prefs) {
    final tabs = prefs.navTabs.map((t) => t.label).join(' · ');
    return prefs.navTabs.contains(prefs.defaultNavTab)
        ? '$tabs（启动：${prefs.defaultNavTab.label}）'
        : tabs;
  }

  String _updateSubtitle(UpdateChecker checker) {
    final latest = checker.latest;
    return switch (checker.phase) {
      UpdatePhase.checking => '检查中…',
      UpdatePhase.failed => '上次检查失败，点此重试',
      UpdatePhase.upToDate => '已是最新（$appVersion）',
      UpdatePhase.available when checker.downloadPhase == DownloadPhase.verifying => '正在校验安装包…',
      UpdatePhase.available when checker.downloadPhase == DownloadPhase.downloading =>
        checker.downloadProgress != null
            ? '正在下载 ${latest!.version}（${(checker.downloadProgress! * 100).round()}%）…'
            : '正在下载 ${latest!.version}…',
      UpdatePhase.available when checker.downloadPhase == DownloadPhase.ready =>
        '新版本 ${latest!.version} 已下载，点此安装',
      UpdatePhase.available => '有新版本 ${latest!.version}',
      UpdatePhase.idle => '从 GitHub Release 检查新版本',
    };
  }

  Future<void> _checkUpdate() async {
    final checker = UpdateChecker.instance;
    if (checker.hasUpdate || checker.isDownloading) {
      await showUpdateSheet(context);
      return;
    }
    if (checker.phase == UpdatePhase.checking) return;
    Haptic.selection.play();
    final result = await checker.check();
    if (!mounted) return;
    switch (result) {
      case UpdatePhase.available:
        Haptic.success.play();
        await showUpdateSheet(context);
      case UpdatePhase.upToDate:
        showMessage(context, '当前已是最新版本（$appVersion）');
      case UpdatePhase.failed:
        Haptic.error.play();
        showMessage(context, '检查更新失败，可切换更新通道后重试');
      case UpdatePhase.idle:
      case UpdatePhase.checking:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        Prefs.instance,
        Prefs.instance.navNotifier,
        Prefs.instance.homeLayoutNotifier,
        UpdateChecker.instance,
      ]),
      builder: (context, _) {
        final prefs = Prefs.instance;
        final checker = UpdateChecker.instance;
        final appearanceSummary = '${prefs.visualStyle.label} · ${prefs.accent.label} · ${prefs.deviceLayout.label}';
        final interactionSummary = '${prefs.hapticLevel.label}触感 · ${prefs.inlineVideo ? '内联播放开' : '内联播放关'}';
        final privacySummary = prefs.blockedUsers.isEmpty
            ? (prefs.recordHistory ? '记录浏览历史' : '不记录浏览历史')
            : '${prefs.recordHistory ? '记录历史' : '不记录历史'} · 已屏蔽 ${prefs.blockedUsers.length} 人';
        final storageSummary = '预加载：${prefs.imagePreload.label} · 上限：${prefs.imageCacheLimit.label}';

        return SettingsScaffold(
          title: '设置',
          standalone: widget.standalone,
          children: [
            const SettingsSectionTitle('布局与功能'),
            SettingsNavTile(
              icon: Icons.dashboard_customize_outlined,
              title: '界面与布局自定义',
              subtitle: _navSummary(prefs),
              onTap: () => openSettingsCustomize(context),
            ),
            const Divider(indent: 68),
            const SettingsSectionTitle('视觉与体验'),
            SettingsNavTile(
              icon: Icons.palette_outlined,
              title: '外观与动效',
              subtitle: appearanceSummary,
              onTap: () => openSettingsAppearance(context),
            ),
            SettingsNavTile(
              icon: Icons.touch_app_outlined,
              title: '操作与视频',
              subtitle: interactionSummary,
              onTap: () => openSettingsInteraction(context),
            ),
            const Divider(indent: 68),
            const SettingsSectionTitle('数据与安全'),
            SettingsNavTile(
              icon: Icons.shield_outlined,
              title: '隐私与屏蔽',
              subtitle: privacySummary,
              onTap: () => openSettingsPrivacy(context),
            ),
            SettingsNavTile(
              icon: Icons.storage_outlined,
              title: '存储与缓存',
              subtitle: storageSummary,
              onTap: () => openSettingsStorage(context),
            ),
            const Divider(indent: 68),
            const SettingsSectionTitle('应用'),
            SettingsNavTile(
              icon: Icons.system_update_rounded,
              title: '检查更新',
              subtitle: _updateSubtitle(checker),
              badge: checker.hasUpdate,
              onTap: _checkUpdate,
            ),
            SettingsNavTile(
              icon: Icons.alt_route_rounded,
              title: '更新通道',
              subtitle: updateChannelLabel(prefs.updateChannel, prefs.customUpdateMirror),
              onTap: () => showUpdateChannelSheet(context),
            ),
            SwitchListTile(
              value: prefs.autoCheckUpdate,
              onChanged: (enabled) {
                (enabled ? Haptic.toggleOn : Haptic.toggleOff).play();
                prefs.setAutoCheckUpdate(enabled);
              },
              secondary: Builder(
                builder: (context) {
                  final scheme = Theme.of(context).colorScheme;
                  final chrome = InfChrome.of(context);
                  return Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: chrome.fill(scheme, scheme.primary, 0.1),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(Icons.schedule_rounded, size: 20, color: scheme.primary),
                  );
                },
              ),
              title: const Text('自动检查更新', style: TextStyle(fontWeight: FontWeight.w500)),
              subtitle: const Text('每天打开应用时检查一次新版本'),
            ),
            SettingsNavTile(
              icon: Icons.info_outline_rounded,
              title: '关于',
              subtitle: 'INF $appVersion · 开源说明',
              onTap: () => openSettingsAbout(context),
            ),
          ],
        );
      },
    );
  }
}
