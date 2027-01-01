import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/haptics.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/paging.dart';
import '../../core/parse.dart';
import '../../core/status_store.dart';
import '../../core/widgets/paged_status_list.dart';

/// 选择一段自定义时间。用户主页的「按时间查看」和结果页右上角共用。
Future<DateTimeRange?> pickUserTimeRange(BuildContext context, {DateTimeRange? initial}) {
  final now = DateTime.now();
  return showDateRangePicker(
    context: context,
    firstDate: DateTime(2009, 8, 14),
    lastDate: DateTime(now.year, now.month, now.day),
    initialDateRange: initial,
    helpText: '选择时间范围',
    cancelText: '取消',
    saveText: '确定',
  );
}

/// 某个人在一段时间内的微博。数据来自 weibo.com 的 `statuses/searchProfile`（网页版高级搜索），
/// 因为 m.weibo.cn 的时间线只有游标，没有时间条件。
class UserTimePage extends StatefulWidget {
  const UserTimePage({super.key, required this.uid, required this.name, required this.range});

  final String uid;
  final String name;
  final DateTimeRange range;

  @override
  State<UserTimePage> createState() => _UserTimePageState();
}

class _UserTimePageState extends State<UserTimePage> {
  late DateTimeRange _range;
  late PagingController<Status> _pager;

  @override
  void initState() {
    super.initState();
    _range = widget.range;
    _pager = _newPager()..refresh();
  }

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  PagingController<Status> _newPager() {
    final bounds = calendarTimeRangeSeconds(_range.start, _range.end);
    return PagingController<Status>(
      fetch: (cursor) => WeiboApi.instance.searchUserStatusesByTime(
        widget.uid,
        start: bounds.start,
        end: bounds.end,
        cursor: cursor,
      ),
      id: (status) => status.id,
      remember: StatusStore.instance.remember,
    );
  }

  void _apply(DateTimeRange range) {
    if (range.start == _range.start && range.end == _range.end) return;
    Haptic.selection.play();
    final old = _pager;
    setState(() {
      _range = range;
      _pager = _newPager()..refresh();
    });
    old.disposeDeferred();
  }

  Future<void> _pickRange() async {
    final picked = await pickUserTimeRange(context, initial: _range);
    if (picked == null || !mounted) return;
    _apply(picked);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      extendBodyBehindAppBar: InfChrome.of(context).extendsBehindBars,
      appBar: AppBar(
        flexibleSpace: lookBarBackground(context),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_rangeLabel(_range), maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              '@${widget.name}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _pickRange,
            tooltip: '选择时间',
            icon: const Icon(Icons.calendar_month_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: PagedStatusList(
        key: ObjectKey(_pager),
        pager: _pager,
        hideBlocked: false,
        emptyText: '这段时间没有微博',
      ),
    );
  }
}

String _rangeLabel(DateTimeRange range) {
  final start = _date(range.start);
  final end = _date(range.end);
  return start == end ? start : '$start 至 $end';
}

String _date(DateTime date) => '${date.year}-${_two(date.month)}-${_two(date.day)}';

String _two(int value) => value.toString().padLeft(2, '0');
