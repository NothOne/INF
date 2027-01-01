import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/haptics.dart';
import '../../core/look.dart';
import '../../core/native.dart';
import '../../core/version.dart';
import '../../core/widgets/common.dart';
import 'settings_widgets.dart';

/// Metadata for a single open-source project or upstream source referenced by INF.
class OpenSourceProject {
  const OpenSourceProject({
    required this.name,
    required this.license,
    required this.role,
    required this.url,
    this.version,
    this.note,
    this.tag,
  });

  final String name;
  final String? version;
  final String license;
  final String role;
  final String url;
  final String? note;

  /// Optional short badge such as `本地补丁` / `vendored` / `内部衍生`.
  final String? tag;
}

/// Logical section of open-source attributions.
class OpenSourceGroup {
  const OpenSourceGroup({
    required this.title,
    required this.projects,
  });

  final String title;
  final List<OpenSourceProject> projects;
}

/// Curated list of open-source projects, vendored plugins, and embedded assets used by INF.
const openSourceGroups = <OpenSourceGroup>[
  OpenSourceGroup(
    title: '核心框架与界面',
    projects: [
      OpenSourceProject(
        name: 'Flutter',
        license: 'BSD-3-Clause',
        role: '跨平台 UI 框架与渲染引擎（Android、HarmonyOS、Linux、Windows、macOS、iOS）。',
        url: 'https://github.com/flutter/flutter',
      ),
      OpenSourceProject(
        name: 'liquid_glass_widgets',
        version: '1.17.3',
        license: 'MIT',
        tag: '本地补丁',
        role: '液态玻璃风格控件与着色器组件库（已收录至 third_party/liquid_glass_widgets）。',
        note: '本地改动：导出 GlassFrostBudget、新增 GlassQualityCap / resetToken、共享 GlassBackdropGroup、'
            '竖向侧栏胶囊透镜与标签、修正动画期间几何蒙版边缘缩放。',
        url: 'https://github.com/sdegenaar/liquid_glass_widgets',
      ),
      OpenSourceProject(
        name: 'liquid_glass_renderer',
        version: '0.2.0-dev.4',
        license: 'MIT',
        tag: '内部衍生',
        role: '经 liquid_glass_widgets 内部（lib/src/engine/）衍生演进的基础液态玻璃渲染引擎。',
        note: '原作者 Tim Lehmann（whynotmake.it）。',
        url: 'https://github.com/whynotmake-it/flutter_liquid_glass/tree/main/packages/liquid_glass_renderer',
      ),
      OpenSourceProject(
        name: 'motor',
        version: '1.1.0',
        license: 'MIT',
        tag: '内部衍生',
        role: '经 liquid_glass_widgets 内部（lib/utils/glass_spring.dart）改编的弹簧动画预设。',
        note: '原作者 Tim Lehmann（whynotmake.it）。',
        url: 'https://github.com/whynotmake-it/rivership/tree/main/packages/motor',
      ),
      OpenSourceProject(
        name: 'cupertino_icons',
        version: '1.0.9',
        license: 'MIT',
        role: 'iOS 风格基础矢量图标字体。',
        url: 'https://github.com/flutter/packages/tree/main/third_party/packages/cupertino_icons',
      ),
    ],
  ),
  OpenSourceGroup(
    title: '字体资源',
    projects: [
      OpenSourceProject(
        name: 'Inter Display（InfDisplay）',
        license: 'OFL-1.1',
        tag: '随包字体',
        role: '数字与展示排版字体（assets/fonts/InfDisplay-*.otf，Medium / SemiBold / ExtraBold）。',
        note: 'Copyright 2016 The Inter Project Authors（rsms）。',
        url: 'https://github.com/rsms/inter',
      ),
    ],
  ),
  OpenSourceGroup(
    title: '网络、缓存与存储',
    projects: [
      OpenSourceProject(
        name: 'dio',
        version: '5.12.0',
        license: 'MIT',
        role: 'HTTP 客户端与拦截器，负责请求头、Cookie 与表单/分片上传。',
        url: 'https://github.com/cfug/dio',
      ),
      OpenSourceProject(
        name: 'cached_network_image',
        version: '4.1.2',
        license: 'MIT',
        role: '网络图片加载、占位与内存/磁盘缓存展示。',
        url: 'https://github.com/Baseflow/flutter_cached_network_image',
      ),
      OpenSourceProject(
        name: 'flutter_cache_manager',
        version: '3.6.0',
        license: 'MIT',
        role: '图片磁盘缓存底层管理（本工程改由字节上限回收并豁免表情图片）。',
        url: 'https://github.com/Baseflow/flutter_cache_manager',
      ),
      OpenSourceProject(
        name: 'shared_preferences',
        version: '2.5.6',
        license: 'BSD-3-Clause',
        role: '轻量级偏好设置、草稿、搜索历史与表情映射持久化。',
        url: 'https://github.com/flutter/packages/tree/main/packages/shared_preferences/shared_preferences',
      ),
      OpenSourceProject(
        name: 'path_provider',
        version: '2.1.7',
        license: 'BSD-3-Clause',
        role: '获取应用缓存目录与支持目录路径。',
        url: 'https://github.com/flutter/packages/tree/main/packages/path_provider/path_provider',
      ),
      OpenSourceProject(
        name: 'crypto',
        version: '3.0.8',
        license: 'BSD-3-Clause',
        role: '应用内更新安装包 SHA-256 完整性校验与摘要计算。',
        url: 'https://github.com/dart-lang/core/tree/main/pkgs/crypto',
      ),
      OpenSourceProject(
        name: 'sqflite',
        version: '2.4.2+1',
        license: 'BSD-2-Clause',
        tag: 'vendored',
        role: '图片缓存索引使用的 SQLite 插件（自 flutter_sqflite 收录以兼容鸿蒙）。',
        note: '上游项目：tekartik/sqflite；vendored 源 commit 9627805b。',
        url: 'https://github.com/tekartik/sqflite',
      ),
    ],
  ),
  OpenSourceGroup(
    title: '媒体、网页与系统能力',
    projects: [
      OpenSourceProject(
        name: 'video_player',
        version: '2.14.1',
        license: 'BSD-3-Clause',
        role: '视频、实况照片与音频播放的统一接口。',
        url: 'https://github.com/flutter/packages/tree/main/packages/video_player/video_player',
      ),
      OpenSourceProject(
        name: 'image_picker',
        version: '1.2.4',
        license: 'BSD-3-Clause / Apache-2.0',
        role: '发微博与聊天时从系统相册选取图片和视频（含 aFileChooser Apache-2.0 声明）。',
        url: 'https://github.com/flutter/packages/tree/main/packages/image_picker/image_picker',
      ),
      OpenSourceProject(
        name: 'webview_flutter',
        version: '4.14.1',
        license: 'BSD-3-Clause',
        role: '移动端网页登录、安全验证与站内网页浏览（含 webview_flutter_android 4.14.1）。',
        url: 'https://github.com/flutter/packages/tree/main/packages/webview_flutter/webview_flutter',
      ),
      OpenSourceProject(
        name: 'share_plus',
        version: '13.3.1',
        license: 'BSD-3-Clause',
        role: '调用系统分享面板分享链接、文本与图片。',
        url: 'https://github.com/fluttercommunity/plus_plugins',
      ),
    ],
  ),
  OpenSourceGroup(
    title: '鸿蒙 NEXT 平台适配（vendored）',
    projects: [
      OpenSourceProject(
        name: 'openharmony-tpc/flutter_packages',
        license: 'BSD-3-Clause',
        tag: 'vendored',
        role: '收录 path_provider_ohos (2.2.1)、shared_preferences_ohos (2.2.0)、'
            'image_picker_ohos (0.8.7+4)、video_player_ohos (1.0.0+2)、webview_flutter_ohos (3.15.0)。',
        note: 'Pinned ref bddb2c98；image_picker_ohos 含 aFileChooser Apache-2.0 声明；'
            'webview_flutter_ohos 仅将 platform_interface 依赖改为 ^2.14.0。',
        url: 'https://gitcode.com/openharmony-tpc/flutter_packages',
      ),
      OpenSourceProject(
        name: 'CPF-Flutter/flutter_sqflite',
        version: '2.4.2',
        license: 'BSD-3-Clause',
        tag: 'vendored',
        role: 'sqflite_ohos 鸿蒙 SQLite 插件实现（Pinned ref 9627805b）。',
        url: 'https://gitcode.com/CPF-Flutter/flutter_sqflite',
      ),
    ],
  ),
  OpenSourceGroup(
    title: '桌面端后端与补丁',
    projects: [
      OpenSourceProject(
        name: 'webview_all',
        version: '1.5.7',
        license: 'MIT',
        tag: '本地补丁',
        role: '桌面端 WebView：webview_all_linux（WebKitGTK，已 vendored）、webview_all_windows（WebView2）'
            '及 webview_platform_interface（BSD-3-Clause）。',
        note: 'Linux 本地补丁：放开微博 SSO 所需的跨域 Cookie 策略，并启用 SQLite 持久化存储。',
        url: 'https://github.com/abandoft/webview_all',
      ),
      OpenSourceProject(
        name: 'fvp',
        version: '0.41.0',
        license: 'BSD-3-Clause',
        tag: '本地补丁',
        role: 'Linux / Windows 桌面端视频解码与渲染后端（已 vendored 至 third_party/fvp）。',
        note: '本地改动：裁剪为仅声明 Linux 与 Windows 平台，并在 CMake 中固定 mdk-sdk v0.41.0。',
        url: 'https://github.com/wang-bin/fvp',
      ),
      OpenSourceProject(
        name: 'mdk-sdk',
        version: 'v0.41.0',
        license: '上游发布包',
        role: 'fvp 在桌面端构建时拉取的底层音视频解码与渲染 SDK。',
        url: 'https://github.com/wang-bin/mdk-sdk',
      ),
    ],
  ),
];

/// Curated page listing open-source projects and referenced source code used by INF.
class SettingsOpenSourcePage extends StatelessWidget {
  const SettingsOpenSourcePage({super.key});

  int get _projectCount =>
      openSourceGroups.fold(0, (sum, group) => sum + group.projects.length);

  void _openFullLicenses(BuildContext context) {
    showLicensePage(
      context: context,
      applicationName: 'INF',
      applicationVersion: appVersion,
      applicationLegalese: 'MIT License · Copyright (c) 2026 NothOne',
    );
  }

  Future<void> _openUrl(BuildContext context, OpenSourceProject project) async {
    Haptic.selection.play();
    final opened = await Native.openUrl(project.url);
    if (!context.mounted) return;
    if (!opened) showMessage(context, '未能打开浏览器');
  }

  Future<void> _copyUrl(BuildContext context, OpenSourceProject project) async {
    Haptic.selection.play();
    await Clipboard.setData(ClipboardData(text: project.url));
    if (!context.mounted) return;
    showMessage(context, '已复制 ${project.name} 链接');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chrome = InfChrome.of(context);

    return SettingsScaffold(
      title: '开源说明',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: chrome.fill(scheme, scheme.surfaceContainerHighest, 0.45),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: chrome.fill(scheme, scheme.primary, 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.code_rounded, size: 18, color: scheme.primary),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '致谢开源社区',
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      Text(
                        '共 $_projectCount 项',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'INF 基于 Flutter 与下列开源项目构建；部分依赖以源码形式收录在 third_party/ 中并包含本地补丁或平台适配。'
                    '点击条目可在浏览器打开对应仓库，长按可复制链接。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SettingsNavTile(
          icon: Icons.description_outlined,
          title: '第三方完整许可证',
          subtitle: '查看 Flutter 及全部编译依赖的原始许可证文本',
          onTap: () => _openFullLicenses(context),
        ),
        for (final group in openSourceGroups) ...[
          SettingsSectionTitle(group.title),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: chrome.fill(scheme, scheme.surfaceContainerLow, 0.78),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.45),
                    width: 0.8,
                  ),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: Column(
                    children: [
                      for (var i = 0; i < group.projects.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: scheme.outlineVariant.withValues(alpha: 0.45),
                          ),
                        _ProjectRow(
                          project: group.projects[i],
                          onTap: () => _openUrl(context, group.projects[i]),
                          onLongPress: () => _copyUrl(context, group.projects[i]),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        const SettingsHint(
          '注：third_party/material_ui 与 third_party/cupertino_ui 为本工程用于鸿蒙编译兼容的本地转发包，'
          '仅转发 Flutter SDK 自带库，不包含外部开源源码。',
        ),
      ],
    );
  }
}

class _ProjectRow extends StatelessWidget {
  const _ProjectRow({
    required this.project,
    required this.onTap,
    required this.onLongPress,
  });

  final OpenSourceProject project;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chrome = InfChrome.of(context);
    final tag = project.tag;

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      Text(
                        project.name,
                        style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (project.version != null)
                        Text(
                          project.version!,
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      _Pill(
                        text: project.license,
                        background: chrome.fill(scheme, scheme.surfaceContainerHighest, 0.7),
                        foreground: scheme.onSurfaceVariant,
                      ),
                      if (tag != null)
                        _Pill(
                          text: tag,
                          background: chrome.fill(scheme, scheme.primary, 0.12),
                          foreground: scheme.primary,
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    project.role,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.84),
                      height: 1.45,
                    ),
                  ),
                  if (project.note != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      project.note!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: 11.5,
                        height: 1.42,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                Icons.open_in_new_rounded,
                size: 16,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.text,
    required this.background,
    required this.foreground,
  });

  final String text;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w500,
          color: foreground,
          height: 1.25,
        ),
      ),
    );
  }
}
