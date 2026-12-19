import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassButton, GlassContainer, LiquidRoundedSuperellipse;

import '../../core/haptics.dart';
import '../../core/liquid_glass.dart';
import '../../core/look.dart';
import '../../core/prefs.dart';
import '../../core/theme.dart';
import 'settings_widgets.dart';

class SettingsAppearancePage extends StatelessWidget {
  const SettingsAppearancePage({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Prefs.instance,
      builder: (context, _) {
        final prefs = Prefs.instance;
        final scheme = Theme.of(context).colorScheme;
        return SettingsScaffold(
          title: '外观与动效',
          children: [
            const SettingsSectionTitle('材质与风格'),
            SettingsChoiceRow<VisualStyle>(
              title: '风格',
              options: [for (final value in VisualStyle.values) (value, value.label)],
              selected: prefs.visualStyle,
              onSelect: prefs.setVisualStyle,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 7),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topLeft,
                  children: [...previous, ?current],
                ),
                child: Text(
                  prefs.visualStyle.description,
                  key: ValueKey(prefs.visualStyle),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ),
            if (prefs.visualStyle == VisualStyle.liquid) ...[
              SettingsChoiceRow<LiquidTier>(
                title: '液态玻璃',
                options: [for (final value in LiquidTier.values) (value, value.label)],
                selected: prefs.liquidTier,
                onSelect: prefs.setLiquidTier,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 7),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.topLeft,
                    children: [...previous, ?current],
                  ),
                  child: Text(
                    prefs.liquidTier.description,
                    key: ValueKey(prefs.liquidTier),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ),
            ],
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: switch (prefs.visualStyle) {
                VisualStyle.glass => const _GlassTuner(),
                VisualStyle.liquid => const _LiquidTuner(),
                VisualStyle.classic => const SizedBox(width: double.infinity),
              },
            ),
            const Divider(),
            const SettingsSectionTitle('色彩与字号'),
            SettingsChoiceRow<ThemeMode>(
              title: '深浅色',
              options: const [
                (ThemeMode.system, '跟随系统'),
                (ThemeMode.light, '浅色'),
                (ThemeMode.dark, '深色'),
              ],
              selected: prefs.themeMode,
              onSelect: prefs.setThemeMode,
            ),
            if (prefs.themeMode != ThemeMode.light) ...[
              SettingsChoiceRow<DarkTone>(
                title: '深色质感',
                options: [for (final value in DarkTone.values) (value, value.label)],
                selected: prefs.darkTone,
                onSelect: prefs.setDarkTone,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 7),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.topLeft,
                    children: [...previous, ?current],
                  ),
                  child: Text(
                    prefs.darkTone.description,
                    key: ValueKey(prefs.darkTone),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('主题色', style: Theme.of(context).textTheme.bodyLarge),
                  const SizedBox(height: 9),
                  Row(
                    children: [
                      for (final accent in AccentTheme.values)
                        Padding(
                          padding: const EdgeInsets.only(right: 15),
                          child: GestureDetector(
                            onTap: () {
                              if (accent != prefs.accent) Haptic.selection.play();
                              prefs.setAccent(accent);
                            },
                            child: Container(
                              width: 37,
                              height: 37,
                              decoration: BoxDecoration(
                                color: accentColor(accent, Theme.of(context).brightness),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: accent == prefs.accent ? scheme.onSurface : scheme.outlineVariant,
                                  width: accent == prefs.accent ? 2.6 : 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    prefs.accent.label,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            SettingsChoiceRow<double>(
              title: '文字大小',
              options: const [
                (0.9, '小'),
                (1.0, '标准'),
                (1.1, '大'),
                (1.2, '特大'),
              ],
              selected: prefs.textScale,
              onSelect: prefs.setTextScale,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              child: Text(
                '这是一条示例微博，文字大小会跟着变化。',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
            const Divider(),
            const SettingsSectionTitle('屏幕与动效'),
            SettingsChoiceRow<DeviceLayout>(
              title: '设备布局',
              options: [for (final value in DeviceLayout.values) (value, value.label)],
              selected: prefs.deviceLayout,
              onSelect: prefs.setDeviceLayout,
            ),
            SettingsHint(prefs.deviceLayout.description),
            SettingsChoiceRow<PageMotion>(
              title: '页面动效',
              options: [for (final value in PageMotion.values) (value, value.label)],
              selected: prefs.pageMotion,
              onSelect: prefs.setPageMotion,
            ),
            SettingsHint(prefs.pageMotion.description),
            SettingsChoiceRow<MotionSpeed>(
              title: '动效速度',
              options: [for (final value in MotionSpeed.values) (value, value.label)],
              selected: prefs.motionSpeed,
              onSelect: prefs.setMotionSpeed,
            ),
            SettingsHint(prefs.motionSpeed.description),
          ],
        );
      },
    );
  }
}

class _GlassTuner extends StatefulWidget {
  const _GlassTuner();

  @override
  State<_GlassTuner> createState() => _GlassTunerState();
}

class _GlassTunerState extends State<_GlassTuner> {
  late double _blur = Prefs.instance.glassBlur ?? InfLook.defaultBlur;
  late double _clarity = Prefs.instance.glassClarity ?? InfLook.defaultClarity;

  bool get _isDefault => _blur == InfLook.defaultBlur && _clarity == InfLook.defaultClarity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = InfLook.of(context).copyWith(style: VisualStyle.glass, blur: _blur, clarity: _clarity);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Theme(
            data: theme.copyWith(extensions: [look]),
            child: const _GlassPreview(),
          ),
          const SizedBox(height: 6),
          SettingsTunerSlider(
            title: '模糊程度',
            low: '清晰',
            high: '朦胧',
            value: _blur,
            onChanged: (v) => setState(() => _blur = v),
            onChangeEnd: (v) => Prefs.instance.setGlass(blur: v),
          ),
          SettingsTunerSlider(
            title: '通透度',
            low: '厚实',
            high: '通透',
            value: _clarity,
            onChanged: (v) => setState(() => _clarity = v),
            onChangeEnd: (v) => Prefs.instance.setGlass(clarity: v),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _isDefault
                  ? null
                  : () {
                      setState(() {
                        _blur = InfLook.defaultBlur;
                        _clarity = InfLook.defaultClarity;
                      });
                      Prefs.instance.resetGlass();
                    },
              child: const Text('恢复默认'),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlassPreview extends StatelessWidget {
  const _GlassPreview();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget tile(Color color) => Expanded(
          child: Container(
            height: 44,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
          ),
        );
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border.all(color: scheme.outlineVariant),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [tile(scheme.primary), tile(scheme.secondary), tile(scheme.tertiary)]),
                  const SizedBox(height: 8),
                  Text(
                    '滑到栏下的微博正文会被磨砂，栏越通透，透出的内容越多；模糊越强，越看不清下面的字。',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: 84,
              child: GlassSurface(
                rimSides: Border(
                  bottom: BorderSide(color: scheme.onSurface.withValues(alpha: 0.07), width: 0.6),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('首页', style: theme.appBarTheme.titleTextStyle),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiquidTuner extends StatefulWidget {
  const _LiquidTuner();

  @override
  State<_LiquidTuner> createState() => _LiquidTunerState();
}

class _LiquidTunerState extends State<_LiquidTuner> {
  late double _refraction = Prefs.instance.liquidRefraction ?? InfLook.defaultRefraction;
  late double _clarity = Prefs.instance.liquidClarity ?? InfLook.defaultLiquidClarity;
  late double _shine = Prefs.instance.liquidShine ?? InfLook.defaultLiquidShine;

  bool get _isDefault =>
      _refraction == InfLook.defaultRefraction &&
      _clarity == InfLook.defaultLiquidClarity &&
      _shine == InfLook.defaultLiquidShine;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = InfLook.of(context).copyWith(
      style: VisualStyle.liquid,
      refraction: _refraction,
      liquidClarity: _clarity,
      liquidShine: _shine,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Theme(
            data: theme.copyWith(extensions: [look]),
            child: InfGlassQuality(
              look: look.copyWith(liquidTier: LiquidTier.ultra),
              child: GlassSettled(
                child: const LiquidGlassTheme(child: _LiquidPreview()),
              ),
            ),
          ),
          const SizedBox(height: 6),
          SettingsTunerSlider(
            title: '折射',
            low: '轻',
            high: '强',
            value: _refraction,
            onChanged: (v) => setState(() => _refraction = v),
            onChangeEnd: (v) => Prefs.instance.setLiquid(refraction: v),
          ),
          SettingsTunerSlider(
            title: '通透度',
            low: '厚实',
            high: '通透',
            value: _clarity,
            onChanged: (v) => setState(() => _clarity = v),
            onChangeEnd: (v) => Prefs.instance.setLiquid(clarity: v),
          ),
          SettingsTunerSlider(
            title: '高光',
            low: '柔和',
            high: '明亮',
            value: _shine,
            onChanged: (v) => setState(() => _shine = v),
            onChangeEnd: (v) => Prefs.instance.setLiquid(shine: v),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _isDefault
                  ? null
                  : () {
                      setState(() {
                        _refraction = InfLook.defaultRefraction;
                        _clarity = InfLook.defaultLiquidClarity;
                        _shine = InfLook.defaultLiquidShine;
                      });
                      Prefs.instance.resetLiquid();
                    },
              child: const Text('恢复默认'),
            ),
          ),
        ],
      ),
    );
  }
}

class _LiquidPreview extends StatelessWidget {
  const _LiquidPreview();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget tile(Color color) => Expanded(
          child: Container(
            height: 44,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
          ),
        );
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border.all(color: scheme.outlineVariant),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [tile(scheme.primary), tile(scheme.secondary), tile(scheme.tertiary)]),
                  const SizedBox(height: 8),
                  Text(
                    '玻璃折射它下面的内容：折射越强，边缘弯得越明显；越通透，玻璃越薄越清楚；高光是边缘的亮线。发微博按钮跟着一起变。',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 10),
                  Row(children: [tile(scheme.tertiary), tile(scheme.primary), tile(scheme.error)]),
                ],
              ),
            ),
            Positioned(
              left: 24,
              top: 30,
              width: 150,
              height: 64,
              child: GlassContainer(
                useOwnLayer: true,
                shape: const LiquidRoundedSuperellipse(borderRadius: 24),
                child: Center(child: Text('首页', style: theme.textTheme.titleMedium)),
              ),
            ),
            Positioned(
              right: 18,
              top: 22,
              child: InfChrome.of(context).floatingButton(
                context,
                tooltip: '发微博',
                icon: const Icon(Icons.edit_rounded),
                onPressed: (_) {},
              ),
            ),
            Positioned(
              right: 14,
              bottom: 12,
              child: GlassButton.custom(
                useOwnLayer: true,
                width: 132,
                height: 44,
                shape: const LiquidRoundedSuperellipse(borderRadius: 22),
                onTap: () {},
                child: Text('按住试试', style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurface)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
