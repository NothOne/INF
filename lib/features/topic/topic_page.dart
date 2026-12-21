import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/models.dart';
import '../../core/navigation.dart';
import '../../core/paging.dart';
import '../../core/session.dart';
import '../../core/shell_tabs.dart';
import '../../core/status_store.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/paged_status_list.dart';
import '../../core/widgets/shell_top_bar.dart';

class TopicPage extends StatefulWidget {
  const TopicPage({
    super.key,
    required this.name,
    this.query,
    this.containerId,
    this.likedUid,
    this.title,
    this.emptyText,
  });

  final String name;
  final String? query;
  final String? containerId;
  final String? likedUid;
  final String? title;
  final String? emptyText;

  @override
  State<TopicPage> createState() => _TopicPageState();
}

class _TopicPageState extends State<TopicPage> {
  late final PagingController<Status> _pager = PagingController<Status>(
    fetch: _fetch,
    id: (status) => status.id,
    remember: StatusStore.instance.remember,
  );

  @override
  void initState() {
    super.initState();
    _pager.refresh();
  }

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  Future<PageResult<Status>> _fetch(String? cursor) {
    final liked = widget.likedUid;
    if (liked != null && liked.isNotEmpty) {
      return WeiboApi.instance.feed(FeedSource.liked, liked, cursor);
    }
    final container = widget.containerId;
    if (container != null && container.isNotEmpty) {
      return WeiboApi.instance.feed(
        FeedSource(FeedKind.card, widget.title ?? widget.name, container),
        '',
        cursor,
      );
    }
    return WeiboApi.instance.topicStatuses(widget.name, widget.query, cursor);
  }

  String get _title {
    if (widget.title != null && widget.title!.isNotEmpty) return widget.title!;
    if (widget.likedUid != null) return '赞过';
    return '#${widget.name}#';
  }

  Future<void> _search() async {
    final controller = TextEditingController();
    final keyword = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('搜索「${widget.name}」'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              maxLines: 1,
              decoration: const InputDecoration(hintText: '输入关键词'),
              onSubmitted: (value) => Navigator.pop(context, value.trim()),
            ),
            const SizedBox(height: 8),
            Text(
              '超话内搜索暂不可用：将按「超话名 + 关键词」在微博全站搜索。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('搜索'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (keyword != null && keyword.isNotEmpty && mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (context) => TopicPage(name: widget.name, query: keyword),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      extendBodyBehindAppBar: InfChrome.of(context).extendsBehindBars,
      appBar: AppBar(
        flexibleSpace: lookBarBackground(context),
        title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (widget.containerId != null)
            IconButton(onPressed: _search, tooltip: '搜索', icon: const Icon(Icons.search_rounded)),
          const SizedBox(width: 4),
        ],
      ),
      body: PagedStatusList(
        pager: _pager,
        emptyText: widget.emptyText ?? (widget.likedUid != null ? '还没有赞过微博' : '这个话题还没有微博'),
      ),
    );
  }
}

/// Embedded root-shell tab for `InfNavDest.liked`: lazily loads via [ShellTabAware], follows
/// account switches, and prompts for login when signed out.
class LikedTabPage extends StatefulWidget {
  const LikedTabPage({super.key});

  @override
  State<LikedTabPage> createState() => _LikedTabPageState();
}

class _LikedTabPageState extends State<LikedTabPage> with ShellTabAware {
  String? _accountUid;
  PagingController<Status>? _pager;

  @override
  InfNavDest get shellTab => InfNavDest.liked;

  @override
  void initState() {
    super.initState();
    Session.instance.addListener(_onSessionChanged);
  }

  @override
  void dispose() {
    Session.instance.removeListener(_onSessionChanged);
    _pager?.dispose();
    super.dispose();
  }

  void _ensurePagerFor(String uid, {required bool refresh}) {
    if (_accountUid != uid || _pager == null) {
      _pager?.dispose();
      _accountUid = uid;
      _pager = PagingController<Status>(
        fetch: (cursor) => WeiboApi.instance.feed(FeedSource.liked, uid, cursor),
        id: (status) => status.id,
        remember: StatusStore.instance.remember,
      );
      if (refresh) _pager!.refresh();
      return;
    }
    if (refresh && _pager!.refreshedAt == null && !_pager!.loading) {
      _pager!.refresh();
    }
  }

  void _onSessionChanged() {
    if (!mounted) return;
    final uid = Session.instance.uid;
    if (Session.instance.state != SessionState.loggedIn || uid == null || uid.isEmpty) {
      if (_pager != null || _accountUid != null) {
        setState(() {
          _pager?.dispose();
          _pager = null;
          _accountUid = null;
        });
      }
      return;
    }
    if (uid != _accountUid) {
      setState(() => _ensurePagerFor(uid, refresh: currentShellTab.value == shellTab));
    }
  }

  @override
  void onTabShown({required bool first}) {
    final uid = Session.instance.uid;
    if (Session.instance.state != SessionState.loggedIn || uid == null || uid.isEmpty) return;
    setState(() => _ensurePagerFor(uid, refresh: true));
  }

  @override
  Widget build(BuildContext context) {
    final appBar = AppBar(title: const Text('赞过'));
    final pager = _pager;
    final signedIn = Session.instance.state == SessionState.loggedIn && Session.instance.uid != null;
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: ShellTopBar(child: appBar),
      body: (!signedIn || pager == null)
          ? Builder(
              builder: (context) => Padding(
                padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const EmptyHint(text: '登录后查看赞过的微博', icon: Icons.favorite_border_rounded),
                      const SizedBox(height: 8),
                      FilledButton.tonal(
                        onPressed: () => openLogin(context),
                        child: const Text('去登录'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : PagedStatusList(
              pager: pager,
              emptyText: '还没有赞过微博',
              bottomInset: ShellLayout.clearance(context, 104),
            ),
    );
  }
}
