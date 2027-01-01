
import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../core/look.dart';
import '../../core/motion.dart';
import '../../core/native.dart';
import '../../core/prefs.dart';
import '../../core/update_check.dart';
import '../../core/version.dart';
import '../../core/widgets/common.dart';

bool _updateSheetOpen = false;

/// Whether the release-update bottom sheet is currently on screen.
bool get isUpdateSheetOpen => _updateSheetOpen;

/// Opens the release-update bottom sheet for [UpdateChecker.instance.latest].
Future<void> showUpdateSheet(BuildContext context) async {
  if (_updateSheetOpen) return;
  _updateSheetOpen = true;
  try {
    await showActionSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // Solid in every style: scrollable release notes and live download progress updates.
      frosted: false,
      builder: (_) => const _UpdateSheet(),
    );
  } finally {
    _updateSheetOpen = false;
  }
}

/// Lets the user choose direct GitHub, a built-in mirror, or a custom proxy prefix.
Future<bool> showUpdateChannelSheet(BuildContext context) async {
  final beforeChannel = Prefs.instance.updateChannel;
  final beforeCustom = Prefs.instance.customUpdateMirror;
  await showActionSheet<void>(
    context: context,
    frosted: false,
    builder: (sheetContext) => AnimatedBuilder(
      animation: Prefs.instance,
      builder: (sheetContext, _) {
        final prefs = Prefs.instance;
        final current = prefs.updateChannel;
        final customText = normalizeMirrorPrefix(prefs.customUpdateMirror);
        final scheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ListTile(
                title: Text('更新通道', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('直连不稳定时可切换镜像；自定义镜像须支持 GitHub 路径前缀'),
              ),
              for (final channel in UpdateChannel.values)
                ListTile(
                  title: Text(channel.label),
                  subtitle: Text(
                    channel == UpdateChannel.custom && customText != null
                        ? customText
                        : channel.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: channel == current
                      ? Icon(Icons.check_rounded, color: scheme.primary)
                      : null,
                  onTap: () async {
                    Haptic.selection.play();
                    if (channel == UpdateChannel.custom) {
                      Navigator.pop(sheetContext);
                      await _promptCustomMirror(context);
                      return;
                    }
                    Navigator.pop(sheetContext);
                    await prefs.setUpdateChannel(channel);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    ),
  );
  return Prefs.instance.updateChannel != beforeChannel ||
      Prefs.instance.customUpdateMirror != beforeCustom;
}

Future<void> _promptCustomMirror(BuildContext context) async {
  final saved = await showDialog<String>(
    context: context,
    builder: (_) => const _CustomMirrorDialog(),
  );
  if (saved == null) return;
  await Prefs.instance.setCustomUpdateMirror(saved);
  await Prefs.instance.setUpdateChannel(UpdateChannel.custom);
}

class _CustomMirrorDialog extends StatefulWidget {
  const _CustomMirrorDialog();

  @override
  State<_CustomMirrorDialog> createState() => _CustomMirrorDialogState();
}

class _CustomMirrorDialogState extends State<_CustomMirrorDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: Prefs.instance.customUpdateMirror);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final normalized = normalizeMirrorPrefix(_controller.text);
    if (normalized == null) {
      setState(() => _error = '请输入以 http:// 或 https:// 开头的有效地址');
      return;
    }
    Navigator.pop(context, normalized);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('自定义镜像'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        onSubmitted: (_) => _save(),
        decoration: InputDecoration(
          hintText: 'https://example.com/',
          helperText: '请求格式：镜像前缀/https://github.com/...',
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _UpdateSheet extends StatefulWidget {
  const _UpdateSheet();

  @override
  State<_UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<_UpdateSheet> {
  String? _cachedPath;
  String? _installNotice;

  UpdateChecker get _checker => UpdateChecker.instance;

  @override
  void initState() {
    super.initState();
    _checker.loadDetails();
    _probeCachedApk();
  }

  bool get _browserOnly => Native.isOhos || Native.isLinux || Native.isWindows || Native.isApple;

  Future<void> _probeCachedApk() async {
    if (_browserOnly) return;
    final path = await _checker.cachedApkPath();
    if (mounted && path != null) setState(() => _cachedPath = path);
  }

  Future<void> _startDownload() async {
    if (_browserOnly) return;
    setState(() => _installNotice = null);
    final existing = _checker.downloadedApkPath ?? _cachedPath;
    if (existing != null) {
      await _install(existing);
      return;
    }

    final metered = await Native.isMeteredNetwork();
    if (!mounted) return;
    if (metered != false) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('当前为计费网络'),
          content: const Text('正在使用移动网络或热点，下载安装包会消耗一定流量，确定继续下载吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('继续下载'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }

    Haptic.selection.play();
    final path = await _checker.download();
    if (!mounted) return;
    if (path != null) {
      setState(() => _cachedPath = path);
      await _install(path);
    } else if (_checker.downloadPhase == DownloadPhase.failed) {
      Haptic.error.play();
    }
  }

  Future<void> _install(String path) async {
    final result = await Native.installApk(path);
    if (!mounted) return;
    switch (result) {
      case ApkInstallResult.started:
        Haptic.success.play();
        setState(() => _installNotice = null);
      case ApkInstallResult.permissionRequired:
        Haptic.selection.play();
        setState(() {
          _installNotice = '请先在系统设置中允许 INF「安装未知应用」，授权后返回再点「立即安装」（无需重新下载）。';
        });
      case ApkInstallResult.unsupported:
      case ApkInstallResult.failed:
        Haptic.error.play();
        setState(() {
          _installNotice = '无法唤起系统安装器，可在浏览器中打开下载。若覆盖安装提示签名不一致，请先手动卸载旧版本再安装。';
        });
    }
  }

  Future<void> _openInBrowser(AppRelease release) async {
    Haptic.selection.play();
    final opened = await Native.openUrl(release.pageUrl);
    if (!mounted) return;
    if (!opened) showMessage(context, '未能打开浏览器');
  }

  String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '${local.year}-$m-$d';
  }

  Future<void> _switchChannel() async {
    if (_checker.isDownloading) return;
    Haptic.selection.play();
    final changed = await showUpdateChannelSheet(context);
    if (!mounted || !changed) return;
    if (_checker.detailsFailed && !_checker.loadingDetails) {
      _checker.loadDetails(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_checker, Prefs.instance]),
      builder: (context, _) {
        final release = _checker.latest;
        if (release == null) return const SizedBox.shrink();

        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final chrome = InfChrome.of(context);
        final channelLabel = updateChannelLabel(
          Prefs.instance.updateChannel,
          Prefs.instance.customUpdateMirror,
        );
        final maxNotesHeight = MediaQuery.sizeOf(context).height * 0.36;
        final readyPath = _checker.downloadedApkPath ?? _cachedPath;
        final isReady = !_browserOnly && (_checker.downloadPhase == DownloadPhase.ready || readyPath != null);
        final downloadFailed = _checker.downloadPhase == DownloadPhase.failed;
        final progress = _checker.downloadProgress;

        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Text(
                        _checker.hasUpdate ? '发现新版本 ${release.version}' : '最新版本 ${release.version}',
                        style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (release.publishedAt != null)
                      Text(
                        _formatDate(release.publishedAt!),
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '当前 $appVersion → ${release.version}${release.build != null ? ' (+${release.build})' : ''}',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _checker.isDownloading ? null : _switchChannel,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.alt_route_rounded, size: 14, color: scheme.primary),
                            const SizedBox(width: 4),
                            Text(
                              channelLabel,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: chrome.fill(scheme, scheme.surfaceContainerHighest, 0.5),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxNotesHeight),
                    child: _checker.loadingDetails && release.notes == null
                        ? Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
                            child: Row(
                              children: [
                                if (!InfLook.of(context).liquid) ...[
                                  SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                ],
                                Text(
                                  '正在获取更新说明…',
                                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          )
                        : SingleChildScrollView(
                            padding: const EdgeInsets.all(14),
                            child: Text(
                              release.notes ??
                                  (_checker.detailsFailed
                                      ? '更新说明加载失败，可点「在浏览器打开」查看完整发布页。'
                                      : '暂无更新说明，可点「在浏览器打开」查看完整发布页。'),
                              style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                            ),
                          ),
                  ),
                ),
                if (_checker.isDownloading) ...[
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: _checker.downloadPhase == DownloadPhase.verifying ? null : progress,
                      minHeight: 6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _checker.downloadPhase == DownloadPhase.verifying
                              ? '正在校验安装包完整性…'
                              : _checker.totalBytes != null
                                  ? '下载中 ${formatBytes(_checker.downloadedBytes)} / ${formatBytes(_checker.totalBytes!)}'
                                  : '下载中 ${formatBytes(_checker.downloadedBytes)}…',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                      if (progress != null && _checker.downloadPhase == DownloadPhase.downloading)
                        Text(
                          '${(progress * 100).round()}%',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ],
                if (downloadFailed && _checker.downloadError != null) ...[
                  const SizedBox(height: 12),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: chrome.fill(scheme, scheme.errorContainer, 0.7),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Text(
                        _checker.downloadError!,
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onErrorContainer),
                      ),
                    ),
                  ),
                ],
                if (_installNotice != null) ...[
                  const SizedBox(height: 12),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: chrome.fill(scheme, scheme.secondaryContainer, 0.7),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Text(
                        _installNotice!,
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSecondaryContainer),
                      ),
                    ),
                  ),
                ],
                if (Native.isOhos) ...[
                  const SizedBox(height: 12),
                  Text(
                    '鸿蒙安装包为未签名 HAP，需在浏览器下载后通过 DevEco Studio 自行签名安装。',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
                if (Native.isLinux) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Linux 版请从 Release 页面下载新的 .deb 或 .AppImage 安装包；应用内暂不支持自动更新。',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
                if (Native.isWindows) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Windows 版请前往 Release 页面查看新版本；应用内暂不支持自动更新。',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
                if (Native.isApple) ...[
                  const SizedBox(height: 12),
                  Text(
                    Native.isMacOS
                        ? 'macOS 版请前往 Release 页面查看新版本；应用内暂不支持自动更新。'
                        : 'iOS 版请前往 Release 页面查看新版本并自行重新签名安装；应用内暂不支持自动更新。',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
                const SizedBox(height: 16),
                if (_browserOnly) ...[
                  FilledButton(
                    onPressed: () => _openInBrowser(release),
                    child: const Text('在浏览器打开'),
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('稍后'),
                  ),
                ] else if (_checker.isDownloading) ...[
                  OutlinedButton(
                    onPressed: () {
                      Haptic.selection.play();
                      _checker.cancelDownload();
                    },
                    child: const Text('取消下载'),
                  ),
                ] else if (downloadFailed) ...[
                  FilledButton(
                    onPressed: () => _openInBrowser(release),
                    child: const Text('在浏览器打开'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _startDownload,
                          child: const Text('重试下载'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('稍后'),
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  FilledButton(
                    onPressed: _startDownload,
                    child: Text(isReady ? '立即安装' : '下载并安装'),
                  ),
                  if (isReady) ...[
                    const SizedBox(height: 6),
                    Text(
                      '如覆盖安装时提示签名不一致，请先手动卸载旧版本再安装。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: () => _openInBrowser(release),
                          child: const Text('在浏览器打开'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('稍后'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
