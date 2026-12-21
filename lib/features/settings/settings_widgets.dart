import 'package:flutter/material.dart';

import '../../core/haptics.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/widgets/shell_top_bar.dart';

/// Standard scaffold for settings pages: respects glass/liquid bar backdrop and wide-window gutters.
class SettingsScaffold extends StatelessWidget {
  const SettingsScaffold({
    super.key,
    required this.title,
    required this.children,
    this.actions,
    this.standalone = true,
  });

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  /// False when hosted as a root shell tab, using [ShellTopBar] and bottom-bar clearance.
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final appBar = AppBar(
      title: Text(title),
      actions: actions,
      flexibleSpace: standalone ? lookBarBackground(context) : null,
    );
    return Scaffold(
      backgroundColor: standalone ? scheme.surface : Colors.transparent,
      extendBodyBehindAppBar: standalone ? InfChrome.of(context).extendsBehindBars : true,
      appBar: standalone ? appBar : ShellTopBar(child: appBar),
      body: Builder(
        builder: (context) => ListView(
          padding: EdgeInsets.only(
            top: MediaQuery.paddingOf(context).top,
            bottom: ShellLayout.clearance(context, standalone ? 28 : 96) + MediaQuery.paddingOf(context).bottom,
            left: contentGutter(context),
            right: contentGutter(context),
          ),
          children: children,
        ),
      ),
    );
  }
}

class SettingsSectionTitle extends StatelessWidget {
  const SettingsSectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }
}

class SettingsHint extends StatelessWidget {
  const SettingsHint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      ),
    );
  }
}

class SettingsNavTile extends StatelessWidget {
  const SettingsNavTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.badge = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chrome = InfChrome.of(context);
    return ListTile(
      leading: Container(
        width: 38,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: chrome.fill(scheme, scheme.primary, 0.1),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(icon, size: 20, color: scheme.primary),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w500)),
      subtitle: subtitle == null ? null : Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (badge) ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
      onTap: () {
        Haptic.selection.play();
        onTap();
      },
    );
  }
}

class SettingsChoiceRow<T> extends StatelessWidget {
  const SettingsChoiceRow({
    super.key,
    required this.title,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.feedback = true,
  });

  final String title;
  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final bool feedback;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 8),
          SegmentedButton<T>(
            showSelectedIcon: false,
            segments: [
              for (final (value, label) in options)
                ButtonSegment<T>(value: value, label: Text(label, style: const TextStyle(fontSize: 12))),
            ],
            selected: {selected},
            onSelectionChanged: (values) {
              if (values.isEmpty) return;
              if (feedback) Haptic.selection.play();
              onSelect(values.first);
            },
          ),
        ],
      ),
    );
  }
}

class SettingsTunerSlider extends StatelessWidget {
  const SettingsTunerSlider({
    super.key,
    required this.title,
    required this.low,
    required this.high,
    required this.value,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String title;
  final String low;
  final String high;
  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          SizedBox(width: 64, child: Text(title, style: theme.textTheme.bodyMedium)),
          Text(low, style: hint),
          Expanded(
            child: Slider(value: value, onChanged: onChanged, onChangeEnd: onChangeEnd),
          ),
          Text(high, style: hint),
        ],
      ),
    );
  }
}
