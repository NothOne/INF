import 'package:flutter/material.dart';

import '../core/container_route.dart';
import '../core/links.dart';
import '../core/models.dart';
import '../core/motion.dart';
import '../core/pane.dart';
import '../core/prefs.dart';
import '../core/status_store.dart';
import '../core/system_bars.dart';
import '../core/widgets/copy_text_page.dart';
import '../core/widgets/covered_snapshot.dart';
import '../core/widgets/viewer_hero.dart';
import '../features/captcha/captcha_dialog.dart';
import '../features/compose/compose_page.dart';
import '../features/detail/comment_floor_page.dart';
import '../features/detail/edit_history_page.dart';
import '../features/detail/status_detail_page.dart';
import '../features/friends/friends_page.dart';
import '../features/history/drafts_page.dart';
import '../features/history/viewed_page.dart';
import '../features/live/live_room_page.dart';
import '../features/live/live_square_page.dart';
import '../features/login/login_page.dart';
import '../features/longimage/long_image_page.dart';
import '../features/media/image_viewer_page.dart';
import '../features/media/video_page.dart';
import '../features/message/chat_page.dart';
import '../features/message/chat_search_page.dart';
import '../features/message/group_info_page.dart';
import '../features/message/group_members_page.dart';
import '../features/message/group_notice_page.dart';
import '../features/message/message_page.dart';
import '../features/notify/notify_page.dart';
import '../features/place/place_sheet.dart';
import '../features/profile/accounts_page.dart';
import '../features/profile/profile_page.dart';
import '../features/relations/relations_page.dart';
import '../features/search/search_page.dart';
import '../features/settings/about_page.dart';
import '../features/settings/appearance_page.dart';
import '../features/settings/customize_page.dart';
import '../features/settings/interaction_page.dart';
import '../features/settings/open_source_page.dart';
import '../features/settings/privacy_page.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/storage_page.dart';
import '../features/shell/inbox_page.dart';
import '../features/topic/hot_topic_page.dart';
import '../features/topic/super_topic_detail_page.dart';
import '../features/topic/super_topic_search_page.dart';
import '../features/topic/super_topics_page.dart';
import '../features/topic/topic_page.dart';
import '../features/topic/topic_timeline_page.dart';
import '../features/user/user_page.dart';
import '../features/user/user_search_page.dart';
import '../features/user/user_time_page.dart';
import '../features/web/link_fallback_page.dart';
import '../features/web/web_page.dart';

/// Every page moves the one way [Prefs.pageMotion] says. [PageMotion.expand] grows it out of the
/// [ContainerOrigin] the tap captured just before, or out of the touch itself; [PageMotion.slide]
/// is the theme's fade-forwards, played in reverse on the way back.
///
/// [pane] marks a page that may open in the [DetailPane] beside a list, and names what it shows
/// so the list can mark it; it does whenever [context] is in or beside one. Everything else opens
/// over the whole screen, also when asked for from inside the pane.
/// The app's root navigator, for what is shown without a widget asking: Weibo's captcha.
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Hands Weibo's captcha to the reader on whatever screen is up; null when nothing can show it.
/// Writes refused together share one dialog.
Future<Map<String, String>?> solveCaptcha(String captchaId) {
  final context = rootNavigatorKey.currentContext;
  if (context == null) return Future.value();
  return _captcha ??= showCaptchaDialog(context, captchaId).whenComplete(() => _captcha = null);
}

Future<Map<String, String>?>? _captcha;

Future<T?> pushInf<T>(
  BuildContext context,
  Widget page, {
  bool overlay = false,
  String? pane,
  ContainerOrigin? origin,
}) {
  if (pane != null) {
    final detail = DetailPane.maybeOf(context);
    if (detail != null) {
      ContainerOrigin.take();
      return detail.open<T>(context, page, key: pane);
    }
  }
  final navigator = Navigator.of(context, rootNavigator: true);
  if (overlay) {
    return navigator.push<T>(
      PageRouteBuilder<T>(
        opaque: false,
        barrierColor: Colors.transparent,
        barrierDismissible: true,
        transitionDuration: InfMotion.scale(const Duration(milliseconds: 240)),
        reverseTransitionDuration: InfMotion.scale(const Duration(milliseconds: 200)),
        pageBuilder: (context, animation, secondaryAnimation) => page,
        transitionsBuilder: (context, animation, secondaryAnimation, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
          child: child,
        ),
      ),
    );
  }
  final resolvedOrigin = origin ?? ContainerOrigin.take();
  final full = CoveredSnapshot(child: page);
  if (Prefs.instance.pageMotion == PageMotion.slide) {
    return navigator.push<T>(MaterialPageRoute<T>(builder: (context) => full));
  }
  return navigator.push<T>(ContainerTransformRoute<T>(
    origin: resolvedOrigin ?? ContainerOrigin.atTouch(MediaQuery.sizeOf(context)),
    builder: (context) => full,
  ));
}

Future<void> openStatus(
  BuildContext context, {
  required String statusId,
  Status? seed,
  bool jumpToComments = false,
  String? highlightCommentId,
}) {
  // Lists pass the post they show, also when the tap was on the original it reposts.
  final matching = seed?.id == statusId ? seed : (seed?.repostOf?.id == statusId ? seed?.repostOf : null);
  final origin = ContainerOrigin.take();
  if (matching != null &&
      matching.isLongText &&
      StatusStore.instance.longTextNow(matching.id, editCount: matching.editCount) == null) {
    // Reuse any onTapDown prefetch (or start one for non-StatusCard callers) without delaying the
    // route push; StatusDetailPage applies the full text once the opening transition settles.
    StatusStore.instance.longText(matching.id, editCount: matching.editCount).then<void>((_) {}, onError: (_, _) {});
  }
  return pushInf(
    context,
    StatusDetailPage(
      statusId: statusId,
      seed: matching,
      jumpToComments: jumpToComments || highlightCommentId != null,
      highlightCommentId: highlightCommentId,
    ),
    pane: 'status:$statusId',
    origin: origin,
  );
}

/// The replies under one comment of a post. Pass [root] when already loaded, or [rootId] when
/// jumping directly from a notification.
Future<void> openCommentFloor(
  BuildContext context, {
  required Status status,
  Comment? root,
  String? rootId,
  String? highlightCommentId,
}) {
  final id = root?.id ?? rootId;
  assert(id != null && id.isNotEmpty, 'openCommentFloor requires root or rootId');
  return pushInf(
    context,
    CommentFloorPage(
      status: status,
      commentId: id!,
      root: root,
      highlightCommentId: highlightCommentId,
    ),
    pane: 'floor:$id',
  );
}

/// Opens a dedicated free-selection screen for copying part or all of a post / comment.
Future<void> openCopyText(
  BuildContext context, {
  required String text,
  String title = '复制文本',
  String? statusId,
  int editCount = 0,
  bool isLongText = false,
}) =>
    pushInf(
      context,
      CopyTextPage(
        text: text,
        title: title,
        statusId: statusId,
        editCount: editCount,
        isLongText: isLongText,
      ),
    );

Future<void> openUser(BuildContext context, String uid, {User? seed}) =>
    pushInf(context, UserPage(uid: uid, seed: seed), pane: 'user:$uid');

/// 搜他的微博: a keyword searched in one account's posts only.
Future<void> openUserSearch(BuildContext context, {required String uid, required String name}) =>
    pushInf(context, UserSearchPage(uid: uid, name: name));

/// 按时间查看 TA 的微博: pick a custom date range, then weibo.com's advanced profile search.
Future<void> openUserTime(BuildContext context, {required String uid, required String name}) async {
  final range = await pickUserTimeRange(context);
  if (range == null || !context.mounted) return;
  await pushInf(context, UserTimePage(uid: uid, name: name, range: range));
}

/// A hashtag opens on its topic page; with [query] it is the topic narrowed by that keyword.
Future<void> openTopic(BuildContext context, String name, {String? query}) {
  if (query != null && query.trim().isNotEmpty) {
    return pushInf(context, TopicPage(name: name, query: query), pane: 'topic:$name:$query');
  }
  final topic = name.replaceAll('#', '').trim();
  return pushInf(context, HotTopicPage(query: '#$topic#'), pane: 'topic:#$topic#');
}

/// A hot-search entry or any keyword: its board stats, head, related searches and posts.
Future<void> openHotTopic(BuildContext context, {required String query, HotSearch? entry}) =>
    pushInf(context, HotTopicPage(query: query, entry: entry), pane: 'topic:$query');

Future<void> openTopicTimeline(
  BuildContext context, {
  required String query,
  required String title,
  TopicInfo? info,
  List<TopicTrendPoint>? trend,
  HotSearch? entry,
}) =>
    pushInf(
      context,
      TopicTimelinePage(query: query, title: title, info: info, trend: trend, entry: entry),
      pane: 'timeline:$query',
    );

Future<void> openSearch(BuildContext context, {String? query}) =>
    pushInf(context, SearchPage(initialQuery: query));

/// 搜索本超话内的帖子: a keyword searched within one super topic.
Future<void> openSuperTopicSearch(
  BuildContext context, {
  required String containerId,
  required String name,
}) =>
    pushInf(
      context,
      SuperTopicSearchPage(containerId: canonicalSuperTopicId(containerId), name: name),
    );

Future<void> openCompose(
  BuildContext context, {
  DraftType type = DraftType.original,
  String? statusId,
  int? draftId,
  String? initialText,
  String? superTopicId,
  String? superTopicName,
}) =>
    pushInf(
      context,
      ComposePage(
        type: type,
        statusId: statusId,
        draftId: draftId,
        initialText: initialText,
        superTopicId: superTopicId,
        superTopicName: superTopicName,
      ),
    );

Future<bool?> openLogin(BuildContext context, {bool addAccount = false}) =>
    pushInf<bool>(context, LoginPage(addAccount: addAccount));

/// Rewriting one of the reader's own posts: the same editor as 发微博, saving through
/// `statuses/modify` with the post's own pictures and audience.
Future<void> openEditStatus(BuildContext context, Status status) =>
    pushInf(context, ComposePage(editing: status));

/// 编辑记录: every version of a post's words, and every change of who could see it.
Future<void> openEditHistory(BuildContext context, Status status) =>
    pushInf(context, EditHistoryPage(status: status));

Future<void> openSettings(BuildContext context) => pushInf(context, const SettingsPage(standalone: true));

Future<void> openSettingsAppearance(BuildContext context) => pushInf(context, const SettingsAppearancePage());

Future<void> openSettingsInteraction(BuildContext context) => pushInf(context, const SettingsInteractionPage());

Future<void> openSettingsPrivacy(BuildContext context) => pushInf(context, const SettingsPrivacyPage());

Future<void> openSettingsStorage(BuildContext context) => pushInf(context, const SettingsStoragePage());

Future<void> openSettingsAbout(BuildContext context) => pushInf(context, const SettingsAboutPage());

Future<void> openSettingsOpenSource(BuildContext context) =>
    pushInf(context, const SettingsOpenSourcePage());

Future<void> openSettingsCustomize(BuildContext context) => pushInf(context, const SettingsCustomizePage());

Future<void> openCustomizeNav(BuildContext context) => pushInf(context, const NavCustomizePage());

Future<void> openCustomizeHome(BuildContext context) => pushInf(context, const HomeCustomizePage());

Future<void> openCustomizeFab(BuildContext context) => pushInf(context, const FabCustomizePage());

Future<void> openCustomizeFeedFilters(BuildContext context) => pushInf(context, const FeedFiltersCustomizePage());

Future<void> openSuperTopics(BuildContext context) => pushInf(context, const SuperTopicsPage(standalone: true));

/// Opens a Weibo super topic (`100808…`) with its full header, channels, check-in, follow, and
/// posting entry.
Future<void> openSuperTopic(
  BuildContext context, {
  required String containerId,
  String? name,
  SuperTopic? seed,
}) {
  final id = canonicalSuperTopicId(containerId);
  return pushInf(
    context,
    SuperTopicDetailPage(containerId: id, name: name, seed: seed),
    pane: 'super:$id',
  );
}

Future<void> openFriends(BuildContext context, {FriendsTab tab = FriendsTab.following}) =>
    pushInf(context, FriendsPage(initialTab: tab));

Future<void> openRelations(
  BuildContext context, {
  required String uid,
  RelationKind kind = RelationKind.following,
}) =>
    pushInf(context, RelationsPage(uid: uid, initialKind: kind));

Future<void> openLiked(BuildContext context, String uid) =>
    pushInf(context, TopicPage(name: '', likedUid: uid, title: '赞过', emptyText: '还没有赞过微博'));

Future<void> openViewed(BuildContext context) => pushInf(context, const ViewedPage(standalone: true));

Future<void> openDrafts(BuildContext context) => pushInf(context, const DraftsPage(standalone: true));

Future<void> openNotify(BuildContext context) => pushInf(context, const NotifyPage(standalone: true));

Future<void> openMessages(BuildContext context) => pushInf(context, const MessagePage(standalone: true));

Future<void> openInbox(BuildContext context) => pushInf(context, const InboxPage(standalone: true));

Future<void> openProfile(BuildContext context) => pushInf(context, const ProfilePage(standalone: true));

Future<void> openAccounts(BuildContext context) => pushInf(context, const AccountsPage());

Future<void> openChat(
  BuildContext context, {
  required String uid,
  String? name,
  String? avatar,
  bool group = false,
}) =>
    pushInf(context, ChatPage(uid: uid, name: name, avatar: avatar, group: group), pane: 'chat:$uid');

/// A group chat's 群聊信息; completes with true once the reader left the group there.
///
/// [name] and [memberCount] are what the chat page already knows from the message title; the page
/// replaces them with weibo.com's own answer as soon as it arrives.
Future<bool?> openGroupInfo(
  BuildContext context, {
  required String gid,
  required String name,
  int memberCount = 0,
}) =>
    pushInf<bool>(context, GroupInfoPage(gid: gid, name: name, memberCount: memberCount));

Future<void> openGroupMembers(
  BuildContext context, {
  required String gid,
  required String name,
  GroupInfo? info,
  List<GroupMember>? initialMembers,
}) =>
    pushInf(
      context,
      GroupMembersPage(gid: gid, name: name, info: info, initialMembers: initialMembers),
    );

/// Full group announcement viewer (and editor for owners/admins); returns updated [GroupInfo].
Future<GroupInfo?> openGroupNotice(
  BuildContext context, {
  required GroupInfo info,
  bool canEdit = false,
}) =>
    pushInf<GroupInfo>(context, GroupNoticePage(info: info, canEdit: canEdit));

Future<void> openChatSearch(
  BuildContext context, {
  required List<DirectMessage> messages,
  Future<List<DirectMessage>> Function()? onLoadOlder,
  String? selfId,
}) =>
    pushInf(context, ChatSearchPage(messages: messages, onLoadOlder: onLoadOlder, selfId: selfId));

Future<void> openWeb(BuildContext context, String url) => pushInf(context, WebPage(url: url));

/// Any link: a post, a person, a topic or a super topic opens on INF's own page, t.cn is asked
/// where it goes first, other addresses load in [WebPage], and what only the Weibo app can show
/// lands on [LinkFallbackPage].
Future<void> openLink(BuildContext context, String url, {String? title}) async {
  var target = linkTargetOf(url);
  if (target is ShortLinkTarget) {
    final expanded = await expandShortLink(target.url);
    if (!context.mounted) return;
    target = expanded == null ? WebTarget(target.url) : linkTargetOf(expanded);
    if (target is ShortLinkTarget) target = WebTarget(target.url);
  }
  if (!context.mounted) return;
  switch (target) {
    case StatusTarget(:final id):
      return openStatus(context, statusId: id);
    case UserTarget(:final user):
      return openUser(context, user);
    case TopicTarget(:final name):
      return openTopic(context, name);
    case SearchTarget(:final query):
      return openSearch(context, query: query);
    case SuperTopicTarget(:final containerId, :final name):
      return openSuperTopic(context, containerId: containerId, name: name);
    case LiveTarget(:final liveId):
      return openLive(context, liveId);
    case LiveSquareTarget():
      return openLiveSquare(context);
    case WebTarget(:final url):
      return openWeb(context, url);
    case AppOnlyTarget(:final url):
      return openLinkFallback(context, url, title: title);
    case ClientPageTarget(:final url, :final appUrl):
      return openLinkFallback(context, url, appUrl: appUrl, title: title);
    case ShortLinkTarget(:final url):
      return openWeb(context, url);
  }
}

Future<void> openLinkFallback(BuildContext context, String url, {String? appUrl, String? title}) =>
    pushInf(context, LinkFallbackPage(url: url, appUrl: appUrl, title: title));

/// Where a post was sent from: its address, and the way there in a map app.
Future<void> openPlace(BuildContext context, Place place) => showPlaceSheet(context, place);

/// [statusId] is the post the video came with, fetched again for a fresh address if [url] fails.
Future<void> openVideo(
  BuildContext context,
  String url, {
  String? coverUrl,
  String? statusId,
  String? hdrUrl,
  bool isHdr = false,
}) =>
    pushInf(
      context,
      VideoPage(url: url, coverUrl: coverUrl, statusId: statusId, hdrUrl: hdrUrl, isHdr: isHdr),
      overlay: true,
    );

Future<void> openLive(BuildContext context, String liveId, {LiveRoomSummary? seed}) =>
    pushInf(context, LiveRoomPage(liveId: liveId, seed: seed));

Future<void> openLiveSquare(BuildContext context) =>
    pushInf(context, const LiveSquarePage(standalone: true));

Future<void> openImage(
  BuildContext context, {
  required List<Media> media,
  int index = 0,
  String? heroTag,
  Future<List<Media>>? moreImages,
  String? statusId,
}) {
  if (media.isEmpty) return Future<void>.value();
  final initial = index.clamp(0, media.length - 1);
  final heroTags = viewerHeroTags(heroTag, media, initial);
  // The viewer hides the system bars; keep the pages behind on the padding they already have, or
  // their app bars climb into the notch while it is open and drop back when it closes.
  final barLock = SystemBars.instance.lockFor(context);
  // The image viewer is a Hero-first route: fading the whole route while the
  // Hero shrinks makes the full-screen image flash for one frame on pop.
  // No barrier colour: the viewer paints its own backdrop so a drag can thin it.
  final pushed = Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: InfMotion.hero,
      reverseTransitionDuration: InfMotion.hero,
      pageBuilder: (context, animation, secondaryAnimation) => ImageViewerPage(
        images: media,
        initialIndex: initial,
        heroTags: heroTags,
        moreImages: moreImages,
        barLock: barLock,
        statusId: statusId,
      ),
      transitionsBuilder: (context, animation, secondaryAnimation, child) => child,
    ),
  );
  // The viewer's first frame is laid out offstage and the Hero flight starts after it, from a
  // post-frame callback the push has just registered. Hiding the thumbnail before then left its
  // cell empty for that frame, with no flying copy over it yet: the flash on opening a picture.
  WidgetsBinding.instance.addPostFrameCallback((_) => ViewerHero.showing.value = heroTags[initial]);
  return pushed;
}

Future<void> openLongImage(BuildContext context, Status status) =>
    pushInf(context, LongImagePage(status: status));

Future<void> openTopicFeed(
  BuildContext context, {
  required String containerId,
  required String name,
}) {
  if (isSuperTopicContainer(containerId)) {
    return openSuperTopic(context, containerId: containerId, name: name);
  }
  return pushInf(context, TopicPage(name: name, containerId: containerId, title: name), pane: 'topic-feed:$containerId');
}
