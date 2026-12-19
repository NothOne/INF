import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/haptics.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/navigation.dart';
import '../../core/paging.dart';
import '../../core/status_store.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/paged_status_list.dart';

const _sortOptions = <(String label, int type)>[
  ('综合', 1),
  ('实时', 61),
  ('热门', 60),
  ('图片', 63),
  ('视频', 64),
];

/// 搜索本超话内的帖子: searches a keyword scoped to one super topic, with sort/media filters and
/// an escape hatch to global Weibo search.
class SuperTopicSearchPage extends StatefulWidget {
  const SuperTopicSearchPage({
    super.key,
    required this.containerId,
    required this.name,
  });

  final String containerId;
  final String name;

  @override
  State<SuperTopicSearchPage> createState() => _SuperTopicSearchPageState();
}

class _SuperTopicSearchPageState extends State<SuperTopicSearchPage> {
  final _field = TextEditingController();
  final Map<int, PagingController<Status>> _pagers = {};
  String? _query;
  int _type = 1;

  late final String _cleanName = cleanSuperTopicName(widget.name);
  String get _title => _cleanName.isEmpty ? '本超话' : '$_cleanName超话';

  @override
  void initState() {
    super.initState();
    _field.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _field.removeListener(_onTextChanged);
    _field.dispose();
    for (final pager in _pagers.values) {
      pager.dispose();
    }
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  PagingController<Status> _createPager(String query, int type) => PagingController<Status>(
        fetch: (cursor) => WeiboApi.instance.searchSuperTopicStatuses(
          containerId: widget.containerId,
          name: _cleanName,
          query: query,
          type: type,
          cursor: cursor,
        ),
        id: (status) => status.id,
        remember: StatusStore.instance.remember,
      )..refresh();

  void _search(String value) {
    final query = value.trim();
    if (query.isEmpty) return;
    FocusScope.of(context).unfocus();
    final old = List<PagingController<Status>>.of(_pagers.values);
    _pagers.clear();
    setState(() {
      _query = query;
      _pagers[_type] = _createPager(query, _type);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final pager in old) {
        pager.dispose();
      }
    });
  }

  void _selectType(int type) {
    final query = _query;
    if (query == null || type == _type) return;
    Haptic.selection.play();
    setState(() {
      _type = type;
      _pagers.putIfAbsent(type, () => _createPager(query, type));
    });
  }

  void _openGlobalSearch() {
    final q = _field.text.trim();
    final globalQuery = q.isEmpty
        ? _cleanName
        : (_cleanName.isEmpty ? q : '$_cleanName $q');
    openSearch(context, query: globalQuery.isEmpty ? null : globalQuery);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pager = _query == null ? null : _pagers[_type];
    return Scaffold(
      backgroundColor: scheme.surface,
      extendBodyBehindAppBar: InfChrome.of(context).extendsBehindBars,
      appBar: AppBar(
        flexibleSpace: lookBarBackground(context),
        titleSpacing: 0,
        title: TextField(
          controller: _field,
          autofocus: true,
          maxLines: 1,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: '搜「$_title」内的内容',
            border: InputBorder.none,
          ),
          onSubmitted: _search,
        ),
        actions: [
          if (_field.text.isNotEmpty)
            IconButton(
              onPressed: () {
                _field.clear();
                setState(() {});
              },
              tooltip: '清除',
              icon: const Icon(Icons.close_rounded),
            ),
          IconButton(
            onPressed: () => _search(_field.text),
            tooltip: '搜索',
            icon: const Icon(Icons.search_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: pager == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    EmptyHint(
                      text: '输入关键词，在「$_title」里找帖子',
                      icon: Icons.manage_search_rounded,
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _openGlobalSearch,
                      icon: const Icon(Icons.public_rounded, size: 18),
                      label: Text(_cleanName.isEmpty ? '去全微博搜索' : '全微博搜索「$_cleanName」'),
                    ),
                  ],
                ),
              ),
            )
          : PagedStatusList(
              key: ObjectKey(pager),
              pager: pager,
              header: _FilterHeader(
                selected: _type,
                onSelect: _selectType,
                onGlobalSearch: _openGlobalSearch,
              ),
              emptyText: '本超话里没有找到相关帖子',
            ),
    );
  }
}

class _FilterHeader extends StatelessWidget {
  const _FilterHeader({
    required this.selected,
    required this.onSelect,
    required this.onGlobalSearch,
  });

  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onGlobalSearch;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chrome = InfChrome.of(context);
    final labelStyle = Theme.of(context).textTheme.labelLarge!;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          for (final (label, type) in _sortOptions) ...[
            Material(
              color: type == selected
                  ? chrome.fill(scheme, scheme.primaryContainer, 1)
                  : chrome.fill(scheme, scheme.surfaceContainerHigh, 0.6),
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => onSelect(type),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Text(
                    label,
                    style: labelStyle.copyWith(
                      color: type == selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
                      fontWeight: type == selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          const SizedBox(width: 4),
          ActionChip(
            avatar: Icon(Icons.public_rounded, size: 16, color: scheme.onSurfaceVariant),
            label: Text('全微博搜', style: labelStyle.copyWith(color: scheme.onSurfaceVariant)),
            visualDensity: VisualDensity.compact,
            side: BorderSide.none,
            backgroundColor: chrome.fill(scheme, scheme.surfaceContainerHigh, 0.45),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            onPressed: onGlobalSearch,
          ),
        ],
      ),
    );
  }
}
