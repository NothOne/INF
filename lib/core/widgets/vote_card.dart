import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api.dart';
import '../chrome.dart';
import '../error_text.dart';
import '../haptics.dart';
import '../models.dart';
import '../motion.dart';
import '../parse.dart';
import '../status_store.dart';
import 'common.dart';
import 'smart_image.dart';

/// Remaining time label for a poll, matching weibo.com's bucket rules (`>50h` → days).
String voteRemainingText(Vote vote, {DateTime? now}) {
  final current = now ?? DateTime.now();
  if (vote.isEndedAt(current)) return '投票已结束';
  final expireAt = vote.expireAt;
  if (expireAt == null) return '进行中';
  final diff = expireAt.difference(current);
  if (diff <= Duration.zero) return '投票已结束';
  if (diff.inHours >= 50) return '还有${(diff.inHours / 24).ceil()}天结束';
  if (diff.inMinutes >= 60) return '还有${diff.inHours}小时结束';
  if (diff.inMinutes >= 1) return '还有${diff.inMinutes}分钟结束';
  return '即将结束';
}

/// Interactive Weibo poll card rendered under a post or inside a repost block.
///
/// Supports both single-choice and multi-choice polls, text and picture options, collapsible long
/// option lists (`choice_count`), live vote submission, vote withdrawal while active, and lazy
/// hydration when an m.weibo.cn feed row only carried `is_vote: 1`.
class VoteCard extends StatefulWidget {
  const VoteCard({
    super.key,
    required this.status,
    this.interactive = true,
    this.onOpenUrl,
  });

  final Status status;
  final bool interactive;
  final ValueChanged<String>? onOpenUrl;

  @override
  State<VoteCard> createState() => _VoteCardState();
}

class _VoteCardState extends State<VoteCard> {
  final Set<String> _picked = {};
  bool _expanded = false;
  bool _hydrating = false;
  bool _hydrateFailed = false;
  bool _submitting = false;
  String? _submittingOptionId;

  @override
  void initState() {
    super.initState();
    _maybeHydrate();
  }

  @override
  void didUpdateWidget(covariant VoteCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status.id != widget.status.id) {
      _picked.clear();
      _expanded = false;
      _hydrating = false;
      _hydrateFailed = false;
      _submitting = false;
      _submittingOptionId = null;
      _maybeHydrate();
    } else if (oldWidget.status.vote == null && widget.status.vote != null) {
      _hydrating = false;
      _hydrateFailed = false;
    }
  }

  void _maybeHydrate() {
    if (!widget.interactive || widget.status.vote != null || !widget.status.hasVote || _hydrating) return;
    _hydrating = true;
    StatusStore.instance.fetchVote(widget.status).then((vote) {
      if (!mounted) return;
      setState(() {
        _hydrating = false;
        _hydrateFailed = vote == null;
      });
    }, onError: (_) {
      if (!mounted) return;
      setState(() {
        _hydrating = false;
        _hydrateFailed = true;
      });
    });
  }

  Future<void> _submit(Vote vote, List<String> optionIds) async {
    if (_submitting || optionIds.isEmpty) return;
    setState(() {
      _submitting = true;
      _submittingOptionId = optionIds.length == 1 ? optionIds.first : null;
    });
    Haptic.selection.play();
    try {
      final updated = await WeiboApi.instance.submitVote(
        vote.id,
        optionIds,
        statusId: widget.status.id,
        title: vote.title,
      );
      StatusStore.instance.updateVote(widget.status, updated);
      if (!mounted) return;
      _picked.clear();
      if (updated.errorMessage != null && updated.errorMessage!.isNotEmpty) {
        Haptic.error.play();
        showMessage(context, updated.errorMessage!);
      } else {
        Haptic.success.play();
      }
    } catch (error) {
      Haptic.error.play();
      if (mounted) showMessage(context, friendlyError(error));
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
          _submittingOptionId = null;
        });
      }
    }
  }

  Future<void> _confirmCancel(Vote vote) async {
    if (_submitting) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('撤回投票？'),
        content: const Text('撤回后可以重新选择并投票。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('撤回')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _submitting = true);
    try {
      final updated = await WeiboApi.instance.cancelVote(
        vote.id,
        statusId: widget.status.id,
        title: vote.title,
      );
      StatusStore.instance.updateVote(widget.status, updated);
      if (!mounted) return;
      _picked.clear();
      Haptic.success.play();
      showMessage(context, '已撤回投票');
    } catch (error) {
      Haptic.error.play();
      if (mounted) showMessage(context, friendlyError(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _toggleOption(Vote vote, VoteOption option) {
    if (!widget.interactive || _submitting || vote.showResults) return;
    if (!vote.multiSelect) {
      _submit(vote, [option.id]);
      return;
    }
    Haptic.selection.play();
    setState(() {
      if (_picked.contains(option.id)) {
        _picked.remove(option.id);
      } else if (_picked.length >= vote.maxChoices) {
        showMessage(context, '最多可选 ${vote.maxChoices} 项');
      } else {
        _picked.add(option.id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final vote = widget.status.vote;
    if (vote == null) return _buildStub(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final totalOptions = vote.options.length;
    final collapsible = totalOptions > vote.initialShown;
    final shownCount = _expanded ? totalOptions : math.min(totalOptions, vote.initialShown);
    final shown = vote.options.sublist(0, shownCount);
    final hint = vote.choiceHint ?? (vote.multiSelect ? '多选' : '单选');
    final canSubmitMulti = widget.interactive &&
        vote.multiSelect &&
        !vote.showResults &&
        _picked.length >= vote.minChoices &&
        _picked.length <= vote.maxChoices;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.65),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.poll_outlined, size: 17, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  vote.title.isNotEmpty ? vote.title : '微博投票',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: scheme.surface.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  hint,
                  style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant, fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) const SizedBox(height: 7),
            _VoteOptionRow(
              vote: vote,
              option: shown[i],
              picked: _picked.contains(shown[i].id),
              loading: _submitting && _submittingOptionId == shown[i].id,
              interactive: widget.interactive && !_submitting,
              onTap: () => _toggleOption(vote, shown[i]),
            ),
          ],
          if (collapsible) ...[
            const SizedBox(height: 6),
            Center(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  Haptic.selection.play();
                  setState(() => _expanded = !_expanded);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _expanded ? '收起选项' : '展开全部 $totalOptions 个选项',
                        style: text.labelMedium?.copyWith(color: scheme.primary),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        size: 16,
                        color: scheme.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (widget.interactive && vote.multiSelect && !vote.showResults) ...[
            const SizedBox(height: 9),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: (canSubmitMulti && !_submitting)
                    ? () => _submit(vote, [
                          for (final opt in vote.options)
                            if (_picked.contains(opt.id)) opt.id,
                        ])
                    : null,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
                child: _submitting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(_picked.isEmpty ? '请选择选项后投票' : '投票（已选 ${_picked.length} 项）'),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${compactCount(vote.participants)}人参与 · ${voteRemainingText(vote)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
              if (widget.interactive && vote.voted && !vote.isEnded)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _submitting ? null : () => _confirmCancel(vote),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Text(
                      '撤回投票',
                      style: text.labelSmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStub(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Material(
      color: InfChrome.of(context).fill(scheme, scheme.surfaceContainerHigh, 0.65),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: !widget.interactive
            ? null
            : () {
                if (_hydrateFailed) {
                  setState(() => _hydrateFailed = false);
                  _maybeHydrate();
                } else if (widget.onOpenUrl != null) {
                  widget.onOpenUrl!('https://m.weibo.cn/detail/${widget.status.id}');
                }
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Icon(Icons.poll_outlined, size: 17, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _hydrating
                      ? '正在加载微博投票…'
                      : (_hydrateFailed ? '投票加载失败，点按重试' : '微博投票'),
                  style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
              if (_hydrating)
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8)),
            ],
          ),
        ),
      ),
    );
  }
}

class _VoteOptionRow extends StatelessWidget {
  const _VoteOptionRow({
    required this.vote,
    required this.option,
    required this.picked,
    required this.loading,
    required this.interactive,
    required this.onTap,
  });

  final Vote vote;
  final VoteOption option;
  final bool picked;
  final bool loading;
  final bool interactive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final showResults = vote.showResults;
    final highlighted = showResults ? option.selected : picked;
    final hasPic = option.picUrl != null && option.picUrl!.isNotEmpty;

    final borderColor = highlighted
        ? scheme.primary.withValues(alpha: 0.7)
        : scheme.outlineVariant.withValues(alpha: 0.45);

    final fillColor = showResults
        ? (option.selected
            ? scheme.primary.withValues(alpha: 0.2)
            : scheme.onSurface.withValues(alpha: 0.08))
        : (picked ? scheme.primaryContainer.withValues(alpha: 0.55) : Colors.transparent);

    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: Material(
        color: scheme.surface.withValues(alpha: 0.85),
        child: InkWell(
          onTap: (!showResults && interactive) ? onTap : null,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: borderColor, width: highlighted ? 1.1 : 0.7),
            ),
            child: Stack(
              children: [
                if (showResults)
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedFractionallySizedBox(
                        duration: InfMotion.feedback,
                        curve: InfMotion.emphasized,
                        widthFactor: option.ratio.clamp(0.0, 1.0),
                        heightFactor: 1,
                        child: ColoredBox(color: fillColor),
                      ),
                    ),
                  )
                else if (picked)
                  Positioned.fill(child: ColoredBox(color: fillColor)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  child: Row(
                    children: [
                      if (hasPic) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: SmartImage(
                            url: option.picUrl,
                            width: 40,
                            height: 40,
                            fit: BoxFit.cover,
                          ),
                        ),
                        const SizedBox(width: 9),
                      ],
                      Expanded(
                        child: Text(
                          option.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(
                            fontWeight: highlighted ? FontWeight.w600 : FontWeight.w400,
                            color: highlighted ? scheme.onSurface : null,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (showResults) ...[
                        if (option.selected) ...[
                          Icon(Icons.check_rounded, size: 15, color: scheme.primary),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          '${compactCount(option.votes)}${vote.unit} · ${(option.ratio * 100).round()}%',
                          style: text.labelMedium?.copyWith(
                            fontFamily: 'InfDisplay',
                            color: option.selected ? scheme.primary : scheme.onSurfaceVariant,
                            fontWeight: option.selected ? FontWeight.w600 : FontWeight.w500,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ] else if (loading)
                        const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 1.8))
                      else if (vote.multiSelect)
                        Icon(
                          picked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          size: 18,
                          color: picked ? scheme.primary : scheme.onSurfaceVariant.withValues(alpha: 0.7),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
