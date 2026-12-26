import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chrome.dart';
import '../haptics.dart';
import '../layout.dart';
import '../status_store.dart';
import 'common.dart';

/// Dedicated free-selection screen for copying part or all of a post / comment.
///
/// Opened via `openCopyText` in `navigation.dart` as a regular route rather than a bottom sheet so
/// vertical drag gestures never compete with native text selection handles.
class CopyTextPage extends StatefulWidget {
  const CopyTextPage({
    super.key,
    required this.text,
    this.title = '复制文本',
    this.statusId,
    this.editCount = 0,
    this.isLongText = false,
  });

  final String text;
  final String title;
  final String? statusId;
  final int editCount;
  final bool isLongText;

  @override
  State<CopyTextPage> createState() => _CopyTextPageState();
}

class _CopyTextPageState extends State<CopyTextPage> {
  late String _text;
  bool _loadingLong = false;
  TextSelection _selection = const TextSelection.collapsed(offset: -1);

  @override
  void initState() {
    super.initState();
    final statusId = widget.statusId;
    final cached = (widget.isLongText && statusId != null)
        ? StatusStore.instance.longTextNow(statusId, editCount: widget.editCount)
        : null;
    _text = cached?.text ?? widget.text;
    if (widget.isLongText && statusId != null && cached == null) {
      _loadLongText(statusId);
    }
  }

  Future<void> _loadLongText(String statusId) async {
    setState(() => _loadingLong = true);
    try {
      final fetched = await StatusStore.instance.longText(statusId, editCount: widget.editCount);
      if (!mounted || fetched == null || fetched.text.isEmpty) return;
      setState(() => _text = fetched.text);
    } catch (_) {
      // Fall back to the preview text already on screen.
    } finally {
      if (mounted) setState(() => _loadingLong = false);
    }
  }

  String get _selectedText {
    if (!_selection.isValid || _selection.isCollapsed) return '';
    final start = _selection.start.clamp(0, _text.length);
    final end = _selection.end.clamp(0, _text.length);
    if (end <= start) return '';
    return _text.substring(start, end);
  }

  Future<void> _copyAll() async {
    await Clipboard.setData(ClipboardData(text: _text));
    Haptic.success.play();
    if (!mounted) return;
    showMessage(context, '已复制全文');
    Navigator.of(context).maybePop();
  }

  Future<void> _copySelected() async {
    final selected = _selectedText;
    if (selected.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: selected));
    Haptic.success.play();
    if (!mounted) return;
    showMessage(context, '已复制选中内容');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chrome = InfChrome.of(context);
    final hasSelection = _selectedText.isNotEmpty;

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        title: Text(widget.title),
        centerTitle: false,
        actions: [
          if (_loadingLong)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: ContentColumn(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - 40).clamp(0, double.infinity),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        '长按或拖动可自由选择部分文字',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(height: 16),
                      SelectableText(
                        _text,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.65),
                        onSelectionChanged: (selection, _) {
                          if (_selection == selection) return;
                          setState(() => _selection = selection);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: chrome.edgePanel(
        context,
        child: SafeArea(
          top: false,
          child: ContentColumn(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  if (hasSelection) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _copySelected,
                        icon: const Icon(Icons.select_all_rounded, size: 18),
                        label: const Text('复制选中'),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _text.isEmpty ? null : _copyAll,
                      icon: const Icon(Icons.copy_all_rounded, size: 18),
                      label: const Text('复制全文'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
