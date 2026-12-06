import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/error_text.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/navigation.dart';
import '../../core/parse.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/image_grid.dart';
import '../../core/widgets/rich_text.dart';

/// 编辑记录: every version of a post's words, newest first, with the changes of who could see it in
/// between.
///
/// The list is not paged on screen. Weibo caps edits at 100, and the whole record is shorter than
/// the post's own discussion — so [WeiboApi.editHistory] reads its pages at once and this page
/// shows what it got, the newest version marked 当前内容 and the oldest 原始内容.
class EditHistoryPage extends StatefulWidget {
  const EditHistoryPage({super.key, required this.status});

  final Status status;

  @override
  State<EditHistoryPage> createState() => _EditHistoryPageState();
}

class _EditHistoryPageState extends State<EditHistoryPage> {
  List<EditRecord>? _records;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final records = await WeiboApi.instance.editHistory(widget.status.id);
      if (!mounted) return;
      setState(() {
        _records = records;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final records = _records;
    return Scaffold(
      backgroundColor: scheme.surface,
      extendBodyBehindAppBar: InfChrome.of(context).extendsBehindBars,
      appBar: AppBar(
        flexibleSpace: lookBarBackground(context),
        title: const Text('微博编辑记录'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : records == null
              ? Center(child: ErrorView(error: _error, onRetry: _load))
              : records.isEmpty
                  ? const EmptyHint(text: '这条微博没有留下编辑记录', icon: Icons.history_rounded)
                  : ListView.separated(
                      padding: EdgeInsets.only(
                        top: MediaQuery.paddingOf(context).top + 4,
                        bottom: 28 + MediaQuery.paddingOf(context).bottom,
                        left: contentGutter(context),
                        right: contentGutter(context),
                      ),
                      itemCount: records.length + 1,
                      separatorBuilder: (context, index) => Divider(
                        height: 1,
                        color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.55),
                      ),
                      itemBuilder: (context, index) {
                        if (index == 0) return const _SharingNotice();
                        final position = index - 1;
                        // Only a version of the words can be 当前内容 or 原始内容: the newest or
                        // oldest entry may be a change of audience instead, so locate the first
                        // and last non-visibility records.
                        final firstText = records.indexWhere((r) => !r.isVisibilityChange);
                        final lastText = records.lastIndexWhere((r) => !r.isVisibilityChange);
                        final isCurrent = position == firstText;
                        final isOriginal = position == lastText && lastText != firstText;
                        return _VersionTile(
                          record: records[position],
                          label: isCurrent
                              ? '当前内容'
                              : isOriginal
                                  ? '原始内容'
                                  : null,
                          heroScope: '${widget.status.id}-$position',
                        );
                      },
                    ),
    );
  }
}

/// Weibo's own sentence about who can read the page, kept because it is the reason the list is
/// public at all.
class _SharingNotice extends StatelessWidget {
  const _SharingNotice();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 15, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '分享范围内的所有人都可以看到本页内容。',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

/// One version of the words, or one change of audience.
class _VersionTile extends StatelessWidget {
  const _VersionTile({required this.record, required this.heroScope, this.label});

  final EditRecord record;
  final String heroScope;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final time = absoluteTime(record.createdAt);
    final change = record.visibleChange;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (label != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: InfChrome.of(context).fill(scheme, scheme.primaryContainer, 0.55),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    label!,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.primary),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  time,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          if (change != null)
            // A change of audience has no words of its own: Weibo wrote the sentence, and the time
            // above it says when it happened.
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.visibility_outlined, size: 16, color: scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(change, style: Theme.of(context).textTheme.bodyMedium),
                ),
              ],
            )
          else ...[
            RichStatusText(
              text: record.text,
              links: record.links,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5),
              maxLines: 1000,
              onMention: (name) => openUser(context, name),
              onTopic: (name) => openTopic(context, name),
              onUrl: (url) => openLink(context, url),
              inlineImages: false,
            ),
            if (record.images.isNotEmpty) ...[
              const SizedBox(height: 10),
              StatusImageGrid(
                media: record.images,
                statusId: heroScope,
                onOpen: (media, index, heroTag) =>
                    openImage(context, media: media, index: index, heroTag: heroTag),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
