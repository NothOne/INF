import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../core/look.dart';
import '../../core/motion.dart';
import '../../core/native.dart';
import '../../core/update_check.dart';
import '../../core/version.dart';
import '../../core/widgets/common.dart';

/// Opens the release-update bottom sheet for [UpdateChecker.instance.latest].
Future<void> showUpdateSheet(BuildContext context) {
  return showActionSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _UpdateSheet(),
  );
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

  Future<void> _probeCachedApk() async {
    if (Native.isOhos) return;
    final path = await _checker.cachedApkPath();
    if (mounted && path != null) setState(() => _cachedPath = path);
  }

  Future<void> _startDownload() async {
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _checker,
      builder: (context, _) {
        final release = _checker.latest;
        if (release == null) return const SizedBox.shrink();

        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final chrome = InfChrome.of(context);
        final maxNotesHeight = MediaQuery.sizeOf(context).height * 0.36;
        final readyPath = _checker.downloadedApkPath ?? _cachedPath;
        final isReady = !Native.isOhos && (_checker.downloadPhase == DownloadPhase.ready || readyPath != null);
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
                Text(
                  '当前 $appVersion → ${release.version}${release.build != null ? ' (+${release.build})' : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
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
                const SizedBox(height: 16),
                if (Native.isOhos) ...[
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
