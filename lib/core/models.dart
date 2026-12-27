import 'dart:math' as math;

/// Every model the UI needs. The shapes mirror the Compose app's core/model package, so the
/// parsing rules in parse.dart can stay a direct port of the proven Kotlin mappers.
class User {
  final String id;
  final String screenName;
  final String? avatarUrl;
  final String description;
  final bool verified;
  final VerifiedBadge? verifiedBadge;
  final String? gender;
  final VipIcon? vip;
  final int followersCount;
  final int followingCount;
  final int statusesCount;
  final bool following;

  const User({
    required this.id,
    required this.screenName,
    this.avatarUrl,
    this.description = '',
    this.verified = false,
    this.verifiedBadge,
    this.gender,
    this.vip,
    this.followersCount = 0,
    this.followingCount = 0,
    this.statusesCount = 0,
    this.following = false,
  });

  User copyWith({
    String? screenName,
    String? avatarUrl,
    bool? verified,
    VerifiedBadge? verifiedBadge,
    String? gender,
    VipIcon? vip,
    int? followersCount,
    int? followingCount,
    int? statusesCount,
    bool? following,
  }) =>
      User(
        id: id,
        screenName: screenName ?? this.screenName,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        description: description,
        verified: verified ?? this.verified,
        verifiedBadge: verifiedBadge ?? this.verifiedBadge,
        gender: gender ?? this.gender,
        vip: vip ?? this.vip,
        followersCount: followersCount ?? this.followersCount,
        followingCount: followingCount ?? this.followingCount,
        statusesCount: statusesCount ?? this.statusesCount,
        following: following ?? this.following,
      );

  factory User.fromJson(Map<String, dynamic> json) {
    final badgeName = json['verified_badge'] as String?;
    final rawGender = json['gender'] as String?;
    final rawVip = json['vip'];
    return User(
      id: (json['id'] ?? '').toString(),
      screenName: json['screen_name'] as String? ?? '',
      avatarUrl: (json['avatar_url'] ?? json['avatar_hd'] ?? json['profile_image_url']) as String?,
      description: json['description'] as String? ?? '',
      verified: json['verified'] == true,
      verifiedBadge: badgeName == null
          ? null
          : VerifiedBadge.values.where((b) => b.name == badgeName).firstOrNull,
      gender: rawGender == 'm' || rawGender == 'f' ? rawGender : null,
      vip: rawVip is Map<String, dynamic> ? VipIcon.fromJson(rawVip) : null,
      followersCount: (json['followers_count'] as num?)?.toInt() ?? 0,
      followingCount: (json['following_count'] as num?)?.toInt() ?? 0,
      statusesCount: (json['statuses_count'] as num?)?.toInt() ?? 0,
      following: json['following'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'screen_name': screenName,
        'avatar_url': avatarUrl,
        'description': description,
        'verified': verified,
        if (verifiedBadge != null) 'verified_badge': verifiedBadge!.name,
        if (gender != null) 'gender': gender,
        if (vip != null) 'vip': vip!.toJson(),
        'followers_count': followersCount,
        'following_count': followingCount,
        'statuses_count': statusesCount,
        'following': following,
      };
}

enum MediaKind { image, video }

class Media {
  final MediaKind kind;
  final String url;
  final String previewUrl;
  final int width;
  final int height;
  final int durationMs;

  /// Weibo live-photo motion clip (pic_video / live photo MOV), when the API
  /// exposes one. Null for ordinary still images.
  final String? liveUrl;

  /// Optional HDR rendition URL: for pictures, weibo.com's `hdr_url` (Gain Map JPEG such as
  /// `hdr2000` / `hdrlarge`); for videos, the best HDR stream from `playback_list` when present.
  final String? hdrUrl;

  /// Whether Weibo reports this media as HDR (e.g. `media_attr.dr == 'HDR'`, Dolby Vision, or an
  /// HDR `playback_list` rendition).
  final bool isHdr;

  const Media.image(
    this.url, {
    String? previewUrl,
    this.width = 0,
    this.height = 0,
    this.liveUrl,
    this.hdrUrl,
    this.isHdr = false,
  })  : kind = MediaKind.image,
        previewUrl = previewUrl ?? url,
        durationMs = 0;

  const Media.video(
    this.url, {
    this.previewUrl = '',
    this.durationMs = 0,
    this.hdrUrl,
    this.isHdr = false,
  })  : kind = MediaKind.video,
        width = 0,
        height = 0,
        liveUrl = null;

  bool get isLong => kind == MediaKind.image && width > 0 && height > width * 3;

  bool get isLive => liveUrl != null && liveUrl!.isNotEmpty;

  bool get hasHdr => isHdr || (hdrUrl != null && hdrUrl!.isNotEmpty);
}

class Article {
  final String url;
  final String title;
  final String? summary;
  const Article({required this.url, this.title = '', this.summary});
}

class Topic {
  final String name;
  const Topic(this.name);
}

class Place {
  final String name;

  /// Weibo's page for the place.
  final String? url;
  final String? address;

  /// What Weibo says about it, e.g. 198人来过 1084条微博.
  final String? summary;
  final String? picUrl;
  const Place(this.name, {this.url, this.address, this.summary, this.picUrl});
}

/// Sound a post carries: a voice post's recording (`blog_audio`) or a podcast card.
class AudioClip {
  /// m.weibo.cn's copy of a voice post has the address without its signature, which the CDN
  /// refuses; see [signed] and [WeiboApi.audioUrl].
  final String url;
  final String title;
  final String? author;
  final String? coverUrl;
  final int durationMs;

  /// What Weibo heard in a voice post.
  final String? transcript;
  final bool voice;

  const AudioClip({
    required this.url,
    this.title = '',
    this.author,
    this.coverUrl,
    this.durationMs = 0,
    this.transcript,
    this.voice = false,
  });

  /// False also when m.weibo.cn gave no address at all, only the `[语音…]` line.
  bool get signed => url.isNotEmpty && (!url.contains('weibocdn.com') || url.contains('ssig='));
}

/// What a link in a post points at, as far as its address and Weibo's little icon tell.
enum LinkKind { web, video, audio, article, place, superTopic, vote, lottery, group, live }

/// State of a Weibo live room as reported by `status` / `live_status`.
enum LiveStatus {
  scheduled,
  live,
  replay,
  ended,
  unknown;

  static LiveStatus fromCode(int? code, {bool hasReplay = false, int? playSwitch}) {
    if (playSwitch == 0) return LiveStatus.ended;
    return switch (code) {
      0 => LiveStatus.scheduled,
      1 => LiveStatus.live,
      3 => hasReplay ? LiveStatus.replay : LiveStatus.ended,
      2 || 4 || 5 => LiveStatus.ended,
      _ => hasReplay ? LiveStatus.replay : LiveStatus.unknown,
    };
  }

  String get label => switch (this) {
        LiveStatus.scheduled => '未开播',
        LiveStatus.live => '直播中',
        LiveStatus.replay => '回放',
        LiveStatus.ended => '已结束',
        LiveStatus.unknown => '直播',
      };
}

/// One playable HLS stream quality variant for a live room.
class LiveQuality {
  final String label;
  final String url;

  const LiveQuality({required this.label, required this.url});
}

/// Lightweight live room card carried by feed posts (`Status.live`) and the live square directory.
class LiveRoomSummary {
  final String liveId;
  final String title;
  final String? coverUrl;
  final User host;
  final LiveStatus status;
  final String? mid;
  final int? viewerCount;
  final DateTime? startTime;
  final int width;
  final int height;

  const LiveRoomSummary({
    required this.liveId,
    required this.title,
    this.coverUrl,
    required this.host,
    this.status = LiveStatus.unknown,
    this.mid,
    this.viewerCount,
    this.startTime,
    this.width = 0,
    this.height = 0,
  });

  String get webUrl => 'https://weibo.com/l/wblive/p/show/$liveId';
  String get appUrl => 'sinaweibo://wblive?live_id=${Uri.encodeQueryComponent(liveId)}';
  bool get isLive => status == LiveStatus.live;
  bool get isReplay => status == LiveStatus.replay;
  double get aspectRatio => width > 0 && height > 0 ? width / height : 16 / 9;

  Map<String, dynamic> toJson() => {
        'liveId': liveId,
        'title': title,
        if (coverUrl != null) 'coverUrl': coverUrl,
        'host': host.toJson(),
        'status': status.name,
        if (mid != null) 'mid': mid,
        if (viewerCount != null) 'viewerCount': viewerCount,
        if (startTime != null) 'startTime': startTime!.millisecondsSinceEpoch,
        'width': width,
        'height': height,
      };

  static LiveRoomSummary fromJson(Map<String, dynamic> json) {
    final statusName = json['status'] as String?;
    final status = LiveStatus.values.firstWhere(
      (value) => value.name == statusName,
      orElse: () => LiveStatus.unknown,
    );
    final startMs = (json['startTime'] as num?)?.toInt();
    return LiveRoomSummary(
      liveId: json['liveId'] as String? ?? '',
      title: json['title'] as String? ?? '微博直播',
      coverUrl: json['coverUrl'] as String?,
      host: User.fromJson(Map<String, dynamic>.from((json['host'] as Map?) ?? const {})),
      status: status,
      mid: json['mid'] as String?,
      viewerCount: (json['viewerCount'] as num?)?.toInt(),
      startTime: startMs == null ? null : DateTime.fromMillisecondsSinceEpoch(startMs),
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Full live room state returned by `l/pc/anchor/live` (and enriched with `show_pc_live.json`).
class LiveRoom {
  final String liveId;
  final String title;
  final String? coverUrl;
  final LiveStatus status;
  final String? mid;
  final int width;
  final int height;
  final bool landscape;
  final User host;
  final String? verifiedReason;
  final DateTime? startTime;
  final DateTime? endTime;
  final String? hlsUrl;
  final String? flvUrl;
  final String? replayUrl;
  final List<LiveQuality> qualities;
  final int? viewerCount;
  final int repostsCount;
  final int commentsCount;
  final int attitudesCount;
  final bool following;
  final bool liked;
  final int watchLimit;
  final bool paid;
  final int playSwitch;

  const LiveRoom({
    required this.liveId,
    required this.title,
    this.coverUrl,
    this.status = LiveStatus.unknown,
    this.mid,
    this.width = 0,
    this.height = 0,
    this.landscape = true,
    required this.host,
    this.verifiedReason,
    this.startTime,
    this.endTime,
    this.hlsUrl,
    this.flvUrl,
    this.replayUrl,
    this.qualities = const [],
    this.viewerCount,
    this.repostsCount = 0,
    this.commentsCount = 0,
    this.attitudesCount = 0,
    this.following = false,
    this.liked = false,
    this.watchLimit = 0,
    this.paid = true,
    this.playSwitch = 1,
  });

  bool get isLive => status == LiveStatus.live;
  bool get isReplay => status == LiveStatus.replay;
  bool get isScheduled => status == LiveStatus.scheduled;
  bool get isEnded => status == LiveStatus.ended;
  bool get hasReplay => replayUrl != null && replayUrl!.isNotEmpty;
  bool get isPayRestricted => watchLimit == 8 || (watchLimit > 0 && !paid);
  String get webUrl => 'https://weibo.com/l/wblive/p/show/$liveId';
  String get appUrl => 'sinaweibo://wblive?live_id=${Uri.encodeQueryComponent(liveId)}';
  double get aspectRatio {
    if (width > 0 && height > 0) return width / height;
    return landscape ? 16 / 9 : 9 / 16;
  }

  /// Best HLS URL for playback: active stream when live, replay stream when replay.
  String? get playableUrl {
    if (isLive) {
      if (qualities.isNotEmpty) return qualities.first.url;
      if (hlsUrl != null && hlsUrl!.isNotEmpty) return hlsUrl;
    }
    if (isReplay || hasReplay) {
      if (replayUrl != null && replayUrl!.isNotEmpty) return replayUrl;
    }
    if (isEnded || isScheduled) return null;
    if (qualities.isNotEmpty) return qualities.first.url;
    return (hlsUrl != null && hlsUrl!.isNotEmpty) ? hlsUrl : null;
  }

  LiveRoom copyWith({
    LiveStatus? status,
    int? viewerCount,
    bool? following,
    bool? liked,
    int? attitudesCount,
    int? commentsCount,
    int? repostsCount,
    String? replayUrl,
    String? hlsUrl,
    List<LiveQuality>? qualities,
  }) =>
      LiveRoom(
        liveId: liveId,
        title: title,
        coverUrl: coverUrl,
        status: status ?? this.status,
        mid: mid,
        width: width,
        height: height,
        landscape: landscape,
        host: host,
        verifiedReason: verifiedReason,
        startTime: startTime,
        endTime: endTime,
        hlsUrl: hlsUrl ?? this.hlsUrl,
        flvUrl: flvUrl,
        replayUrl: replayUrl ?? this.replayUrl,
        qualities: qualities ?? this.qualities,
        viewerCount: viewerCount ?? this.viewerCount,
        repostsCount: repostsCount ?? this.repostsCount,
        commentsCount: commentsCount ?? this.commentsCount,
        attitudesCount: attitudesCount ?? this.attitudesCount,
        following: following ?? this.following,
        liked: liked ?? this.liked,
        watchLimit: watchLimit,
        paid: paid,
        playSwitch: playSwitch,
      );

  LiveRoomSummary toSummary() => LiveRoomSummary(
        liveId: liveId,
        title: title,
        coverUrl: coverUrl,
        host: host,
        status: status,
        mid: mid,
        viewerCount: viewerCount,
        startTime: startTime,
        width: width,
        height: height,
      );
}

/// Real-time status & viewer count from `l/lua/pc/room/status`.
typedef LiveRoomStatus = ({LiveStatus status, int? viewerCount});

/// A link as the post shows it: the address, and the words and kind Weibo draws in its place.
class WeiboLink {
  final String url;
  final String label;
  final LinkKind kind;

  /// Pictures attached to a 「查看图片」 anchor when Weibo bundles more than one under a single link
  /// (common in repost chains, where m.weibo.cn only leaves the first picture's address in `href`).
  final List<Media> images;

  const WeiboLink({
    required this.url,
    this.label = '',
    this.kind = LinkKind.web,
    this.images = const [],
  });
}

/// The card under a post for anything that is not a picture, a video or an article: a vote, a web
/// page, a group, a Q&A and whatever Weibo adds next.
class LinkCard {
  /// Empty when the feed left it out, as m.weibo.cn does for some banners; see [WeiboApi.cardUrl].
  final String url;
  final String title;
  final String? summary;
  final String? imageUrl;
  final String typeLabel;
  final LinkKind kind;

  /// A 16:9 banner (a birthday, a medal) drawn as [imageUrl] over this picture, instead of a row.
  final String? backgroundUrl;
  final bool banner;

  const LinkCard({
    required this.url,
    required this.title,
    this.summary,
    this.imageUrl,
    this.typeLabel = '',
    this.kind = LinkKind.web,
    this.backgroundUrl,
    this.banner = false,
  });
}

/// One option inside a Weibo poll (`vote_object.vote_list`).
class VoteOption {
  final String id;
  final String label;
  final int votes;
  final double ratio;
  final bool selected;
  final String? picUrl;

  const VoteOption({
    required this.id,
    required this.label,
    this.votes = 0,
    this.ratio = 0,
    this.selected = false,
    this.picUrl,
  });
}

/// A Weibo interactive poll (`page_info.card_info.vote_object`).
class Vote {
  final String id;
  final String title;
  final String? targetUrl;
  final String? creatorName;
  final int voteType;
  final int state;
  final DateTime? expireAt;
  final bool multiSelect;
  final int minChoices;
  final int maxChoices;
  final String? choiceHint;
  final String unit;
  final int participants;
  final bool voted;
  final int initialShown;
  final List<VoteOption> options;
  final String? errorMessage;

  const Vote({
    required this.id,
    this.title = '',
    this.targetUrl,
    this.creatorName,
    this.voteType = 0,
    this.state = 1,
    this.expireAt,
    this.multiSelect = false,
    this.minChoices = 1,
    this.maxChoices = 1,
    this.choiceHint,
    this.unit = '票',
    this.participants = 0,
    this.voted = false,
    this.initialShown = 4,
    this.options = const [],
    this.errorMessage,
  });

  bool isEndedAt(DateTime now) => state == 0 || (expireAt != null && !expireAt!.isAfter(now));
  bool get isEnded => isEndedAt(DateTime.now());
  bool get showResults => voted || isEnded;
  bool get isPictureVote => voteType == 1 || options.any((o) => o.picUrl != null && o.picUrl!.isNotEmpty);
}

class Status {
  final String id;
  final User author;
  final String text;
  final DateTime createdAt;
  final String? source;
  final List<Media> media;
  final Status? repostOf;
  final int repostsCount;
  final int commentsCount;
  final int likesCount;
  final bool liked;
  final bool favorited;
  final List<Topic> topics;
  final Place? place;
  final Article? article;
  final LinkCard? card;
  final AudioClip? audio;
  final LiveRoomSummary? live;
  final Vote? vote;

  /// True when the post carries a poll even if the m.weibo.cn feed only sent `is_vote: 1` without
  /// `vote_object`, so the card knows to hydrate the poll from weibo.com.
  final bool hasVote;

  /// The links in [text], by address.
  final Map<String, WeiboLink> links;
  final bool isLongText;
  final String? region;
  final bool pinned;

  /// How many times the post has been edited (`edit_count`); 0 means it never has. The feed draws
  /// 「已编辑」 from it, and it is what opens 编辑记录.
  final int editCount;

  /// Who may see the post, as Weibo's `visible.type` spells it. An edit sends it back unchanged, so
  /// rewriting the words cannot quietly change the audience; null when the answer did not say.
  final int? visibleType;

  const Status({
    required this.id,
    required this.author,
    required this.text,
    required this.createdAt,
    this.source,
    this.media = const [],
    this.repostOf,
    this.repostsCount = 0,
    this.commentsCount = 0,
    this.likesCount = 0,
    this.liked = false,
    this.favorited = false,
    this.topics = const [],
    this.place,
    this.article,
    this.card,
    this.audio,
    this.live,
    this.vote,
    this.hasVote = false,
    this.links = const {},
    this.isLongText = false,
    this.region,
    this.pinned = false,
    this.editCount = 0,
    this.visibleType,
  });

  /// The pictures of the post, or of the post it reposts when it has none of its own.
  List<Media> get images {
    final own = media.where((item) => item.kind == MediaKind.image).toList();
    if (own.isNotEmpty || repostOf == null) return own;
    return repostOf!.media.where((item) => item.kind == MediaKind.image).toList();
  }

  Status copyWith({
    String? text,
    List<Media>? media,
    Status? repostOf,
    bool? liked,
    bool? favorited,
    int? likesCount,
    int? repostsCount,
    int? commentsCount,
    bool? isLongText,
    String? source,
    Map<String, WeiboLink>? links,
    LiveRoomSummary? live,
    Vote? vote,
    bool? hasVote,
    int? editCount,
    int? visibleType,
  }) =>
      Status(
        id: id,
        author: author,
        text: text ?? this.text,
        createdAt: createdAt,
        source: source ?? this.source,
        media: media ?? this.media,
        repostOf: repostOf ?? this.repostOf,
        repostsCount: repostsCount ?? this.repostsCount,
        commentsCount: commentsCount ?? this.commentsCount,
        likesCount: likesCount ?? this.likesCount,
        liked: liked ?? this.liked,
        favorited: favorited ?? this.favorited,
        topics: topics,
        place: place,
        article: article,
        card: card,
        audio: audio,
        live: live ?? this.live,
        vote: vote ?? this.vote,
        hasVote: hasVote ?? this.hasVote,
        links: links ?? this.links,
        isLongText: isLongText ?? this.isLongText,
        region: region,
        pinned: pinned,
        editCount: editCount ?? this.editCount,
        visibleType: visibleType ?? this.visibleType,
      );
}

/// One entry of a post's 编辑记录 (`weibo.com/ajax/statuses/editHistory`).
///
/// Weibo puts both kinds of record in one list, newest first: a version of the words as they read
/// at that moment, and a change of who could see the post. [visibleChange] tells them apart — for a
/// change of audience Weibo writes the sentence itself ("从好友圈变为公开") and there is no text.
class EditRecord {
  const EditRecord({
    required this.createdAt,
    this.text = '',
    this.links = const {},
    this.images = const [],
    this.visibleChange,
  });

  final DateTime createdAt;

  /// The words of this version, plain text with the post's links alongside, ready for
  /// `RichStatusText`. Empty for a change of audience.
  final String text;
  final Map<String, WeiboLink> links;
  final List<Media> images;

  /// Weibo's own sentence for a change of visibility; null for a version of the words.
  final String? visibleChange;

  bool get isVisibilityChange => visibleChange != null;
}

/// A badge Weibo draws beside a commenter's name: 铁粉 / 金粉 / 钻粉 (`loyal_fans`), 博主 (`blogger`), etc.
/// [aspect] is width / height as Weibo sends it in `length` (typically `1.33` or `2.3`).
class CommentBadge {
  final String url;
  final double aspect;
  final String name;

  const CommentBadge({required this.url, this.aspect = 1.33, this.name = ''});
}

class Comment {
  final String id;
  final String statusId;
  final User author;
  final String text;
  final DateTime createdAt;
  final int likesCount;
  final bool liked;
  final String? region;
  final User? replyTo;
  final List<Comment> replies;
  final int repliesCount;
  final List<Media> images;
  final List<CommentBadge> badges;

  const Comment({
    required this.id,
    required this.statusId,
    required this.author,
    required this.text,
    required this.createdAt,
    this.likesCount = 0,
    this.liked = false,
    this.region,
    this.replyTo,
    this.replies = const [],
    this.repliesCount = 0,
    this.images = const [],
    this.badges = const [],
  });

  Comment copyWith({bool? liked, int? likesCount, int? repliesCount}) => Comment(
        id: id,
        statusId: statusId,
        author: author,
        text: text,
        createdAt: createdAt,
        likesCount: likesCount ?? this.likesCount,
        liked: liked ?? this.liked,
        region: region,
        replyTo: replyTo,
        replies: replies,
        repliesCount: repliesCount ?? this.repliesCount,
        images: images,
        badges: badges,
      );
}

enum NotificationKind {
  mentionInStatus('@微博', '还没有微博提到你'),
  mentionInComment('@评论', '还没有评论提到你'),
  comment('评论', '还没有收到评论'),
  like('赞', '还没有收到赞');

  final String label;
  final String emptyText;
  const NotificationKind(this.label, this.emptyText);
}

class NotificationItem {
  final String id;
  final NotificationKind kind;
  final User user;
  final String text;
  final DateTime createdAt;
  final String? statusId;
  final String? commentId;
  final String? rootCommentId;
  final Status? targetStatus;
  final String? targetText;
  final String? targetImage;

  const NotificationItem({
    required this.id,
    required this.kind,
    required this.user,
    required this.text,
    required this.createdAt,
    this.statusId,
    this.commentId,
    this.rootCommentId,
    this.targetStatus,
    this.targetText,
    this.targetImage,
  });

  bool get isCommentNotification =>
      kind == NotificationKind.comment || kind == NotificationKind.mentionInComment;

  /// True when this notification refers to a reply nested inside a comment floor rather than a
  /// top-level comment.
  bool get isFloorReply =>
      isCommentNotification &&
      commentId != null &&
      rootCommentId != null &&
      rootCommentId != '0' &&
      rootCommentId != commentId;
}

class Conversation {
  final User user;
  final String lastText;
  final DateTime updatedAt;
  final int unread;
  final String? groupId;

  const Conversation({
    required this.user,
    required this.lastText,
    required this.updatedAt,
    this.unread = 0,
    this.groupId,
  });

  bool get isGroup => groupId != null;
}

/// Media attached to a direct or group chat message (picture, GIF, Live Photo, or video).
class ChatMedia {
  final MediaKind kind;
  final String? fid;
  final String url;
  final String? thumbnailUrl;
  final String? liveVideoUrl;
  final String? coverFid;
  final int? width;
  final int? height;
  final int? durationSec;
  final bool isGif;

  const ChatMedia({
    required this.kind,
    this.fid,
    required this.url,
    this.thumbnailUrl,
    this.liveVideoUrl,
    this.coverFid,
    this.width,
    this.height,
    this.durationSec,
    this.isGif = false,
  });

  bool get isVideo => kind == MediaKind.video;
  bool get isLive => liveVideoUrl != null && liveVideoUrl!.isNotEmpty;
  double? get aspectRatio => (width != null && height != null && width! > 0 && height! > 0) ? width! / height! : null;

  Media toMedia() => kind == MediaKind.video
      ? Media.video(
          url,
          previewUrl: thumbnailUrl ?? '',
          durationMs: (durationSec ?? 0) * 1000,
        )
      : Media.image(
          url,
          previewUrl: thumbnailUrl ?? url,
          width: width ?? 0,
          height: height ?? 0,
          liveUrl: liveVideoUrl,
        );
}

/// Inline metadata carried by `url_objects` on webim chat messages.
class ChatLinkMeta {
  final String shortUrl;
  final String? longUrl;
  final String? title;
  final String? description;
  final String? imageUrl;
  final String? site;
  final Status? status;
  final User? user;

  const ChatLinkMeta({
    required this.shortUrl,
    this.longUrl,
    this.title,
    this.description,
    this.imageUrl,
    this.site,
    this.status,
    this.user,
  });

  String get targetUrl => (longUrl != null && longUrl!.isNotEmpty) ? longUrl! : shortUrl;
}

/// Metadata answered by `upload.api.weibo.com/2/mss/meta_query.json` for a chat attachment `fid`.
class ChatMediaMeta {
  final String fid;
  final String? extension;
  final String? thumbnail240;
  final String? thumbnail600;
  final int? width;
  final int? height;
  final int? durationSec;

  const ChatMediaMeta({
    required this.fid,
    this.extension,
    this.thumbnail240,
    this.thumbnail600,
    this.width,
    this.height,
    this.durationSec,
  });

  bool get isVideo => extension?.toLowerCase() == 'mp4';
  bool get isGif => extension?.toLowerCase() == 'gif';
  double? get aspectRatio => (width != null && height != null && width! > 0 && height! > 0) ? width! / height! : null;
}

class DirectMessage {
  final String id;
  final String senderId;
  final String text;
  final DateTime createdAt;
  final String? senderName;
  final String? senderAvatar;
  final int mediaType;
  final ChatMedia? media;
  final List<ChatLinkMeta> links;

  const DirectMessage({
    required this.id,
    required this.senderId,
    required this.text,
    required this.createdAt,
    this.senderName,
    this.senderAvatar,
    this.mediaType = 0,
    this.media,
    this.links = const [],
  });

  static const _mediaPlaceholders = {'分享图片', '分享视频', '[图片]', '[视频]', '[动画表情]', '图片', '视频'};

  String get displayText {
    if (text.isNotEmpty) return text;
    if (mediaType == 1 || (media != null && !media!.isVideo)) return '[图片]';
    if (mediaType == 10 || (media != null && media!.isVideo)) return '[视频]';
    return text;
  }

  /// Whether the text bubble itself carries words beyond a bare media placeholder.
  bool get hasTextBesideMedia {
    if (media == null) return true;
    final trimmed = text.trim();
    return trimmed.isNotEmpty && !_mediaPlaceholders.contains(trimmed);
  }
}

class ChatTarget {
  final String id;
  final bool isGroup;
  const ChatTarget(this.id, this.isGroup);
}

/// A group chat, as weibo.com's webim describes it.
///
/// This comes from `api.weibo.com/webim/groupchat/query.json?id=` and `query_group.json?id=`, not
/// from m.weibo.cn — the phone site has no group description of its own. The announcement rides in
/// `bulletin`, which is why there is no separate announcement-read endpoint.
class GroupInfo {
  final String gid;
  final String name;
  final String? avatarUrl;
  final String? summary;
  final int memberCount;

  /// The size the group is allowed to grow to, for "828 / 1000" in the header.
  final int maxMembers;

  final String ownerId;

  /// The admins, which together with [ownerId] is who may change the announcement.
  final Set<String> adminIds;

  /// The announcement, or null when the group has none.
  final String? notice;

  /// Optional link attached to the group announcement (`bulletin.scheme`).
  final String? noticeScheme;

  /// Announcement publish time (Unix seconds), when carried by `bulletin.time`.
  final int? noticeTime;

  /// Seconds since the epoch, or null when the answer did not carry it.
  final int? createdAt;

  /// The place the group says it is in, if it says.
  final String? place;

  const GroupInfo({
    required this.gid,
    required this.name,
    this.avatarUrl,
    this.summary,
    this.memberCount = 0,
    this.maxMembers = 0,
    this.ownerId = '',
    this.adminIds = const {},
    this.notice,
    this.noticeScheme,
    this.noticeTime,
    this.createdAt,
    this.place,
  });

  bool isOwner(String? uid) => uid != null && uid == ownerId;

  bool isAdmin(String? uid) => uid != null && (adminIds.contains(uid) || isOwner(uid));

  GroupInfo copyWith({
    String? name,
    String? avatarUrl,
    String? summary,
    int? memberCount,
    int? maxMembers,
    String? ownerId,
    Set<String>? adminIds,
    String? notice,
    bool clearNotice = false,
    String? noticeScheme,
    bool clearNoticeScheme = false,
    int? noticeTime,
    bool clearNoticeTime = false,
    int? createdAt,
    String? place,
  }) =>
      GroupInfo(
        gid: gid,
        name: name ?? this.name,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        summary: summary ?? this.summary,
        memberCount: memberCount ?? this.memberCount,
        maxMembers: maxMembers ?? this.maxMembers,
        ownerId: ownerId ?? this.ownerId,
        adminIds: adminIds ?? this.adminIds,
        notice: clearNotice ? null : (notice ?? this.notice),
        noticeScheme: clearNoticeScheme ? null : (noticeScheme ?? this.noticeScheme),
        noticeTime: clearNoticeTime ? null : (noticeTime ?? this.noticeTime),
        createdAt: createdAt ?? this.createdAt,
        place: place ?? this.place,
      );

  static String? _longer(String? a, String? b) {
    final first = a?.trim() ?? '';
    final second = b?.trim() ?? '';
    if (first.isEmpty) return second.isEmpty ? null : second;
    if (second.isEmpty) return first;
    return second.length > first.length ? second : first;
  }

  /// Combines `groupchat/query.json` and `query_group.json`, keeping whichever endpoint carries
  /// the fuller announcement/summary and filling in any fields missing on `this`.
  GroupInfo mergeWith(GroupInfo other) => GroupInfo(
        gid: gid,
        name: name.isNotEmpty ? name : other.name,
        avatarUrl: (avatarUrl?.isNotEmpty ?? false) ? avatarUrl : other.avatarUrl,
        summary: _longer(summary, other.summary),
        memberCount: math.max(memberCount, other.memberCount),
        maxMembers: math.max(maxMembers, other.maxMembers),
        ownerId: ownerId.isNotEmpty ? ownerId : other.ownerId,
        adminIds: adminIds.isNotEmpty ? adminIds : other.adminIds,
        notice: _longer(notice, other.notice),
        noticeScheme: (noticeScheme?.isNotEmpty ?? false) ? noticeScheme : other.noticeScheme,
        noticeTime: noticeTime ?? other.noticeTime,
        createdAt: createdAt ?? other.createdAt,
        place: (place?.isNotEmpty ?? false) ? place : other.place,
      );
}

/// One person in a group chat.
///
/// `level` is the group's own activity rank, which the web client shows beside the name; `jp` /
/// `qp` are the pinyin initials and full spelling the member list sorts and searches by.
class GroupMember {
  final String uid;
  final String screenName;
  final String avatarUrl;
  final bool verified;
  final VerifiedBadge? verifiedBadge;
  final int level;
  final String jp;
  final String qp;

  const GroupMember({
    required this.uid,
    required this.screenName,
    required this.avatarUrl,
    this.verified = false,
    this.verifiedBadge,
    this.level = 0,
    this.jp = '',
    this.qp = '',
  });

  User toUser() => User(
        id: uid,
        screenName: screenName,
        avatarUrl: avatarUrl,
        verified: verified,
        verifiedBadge: verifiedBadge,
      );
}

/// A group chat's name and member count, as its title spells them: `群名(123)`.
///
/// m.weibo.cn puts the count in the title rather than in a field, and the parentheses are part of the
/// name when the name itself ends in one — so only a trailing `(digits)` is taken off.
({String name, int count}) splitGroupTitle(String title) {
  final match = RegExp(r'^(.*)\((\d+)\)\s*$').firstMatch(title.trim());
  if (match == null) return (name: title.trim(), count: 0);
  return (name: match.group(1)!, count: int.tryParse(match.group(2)!) ?? 0);
}

class UnreadCounts {
  final int mentionsInStatuses;
  final int mentionsInComments;
  final int comments;
  final int likes;
  final int messages;

  const UnreadCounts({
    this.mentionsInStatuses = 0,
    this.mentionsInComments = 0,
    this.comments = 0,
    this.likes = 0,
    this.messages = 0,
  });

  int get notifications => mentionsInStatuses + mentionsInComments + comments + likes;

  int of(NotificationKind kind) => switch (kind) {
        NotificationKind.mentionInStatus => mentionsInStatuses,
        NotificationKind.mentionInComment => mentionsInComments,
        NotificationKind.comment => comments,
        NotificationKind.like => likes,
      };
}

class HotSearch {
  final String word;
  final String query;
  final String? heat;
  final String? iconUrl;
  final bool pinned;

  /// Position on the board, 1-based. Null for pinned entries.
  final int? rank;

  /// The badge Weibo puts after the word: 新 热 沸 爆 荐 …
  final String? label;
  final int? labelColor;
  final String? category;
  final int? heatValue;
  final DateTime? onboardAt;
  final HotBoard board;

  const HotSearch({
    required this.word,
    required this.query,
    this.heat,
    this.iconUrl,
    this.pinned = false,
    this.rank,
    this.label,
    this.labelColor,
    this.category,
    this.heatValue,
    this.onboardAt,
    this.board = HotBoard.realtime,
  });

  /// 热搜第3, 文娱榜第3, 我的热搜第3, 同城榜第3 …
  String get rankText {
    final name = switch (board) {
      HotBoard.realtime => '热搜',
      HotBoard.mine => '我的热搜',
      HotBoard.city => '同城榜',
      _ => '${board.label}榜',
    };
    if (pinned) return '$name置顶';
    return rank == null ? name : '$name第$rank';
  }

  /// `#话题#` entries open as a topic; the rest are plain keywords.
  bool get isTopic => query.length > 2 && query.startsWith('#') && query.endsWith('#');
}

class SearchSuggestion {
  final String word;
  final int? count;
  final bool hot;
  const SearchSuggestion({required this.word, this.count, this.hot = false});
}

class SearchSuggestions {
  final List<SearchSuggestion> words;
  final List<User> users;
  const SearchSuggestions({this.words = const [], this.users = const []});

  bool get isEmpty => words.isEmpty && users.isEmpty;
}

/// The two top-level views under the home page's 热搜 tab, matching weibo.com's left nav:
/// 微博热搜 ([search]) and 热门榜单 ([rank]).
enum HotSection {
  search('热搜'),
  rank('榜单');

  final String label;
  const HotSection(this.label);

  static HotSection named(String? name) =>
      values.where((section) => section.name == name).firstOrNull ?? search;
}

/// weibo.com's hot-search sub-boards; [path] follows `ajax/statuses/`.
/// [mine] requires a signed-in weibo.com cookie; [city] requires either a chosen `citycode` or
/// device `lon`/`lat`. All other boards work with at least a visitor cookie.
enum HotBoard {
  mine('我的', 'mineBand', requiresAuth: true),
  realtime('热搜', 'hot_band'),
  entertainment('文娱', 'entertainment'),
  social('社会', 'social'),
  tech('科技', 'technology'),
  life('生活', 'life'),
  sport('体育', 'sport'),
  acg('ACG', 'acg'),
  city('同城', 'city', requiresLocation: true);

  final String label;
  final String path;
  final bool requiresAuth;
  final bool requiresLocation;
  const HotBoard(this.label, this.path, {this.requiresAuth = false, this.requiresLocation = false});

  static HotBoard? named(String name) => values.where((board) => board.name == name).firstOrNull;
}

/// One sub-tab of weibo.com's 热门榜单 (fetched via `feed/hottimeline`).
class HotRankTab {
  final String gid;
  final String containerId;
  final String title;

  const HotRankTab({required this.gid, required this.containerId, required this.title});

  static const hourly = HotRankTab(
    gid: '1028039999',
    containerId: '102803_ctg1_9999_-_ctg1_9999_home',
    title: '小时榜',
  );
  static const yesterday = HotRankTab(
    gid: '1028038899',
    containerId: '102803_ctg1_8899_-_ctg1_8899',
    title: '昨日',
  );
  static const dayBeforeYesterday = HotRankTab(
    gid: '1028038799',
    containerId: '102803_ctg1_8799_-_ctg1_8799',
    title: '前日',
  );
  static const weekly = HotRankTab(
    gid: '1028038698',
    containerId: '102803_ctg1_8698_-_ctg1_8698',
    title: '周榜',
  );
  static const male = HotRankTab(
    gid: '1028038998',
    containerId: '102803_ctg1_8998_-_ctg1_8998',
    title: '男榜',
  );
  static const female = HotRankTab(
    gid: '1028038997',
    containerId: '102803_ctg1_8997_-_ctg1_8997',
    title: '女榜',
  );

  static const defaults = [hourly, yesterday, dayBeforeYesterday, weekly, male, female];

  static HotRankTab byGid(String? gid) => defaults.where((tab) => tab.gid == gid).firstOrNull ?? hourly;

  @override
  bool operator ==(Object other) => other is HotRankTab && other.gid == gid;

  @override
  int get hashCode => gid.hashCode;
}

/// A city chosen manually or resolved from device coordinates, shared by 同城微博 and 同城热搜.
class CityChoice {
  final String code;
  final String name;
  final double? lon;
  final double? lat;

  /// True when explicitly picked by the user rather than auto-located.
  final bool manual;

  const CityChoice({
    required this.code,
    required this.name,
    this.lon,
    this.lat,
    this.manual = false,
  });

  bool get hasCoordinates => lon != null && lat != null;

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        if (lon != null) 'lon': lon,
        if (lat != null) 'lat': lat,
        'manual': manual,
      };

  static CityChoice? fromJson(Map<String, dynamic>? json) {
    final code = json?['code'];
    final name = json?['name'];
    if (code is! String || name is! String || code.isEmpty || name.isEmpty) return null;
    final lon = json?['lon'];
    final lat = json?['lat'];
    return CityChoice(
      code: code,
      name: name,
      lon: lon is num ? lon.toDouble() : null,
      lat: lat is num ? lat.toDouble() : null,
      manual: json?['manual'] == true,
    );
  }

  /// weibo.com's built-in hot city shortcuts (matching `HOT_CITY_CODES` in weibo-pro-next).
  static const hotCities = [
    CityChoice(code: '800861100', name: '北京', manual: true),
    CityChoice(code: '800863100', name: '上海', manual: true),
    CityChoice(code: '800864401', name: '广州', manual: true),
    CityChoice(code: '800864403', name: '深圳', manual: true),
    CityChoice(code: '800863301', name: '杭州', manual: true),
    CityChoice(code: '800863201', name: '南京', manual: true),
    CityChoice(code: '800865101', name: '成都', manual: true),
    CityChoice(code: '800864201', name: '武汉', manual: true),
    CityChoice(code: '800866101', name: '西安', manual: true),
    CityChoice(code: '800864301', name: '长沙', manual: true),
    CityChoice(code: '800863401', name: '合肥', manual: true),
    CityChoice(code: '800864101', name: '郑州', manual: true),
  ];

  @override
  bool operator ==(Object other) =>
      other is CityChoice && other.code == code && other.name == name && other.manual == manual;

  @override
  int get hashCode => Object.hash(code, name, manual);
}

/// One of the 推荐 page's channels. [personal] is 热门 as m.weibo.cn draws it for the signed-in
/// account; every other channel (推荐, 同城, 搞笑, 科技 …) is weibo.com's `feed/hottimeline`, the
/// same for everyone.
class RecommendChannel {
  final String gid;
  final String containerId;
  final String title;

  /// In weibo.com's 我的频道 rather than 频道推荐.
  final bool featured;
  final bool personal;

  const RecommendChannel({
    required this.gid,
    required this.containerId,
    required this.title,
    this.featured = true,
    this.personal = false,
  });

  static const hot = RecommendChannel(gid: '102803', containerId: '102803', title: '热门', personal: true);
  static const everyone = RecommendChannel(gid: '102803', containerId: '102803', title: '推荐');

  /// 热门 and 推荐 share weibo's group id.
  String get key => personal ? 'personal' : gid;

  Map<String, dynamic> toJson() => {'gid': gid, 'containerid': containerId, 'title': title, 'personal': personal};

  static RecommendChannel? fromJson(Map<String, dynamic>? json) {
    final gid = json?['gid'];
    final container = json?['containerid'];
    final title = json?['title'];
    if (gid is! String || container is! String || title is! String) return null;
    // Saved before 推荐 split from 热门: that 热门 is now the personal one.
    if (json?['personal'] == true || (json?['personal'] == null && gid == hot.gid && title == hot.title)) return hot;
    return RecommendChannel(gid: gid, containerId: container, title: title);
  }
}

/// The tabs a topic / hot-search page shows, matching weibo.com / s.weibo.com's order.
/// [ai] is 微博智搜 (`ai.s.weibo.com/api/wis/show.json`, `type == 0`); the rest are m.weibo.cn
/// search containers (`100103type=<type>&q=…`).
enum HotTopicTab {
  all('综合', 1),
  ai('智搜', 0),
  realtime('实时', 61),
  hot('热门', 60),
  video('视频', 64),
  picture('图片', 63);

  final String label;
  final int type;
  const HotTopicTab(this.label, this.type);

  bool get isAi => this == ai;
}

/// One cited post or article attached to a 微博智搜 (`ai.s.weibo.com`) paragraph.
class AiSearchQuote {
  final String name;
  final String scheme;
  final String? label;

  const AiSearchQuote({required this.name, required this.scheme, this.label});
}

/// One media thumbnail inside a 微博智搜 `mediablock`.
class AiSearchMedia {
  final String imageUrl;
  final String? scheme;
  final String? statusId;

  const AiSearchMedia({required this.imageUrl, this.scheme, this.statusId});
}

enum AiSearchBlockKind { heading, paragraph, bullet, media }

/// One rendered block of a 微博智搜 answer.
class AiSearchBlock {
  final AiSearchBlockKind kind;
  final String text;
  final int level;
  final List<AiSearchQuote> quotes;
  final List<AiSearchMedia> media;

  const AiSearchBlock({
    required this.kind,
    this.text = '',
    this.level = 0,
    this.quotes = const [],
    this.media = const [],
  });
}

/// Parsed answer from `ai.s.weibo.com/api/wis/show.json`.
/// [status] `1` means still generating (caller polls with incremented `loop_num`); `2` means done.
class AiSearchResult {
  final String query;
  final int status;
  final String? model;
  final String? thinking;
  final List<AiSearchBlock> blocks;
  final List<String> linkList;

  const AiSearchResult({
    required this.query,
    required this.status,
    this.model,
    this.thinking,
    this.blocks = const [],
    this.linkList = const [],
  });

  bool get isGenerating => status == 1;
  bool get isDone => status == 2 || (status != 1 && blocks.isNotEmpty);
}

/// Who may see a published post or repost, using weibo.com's `visible` integer codes.
enum PostVisibility {
  public('公开', '所有人可见', 0, '0'),
  fans('粉丝可见', '仅粉丝可见', 10, '10'),
  friends('好友圈', '仅好友圈可见', 6, '2'),
  self('仅自己可见', '仅自己可见', 1, '1');

  final String label;
  final String description;
  final int code;

  /// Value sent to `weibo.com/ajax/statuses/modifyVisible`: Weibo maps 好友圈 (`visible.type == 6`)
  /// to `'2'` there instead of `'6'`.
  final String modifyCode;

  const PostVisibility(this.label, this.description, this.code, this.modifyCode);

  static PostVisibility fromCode(int? code) => tryFromCode(code) ?? public;

  static PostVisibility? tryFromCode(int? code) =>
      code == null ? null : values.where((v) => v.code == code).firstOrNull;
}

/// Human-readable label for a status's `visible.type`, including read-only special audiences.
String? visibilityLabelOf(int? visibleType) => switch (visibleType) {
      0 => '公开',
      1 => '仅自己可见',
      3 => '指定分组可见',
      6 => '好友圈',
      9 => '仅会员可见',
      10 => '粉丝可见',
      _ => null,
    };

/// Content declaration (`mblog_statement`) attached to an original post on weibo.com.
enum ContentStatement {
  none('无', '内容声明', 0),
  original('内容为自主创作', '自主创作', 4),
  repost('内容为转载', '转载', 3),
  ai('内容由AI生成', 'AI生成', 1),
  fiction('内容为虚构演绎', '虚构演绎', 2);

  final String label;
  final String shortLabel;
  final int code;
  const ContentStatement(this.label, this.shortLabel, this.code);

  static ContentStatement fromCode(int? code) =>
      values.where((s) => s.code == code).firstOrNull ?? none;
}

/// Result of uploading a video through weibo.com's multimedia pipeline, ready for `statuses/update`.
class VideoUploadResult {
  final String mediaId;
  final String? coverPid;
  final String? coverUrl;

  const VideoUploadResult({required this.mediaId, this.coverPid, this.coverUrl});
}

/// How a search channel's results are drawn.
enum SearchResultKind { statuses, users, entries }

/// One tab of the search results: m.weibo.cn's `100103type=<type>&q=…` container. The list comes
/// with the first page of 综合 ([parseSearchChannels]); [defaults] is shown until then.
class SearchChannel {
  final String name;
  final int type;
  const SearchChannel(this.name, this.type);

  static const users = 3;
  static const topics = 38;
  static const superTopics = 98;

  /// The streams whose cards are posts. Anything else (地点, 商品 …) is read as plain entries.
  static const _postTypes = {1, 60, 61, 62, 63, 64, 21, 97, 110};

  SearchResultKind get kind => type == users
      ? SearchResultKind.users
      : (_postTypes.contains(type) ? SearchResultKind.statuses : SearchResultKind.entries);

  static const defaults = [
    SearchChannel('综合', 1),
    SearchChannel('实时', 61),
    SearchChannel('热门', 60),
    SearchChannel('用户', users),
    SearchChannel('视频', 64),
    SearchChannel('图片', 63),
    SearchChannel('关注', 62),
    SearchChannel('文章', 21),
    SearchChannel('话题', topics),
    SearchChannel('超话', superTopics),
  ];

  @override
  bool operator ==(Object other) => other is SearchChannel && other.type == type && other.name == name;

  @override
  int get hashCode => Object.hash(name, type);
}

/// A search result that is neither a post nor a person: a topic, a super topic, a place …
class SearchEntry {
  final String title;
  final String? subtitle;
  final String? detail;
  final String? imageUrl;

  /// Where a tap goes; may be a `sinaweibo://` address, which [openLink] understands.
  final String? url;
  const SearchEntry({required this.title, this.subtitle, this.detail, this.imageUrl, this.url});

  /// `#话题#` titles open as a topic.
  bool get isTopic => title.length > 2 && title.startsWith('#') && title.endsWith('#');
}

/// The sections of someone's page. weibo.com's `profile/info` names those an account has in
/// `tabList`; [featured] and [posts] are always there.
enum ProfileTab {
  posts('微博', 'feed'),
  featured('精选', 'hot'),
  videos('视频', 'newVideo'),
  photos('相册', 'album'),
  audio('音频', 'audio'),
  articles('文章', 'article');

  final String label;

  /// weibo.com's name for it in `tabList`.
  final String key;
  const ProfileTab(this.label, this.key);

  static const fallback = [posts, featured, videos, photos];
}

/// The 微博 tab's filters: m.weibo.cn's second-level profile streams.
enum ProfilePostFilter {
  all('全部', ''),
  original('原创', 'ORI'),
  pictures('图片', 'PIC'),
  videos('视频', 'VIDEO');

  final String label;
  final String suffix;
  const ProfilePostFilter(this.label, this.suffix);
}

/// One picture on someone's 相册 wall, and the post it came from.
class ProfilePhoto {
  final Media media;
  final String? statusId;
  const ProfilePhoto(this.media, {this.statusId});
}

/// What weibo.com adds to a profile: its tabs, the 转评赞 its posts have had, and short facts
/// (IP 属地, 生日, 注册时间, 阳光信用, 视频累计播放量 …).
class ProfileExtras {
  final List<ProfileTab> tabs;

  /// Null when weibo.com did not say.
  final int? interactions;
  final int? likes;
  final int? comments;
  final int? reposts;
  final List<String> facts;

  /// weibo.com's cover, which has the account's own picture where m.weibo.cn often has the stock one.
  final String? coverUrl;
  final VerifiedBadge? verified;

  final VipIcon? vip;

  /// `m` or `f`; null when not said.
  final String? gender;
  const ProfileExtras({
    this.tabs = ProfileTab.fallback,
    this.interactions,
    this.likes,
    this.comments,
    this.reposts,
    this.facts = const [],
    this.coverUrl,
    this.verified,
    this.vip,
    this.gender,
  });
}

/// The 会员 icon: VIP, SVIP or VVIP with its level; [aspect] is width over height.
class VipIcon {
  final String url;
  final double aspect;

  /// Which membership the icon stands for: `vip`, `svip` or `vvip`.
  final String kind;

  /// The level Weibo reports inside [kind]; 0 when it did not say.
  final int level;

  const VipIcon(this.url, this.aspect, {this.kind = 'vip', this.level = 0});

  factory VipIcon.fromJson(Map<String, dynamic> json) => VipIcon(
        json['url'] as String? ?? '',
        (json['aspect'] as num?)?.toDouble() ?? 1.0,
        kind: json['kind'] as String? ?? 'vip',
        level: (json['level'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'url': url,
        'aspect': aspect,
        'kind': kind,
        'level': level,
      };

  /// `VIP 4`, `SVIP 9`, `VVIP 2`; null when the level is unknown.
  String? get label => level <= 0 ? null : '${kind.toUpperCase()} $level';
}

/// weibo.com's V by colour: gold, orange and yellow for people (gold and orange the higher grades),
/// blue for organisations, red for government media, grey for a lapsed one.
enum VerifiedBadge { gold, orange, yellow, blue, red, grey }

/// One run of a topic on a Weibo board: 热搜榜, 文娱榜, 社会榜 …
class TopicBoardStint {
  final String board;
  final int? bestRank;
  final int minutes;
  final DateTime? onAt;

  /// Null while it is still on the board.
  final DateTime? offAt;
  const TopicBoardStint({required this.board, this.bestRank, this.minutes = 0, this.onAt, this.offAt});
}

/// What Weibo says about a topic or a hot-search keyword: its head on m.weibo.cn and its card on
/// m.s.weibo.com. Every field is optional; a keyword that is not a hashtag has few of them.
class TopicInfo {
  final String? title;

  /// 导语: the short editorial summary some topics carry.
  final String? lead;
  final String? coverUrl;

  /// The stats line as m.weibo.cn writes it, kept for when no figure could be read from it.
  final String? stats;
  final int? reads;
  final int? discussions;
  final int? originals;
  final int? interactions;
  final String? host;
  final String? hostId;

  /// What else the head says after the host, e.g. 「14家媒体发布」.
  final String? note;
  final String? category;

  /// Weibo's one-line verdict on the topic, e.g. 「剧集领域热度第1名」.
  final String? highlight;
  final List<TopicBoardStint> boards;
  final List<User> contributors;
  final List<User> media;
  final DateTime? createdAt;

  /// The post the topic was started with.
  final String? firstStatusId;

  const TopicInfo({
    this.title,
    this.lead,
    this.coverUrl,
    this.stats,
    this.reads,
    this.discussions,
    this.originals,
    this.interactions,
    this.host,
    this.hostId,
    this.note,
    this.category,
    this.highlight,
    this.boards = const [],
    this.contributors = const [],
    this.media = const [],
    this.createdAt,
    this.firstStatusId,
  });

  bool get isEmpty =>
      lead == null &&
      coverUrl == null &&
      stats == null &&
      reads == null &&
      discussions == null &&
      host == null &&
      boards.isEmpty &&
      contributors.isEmpty;

  /// This, with the gaps filled from [other].
  TopicInfo merge(TopicInfo? other) => other == null
      ? this
      : TopicInfo(
          title: title ?? other.title,
          lead: lead ?? other.lead,
          coverUrl: coverUrl ?? other.coverUrl,
          stats: stats ?? other.stats,
          reads: reads ?? other.reads,
          discussions: discussions ?? other.discussions,
          originals: originals ?? other.originals,
          interactions: interactions ?? other.interactions,
          host: host ?? other.host,
          hostId: hostId ?? other.hostId,
          note: note ?? other.note,
          category: category ?? other.category,
          highlight: highlight ?? other.highlight,
          boards: boards.isNotEmpty ? boards : other.boards,
          contributors: contributors.isNotEmpty ? contributors : other.contributors,
          media: media.isNotEmpty ? media : other.media,
          createdAt: createdAt ?? other.createdAt,
          firstStatusId: firstStatusId ?? other.firstStatusId,
        );
}

/// Reads per hour over the last day, oldest first.
class TopicTrendPoint {
  final String label;
  final int value;
  const TopicTrendPoint(this.label, this.value);
}

class SuperTopic {
  final String name;
  final String? iconUrl;
  final String? containerId;
  final String? followersLabel;
  final String? desc;
  final String? level;
  final bool followed;
  final bool? checkedIn;

  const SuperTopic({
    required this.name,
    this.iconUrl,
    this.containerId,
    this.followersLabel,
    this.desc,
    this.level,
    this.followed = false,
    this.checkedIn,
  });

  SuperTopic copyWith({
    String? name,
    String? iconUrl,
    String? containerId,
    String? followersLabel,
    String? desc,
    String? level,
    bool? followed,
    bool? checkedIn,
  }) =>
      SuperTopic(
        name: name ?? this.name,
        iconUrl: iconUrl ?? this.iconUrl,
        containerId: containerId ?? this.containerId,
        followersLabel: followersLabel ?? this.followersLabel,
        desc: desc ?? this.desc,
        level: level ?? this.level,
        followed: followed ?? this.followed,
        checkedIn: checkedIn ?? this.checkedIn,
      );
}

/// One headline counter on a super topic's header, e.g. `54万 帖子`, `34万 涵迷`, or a `7.3` rating.
class SuperTopicStat {
  final String value;
  final String label;
  final bool isRating;

  const SuperTopicStat({required this.value, required this.label, this.isRating = false});
}

/// One tab / section inside a super topic (`热门`, `最新`, `精华`, or a custom sub-board).
class SuperTopicChannel {
  final String title;
  final String flowId;
  final String? channelId;

  const SuperTopicChannel({required this.title, required this.flowId, this.channelId});
}

/// Sub-sort option inside a super-topic channel (`最新评论` vs `最新发帖`).
class SuperTopicSortOption {
  final String label;
  final String flowId;

  const SuperTopicSortOption({required this.label, required this.flowId});
}

/// Everything Weibo says about a super topic across `ajax_proxy/chaohua/page` and `/page/extend`.
class SuperTopicDetail {
  final String containerId;
  final String oid;
  final String name;
  final String? avatarUrl;
  final String? coverUrl;
  final String? desc;
  final List<SuperTopicStat> stats;
  final List<String> labels;
  final List<SuperTopicChannel> channels;
  final bool? followed;
  final String? followLabel;
  final bool? checkedIn;
  final bool isEmcee;
  final List<SuperTopic> recommendTopics;
  final String? shareUrl;

  const SuperTopicDetail({
    required this.containerId,
    required this.oid,
    required this.name,
    this.avatarUrl,
    this.coverUrl,
    this.desc,
    this.stats = const [],
    this.labels = const [],
    this.channels = const [],
    this.followed,
    this.followLabel,
    this.checkedIn,
    this.isEmcee = false,
    this.recommendTopics = const [],
    this.shareUrl,
  });

  SuperTopicDetail copyWith({
    String? name,
    String? avatarUrl,
    String? coverUrl,
    String? desc,
    List<SuperTopicStat>? stats,
    List<String>? labels,
    List<SuperTopicChannel>? channels,
    bool? followed,
    String? followLabel,
    bool? checkedIn,
    bool? isEmcee,
    List<SuperTopic>? recommendTopics,
    String? shareUrl,
  }) =>
      SuperTopicDetail(
        containerId: containerId,
        oid: oid,
        name: name ?? this.name,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        coverUrl: coverUrl ?? this.coverUrl,
        desc: desc ?? this.desc,
        stats: stats ?? this.stats,
        labels: labels ?? this.labels,
        channels: channels ?? this.channels,
        followed: followed ?? this.followed,
        followLabel: followLabel ?? this.followLabel,
        checkedIn: checkedIn ?? this.checkedIn,
        isEmcee: isEmcee ?? this.isEmcee,
        recommendTopics: recommendTopics ?? this.recommendTopics,
        shareUrl: shareUrl ?? this.shareUrl,
      );

  /// Combines two partial snapshots (e.g. `page` header + `page/extend`), preferring non-empty
  /// values from `this` and falling back to [other].
  SuperTopicDetail merge(SuperTopicDetail? other) => other == null
      ? this
      : SuperTopicDetail(
          containerId: containerId.isNotEmpty ? containerId : other.containerId,
          oid: oid.isNotEmpty ? oid : other.oid,
          name: name.isNotEmpty ? name : other.name,
          avatarUrl: (avatarUrl?.isNotEmpty ?? false) ? avatarUrl : other.avatarUrl,
          coverUrl: (coverUrl?.isNotEmpty ?? false) ? coverUrl : other.coverUrl,
          desc: (desc?.isNotEmpty ?? false) ? desc : other.desc,
          stats: stats.isNotEmpty ? stats : other.stats,
          labels: labels.isNotEmpty ? labels : other.labels,
          channels: channels.isNotEmpty ? channels : other.channels,
          followed: followed ?? other.followed,
          followLabel: (followLabel?.isNotEmpty ?? false) ? followLabel : other.followLabel,
          checkedIn: checkedIn ?? other.checkedIn,
          isEmcee: isEmcee || other.isEmcee,
          recommendTopics: recommendTopics.isNotEmpty ? recommendTopics : other.recommendTopics,
          shareUrl: (shareUrl?.isNotEmpty ?? false) ? shareUrl : other.shareUrl,
        );
}

/// One fetched page of a super topic channel (`ajax_proxy/chaohua/page`).
class SuperTopicPageData {
  final PageResult<Status> posts;
  final SuperTopicDetail? detail;
  final List<SuperTopicSortOption> sortOptions;
  final String? pinnedNotice;

  const SuperTopicPageData({
    required this.posts,
    this.detail,
    this.sortOptions = const [],
    this.pinnedNotice,
  });
}

/// Result of `POST weibo.com/ajax_proxy/chaohua/page/checkin`.
class SuperTopicCheckinResult {
  final bool alreadyChecked;
  final String title;
  final String? subtitle;

  const SuperTopicCheckinResult({
    this.alreadyChecked = false,
    required this.title,
    this.subtitle,
  });
}

/// One category in Weibo's super-topic discovery directory (`weibo.com/ajax/stopic/cates`).
class SuperTopicCategory {
  final int id;
  final String name;

  const SuperTopicCategory({required this.id, required this.name});
}

class UserProfile {
  final User user;
  final String? coverUrl;
  final String? verifiedReason;
  final bool following;
  final bool followsYou;

  const UserProfile({
    required this.user,
    this.coverUrl,
    this.verifiedReason,
    this.following = false,
    this.followsYou = false,
  });

  UserProfile withFollowing(bool follow) {
    if (follow == following) return this;
    final delta = follow ? 1 : -1;
    return UserProfile(
      user: user.copyWith(
        following: follow,
        followersCount: math.max(0, user.followersCount + delta),
      ),
      coverUrl: coverUrl,
      verifiedReason: verifiedReason,
      following: follow,
      followsYou: followsYou,
    );
  }
}

enum FeedKind { all, followingAll, special, group, circle, private, liked, favorites, card }

class FeedSource {
  final FeedKind kind;
  final String name;
  final String id;
  const FeedSource(this.kind, this.name, [this.id = '']);

  /// Chronological following feed (`m.weibo.cn/feed/friends`), matching weibo.com's 最新微博.
  static const all = FeedSource(FeedKind.all, '最新');

  /// Ranked/unread following feed (`weibo.com/ajax/feed/unreadfriendstimeline`), matching weibo.com's 全部关注.
  static const followingAll = FeedSource(FeedKind.followingAll, '全部关注');

  /// Special-follow group (`weibo.com/ajax/feed/groupstimeline`), id populated from `feed/allGroups`.
  static const special = FeedSource(FeedKind.special, '特别关注');
  static const circle = FeedSource(FeedKind.circle, '好友圈');
  static const private = FeedSource(FeedKind.private, '悄悄关注');
  static const liked = FeedSource(FeedKind.liked, '我赞过的');
  static const favorites = FeedSource(FeedKind.favorites, '我的收藏');

  String get key => '${kind.name}\u001F${id.isEmpty ? kind.name : id}';

  static FeedSource? fromKey(String? key, List<FeedSource> sources) {
    if (key == null) return null;
    final parts = key.split('\u001F');
    if (parts.length != 2) return null;
    final kind = FeedKind.values.where((k) => k.name == parts[0]).firstOrNull;
    if (kind == null) return null;
    return sources.where((s) => s.kind == kind && (s.id.isEmpty ? s.kind.name : s.id) == parts[1]).firstOrNull;
  }
}

enum FriendsTab {
  following('关注的人', '231093_-_selffollowed'),
  recent('经常访问', '231093_-_recently'),
  recommended('推荐', '231093_-_selfrecomm');

  final String label;
  final String container;
  const FriendsTab(this.label, this.container);

  static FriendsTab of(String? name) =>
      values.where((t) => t.name.toLowerCase() == (name ?? '').toLowerCase()).firstOrNull ?? following;
}

enum RelationKind { following, followers }

String relationContainer(RelationKind kind, String uid, {bool self = false}) => switch (kind) {
      RelationKind.following => self ? '231093_-_selffollowed' : '231051_-_followers_-_$uid',
      RelationKind.followers => self ? '231016_-_selffans' : '231051_-_fans_-_$uid',
    };

String likedContainer(String uid) => '230869${uid}_-_mix';

/// What a draft is. Comments are not drafted: they are written in the panel and sent at once, and
/// the two modes that used to exist here produced a second way to post a comment — one with its own
/// word limit, no picture and no reply target — that nothing ever created.
enum DraftType { original, repost }
enum DraftState { editing, queued, sending, failed }

class Draft {
  final int id;
  final DraftType type;
  final String text;
  final String? statusId;
  final List<String> images;
  final String? videoPath;
  final bool crossPost;
  final PostVisibility visibility;
  final ContentStatement statement;
  final DraftState state;
  final String? error;
  final DateTime updatedAt;

  const Draft({
    this.id = 0,
    required this.type,
    this.text = '',
    this.statusId,
    this.images = const [],
    this.videoPath,
    this.crossPost = false,
    this.visibility = PostVisibility.public,
    this.statement = ContentStatement.none,
    this.state = DraftState.editing,
    this.error,
    required this.updatedAt,
  });

  Draft copyWith({
    int? id,
    String? text,
    List<String>? images,
    String? videoPath,
    bool? crossPost,
    PostVisibility? visibility,
    ContentStatement? statement,
    DraftState? state,
    String? error,
    DateTime? updatedAt,
  }) =>
      Draft(
        id: id ?? this.id,
        type: type,
        text: text ?? this.text,
        statusId: statusId,
        images: images ?? this.images,
        videoPath: videoPath ?? this.videoPath,
        crossPost: crossPost ?? this.crossPost,
        visibility: visibility ?? this.visibility,
        statement: statement ?? this.statement,
        state: state ?? this.state,
        error: error ?? this.error,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  bool get isEmpty => text.trim().isEmpty && images.isEmpty && (videoPath == null || videoPath!.isEmpty);

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'text': text,
        'statusId': statusId,
        'images': images,
        if (videoPath != null) 'videoPath': videoPath,
        'crossPost': crossPost,
        'visibility': visibility.code,
        'statement': statement.code,
        'state': state.name,
        'error': error,
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory Draft.fromJson(Map<String, dynamic> json) => Draft(
        id: (json['id'] as num?)?.toInt() ?? 0,
        type: DraftType.values.where((t) => t.name == json['type']).firstOrNull ?? DraftType.original,
        text: json['text'] as String? ?? '',
        statusId: json['statusId'] as String?,
        images: (json['images'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        videoPath: json['videoPath'] as String?,
        crossPost: json['crossPost'] == true,
        visibility: PostVisibility.fromCode((json['visibility'] as num?)?.toInt()),
        statement: ContentStatement.fromCode((json['statement'] as num?)?.toInt()),
        state: DraftState.values.where((s) => s.name == json['state']).firstOrNull ?? DraftState.editing,
        error: json['error'] as String?,
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? DateTime.now(),
      );
}

class ViewedStatus {
  final String statusId;
  final String authorName;
  final String? avatarUrl;
  final String text;
  final DateTime viewedAt;
  const ViewedStatus({
    required this.statusId,
    required this.authorName,
    this.avatarUrl,
    required this.text,
    required this.viewedAt,
  });

  Map<String, dynamic> toJson() => {
        'statusId': statusId,
        'authorName': authorName,
        'avatarUrl': avatarUrl,
        'text': text,
        'viewedAt': viewedAt.toIso8601String(),
      };

  factory ViewedStatus.fromJson(Map<String, dynamic> json) => ViewedStatus(
        statusId: json['statusId'] as String? ?? '',
        authorName: json['authorName'] as String? ?? '',
        avatarUrl: json['avatarUrl'] as String?,
        text: json['text'] as String? ?? '',
        viewedAt: DateTime.tryParse(json['viewedAt'] as String? ?? '') ?? DateTime.now(),
      );
}

class PageResult<T> {
  final List<T> items;
  final String? nextCursor;
  const PageResult(this.items, this.nextCursor);
}

/// A passport QR login: [imageUrl] draws the code, [scanUrl] is what it encodes, which the Weibo
/// app on the same phone can open directly instead of scanning.
class QrLogin {
  final String qrid;
  final String imageUrl;
  final String scanUrl;
  const QrLogin({required this.qrid, required this.imageUrl, required this.scanUrl});
}

enum QrLoginState { waiting, scanned, failed, confirmed }

class QrLoginStatus {
  final QrLoginState state;
  final String? message;

  /// On [QrLoginState.confirmed], the first hop of the SSO chain; the WebView has to follow it so
  /// the signed-in cookies land where m.weibo.cn reads them.
  final String? url;
  const QrLoginStatus(this.state, {this.message, this.url});
}

/// Shared navigation and shortcut destinations usable on both the top bar and the bottom/side bar.
///
/// Entries with [isTab] == true host a persistent root tab page inside `RootShell` (and can also be
/// placed on the home top bar, where they switch tabs if pinned to the bottom bar or open as a
/// standalone page otherwise). Entries with [isTab] == false open their corresponding page/action
/// from whichever bar holds them.
enum InfNavDest {
  home('首页', '关注、推荐与热搜', true, true, '选择一条微博'),
  notify('通知', '@微博、@评论、评论与赞', true, true, '选择一条通知'),
  mail('私信', '关注的人与未关注人私信', true, true, '选择一个会话'),
  inbox('消息', '通知与私信二合一页面', true, true, '选择一条通知或会话'),
  profile('我', '个人主页、快捷入口与设置', true, false, ''),
  search('搜索', '打开搜索页', false, false, ''),
  compose('发微博', '打开编辑页发布微博', false, false, ''),
  superTopics('超话', '进入超话中心', true, false, ''),
  live('直播', '浏览正在直播与直播间', true, false, ''),
  liked('赞过', '查看我赞过的微博', true, false, ''),
  viewed('浏览记录', '查看最近看过的微博', true, false, ''),
  drafts('草稿箱', '查看本地草稿', true, false, ''),
  settings('设置', '打开应用设置', true, false, '');

  final String label;
  final String description;

  /// Whether this destination has its own persistent tab slot in `RootShell`.
  final bool isTab;
  final bool hasPane;
  final String paneEmptyText;
  const InfNavDest(this.label, this.description, this.isTab, this.hasPane, this.paneEmptyText);

  static InfNavDest? named(String? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }
}