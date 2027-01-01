import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../core/image_cache.dart';
import '../../core/motion.dart';
import '../../core/prefs.dart';
import '../../core/temp_files.dart';
import '../../core/widgets/common.dart';
import 'settings_widgets.dart';

class SettingsStoragePage extends StatefulWidget {
  const SettingsStoragePage({super.key});

  @override
  State<SettingsStoragePage> createState() => _SettingsStoragePageState();
}

class _SettingsStoragePageState extends State<SettingsStoragePage> {
  bool _clearing = false;
  int? _imageBytes;
  int? _tempBytes;

  @override
  void initState() {
    super.initState();
    _measureCache();
  }

  Future<void> _measureCache() async {
    try {
      final image = await InfImageCache.instance.size();
      final temp = await TempFiles.size();
      if (!mounted) return;
      setState(() {
        _imageBytes = image;
        _tempBytes = temp;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _imageBytes = 0;
        _tempBytes = 0;
      });
    }
  }

  void _showCacheLimit(BuildContext context) {
    showActionSheet<void>(
      context: context,
      frosted: false,
      builder: (sheetContext) => AnimatedBuilder(
        animation: Prefs.instance,
        builder: (sheetContext, _) {
          final current = Prefs.instance.imageCacheLimit;
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(title: Text('图片缓存上限', style: TextStyle(fontWeight: FontWeight.w700))),
                for (final limit in ImageCacheLimit.values)
                  ListTile(
                    title: Text(limit.label),
                    trailing: limit == current ? const Icon(Icons.check_rounded) : null,
                    onTap: () async {
                      Haptic.selection.play();
                      Navigator.pop(sheetContext);
                      await Prefs.instance.setImageCacheLimit(limit);
                      await InfImageCache.instance.sweep(force: true);
                      if (mounted) await _measureCache();
                    },
                  ),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _clearCache() async {
    setState(() => _clearing = true);
    try {
      await InfImageCache.instance.clear();
      await _measureCache();
      if (mounted) showMessage(context, '图片缓存已清除');
    } catch (_) {
      if (mounted) showMessage(context, '清除失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _clearTemp() async {
    setState(() => _clearing = true);
    try {
      await TempFiles.clear();
      await DraftFiles.sweep();
      await _measureCache();
      if (mounted) showMessage(context, '临时文件已清除');
    } catch (_) {
      if (mounted) showMessage(context, '清除失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Prefs.instance,
      builder: (context, _) {
        final prefs = Prefs.instance;
        return SettingsScaffold(
          title: '存储与缓存',
          children: [
            const SettingsSectionTitle('图片预加载'),
            SettingsChoiceRow<ImagePreload>(
              title: '预加载图片',
              options: [for (final value in ImagePreload.values) (value, value.label)],
              selected: prefs.imagePreload,
              onSelect: prefs.setImagePreload,
            ),
            const SettingsHint('浏览时提前下载列表里要显示的图片，滑动到的时候不用等。看图时才会下载原图'),
            const Divider(),
            const SettingsSectionTitle('空间占用'),
            ListTile(
              title: const Text('图片缓存上限'),
              subtitle: Text(
                prefs.imageCacheLimit == ImageCacheLimit.none
                    ? '不自动清理，只受系统存储空间限制'
                    : '存满 ${prefs.imageCacheLimit.label} 就删掉最久没看过的图片',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _showCacheLimit(context),
            ),
            ListTile(
              title: const Text('图片占用'),
              subtitle: Text(_imageBytes == null ? '计算中…' : formatBytes(_imageBytes!)),
              trailing: TextButton(
                onPressed: _clearing ? null : _clearCache,
                child: Text(_clearing ? '清除中…' : '清除'),
              ),
            ),
            ListTile(
              title: const Text('临时文件'),
              subtitle: Text(
                _tempBytes == null
                    ? '计算中…'
                    : '${formatBytes(_tempBytes!)} · 保存、分享、下载留下的副本，24 小时后自动清掉',
              ),
              trailing: TextButton(
                onPressed: _clearing ? null : _clearTemp,
                child: Text(_clearing ? '清除中…' : '清除'),
              ),
            ),
          ],
        );
      },
    );
  }
}
