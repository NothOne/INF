import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/api.dart';
import 'core/layout.dart';
import 'core/liquid_glass.dart';
import 'core/look.dart';
import 'core/motion.dart';
import 'core/native.dart';
import 'core/navigation.dart';
import 'core/prefs.dart';
import 'core/session.dart';
import 'core/system_bars.dart';
import 'core/theme.dart';
import 'core/unread_monitor.dart';
import 'core/update_check.dart';
import 'core/version.dart';
import 'core/widgets/covered_snapshot.dart';
import 'core/widgets/video_mini_window.dart';
import 'features/login/silent_login.dart';
import 'features/settings/update_sheet.dart';
import 'features/shell/root_shell.dart';

class InfApp extends StatefulWidget {
  const InfApp({super.key});

  @override
  State<InfApp> createState() => _InfAppState();
}

typedef _Appearance = ({
  VisualStyle style,
  LiquidTier liquidTier,
  double? blur,
  double? clarity,
  double? refraction,
  double? liquidClarity,
  double? liquidShine,
  AccentTheme accent,
  ThemeMode mode,
  DarkTone darkTone,
  double textScale,
  DeviceLayout layout,
});

_Appearance _appearanceOf(Prefs prefs) => (
      style: prefs.visualStyle,
      liquidTier: prefs.liquidTier,
      blur: prefs.glassBlur,
      clarity: prefs.glassClarity,
      refraction: prefs.liquidRefraction,
      liquidClarity: prefs.liquidClarity,
      liquidShine: prefs.liquidShine,
      accent: prefs.accent,
      mode: prefs.themeMode,
      darkTone: prefs.darkTone,
      textScale: prefs.textScale,
      layout: prefs.deviceLayout,
    );

class _InfAppState extends State<InfApp> with WidgetsBindingObserver {
  // Only the appearance preferences rebuild the shell. Anything else Prefs stores (the viewed
  // history, written as a post opens; drafts; search history) would otherwise rebuild the whole
  // MaterialApp, and a fresh ThemeData runs the theme animation across every page for its full
  // length, in the middle of the page transition.
  late _Appearance _appearance = _appearanceOf(Prefs.instance);

  /// Whether the step-down question has already been put this run.
  bool _askedAboutDowngrade = false;

  /// Whether the daily update dialog has already been shown this run.
  bool _askedAboutUpdate = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    InfMotion.speedFactor = Prefs.instance.motionSpeed.factor;
    Prefs.instance.addListener(_onPrefs);
    Session.instance.addListener(_onSession);
    WeiboApi.captchaSolver = solveCaptcha;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      Native.requestPeakRefreshRate();
      await Session.instance.init();
      await Session.instance.maintainIfDue(beforeRefresh: true);
      await Session.instance.refresh();
      await SilentLogin.instance.recover();
      Session.instance.maintainIfDue(beforeRefresh: false).ignore();
      UnreadMonitor.instance.start();
      _checkForUpdatesOnLaunch();
    });
  }

  Future<void> _checkForUpdatesOnLaunch() async {
    final phase = await UpdateChecker.instance.checkIfDue();
    if (phase != UpdatePhase.available || _askedAboutUpdate || !mounted) return;
    if (!UpdateChecker.instance.hasUpdate || isUpdateSheetOpen) return;
    final release = UpdateChecker.instance.latest;
    if (release == null) return;
    _askedAboutUpdate = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final context = rootNavigatorKey.currentContext;
      if (!mounted || context == null || !context.mounted || isUpdateSheetOpen) return;
      final open = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('发现新版本 ${release.version}'),
          content: Text('当前 $appVersion → ${release.version}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('稍后'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('查看更新'),
            ),
          ],
        ),
      );
      if (open == true && context.mounted) {
        await showUpdateSheet(context);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Prefs.instance.removeListener(_onPrefs);
    Session.instance.removeListener(_onSession);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && Session.instance.state == SessionState.loggedIn) {
      Session.instance.maintainIfDue(beforeRefresh: false).ignore();
    }
  }

  /// A session can also die while the app is open. `recover` itself decides whether a ticket is left
  /// and refuses to run twice for the same drop, so this only has to stay out of the build phase.
  void _onSession() {
    final state = Session.instance.state;
    if (state == SessionState.loggedIn) {
      SilentLogin.instance.reset();
      return;
    }
    if (state != SessionState.loggedOut) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => SilentLogin.instance.recover());
  }

  void _onPrefs() {
    InfMotion.speedFactor = Prefs.instance.motionSpeed.factor;
    final next = _appearanceOf(Prefs.instance);
    if (next != _appearance) setState(() => _appearance = next);
  }

  @override
  Widget build(BuildContext context) {
    final appearance = _appearance;
    final look = InfLook(
      appearance.style,
      blur: appearance.blur ?? InfLook.defaultBlur,
      clarity: appearance.clarity ?? InfLook.defaultClarity,
      refraction: appearance.refraction ?? InfLook.defaultRefraction,
      liquidClarity: appearance.liquidClarity ?? InfLook.defaultLiquidClarity,
      liquidShine: appearance.liquidShine ?? InfLook.defaultLiquidShine,
      liquidTier: appearance.liquidTier,
      darkTone: appearance.darkTone,
    );
    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title: 'INF',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const InfScrollBehavior(),
      theme: infTheme(Brightness.light, appearance.accent, look),
      darkTheme: infTheme(Brightness.dark, appearance.accent, look),
      themeMode: appearance.mode,
      themeAnimationDuration: const Duration(milliseconds: 260),
      themeAnimationCurve: Curves.easeOutCubic,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        final media = MediaQuery.of(context);
        final platformDark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
        final dark = switch (appearance.mode) {
          ThemeMode.dark => true,
          ThemeMode.light => false,
          ThemeMode.system => platformDark,
        };
        SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          statusBarBrightness: dark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          systemNavigationBarDividerColor: Colors.transparent,
        ));
        final content = InfLayout(
          device: appearance.layout,
          child: LiquidGlassTheme(
            child: InfGlassQuality(
              look: look,
              onDowngraded: _askAboutDowngrade,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  child ?? const SizedBox.shrink(),
                  const SilentLoginHost(),
                  // Above the navigator, so the floating video stays put as pages open and close.
                  const VideoMiniWindow(),
                ],
              ),
            ),
          ),
        );
        return ValueListenableBuilder<EdgeInsets?>(
          valueListenable: SystemBars.instance.lockedPadding,
          child: content,
          builder: (context, locked, child) {
            // While a full-screen page hides the bars, keep the padding the app was laid out with:
            // every app bar and list inset below would otherwise move up with the status bar.
            final data = SystemBars.padded(media, locked).copyWith(
              textScaler: TextScaler.linear(appearance.textScale),
            );
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
                statusBarBrightness: dark ? Brightness.dark : Brightness.light,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
                systemNavigationBarDividerColor: Colors.transparent,
              ),
              child: MediaQuery(data: data, child: child!),
            );
          },
        );
      },
      home: const CoveredSnapshot(groupBackdrop: false, child: RootShell()),
    );
  }

  /// Asks once per choice of ultra whether to drop to the standard glass, when the device turns
  /// out unable to keep the premium one up.
  ///
  /// The answer is remembered on disk: a device that cannot draw the glass fast enough asks on the
  /// first cold start and then not again, rather than on every launch (and every time the scope
  /// steps down a level, which happens twice — frost first, then the tier). Choosing「保持极致」
  /// leaves the tier as it is and is itself an answer, so the question does not come back until
  /// ultra is picked again in the settings.
  void _askAboutDowngrade() {
    if (_askedAboutDowngrade) return;
    _askedAboutDowngrade = true;
    if (Prefs.instance.liquidUltraHinted) return;
    Prefs.instance.setLiquidUltraHinted();
    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!context.mounted) return;
      final change = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('液态玻璃有点吃力'),
          content: const Text('「极致」的折射和磨砂在这台设备上会让页面卡顿。要改成「标准」吗？\n\n标准档保留玻璃的折射与边缘高光，只是少了立体的厚度和融合；之后也可以在设置里改回来。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('保持极致'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('改为标准'),
            ),
          ],
        ),
      );
      if (change == true) await Prefs.instance.setLiquidTier(LiquidTier.standard);
    });
  }
}
