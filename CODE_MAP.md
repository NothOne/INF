# INF-Flutter Code Map

这份文档讲代码结构：模块怎么分层、各文件管什么、依赖往哪个方向走、新功能应该放在哪里。

规模：`lib/` 共 182 个 Dart 文件。支持 Android、鸿蒙 NEXT 和 Linux 桌面（x64），移动端原生代码各一个文件：`MainActivity.kt` 和 `NativePlugin.ets`（鸿蒙 HDR 视图另有 `HdrImageView.ets`、`HdrVideoView.ets`）；Linux 侧是 `linux/` runner 加两个 vendored 插件。

文档与代码冲突时以代码为准**：这里的描述会滞后，看到与实际不符先读代码。

## 1. 分层总览

```mermaid
flowchart TD
    subgraph App["入口 / 外壳"]
        main["main.dart"] --> app["app.dart · InfApp"]
        app --> shell["features/shell/root_shell.dart"]
    end

    subgraph Features["L5 功能页 features/*"]
        tabs["首页 feed · 通知 notify · 私信 message · 我 profile"]
        pages["详情 detail · 用户 user · 话题 topic · 搜索 search · 编辑 compose · 媒体 media · …"]
    end

    subgraph Router["L4 路由"]
        nav["core/navigation.dart · pushInf / openXxx"]
    end

    subgraph UI["L3 UI 基础"]
        theme["theme · look · motion · container_route"]
        widgets["core/widgets/*"]
    end

    subgraph State["L2 状态 / 服务（单例 + ChangeNotifier）"]
        paging["paging · PagingController"]
        stores["status_store · unread_monitor · image_prefetch · haptics · shell_tabs"]
    end

    subgraph Data["L1 数据"]
        api["api · WeiboApi"] --> parse["parse"] --> models["models"]
        api --> session["session"]
        api --> pagecache["page_cache"]
        prefs["prefs"]
        emoji["emoji"]
    end

    subgraph Platform["L0 平台"]
        native["native · MethodChannel"] --- kt["MainActivity.kt"]
        misc["touches · perf_log · cast(DLNA)"]
    end

    shell --> tabs
    Features --> Router
    Features --> UI
    Features --> State
    Features --> Data
    Router --> Features
    UI --> State
    State --> Data
    Data --> Platform
```

**依赖规则：只允许上层依赖下层。** 路由层是例外：

- `core/navigation.dart` 是唯一允许 import `features/*` 的 core 文件，它就是路由表。
- 任何 UI 层（包括 `core/widgets/*`）都可以调用 `navigation.dart` 来跳页面。

目前没有越层依赖；还剩一处有意保留的循环依赖（`api` ↔ `session`），见第 9 节。

## 2. 启动流程

```
main()
 ├─ Touches.ensureInitialized()           全局指针路由，统计手指数（长按只认单指）
 ├─ PerfLog.start()                       仅 --dart-define=PERF_LOG=true 时生效
 ├─ await Prefs.init() + PageCache.init() 偏好与首屏常驻缓存读入内存（comments-* 懒读 + LRU 淘汰）
 ├─ EmojiStore.init()
 ├─ 后台（不 await）：图片缓存按上限回收、临时文件与草稿图片清孤儿（SmartImage 显式走 InfImageCache.manager）
 └─ runApp(InfApp)
      └─ 首帧后：Native.requestPeakRefreshRate()
                 → Session.init() → Session.refresh() → UnreadMonitor.start()
      MaterialApp(home: RootShell)
        RootShell：4 个 Tab 用 Stack + Offstage 常驻，1.2s 后预构建其余 Tab
```

`InfApp` 只在外观类偏好（风格、模糊、通透度、主题色、深浅色、字号）变化时重建 `MaterialApp`，其他偏好写入不会触发全局重建。

## 3. 目录与文件

### 3.1 入口

| 文件 | 职责 |
|---|---|
| `lib/main.dart` | 初始化单例，`runApp` |
| `lib/app.dart` | `InfApp`：主题、`InfLook`、本地化、系统栏样式、字号缩放；全屏页隐藏系统栏期间用 `SystemBars` 锁住 `MediaQuery` 的 padding，下面的页面不跟着重排 |

### 3.2 `lib/core/` —— 数据层（L1）

| 文件 | 主要符号 | 职责 |
|---|---|---|
| `models.dart` | `User` `Status` `Media` `Comment` `NotificationItem` `Conversation` `DirectMessage` `UserProfile` `FeedSource` `Draft` `ViewedStatus` `Place` `PageResult<T>` `EditRecord` `HotSection` `HotBoard` `HotRankTab` `CityChoice` 等 | 纯数据模型和枚举，不依赖任何其他文件。`HotSection` 是首页第三栏的两个视图（热搜 / 榜单），`HotBoard` 是微博热搜的九个榜单（`mine` 我的、`realtime` 热搜、文娱/社会/科技/生活/体育/ACG、`city` 同城，带 `path`、`requiresAuth`、`requiresLocation`），`HotRankTab` 是热门榜单的六个子榜（小时榜 / 昨日 / 前日 / 周榜 / 男榜 / 女榜，按 `gid` 相等与判重），`CityChoice` 是同城微博与同城热搜共用的城市（`code`、`name`、可选的 `lon`/`lat`、`manual` 标记手动挑选，`hotCities` 是热门城市快捷项）。`Status.editCount` 是编辑次数（「已编辑」和「查看编辑记录」都从它来），`Status.visibleType` 是微博给的 `visible.type`，编辑时原样送回，改文字不会顺手改可见范围。`EditRecord` 是编辑记录的一条：文字版本（时间、正文、链接、图片）或一次可见范围变化（微博自己写的句子，如 `从好友圈变为公开`）。`VipIcon` 除了图片地址还带 `kind`（vip / svip / vvip）与 `level`，`label` 是「我」页显示的会员等级文字 |
| `parse.dart` | `parseWeiboResult` `toStatus` `toUser` `toComment` `parseEditHistory` `parseUserTimeStatuses` `parseXxx` `textOf/idOf/intOf` | 把微博 JSON 转成模型。标量宽容处理、时间与计数、HTML 转文本分别在 `weibo_json.dart` / `weibo_time.dart` / `weibo_html.dart`，这里重新导出，所以引用方仍然只需要 import `parse.dart`。**所有 JSON 字段解析都放这里**。`parseEditHistory` 读 weibo.com 的 `statuses/editHistory`：`statuses` 里每个版本是完整微博对象（`id` 都是 `-1`，所以不能进 `Entities`），`history_type == 2` 的那几条是可见范围变化，时间在 `modify_visible_at`、句子在 `text`。`toUser` 经 `defaultAvatarFixed` 把 m.weibo.cn 评论里默认头像的死地址（`ss1.sinaimg.cn/orj480/default_avatar_male_180&690`，404）换成 `tvax1.sinaimg.cn/default/images/default_avatar_<性别>_180.gif`。`page_info` 为 `bigPic`（m.weibo.cn）或 `card_info.card_type == '107'`（weibo.com）时是生日祝福、运动会奖牌这类图片横幅，解析成 `LinkCard(banner: true)`，前景透明图叠在背景图上，地址可能为空。`blog_audio`（weibo.com 的语音，时长毫秒；m.weibo.cn 不给，只在正文开头写 `[语音10"]请用最新版手机微博app收听原声<br />`，这行从正文里去掉，解析成没有地址的语音 `AudioClip`）和 `object_type` 含 audio / `type` 44 的 `page_info`（播客，时长秒）解析成 `Status.audio`（`AudioClip`）。多视频微博（`is_all_video`）把每段视频按 `type: video` 放在 `pics` 里、带 `videoSrc` 与 `duration`，逐条解析成视频；`page_info` 通常只是其中一条的另一种清晰度（`mp4_hd`），按去掉查询串的地址去重，不会多出一格。其余认不出的卡片（无流的视频、故事、全景……）兜底成 `LinkCard`，地址依次取 `page_url` → `media_info.h5_url` → `card_info.scheme`，只要标题、地址、图片有一样就显示。`parseUserTimeStatuses` 读 `statuses/searchProfile` 的时间筛选页：滤掉早于 `start` 的帖子，下一页 `endtime` 设为本页最旧一条的上一秒（微博时间只到秒，同一秒跨页的余下帖子到不了） |
| `endpoints.dart` | `Endpoint` `EndpointHost` `EndpointAuth` | **每个请求的「哪个域名、哪套凭据、会不会要验证码」**，一处写清。纯数据，不参与调用（传输层照旧收路径字符串），测试用 `test/endpoint_matrix_test.dart` 把它和 `api_*.dart` 里真实的传输调用对齐：API 层问到的每条路径都要有行，每行也都得真的有地方在问。`captchaRisk` 是运行时唯一被读的字段——发微博页据此提前告诉读者「可能要过一次安全验证」，而不是等写完才发现没发出去。`cached` 标出第一页进 `PageCache` 的那些 |
| `api.dart` | `WeiboApi.instance` `ApiException` `LoginRequiredException` `dioError` | m.weibo.cn 的接口，按域名分在 9 个 part 文件里（见下面几行）。这个文件只留**所有域名都要用的东西**：异常类型、共享的 `dioError`、`WeiboApi` 的构造与拦截器（m.weibo.cn 走 `_dio` 注入 UA / XSRF / Cookie；weibo.com / passport / m.s.weibo.com 走独立的 `_publicDio`，不带 m.weibo.cn 拦截器与专属头）、`session`，以及传输层 `_get` / `_post` / `_postOnce` / `_postMultipart` / `_getPublic` / `_publicEnvelope` / `_decodeEnvelope` / `_token` / `_dioError` / `_numberedPage` 和游客身份 `_asVisitor` / `_visitorCookie`。**传输层必须留在类里**：extension 之间不能互相调私有成员，搬走就会解析失败（这是拆分的唯一硬约束，`DEVLOG.md` 里有记录）。weibo.com 拒绝时正文里有话（HTTP 400 + `{ok:0,message}`），`_publicEnvelope` 先读正文再报错。**回包不在 UI isolate 上处理**：超过 16 KB 的正文由顶层的 `_read` 交给 `Isolate.run`，在同一个后台 isolate 里做 `jsonDecode`、`collectEmoji`，调用方给了 `parse:`（`_get` / `_getPublic` / `_getWeiboCom`）时连解析和首页缓存的编码也一起做完，只把解析结果传回来。成功的回包不再把整棵 JSON 树带回主线程；拒绝和登录墙照旧带回原始数据，在主线程读。`parse:` 只能用顶层函数或 `CachedPage.detacher` 构造：写在 `WeiboApi` 方法里的闭包可能和捕获了 api 的闭包共用一个上下文，而 Dio 发不过 isolate（`test/detached_parse_test.dart` 守着这一条）。拦截器把 `set-cookie` 吸回 `Session`；`captchaSolver` 由 `app.dart` 注入，写接口遇到 `error_type: captcha` 时弹验证框再重发一次 |
| `api_feeds.dart` | `feedGroups` `feedSources` `feed` `cachedFeed` `orderedFeedSources` | 首页关注流、分组、好友圈、悄悄关注、赞过、收藏；`FeedKind.card` 走推荐容器；`FeedKind.followingAll` / `FeedKind.special` 走 weibo.com 的 `feed/unreadfriendstimeline` / `feed/groupstimeline`（登录态才有）。`feedSources` 同时问 m.weibo.cn 的 `api/config/list`（自定义分组）和 weibo.com 的 `feed/allGroups`（全部关注与特别关注的 id），再按 weibo.com 首页的顺序合成 `orderedFeedSources`。第一页写 `PageCache` 的 `feed` 键；缓存定义是顶层的 `feedCache`，每一页都在后台 isolate 上经 `parseFeed`（`parse.dart`）解析 |
| `api_statuses.dart` | `status` `longText` `userTimeline` `profile*` `searchUserStatusesByTime` `cardUrl` `audioClip` `refreshMediaUrl` | 单条微博、长微博全文、某人的时间线、主页各分栏（精选 / 筛选流 / 视频 / 音频 / 相册）、横幅卡片的地址补齐、语音换签名地址（优先走登录态 weibo.com，避免访客态不返回 `blog_audio`）与 403 续签（`multimedia/createCert` → `multimedia/getSsigUrl`）。`searchUserStatusesByTime` 走 weibo.com 的 `statuses/searchProfile`（网页版高级搜索）：每页固定取第 1 页，用 `endtime` 退到本页最旧一条之前来翻页（`page` 曾被服务端忽略），只有 weibo.com 登录态可用 |
| `api_weibo_com.dart` | `hotSearch` `hotBoard` `hotRankFeed` `locateCity` `recommendChannels` `recommendFeed` `editCheck` `editHistory` `qrLogin` `qrLoginStatus` | 需要 weibo.com Cookie 或游客身份的东西。`hotBoard` 按 `HotBoard` 取一个榜单：`mine` 走登录态 `statuses/mineBand`，`city` 用选中的城市代码或坐标问 `statuses/city`，答回来的 `city_code`/`city_name` 在没手动选过城市时写回 `Prefs`；取不到城市时返回空表，让页面给出「设置城市」的提示而不是报错。`locateCity` 把 `Native.currentLocation()` 的坐标交给 `statuses/city` 反查城市。`hotRankFeed` 是热门榜单的一个子榜，本质是带 `gid`/`containerid` 的 `recommendFeed`。`recommendFeed` 用 `_getWeiboComOrVisitor`（登录后是账号自己的推荐），同城频道的 `max_id` 是整串查询状态，按原样回传给下一页；其他频道仍是页码游标。`recommendChannels` 同样优先登录态，拿到的是账号自己的「我的频道」顺序。`editCheck` 是编辑前的问询（`statuses/checkCanEdit`）：拒绝时 weibo.com 用 `{ok: 0, message}` 作答（`not your own weibo!`、次数上限、投过广告），这句话就是读者看到的提示，所以要先问再开编辑器；成功时顺带给出「服务器上现在这条微博」和可能存在的 `tip_message`。`editHistory` 读 `statuses/editHistory`，weibo.com 会分页，但整份记录很短（最多 100 次编辑），在这里一次读完 |
| `api_search_topic.dart` | `searchStatuses` `searchEntries` `searchSuperTopicStatuses` `searchSuggestions` `topicSuggestions` `topic*` `hotTopicPage` `aiSearch` `superTopicPage` `superTopicExtend` `visitedSuperTopics` `superTopicCates` `superTopicList` | 搜索（m.weibo.cn `100103type=<n>&q=` 容器，第一页顺带给频道列表）、超话内搜索（`综合` 优先试 `type=563` + `extparam.topicid`，空或非本超话结果自动回退 `#超话名[超话]# 关键词`）、搜索提示、话题自动补全（`weibo.com/ajax/mblog/topic`）、话题卡片与阅读趋势（`m.s.weibo.com`，必须带对应 vtopic 页作 Referer）、微博智搜（`ai.s.weibo.com/api/wis/show.json`，匿名轮询）、超话详情与动态版块流（`weibo.com/ajax_proxy/chaohua/page` / `/page/extend`）、经常访问的超话（`chaohua/pcmain/objs`，空时回退 `stopic/list?sort_id=123333`）与超话广场分类/搜索（`weibo.com/ajax/stopic/cates` / `list`） |
| `api_notify_message.dart` | `unread` `notifications` `conversations` `chat` `groupChat*` `sendMessage*` | 通知四类与私信。消息走 m.weibo.cn 的 `api/chat/*` 与 `api/groupchat/*`；**群资料/成员/公告/免打扰不在这个文件**，它们在 `group_chat_api.dart` |
| `api_relations.dart` | `setFollowing` `blacklist` `resolveUid` `searchUsers` `relationUsers` `superTopics` | 关注、拉黑（`statuses/filterUser`，m.weibo.cn 没有拉黑接口）、按昵称找 uid、搜用户、关注/粉丝列表、我的关注超话（优先走 `weibo.com/ajax/profile/topicContent?tabid=231093_-_chaohua` 严格只取 `data.list`，无 weibo.com 登录态时回退 m.weibo.cn 并过滤推荐组） |
| `api_comments.dart` | `reposts` `comments` `cachedComments` `replies` `replyThread` | 评论与转发。`comments(statusId, cursor, byTime:)` 走 `comments/hotflow`，第一页写 `PageCache` 的 `comments-<statusId>-<0\|1>` 供详情页秒开（缓存定义是顶层的 `commentsCache`，解析在后台 isolate）；`cachedComments` 是异步的，读文件和解析都不在 UI isolate 上；`replyThread` 一次返回「一页回复 + 线程主评论」 |
| `api_live.dart` | `liveRecommend` `liveRoom` `liveRoomStatus` | 微博直播接口（`weibo.com/l/*`，独立 `EndpointHost.weiboComLive`）：精选直播广场（`pc_recommend/list.json`）、直播间详情（并行拉 `pc/anchor/live` 与 `room/show_pc_live.json` 后合并，规避后者把 `.flv` 误放进 `live_origin_hls_url`）、实时状态与观众数轮询（`lua/pc/room/status`） |
| `api_writes.dart` | `setLiked` `setFavorited` `uploadImage` `uploadVideo` `postStatus` `repost` `editStatus` `comment` `reply` `buildWeiboComPostFields` `buildWeiboComRepostFields` `buildWeiboComEditFields` | 所有写操作，全部经过 `_post`（验证码重试在那里）。`reply(statusId, content, rootId:, replyToId:)` —— **`cid` 和 `reply` 是两个不同的 id**，前者是线程主评论、后者是被回复的那条，写成同一个会让「回复回复」挂到错的层级。`postStatus` / `repost` 带图、视频、可见范围或内容声明时走 weibo.com 的 `statuses/update` / `statuses/normal_repost`（`WeiboComSession` 的 Cookie），没有 weibo.com 登录态就直说，不静默降级成丢掉图片或可见范围。`uploadVideo` 是 weibo.com 的四步分片上传（`dispatch` → `init` → 分片带各自 MD5 → `check` → 截帧封面），`onProgress` 给编辑页画进度条。`editStatus` 是 `statuses/modify`：只有 weibo.com 有这条路，所以没有登录态就直说，不降级；它把这条微博现有的图片按 `pid` 原样送回（不送就等于删图），可见范围用 `Status.visibleType`，改文字不能顺手改受众。三个 `buildWeiboCom*Fields` 是纯函数，表单字段在 `test/compose_options_test.dart` 里逐项钉住 |
| `session.dart` | `Session.instance` `SessionState` `AccountSwitchOutcome` `WeiboConfig` | 登录态与多账号管理：持有 `CookieVault` 本地多账号多域仓库（`app_support/session_vault.json`）与可选客户端 `gsid` 作为唯一真源，按 6 小时周期自动续签 `gsid` 或执行网页心跳；提供 `accounts` / `activeAccount` / `switchAccount` / `removeAccount` / `completeWebViewLogin` / `rememberAccountProfile`、`captureFromWebView` / `injectIntoWebView` 同步 WebView，以及 `registerAccountReset` 退出/换号清理钩子 |
| `cookie_vault.dart` | `CookieVault` `CookieTable` `AccountVault` `AccountSummary` `VaultData` `VaultStorage` | 多账号多域持久化 Cookie 仓库（v2 按 `uid` 分桶保存 `.weibo.cn` / `.weibo.com` / `.passport.weibo.com` / `passport.weibo.cn` / `.sina.com.cn` Cookie、昵称头像缓存及 `gsid`，兼容透明迁移 v1）：纯逻辑域名匹配、跨站认证补齐、`hadAuthCookie` 防访客污染、禁止 `_2AkM` 覆盖登录态 `SUB`、SSO 跨域 `ALC`/`ALF` 镜像与原子落盘 |
| `sso_recover.dart` | `SsoRecover` `nextCrossdomainUrl` `hasPassportAutoLoginCookie` `isSilentLoginRejectedUrl` `extractSsoNextUrl` | 纯 Dart HTTP SSO 网关续签与网页心跳：在 `SilentLogin` 启动 1 像素 WebView 前优先走无重定向 HTTP 链路，完整捕获被 Chromium 丢弃的跨域 `ALC`/`ALF` 轮换 Cookie |
| `client_login_api.dart` | `ClientLoginApi` `weiboSignFallback` `encryptRsaBase64` `ClientLoginOutcome` | Android 客户端长效登录通道（`api.weibo.cn/2/`，与 `WeiboApi` 隔离）：调用原生 `libwbutil.so` 签名（`s`/`i`/`cum`）与纯 Dart RSA 加密，支持直连短信、账号密码、`-1005` 图形验证码、`-1007` 登录保护短信、`errurl` 安全验证 `alt` 解析及 `gsid` 6 小时静默换新四域 Cookie |
| `cached_page.dart` | `CachedPage<T>` `CachedValue<T>` `CachePolicy` `readRawCached` `decodeStored` | **全部磁盘页面/对象缓存的唯一落点**（`feed`、`comments-*`、`profile`、`notify-*`、`conversations-*` 均走这里，`api_*.dart` 不再直接读写 `PageCache`）。读写统一走 `Session.cacheScope`；`read()` 把「存的东西解析不出来」当成没有缓存——让页面显示骨架屏再问一次，而不是在还没发请求时就显示「加载失败」。键里**不含账号**，`PageCache` 会自己加在前面。`detacher` / `attach` 是拆成两半的 `accept`：前一半在解码回包的 isolate 上解析并编码第一页，后一半回到 UI isolate 把编码好的文本交给 `PageCache.writeText`；`readDetached` 是不阻塞的 `read` |
| `page_cache.dart` | `PageCache.instance` | 磁盘缓存若干列表的第一页原始 JSON（按账号隔离）：首屏常驻键（`feed`/`profile`/`notify-*`/`conversations-*`）启动时预加载入内存；高基数动态键（`comments-*`、`longtext-*`）按需懒读并按 LRU 限制内存与磁盘最多保留 80 份，避免冷启动和存储随浏览量无限膨胀。`readText` 异步读出存的文本（动态键不在内存时走异步文件读），`writeText` 收已经在别处编码好的 JSON |
| `image_cache.dart` | `InfImageCache.instance` `InfImageCache.manager` `CachedPicture` `doomed` | 唯一的图片磁盘缓存（`cache/libCachedImageData/`，沿用旧版本的目录名所以升级不丢文件）。用 `Config` 把 `flutter_cache_manager` 自带的「按条数 + 只删一天前的」回收架空（它对当天下载的文件永远不生效，缓存因此无上限），改由 `sweep()` 按字节从最久没看过的开始删到上限的 90%：启动、回到前台、预取队列跑空时各一次，5 分钟内不重复；未超额时不碰数据库。上限是 `Prefs.imageCacheLimit`。**表情图片（`EmojiStore.urls`）永不回收**，见 `doomed` 的 `keep` 参数。`size()` 给设置页读数，`clear()` 只清微博图片、留下表情。`doomed` 是纯函数，有测试 |
| `temp_files.dart` | `TempFiles` `DraftFiles` `CoverFiles` | 用完就该消失的文件。`TempFiles`：存图/分享/视频下载/长图/私信发图的副本都写在 `cache/inf-temp/`，用完当场 `delete`，`sweep()` 在启动时删掉超过 24 小时的，并清理旧版本直接丢在 cache 根目录的 `INF-*` / `inf-long-*` / `chat-*`。`DraftFiles`：草稿图片在 `documents/drafts/`（草稿要活过系统清缓存），发送、删稿、从微博里移除图片时删对应文件，`sweep()` 按草稿列表删孤儿。`CoverFiles`：本机自定义个人封面存在 `documents/covers/`（与草稿分目录，清缓存与草稿清理不会删它），更换时删旧图，`sweep()` 按 `Prefs.customCovers` 删孤儿 |
| `prefs.dart` | `Prefs.instance` `AccentTheme` `VisualStyle` `DarkTone` `LiquidTier` `HapticLevel` `ImagePreload` `ImageCacheLimit` `PageMotion` `MotionSpeed` `HomeTab` `FabScope` `FabAction` `RailAlign` `UpdateChannel` `normalizeNavTabs` `normalizeHomeTabs` `normalizeHomeTopActions` `applyOrderAndHidden` | SharedPreferences 封装：外观、深色质感（`darkTone`：纯黑 / 深邃 / 柔灰，默认深邃）、液态玻璃档位（`liquidTier`：标准 / 极致，默认标准）、页面动效（`pageMotion`：展开 / 推入，默认推入）、动效速度（`motionSpeed`：舒缓 / 标准 / 稍快 / 极速，默认标准 1.2×，稍快 1.0×）、触感档位、搜索历史、草稿、浏览记录、首页来源、推荐频道、热搜榜单顺序（`hotBoards`）、首页第三栏上次看的是热搜还是榜单（`hotSection`，默认热搜）、微博热搜上次看的榜单（`hotBoard`，默认我的热搜）、热门榜单上次看的子榜（`hotRankTab`，默认小时榜）、同城用的城市（`cityChoice`，`CityChoice` 的 JSON；写同一个城市不触发通知，因为写它就会丢掉同城榜，各处重复写会变成循环）、本机屏蔽名单（`blockedUsers`/`isBlocked`，内存缓存 `blockedIds` 避免列表热路径反复 JSON 解码；信息流和 `PagedStatusList` 跳过，用户主页不跳过）、表情、图片缓存上限（`imageCacheLimit`：200 MB / 500 MB / 1 GB / 2 GB / 不清理，默认 500 MB）、界面布局自定义（底栏/侧栏 `navTabs` / `defaultNavTab` / `railAlign` / `railPositionY` / `railDragEnabled` / `railComposePinnedBottom`、首页顶栏 `homeTabs` / `defaultHomeTab` / `homeTopActions`，顶栏与底栏共用 `InfNavDest` 选项池、悬浮按钮 `fabScope` / `fabAction`、关注分组与推荐频道本地排序/隐藏 `feedSourceOrder` / `hiddenFeedSources` / `recommendChannelOrder` / `hiddenRecommendChannels`）。局部列表主题拆出独立 `blockedNotifier` / `hotBoardsNotifier` / `cityNotifier` / `draftsNotifier` / `viewedNotifier` / `coverNotifier` / `navNotifier` / `homeLayoutNotifier` / `feedSourcesPrefsNotifier` / `recommendChannelsPrefsNotifier` / `searchChannelsPrefsNotifier`，局部写入不再触发全局重建。视频相关的三个：`inlineVideo`（信息流内联播放，默认关）、`videoMiniX` / `videoMiniY`（浮动小窗吸附在哪一侧、多高）、`videoPositions`（续播位置，按去掉查询串的地址记，最多 200 条） |
| `emoji.dart` | `EmojiStore.instance` `urls` | 表情短码 → 图片 URL，从接口返回中学习并持久化到 `Prefs.emojis`。**映射存在 SharedPreferences 里，不是缓存文件**，`init()` 是替换而不是累加；`urls` 给 `InfImageCache` 用来把这批图片排除在字节回收之外 |
| `image_url.dart` | `sanitizeImageUrl` `secureUrl` `signedUrlExpired` `sinaimgSized` `avatarLarge` `weiboImageHeaders` | `avatarLarge` 把头像 `crop.x.y.w.h.<尺寸>` 的尺寸换成 1024（签名不覆盖这一段）、`orj480` 之类换成 `large`，主页点头像看大图用；`signedUrlExpired` 判断视频 CDN 地址的 `Expires` 是否已过；图片 URL 规范化、http→https、sinaimg 尺寸替换、防盗链请求头（Referer 只发给微博自己的域名：sinaimg、weibo.com / weibo.cn、weibocdn 的视频与播客 CDN —— 后者先查来源再查 `ssig`，不带来源直接 403 `00068`；B 站等图床带了会 403）。不含 Widget，状态层也可以用 |
| `links.dart` | `linkTargetOf` `LinkTarget` `linkKindOf` `linkKindLabel` `expandShortLink` `unwrapWeiboRedirect` `weiboAppBrowserUrl` `appNameOf` `siteNameOf` `linkInText` | 链接归类：任意 http(s) / `sinaweibo://` 地址 → 微博（含 `share.api.weibo.cn/share/<id>.html`）、用户（含 `p/100505<uid>`）、话题（含 `huati.weibo.com/k/`、`s.weibo.com`/`m.s.weibo.com` 话题）、搜索（`SearchTarget`：`s.weibo.com/weibo?q=` 非话题关键词）、超话、直播、t.cn 短链、网页、仅客户端可开（`ClientPageTarget`：m.weibo.cn 的 wbox 小程序页、文章专栏 `a/hot/<cid>_1.html` / `p/232718<cid>`，网页版只显示「打开微博客户端体验」，兜底页经 `sinaweibo://browser?url=` 交给微博客户端）；`appNameOf` / `siteNameOf` 给网页想唤起的 App 和卡片站点起名；`linkInText` 从一段粘贴文字里找出链接；`linkKindOf` 按地址和 `timeline_card_small_*` 图标判断位置/超话/投票/抽奖/群聊/音频（网易云、QQ 音乐、喜马拉雅、小宇宙等）等。纯逻辑，有测试 |

### 3.3 `lib/core/` —— 状态与服务（L2）

| 文件 | 主要符号 | 职责 |
|---|---|---|
| `paging.dart` | `PagingController<T>` | 通用游标分页：首屏 `seed`（缓存）、`refresh`（返回是否成功，首屏回包若撞上整页转场动画则经 `RouteTransitionGate` 等转场落定再上屏）、`loadMore`、`retryMore`（底部的「加载失败，点此重试」调这个）、去重、`fresh` 新增项标记、`onScroll` 触底加载。**一页失败后滚动不会再自动重试**：`onScroll` 每帧都会来，留在底部的列表会一直重复同一个请求，微博那边的回应是「操作频繁」 |
| `message_sender.dart` | `MessageSender.text` `MessageSender.image` `MessageSender.video` | 发私信的唯一入口：单聊/群聊的选择、图片与群聊视频（走 `GroupChatApi` 分片上传）的上传+发送、进度回调、失败文案、临时文件删除都在这里。聊天页和分享面板原本各调一套 `sendMessage`/`sendGroupMessage`/`uploadChatImage`/`sendChatImage` |
| `status_store.dart` | `StatusStore.instance` | 微博点赞、收藏和评论点赞状态的唯一来源（乐观更新 + 失败回滚；评论点赞走 `api/likes/update\|destroy` `type=comment`，和网页版一致——注意 `DEVLOG.md` 记着这个接口对该账号会返回 errno 20000，网页版自己也失败，那是账号侧的限制不是代码问题）。**评论数和转发数也走这里**：`addComment` / `addRepost` 记的是「服务器给的基线 + 本机增量」，同一篇微博在信息流、详情、搜索结果里的每一份副本读 `apply` 都是同一个数，服务器那份已经算进去时也不会重复加。点赞计数同样记基线+增量，所以详情页取回来的新计数不会被本机按下时记下的绝对数盖回去。长微博全文缓存（`longText` 同一 id 只请求一次、先异步读 `PageCache` 再走网络、记最近 50 条、失败不记；`longTextNow` 只读内存，不在 UI 线程碰磁盘），浏览记录写入，`feedRevision`。`replaceEdited` 存本机刚保存的编辑：整条替换而不是合并（把微博改短正是编辑的目的），并忘掉编辑前的全文缓存，否则下一次进详情页会把旧全文盖回去。**`apply` 的底稿从 `Entities` 取**，`remember(..., notify:)` 写入并在异步更新时按 id 唤醒订阅卡片；`of([ids])` 用无泄漏 `_ScopedListenable` 直接挂接回调并在组件卸载时自动摘除；退出/换号时经 `Session.registerAccountReset` 清空本账号状态 |
| `entities.dart` | `Entities.instance` | **同一条微博只有一份**：列表解析出的旧副本和详情页取回的新副本不会再各画各的。`put` 是**合并**语义——带更少字段的回答不会抹掉已经存下的东西（更短的正文不会替换全文，没有图片不会清空图片），计数则永远取最新那份；**唯一的例外是编辑**：`edit_count` 变大时新正文就是权威（改短也算），否则一篇被改短的微博会在每张重新解析的卡片上变回原来的长文。`replace` 不合并，只给本机刚做完的编辑用；同一个回答重复 `put` 返回同一个对象，调用方可以据此跳过重建。LRU 保留最近 200 条，重复 `put` 会把该条移到队尾；`editCount` 只增不减（比它更旧的回答不会把「已编辑」擦掉）。**只做 `Status`**：`User` 和 `Comment` 有意不做——关注状态归 `RelationStore`，评论的三个可变字段（点赞、已删除、回复数）各有归属，且没有任何一侧会把它们答成更差的样子，再加一层合并只是多一张表和一套淘汰规则 |
| `comment_store.dart` | `CommentStore.instance` `send` | 评论和回复的**唯一发送入口**，以及「刚发出、服务器还没返回」的那几条评论。`send()` 负责上传图片、按 `rootId` / `replyToId` 调接口（`cid` 是所在线程、`reply` 是被回复的那条，两者只在回复「回复」时不同）、失败文案（含「发图片评论需要权限」的说明），成功后才动 Store。发出去的评论进 `pendingFor(statusId)`，详情页把它画在列表顶部标「发送中…」；`settle(statusId, loaded: …)` 只清掉刷新结果里**确实出现**的那条（热度序第一页常常不含刚发的评论，清空会让读者刚写的字消失），超过 10 分钟的陈旧副本也清 |
| `error_text.dart` | `friendlyError` `ErrorView` | 所有列表和详情的失败表现。文案和「要不要给重试」都由 `failure.dart` 的 `Failure` 决定：网络断了给重试，未登录给「去登录」，风控/拒绝/解析漂移就只说原因——给一个按下必然同样失败的按钮比不给更糟。别处不要再拼 `error.toString()` |
| `failure.dart` | `Failure` `NetworkFailure` `AuthFailure` `RiskControlFailure` `ParseDriftFailure` `BusinessFailure` | **一次请求失败意味着什么，只在这里判定**。`Failure.from(error)` 把任何东西分成五类，`retryable` 回答「再发一次有没有用」。之前这个问题被回答了三次：`error_text.dart` 和 `api_writes.dart` 各判一次 `code == 20000`，`comment_store.dart` 判一次 `message.contains('图片上传失败')`。`ApiException` 保留（五十多个抛出点），`kind` 字段让传输层把「没连上」「答案读不懂」直接标出来，不必再从文案倒推 |
| `relation_store.dart` | `RelationStore.instance` | 关注与屏蔽的唯一来源。关注状态记「本会话改过什么」，没改过就用服务器答案，所以搜索结果和用户主页里同一个人看到的是同一个状态（以前各存一份，互相不知道）。屏蔽是 INF 本机的、不告诉微博；一键拉黑是微博那边的，两者放一起因为用户页同时提供 |
| `super_topic_store.dart` | `SuperTopicStore.instance` | 超话每日签到、关注与本地「置顶常用超话」的共享仓库。因 `m.weibo.cn` 关注的超话列表不返回当日签到状态，此处按北京时间自然日持久化当日已签超话与置顶列表，在 `SuperTopicsPage` 与 `SuperTopicDetailPage` 间实时同步，并后台用轻量的 `chaohua/page/extend?show_recommend=0` 补齐未知条目的真实签到状态 |
| `weibo_json.dart` | `asMap` `textOf` `intOf` `countOf` `parseWeiboResult` … | 从微博 JSON 里取一个标量的全部宽容处理：同一个字段一次是数字一次是字符串、`"1"` 当布尔、`"12.3万"` 当计数。**只有这一处**做这种宽容，解析器只拿 `String?` 或 0，不做 cast |
| `weibo_time.dart` | `parseWeiboTime` `relativeTime` `compactCount` `calendarTimeRangeSeconds` | 时间的解析与显示。微博至少给五种形状（epoch、ISO、`3分钟前`、`今天 10:05`、`Thu Nov 19 10:00:00 +0800 2026`），只在这里认；格式化也放旁边，因为看列表出问题时两个是一起读的。`calendarTimeRangeSeconds` 把两个本地日历日（都含当天）换成按时间搜索要的 `starttime`/`endtime` Unix 秒 |
| `weibo_html.dart` | `weiboHtmlToRichText` `weiboHtmlToText` `decodeHtmlEntities` `voiceStub` `mediaFromPicId` `pictureIdsOf` | 正文 HTML 进、纯文字加链接出。每个 `<a>` 是人、话题、地名、超话还是视频在这里判定一次，顺带给出占位的地址。`mediaFromPicId` 从裸 `pic_id` 拼出图片地址；`pictureIdsOf` 反过来从图片地址取回 `pid`（编辑要把现有图片按 id 送回，否则微博会当成删图） |
| `group_chat_api.dart` | `GroupChatApi.instance` | 群聊后端 `api.weibo.com/webim/*`、`upload.api.weibo.com/2/mss/*`、`up.video.weibocdn.com/2/multimedia/upload.json`。统一带 `source=209678993` 与 weibo.com Cookie，负责群资料与全量群成员（`query_group.json?query_all_member=1`）、群公告读写与清空（`send_bulletin` / `delete_bulletin`）、含图片/实况/GIF/视频/`url_objects` 的群消息列表（`groupchat/query_messages.json`）、附件元数据（`meta_query.json`）、群聊发图（`uploadx.json`）和分片发视频（`init` → 分片上传 → 查首帧 → `send_message`）。因为域名、Cookie、错误形状都与 m.weibo.cn 不同，独立成类 |
| `weibo_com_session.dart` | `WeiboComSession.instance` | 从 `Session` 的 `CookieVault` 同步读取 weibo.com 的 Cookie 与配对 XSRF 令牌（不阻塞于原生 `CookieManager` IPC） |
| `unread_monitor.dart` | `UnreadMonitor.instance` | 未读数。两分钟一次轮询，页面要说「读者正要看」用 `refresh(immediately: true)`。**刷新的节流在它内部**：普通请求至少间隔 30 秒，`immediately` 至少间隔 5 秒（同一次点击里 shell 和 tab 都会来，不该发两个请求）；`shouldAsk` / `sameCounts` 是公开的纯函数，有测试。`force` 参数以前根本没被读，弹跳标签页会一次一下 |
| `image_prefetch.dart` | `ImagePrefetcher.instance` | 列表图片预取，按 `ImagePreload` 偏好和计费网络判断。取的是列表实际绘制的 `thumbnailUrl`（不是原图——原图每张几 MB，九宫格每屏就是十几 MB，这也是缓存涨得最快的来源）；原图在点开时才下。每预取完一张调一次 `InfImageCache.sweep`（内部限流），预取期间是缓存涨得最快的时段 |
| `haptics.dart` | `Haptic` 枚举 `HapticThreshold` | 触感反馈词汇表，所有震动都走这里 |
| `shell_tabs.dart` | `currentShellTab` `ShellTabAware` `shellBarsVisible` `showShellBars` | 底栏当前 Tab（按 `InfNavDest` 标识）；Tab 页用 mixin 的 `onTabShown` 代替生命周期；`shellBarsVisible` 由 `RootShell` 按滚动写入，底栏和各 Tab 顶栏一起跟随，页面只能 `showShellBars()` 叫回、不能隐藏 |
| `system_bars.dart` | `SystemBars.instance` | 全屏页隐藏系统栏期间，把 App 的 `MediaQuery` padding / viewPadding 保持在打开前的值：否则状态栏一藏，所有按它算的顶栏、列表留白和详情页头都会跟着上移，关掉大图再掉回来。图片查看器在 `openImage` 里锁、返回动画一开始就恢复系统栏、路由结束后释放 |
| `hot_search_store.dart` | `HotSearchStore.instance` | 榜单与热门榜单的单例（按 `HotBoard` 分别缓存热搜 / 我的 / 文娱 / 社会 / 科技 / 生活 / 体育 / ACG / 同城）：首页第三栏、搜索页、热搜/话题详情页共用，2 分钟内不重复请求；`lookup()` 按词找回榜单条目（排名、热度、标签，先查热搜榜）。同城会带上 `Prefs.cityChoice`，并且监听 `cityNotifier`：换了城市就把同城那份丢掉，下一次看到必然是新城；同一时间只留一个在途请求，城市换掉后回来的旧答案按代号丢弃。`mine` 在 weibo.com 未登录时直接给出 `needsLogin` 与「登录后查看我的热搜」，不去问一个只能以解析错误告终的接口 |
| `playback.dart` | `Playback.instance` | **同一时间只有一个东西出声**：信息流里的语音卡片、视频、全屏播放页和浮动小窗谁也看不见谁，各自在开始播放时 `claim`，前一个被暂停。登记的是「怎么让自己安静」的回调，按对象身份认人，所以一个 widget state 注册自己、走的时候 `release` 就行；这里不认识视频也不认识音频 |
| `video_session.dart` | `VideoSession.instance` `VideoClip` `VideoStage` `resumePointOf` | **全屏页之外那一个播放器的归属**。`VideoStage.inline` 是信息流卡片里就地播放（`playInline`／`stopInline`），`mini` 是浮动小窗（`adopt` 由全屏页移交），两者都从这里取播放器和进度；全屏页打开同一条视频时 `takeForPage` 把播放器接回去，所以缩小再放大不重新起播、不回到 0 秒。位置续存（5 秒一次、退出时一次）也在这里，`resumePointOf` 是纯函数：15 秒以内、看到结尾、开头 3 秒内都不记。`_changed()` 在帧内（页面 `initState` 接管、卡片被卸载）时推迟到帧后再通知，否则就是 build 期间 setState |
| `update_check.dart` | `UpdateChecker.instance` `AppRelease` `compareVersions` `tagFromLatestRedirect` `parseReleaseFeed` `apkUrlForTag` `normalizeMirrorPrefix` `wrapGithubUrl` `mirrorPrefixFor` `updateChannelLabel` | 应用内检查更新（接 GitHub Releases，不用受 IP 限流的 `api.github.com`）：可选直连、内置镜像（`gh-proxy.com` / `gh.geekertao.top` / `gh.monlor.com`）或自定义代理前缀；默认开启启动后每 24 小时静默检查（发现新版本由 `app.dart` 弹窗提示）；优先 `HEAD /releases/latest` 读 302 `Location` 尾段（405 回退 `GET`），若镜像不转发 tag 跳转则回退拉 `releases.atom`（同时拿到更新说明、`build` 与 `.apk` 专属 `sha256`，避开排在前面的 `.hap` 校验值）。Android 流式写入 `TempFiles` 的 `.part` 临时文件并边下边算 `sha256`，校验通过后原子重命名并复用已下好的安装包；支持随时取消 |

### 3.4 `lib/core/` —— UI 基础（L3）

| 文件 | 主要符号 | 职责 |
|---|---|---|
| `theme.dart` | `infTheme` `accentColor` | 构造 `ThemeData`（含深色模式三档 `DarkTone` 六阶容器色板）与 `PageTransitionsTheme`（安卓和鸿蒙均走无透明度的水平推入 `_InfSlidePageTransitionsBuilder`，避免 `Opacity` 破坏液态玻璃 `BackdropFilterLayer`，不用预测性返回；滑入/滑出页包 `RepaintBoundary` 并对移动中的路由启用 `GlassQuiet`，避免推入期间两页液态玻璃同时重绘重折射，底页保持不动以免返回落定时整页重建）。Linux 上把 Material 默认的 Roboto 换成系统 `Noto Sans`（拉丁）+ `Noto Sans CJK SC` 回退（中文），不随包字体、不改渲染器；Android/鸿蒙仍用 Roboto；提示条文字也跟随这套 textTheme |
| `chrome.dart` | `InfChrome` `ClassicChrome` `GlassChrome` `LiquidChrome` | 三种风格分开实现的界面外壳：顶栏背景、页面底色、底部输入栏 `edgePanel`、悬浮控件 `floatingPanel`、输入面板 `typingSheet`、操作面板、小块底色 `fill`、圆形悬浮按钮 `floatingButton`（发微博）、悬浮胶囊 `floatingCapsule`（信息流「N 条新微博」）、提示条 `snackBar`、顶栏返回键 `actionIconTheme`（进 `theme.dart`）、顶栏右侧按钮组 `barActions`、顶栏下的分区标签 `barTabs`（通知、私信）。页面只调 `InfChrome.of(context)`，不自己判断风格；经典实现全部不透明，模糊和半透明只出现在 `GlassChrome` / `LiquidChrome`。`LiquidChrome` 的悬浮控件用 `liquid_glass_widgets`：悬浮面板是 `GlassContainer`，操作面板是 `GlassSheet`，发微博是玻璃 + **主色图标**的 56 `GlassButton`（底色 `floatingButtonTint` 随「通透度」在 0.32–0.10 之间变），「N 条新微博」胶囊是玻璃 + 主色文字（`floatingCapsuleInk`），提示条是深色 0.78 的 `GlassContainer`；顶栏背景、底部输入栏 `edgePanel` 和页面底色都是纯页面色（不加光晕、不渐隐、不模糊），**极致档例外**：顶栏在内容滚上来时显出柔和的顶部渐隐底色幕（`_LiquidBarFrost`，不叠加全宽 `BackdropFilter`，避免在液态返回键与胶囊背后双重模糊和逐帧重算滤镜）；顶栏上的玻璃只有三处：40 的圆形返回 / 关闭键、右侧按钮收进一个玻璃胶囊、通知和私信的分区标签是 38 高的玻璃胶囊，输入面板 `typingSheet` 沿用毛玻璃的实心面板。微博菜单的面板材质由 `InfChrome.statusMenuSurface` 给（`GlassContainer` 按档位；**不用 `backerColor`**——它是裁到 shape 的不透明垫层，过渡时每帧重裁会露黑底） |
| `look.dart` | `InfLook`（ThemeExtension） `GlassSurface` `GlassBarBackground` `GlassSheet` `lookBarBackground` | 经典 / 毛玻璃风格。控件用 `InfLook.of(context)` 读取，不直接读 `Prefs`。玻璃分三档：静止的顶栏是浅乳白薄霜加细线，内容滑入下方后全霜；悬浮控件（底栏、热搜榜切换胶囊）全霜并用 `lifted` 投影；输入用的面板（评论框）不用玻璃。模糊一律走 `FadeSafeBackdrop`。液态玻璃在这里存三个滑块值 `refraction` / `liquidClarity` / `liquidShine`（默认都是 0.5）和档位 `liquidTier`，换算成玻璃参数在 `liquid_glass.dart`；`liquidUltra` 是「液态玻璃 + 极致档」的合取，控件问它或下面的 `glassQualityOf` / `glassIsPremium`，不自己判档 |
| `liquid_glass.dart` | `liquidGlassTheme` `LiquidGlassTheme` `InfGlassQuality` `GlassMerge` `glassQualityOf` `glassIsPremium` | 液态玻璃用 pub 包 `liquid_glass_widgets`（iOS 26 风格的现成控件，不自己写着色器；vendored 在 `third_party/`，本地改动见那里的 `PATCHES.md`）。`main.dart` 里 `LiquidGlassWidgets.initialize()` 预载着色器，`wrap(brightnessResolver: Theme.maybeBrightnessOf)` 让玻璃跟随应用的深浅色。**两档**（`LiquidTier`）：标准走轻量 shader，极致走完整 3D bevel、相邻玻璃融合、顶栏磨砂。分档靠 `InfGlassQuality` 给 `GlassAdaptiveScope` 的 ceiling，而不是逐个传 `quality:`——`resolveQuality` 的最后一步按 ceiling 裁剪，所以一处改全应用生效；但 ceiling 只能压低不能抬高（`GlassButton` 的 fallback 是 `standard`），所以需要 bevel 的表面显式用 `glassQualityOf`。极致档用 `onDiagnostic` 而非 `onQualityChanged` 判断降档，只对 `warmupComplete` / `thermalDegradation` 提示（`staticProbe` 是引擎不支持，提示无用）；**降档是询问不是自动写偏好**：`InfGlassQuality` 是 `StatefulWidget`，`GlassAdaptiveScope` 自己仍会降档（拦不住），降档后弹一次确认框，拒绝则 `_generation++` 换 key 重建 scope 让新适配器重新从 `premium` 起步。开关切换时用 `GlassDuring(active:)` 把范围内玻璃压到 `standard`。`GlassMerge` 包 `AdaptiveLiquidGlassLayer(blendAmount: 14)`，成员 `useOwnLayer: false`，静止分开、按住长出脖子；`glassIsPremium` 同时问自适应 ceiling 和 `ImageFilter.isShaderFilterSupported`，与建层判断保持一致。`liquidGlassTheme` 把三个滑块换算成 `GlassThemeSettings`，三者都在 0.5 时正好是包里的 `ios27Light` / `ios27Dark`：折射 → 厚度 12–52、折射率 1.1–1.38；通透度 → 玻璃底色透明度（浅 0.85→0.21、深 0.22→0.02）和磨砂 28→0；高光 → 边缘亮线 0–2 倍（极致档 2.4 倍）。用到包里控件的地方：`RootShell` 底栏 `GlassTabBar.bottom`（58 高；按下就把光斑移到手指下的那项，松手才真正切换页面）、横屏/平板侧边栏是同一个 `GlassTabBar.bottom` 套 `GlassVerticalBar` 变成竖向、详情页「转发 / 评论」和评论排序 `GlassSegmentedControl`、详情页底部写评论栏（极致档下三个玻璃件由 `GlassMerge` 合成一个面，按住会长出脖子）、`LiquidChrome` 各处、设置页预览。玻璃每帧都要重新折射下方内容，页面转场时下面的页面由 `CoveredSnapshot` 画成一张快照 |
| `link_preview.dart` | `LinkPreviews` `LinkPreview` | 链接预览：解开跳转和 t.cn，微博/用户/话题走接口并把解析到的 `Status` / `User` 原样带给卡片（`Status` 同时写入 `Entities`），也直接复用 webim `url_objects`（`ChatLinkMeta`）附带的微博/用户/网页信息；普通网页复用单个 `HttpClient` 读前 192 KB HTML 的 og:title / description / image；微博自家网页不抓（未登录只会拿到登录页），登录墙标题丢掉；按地址 LRU 缓存（上限 100），临时网络失败不缓存 |
| `fade_safe_backdrop.dart` | `FadeSafeBackdrop` `insideFade` | 合成时发现自己处在半透明的 `OpacityLayer` 或任何 `ImageFilterLayer` 里（切换底部标签、页面展开/推入的淡入淡出）就跳过模糊：否则背景模糊采样的是淡入层里的空白，整块玻璃变灰闪一下。`GlassSurface` 用它（液态玻璃的控件自带折射，不经过这里）；新加的模糊不要直接用 `BackdropFilter` |
| `motion.dart` | `InfMotion` `InfScrollBehavior` `InfFlingPhysics` `RouteTransitionGate` `showInfSheet` `showActionSheet` `afterFrame` | `InfScrollBehavior` 挂在 `MaterialApp.scrollBehavior`：Android / 鸿蒙的 clamping 惯性摩擦从 0.015 降到 0.0125（`InfFlingPhysics`，甩一下多走约 14%），iOS 不变；所有时长（按 `InfMotion.speedFactor` 全局缩放，并提供 `scale` / `scaleStyle`）和曲线常量；`RouteTransitionGate` 跟踪活跃整页转场，让提前到的回包避开动画窗口。它在转场落定的**下一帧**才放行：落定那一帧是 `CoveredSnapshot` 给玻璃恢复磨砂的那一帧，等着上屏的数据不和它挤在同一帧；底部面板和操作菜单 |
| `container_route.dart` | `ContainerOrigin` `ContainerTransformRoute` | 「展开」动效：页面从点到的控件放大展开（卡片 → 详情对齐正文、楼中楼回复框 → 评论详情、按钮 → 编辑页），没有控件时从手指按下处（`ContainerOrigin.atTouch`）展开；含返回手势驱动。手机上卡片用对齐版（卡片内容和详情正文对齐着放大），`containerAlignProfile(t)` 给出那一刻的透明度与位移（不叠全屏 `ImageFiltered` 高斯模糊，避免高分 120 Hz 屏每帧额外消耗数毫秒 GPU 填充）：整页和下面的真卡片交叉淡入淡出（路由没有遮挡层，半透明的页面露出的就是原卡片，所以收尾时不会出现「详情内容缩在卡片框里、再跳成卡片」），淡出用的 `t` 段贴近卡片一端，淡变期间页面停在卡片上方不动；平板/侧栏布局信息流列和全屏详情宽度不一样，对不齐，所以只做形状缩放 + 页面淡入，外沿用无模糊多层半透明细描边光晕（`_ShadowPainter`）替代 `MaskFilter.blur`。对齐只用于打开：页面稳定过之后的返回（按键或手势）一律按不对齐的方式缩回卡片并淡出，本条和转发原博返回一致；返回用 400ms `easeInOutCubic`（打开曲线翻转后几乎全部位移挤在开头 100ms，页面像是瞬间消失） |
| `layout.dart` | `WindowClass` `InfLayout` `contentGutter` `ContentColumn` `ContentBar` `ContentArea` `ShellLayout` | 平板适配：按窗口宽度分紧凑（< 600）/ 中等（600–840）/ 宽屏（≥ 840），叠加设置里的「设备布局」（自动 / 手机 / 平板）。非紧凑时外壳换成侧边栏，内容限宽 `kContentMaxWidth` 居中 |
| `pane.dart` | `DetailPane` `PaneSelected` | 宽屏双栏：首页、通知、私信左边列表、右边独立 Navigator（淡入淡出，空态「选择一条…」）。从列表打开替换右栏，从右栏里打开压栈；返回先退右栏，空了再交给外壳。`PaneSelected` 按 pane key 高亮左栏当前条目。窗口缩到中等时外壳不再构建它，右栏直接关闭 |
| `share.dart` | `statusLink` `shareText` `statusReportLink` `userReportLink` 等 | 分享文案与链接；微博（`type=1`）和用户（`type=3`）的举报页地址 |
| `media_save.dart` | `saveImagesToGallery` `exportImage` `exportName` `imageTypeOfBytes` | 存图：从图片缓存导出原图（按文件头认 png/gif/webp/jpg），逐张存进相册，实况照片走 `Native.saveMotionPhoto`（合成 Motion Photo；vivo 相册不读 XMP，只认 MediaStore 里它独有的 `live_photo` 列，原生侧存完再写上这一列，别的厂商没有这列、写入被拒就算了；合成失败才存静态图，`saveAllMessage` 会说明几张是实况、几张只存了静态图；菜单文字 `saveAllLabel` 标出含几张实况）；查看器和微博长按菜单、详情页「保存全部」共用 |
| `video_surface.dart` | `preferredVideoView` `startVideo` `VideoCover` | 视频画在什么上面。`startVideo` 先走纹理，起不来就换 SurfaceView（`VideoViewType.platformView`）重建，并记进 `Prefs.videoSurfaceView`（华为海思解码器在纹理的 ImageReader 上分配不了缓冲区），之后这台设备都用 SurfaceView；`VideoCover` 按封面同样的裁剪把画面填满给定的框，信息流内联播放和浮动小窗共用。**放在 core 而不是 `features/media/`**：小窗和卡片都要建播放器，而 core 不能 import features |

### 3.5 `lib/core/widgets/` —— 通用控件（L3）

| 文件 | 主要符号 | 用途 |
|---|---|---|
| `status_card.dart` | `StatusCard` | 信息流微博卡片的本体（头部、正文、操作栏；头部 IP 不被来源挤掉；正文里「…的微博视频」链接直接播放本条视频；长微博点「全文」在当前页就地展开并切为「收起」）。卡片是页面展开的共享元素；长按/点 `⋯` 弹菜单见下面三个 `status_*` 文件。正文下显示 `AudioCard` 和 `VoteCard`；自己发的微博头部右侧显示可见范围标签（点击可修改）；`edit_count > 0` 时头部时间后面跟「已编辑」。**卡片自带的东西不在这个文件里了**：文章卡、链接卡（含生日/奖牌横幅）、转发引用块和 `StatusExpandToggle` 在 `status_card_blocks.dart`，投票卡在 `vote_card.dart`，接线由 `status_card_host.dart` 一次给全 |
| `status_card_blocks.dart` | `ArticleCard` `LinkCardView` `CollapsibleStatusText` `StatusExpandToggle` `StatusRepostBlock` `openStatusCard` | 卡片正文下面可能出现的几样东西。原来都在 `status_card.dart` 里，770 行混着四种东西；`CollapsibleStatusText` 负责长微博向下展开、并从顶部向底部收起（同步回退滚动位置锁住「收起 / 全文」按钮，`above` 反向增长的 sliver 自动保持底边不动）；`StatusExpandToggle` 给主微博和转发引用块共用「全文 / 收起」就地展开；`StatusRepostBlock` 为被截断的原微博也提供「全文 / 收起」（首页和详情页均支持，长图 `interactive: false` 不画），并内嵌 `VoteCard`；`openStatusCard` 是「点卡片」的补地址逻辑（横幅或无地址先问 `cardUrl`，再不行打开兜底页） |
| `vote_card.dart` | `VoteCard` `voteRemainingText` | 互动投票卡片（主微博与转发引用块共用）：支持单选/多选、文字与图片选项、按 `choice_count` 折叠展开、提交与撤回投票（weibo.com `statuses/setVote` / `cancelVote`），并对 m.weibo.cn 仅带 `is_vote: 1` 的微博懒加载投票详情 |
| `status_actions.dart` | `StatusAction` `statusActions` `modifyStatusVisibility` `applyStatusVisibility` `confirmDeleteStatus` `saveAllImages` `confirmBlockUser` | 一条微博能做什么：纯数据（可选 `icon` / `label` / `detail` / `run` / `returns` / `destructive` / `startsGroup` / `checked` / `enabled` / `subActions`）+ `statusActions()`。**顺序、分组、文案、危险项判定只在这里决定一次**，三种风格共用同一份。`saveAllImages` 存全部图（卡片和菜单共用），`confirmBlockUser` 是 INF 本机的屏蔽确认框（用户主页菜单也用）。自己的微博才有「编辑微博」「修改可见范围」（未置顶且非 `visibleType == 9` 时用 `subActions` 展开二级菜单，走 `applyStatusVisibility`；置顶或特殊范围及卡片头部点击仍走 `modifyStatusVisibility`；底层走 `weibo.com/ajax/statuses/modifyVisible`，好友圈映射为 `2`，由粉丝/好友圈转公开前二次确认）与「删除微博」（优先 `weibo.com/ajax/statuses/destroy`，回退 `m.weibo.cn/profile/delMyblog`），被编辑过的（`editCount > 0`）才有「查看编辑记录」。点「编辑微博」先问 `editCheck`（微博决定这条还能不能编辑、上限、广告），长微博先把全文取回来再开编辑器——卡片只有六行的截断，存回去就等于把微博改成那六行；带视频/音频/头条文章或图片认不出 `pid` 的微博直接说明要去官方客户端（INF 只送文字和原有图片，送不了的附件会丢） |
| `image_actions.dart` | `imageActions` | 大图页长按能做什么，和 `statusActions` 一样是纯数据（`save` / `saveAll` / `onShare` / `original`）。**不可用的行仍然保留**（如「查看原图」在已是原图时），只是 `run` 为 null 并显示原因——删掉它会让上面的行位置变化，而手指还停在上面 |
| `status_menu_geometry.dart` | `StatusMenuGeometry` `contentRevealAt` `contentBlurAt` `sourceOpacityAt` `sourceBlurAt` `presence` | 菜单的落点与行程，纯几何。三个工厂：`centred`（长按卡片，落屏幕中间，高也限在安全区内）/ `atPointer`（评论长按，纵向跟手指）/ `anchored`（`⋯` 与切换器，挂按钮下方 6dp、远边对齐，放不下翻上方，两端留 8dp）。展开走残差修正弹簧（`InfMotion.popupOpenSpring` / `popupCornerSpring`），收起走 `easeInOutCubic`；`contentRevealAt` / `contentBlurAt` 驱动内部行淡入淡出与轻模糊；`sourceOpacityAt` / `sourceBlurAt` 驱动来源按钮快照在开合时的交叉淡入与轻模糊 |
| `status_menu_route.dart` | `StatusMenuRoute` `StatusMenuPlacement` `PopupCarriedPress` `showStatusMenu` `showGlassActions` `StatusMenuSurface` | 菜单的 route：负责弹簧行程、驻留、内部滚动、分组分割线、拖选高亮、悬停 400ms 展开多级堆叠子菜单（父卡缩小并内部压暗，点父卡或子菜单头部/返回键折回）、来源按钮快照绘制与返回；面板材质由 `InfChrome.statusMenuSurface` 给，展开驻留后包 `InfElasticPress` 提供果冻按压与拉出边缘回弹。无 `carriedPress` 时**松手不执行**（长按只打开，点某一行才执行，`completed` 后跑 `run`）；有 `carriedPress` 时支持按下即开并滑动松手选中。`showGlassActions` 接任意 `List<StatusAction>`，`showStatusMenu` 是微博特化版。**过渡不要用 `Opacity` 包 `route.surface`**：淡入淡出、模糊、压暗遮罩和快照都只加在内部内容上 |
| `elastic_press.dart` | `InfElasticPress` `InfElasticPressHandle` | 驻留后菜单的弹性果冻按压与拉出边缘橡皮筋回弹：纯 `Transform` 实现（不套 `OpacityLayer`，兼容液态玻璃），同时支持自身指针事件和外部 `InfElasticPressHandle`（由 `PopupCarriedPress` 转发）；`rubberBand` 为纯数学静态函数 |
| `popup_anchor.dart` | `InfPopupAnchor` `InfPopupAnchorState` `InfPopupValueText` | 锚点弹出器与值切换文字。`InfPopupAnchor` 在非滚动容器里按下即开 `StatusMenuRoute` 并通过 `PopupCarriedPress` 支持滑动松手选中（滚动容器内等 `kPressTimeout` 不抢滚动），默认在首帧后用 `RepaintBoundary.toImageSync` 截取源按钮快照并隐藏原按钮、在关闭/销毁时恢复显示并释放 `ui.Image`（`captureSource` 可关），供首页分组/热搜榜单切换、视频倍速和顶栏 `⋯` 使用；`InfPopupValueText` 用尺寸动画、交叉淡入与轻模糊切换文案 |
| `share_sheet.dart` | `showStatusShare` | 详情页分享：最近私信联系人头像（点一下把微博链接发进私信）+ 系统分享、复制链接、长图 |
| `hot_board_bar.dart` | `HotBoardChips` `HotRankChips` `CityBannerBar` `CityPrompt` `HotBoardLoginPrompt` `showHotBoardEditor` `shownBoard` `hotBoardTitle` | 热搜与榜单的切换条和同城的两块提示。`HotBoardChips`（长按拖动排序、+ 打开榜单管理：排序/移除/添加）和热门榜单的 `HotRankChips`（六个固定子榜）是同一套样式，`floating` 给玻璃风格下的悬浮胶囊用；首页第三栏与搜索页共用，顺序存 `Prefs.hotBoards`。`hotBoardTitle` 是编辑器和提示里写的榜单名（我的热搜 / 热搜榜 / 同城榜 / 文娱榜）。`CityBannerBar` 一行显示当前城市和「切换城市」，`CityPrompt` 是没有城市时的空态，两者都打开 `showCityPickerSheet` 并写 `Prefs.cityChoice`。面板 `frosted: false` |
| `city_picker_sheet.dart` | `showCityPickerSheet` `kWeiboCities` `searchWeiboCities` | 同城微博与同城热搜共用的城市选择面板：热门城市快捷项、按名称搜索的省市级表（`80086` + 行政区划码前四位）、可选的「重新定位」（`onLocate` 交给 `WeiboApi.locateCity`，失败留在面板里说明）。每次都是实心面板——要打字的地方不做磨砂 |
| `app_logo.dart` | `InfLogo` | 按启动图标路径画的两个渐变环，背景透明（长图左上角） |
| `paged_status_list.dart` | `PagedStatusList` | `PagingController<Status>` + `StatusCard` 的标准列表，带刷新、空态、错误、加载更多。`nested: true` 用于 `NestedScrollView` + 吸顶 Tab（配合 `SliverOverlapAbsorber`），`refreshable: false` 交给外层下拉刷新 |
| `hot_search_row.dart` | `HotSearchRow` `HotLabel` `rankColor` | 热搜榜单行（排名、新/热/沸标签、热度，`detailed` 时加分类与上榜时间） |
| `people_pager_list.dart` | `PeoplePagerList` | 分页用户列表 + 关注按钮 |
| `rich_text.dart` | `RichStatusText` `linkKindIcon` | 正文富文本：@提及、#话题#、链接、表情（`linkColor` 可换链接色，私信里自己发的气泡用）；链接用 `Status.links` 里微博给的文字和类型（地名、超话名、抽奖详情…）。`inlineImages` 为真时正文里指向图片的链接直接画成缩略图，图前后补换行让它独占一行（否则会贴在文字和表情后面） |
| `image_grid.dart` | `StatusImageGrid` `thumbnailUrl` | 九宫格，每格包 `ViewerHero`。单条视频的那一格是 `VideoSession` 的一个挂载点：设置里开了「信息流内联播放」就点一下当场播（`_InlineVideoCell`，滚出屏幕卸载时停），关着或关掉时照旧开播放页；多视频微博一律走播放页——方格里看视频没有意义 |
| `video_mini_window.dart` | `VideoMiniWindow` `videoMiniSpot` | 缩小后的浮动小窗：挂在 `app.dart` 的 `Stack` 里，所以在**所有路由之上**，开详情、翻设置都不影响它。拖动后松手吸附到更近的一边，位置（左右 + 上下比例）存 `Prefs`；点画面回全屏（`VideoSession.takeForPage` 交接播放器），左下角暂停／播放，右上角关闭，底边一条进度。`videoMiniSpot` 是纯几何（避开系统栏和外壳底栏），有测试 |
| `viewer_hero.dart` | `ViewerHero` `viewerHeroTags` | 所有能点开查看器的媒体（九宫格的图片与视频格、正文/评论里的图和「查看图片」）都用它当 Hero：原位置不再被 Hero 一直藏到关闭，只隐藏查看器当前所在那张（`ViewerHero.showing`，`openImage` 在 Hero 起飞之后的那个 post-frame 里设——查看器第一帧在台下布局，提前设会让原格子空一帧，就是打开图片时的闪动；翻页时改、关闭动画结束时清），左右滑过再拖回不会错位；`viewerHeroTags` 从点开的那个 tag 推出全部媒体（图片与视频）的逐页 tag |
| `audio_card.dart` | `AudioCard` `resolveAudioPlayback` | 语音微博和播客/音频卡片的播放条（`video_player` 播音频）：同一时间只播一条；进度条一直显示，播放前拖动就从那里开始；m.weibo.cn 的语音没有地址或地址没签名会被 CDN 拒绝，用 `audioClip`（优先登录态 weibo.com）换签名地址和语音转文字（没有地址的语音卡片一出现就去取），起播失败先走 `refreshMediaUrl`（`createCert` → `getSsigUrl`）续签，必要时重取微博再续签；语音转文字默认收两行 |
| `smart_image.dart` | `SmartImage` `weiboImageProvider` `isImageInMemory` | 带防盗链 Referer 的网络图片；带签名（`Expires`/`ssig`）的地址去掉查询串作 `cacheKey`，同一头像换了签名仍命中内存和磁盘缓存，显示过就不再淡入；液态玻璃极致下一律不淡入（和 `AppearIn` 一样，少一层每帧要合成的 OpacityLayer）；`Avatar` 64 以下统一按 192 解码，各页面共用一份 |
| `comment_sheet.dart` | `showCommentSheet` `CommentSheet` | 评论 / 回复面板的 UI，首页、详情、楼中楼、通知和 `PagedStatusList` 共用；统一走 `showSurfaceCard` 从底边弹出并收回到底边，两种风格下都是实心面板、底边方角贴合键盘或屏幕底边。去掉顶部标题行，回复时仅保留被回复评论引用行；`0/140` 计数放在输入框右下角；底部工具栏依次为「同时转发」（一级评论、回复评论、楼中楼均支持）、@（`frosted: false`）、#（`showTopicPicker`）、表情、图片与右侧发送按钮。**面板自己不发请求**：文字、图片和两个 id 都交给 `CommentStore.send`，失败文案也在那里。可带**一张图**，weibo.com 登录态下「同时转发」也支持带图 |
| `comment_tile.dart` | `CommentTile` `CommentHighlightFlash` `showCommentActions` `unlinkedPictures` | 一条评论，列表、楼中楼、通知共用。只认回调，不知道自己被哪个列表画着。用户名后并排绘制微博的 `comment_badge`（金粉/铁粉/钻粉等）；「博主」标识统一使用本地 `_AuthorBadge` 胶囊（当作者匹配 `postAuthorId` 或服务端带 `blogger` 标时均渲染该胶囊，并跳过 `blogger` 图片标），保证评论区、楼中楼内联预览与楼中楼详情页样式一致。`showCommentActions` 长按在手指纵向位置弹出「复制 / 回复 / 转发 / 点赞 / 投诉」五项操作（自己的评论不显示投诉），复制进入自由选词页 `CopyTextPage`。楼中楼的内联回复预览里，链接 / @ / 话题就是它们自己该打开的页面，只有点在空白处才进楼中楼。`awaitable: true` 是「本机刚发出、服务器还没返回」的那条：显示「刚刚」，不提供回复和点赞。`CommentHighlightFlash` 用于从通知直达时的高亮淡出提示 |
| `copy_text_page.dart` | `CopyTextPage` | 正文与评论的自由复制页：中间 `SelectableText` 可手动划选复制，底栏固定「复制全文」（有选区时额外显示「复制选中」）；长微博自动补全全文；经 `openCopyText` 打开 |
| `repost_tile.dart` | `RepostTile` | 转发列表里的一行：谁转的、什么时候、说了什么。刻意不是 `StatusCard`——转发里的图和卡片已经在上面那条微博里了 |
| `detail_bottom_bar.dart` | `DetailBottomBar` `DiscussionSwitch` `CommentSortBar` | 详情页与楼中楼底部的「写评论 / 转发 / 赞」三件套（液态玻璃极致档合成一个面，标准档三个独立玻璃）、转发/评论切换条、按热度/按时间条；三者均响应 `GlassQuiet`（转场开页时画 `quietGlassDecoration` 避免透明层下玻璃发黑） |
| `pager_tail.dart` | `PagerTail` | 分页列表的尾部：加载中转圈、失败给按钮、结束说「没有更多了」。以前六个列表各写一遍，其中一个的重试还调 `loadMore`（会被滚动再次触发）；现在只有这一个，重试走 `PagingController.retryMore`。它自己监听 pager，列表不必为了「开始加载下一页 / 加载失败」重建整排行 |
| `status_card_host.dart` | `buildStatusCard` `hiddenByBlock` | 一条微博卡片的**接线工厂**。四张列表（信息流、`PagedStatusList`、详情头、长图）原本各写十几行同样的回调，卡片加一个回调就要改四处。`interactive: false` 给长图用（那是在渲染，不该可点） |
| `surface_card_route.dart` | `showSurfaceCard` `SurfaceCardRoute` | 会打字的卡片（评论框、回复框）：默认从可用高度底边弹出并收回到底边；带底部评论栏的页面传入 `foldToAnchor: true` 与评论输入框 pill 锚点时，展开与关闭直接顺滑展开/折叠回评论输入框内。面板贴着**可用高度的底部**，所以键盘上来是抬起面板而不是盖住它；高度在布局里量出来再定位，表情键盘改变高度也落得准；面板本体放在 `AnimatedBuilder.child` 避免动画逐帧重建。测试见 `test/surface_card_test.dart` 和 `test/comment_panel_layout_test.dart` |
| `mention_picker.dart` | `showMentionPicker` `EmojiKeyboard` `EmojiKeyboardSlot` `EmojiPanel` | @ 用户选择器和表情面板，评论面板、编辑页、私信共用。`EmojiKeyboard` 管键盘与表情板的交接：`boardHeight` 是面板要占的高度（键盘让出多少，表情板就多高，逐帧跟着走，所以输入框一行不动），`insetFor` 给钉在屏幕底部的输入栏用（键盘高度 + 表情板高度，交接时总数不变），`boardVisible` 让表情板在交接回键盘的过程中继续画着 |
| `topic_picker.dart` | `showTopicPicker` `TopicPicker` | 话题选择器（面板 `frosted: false`）：按关键词问 `topicSuggestions`、列热门话题，也提供「自己输入」。返回值是**不带 `#` 的话题名**；`''` 表示调用方插入一对空的 `##` 并由用户自己手打，`null` 是取消 |
| `compose_options.dart` | `showVisibilityPicker` `showContentStatementPicker` `visibilityIcon` `ComposeOptionPill` | 发微博/转发的两个选择面板与它们的小药丸。可见范围（`PostVisibility` 四个档）和内容声明（`ContentStatement` 五个档）的面板都是实心的；`visibilityIcon` 让面板里的图标和编辑页上的药丸一致；`ComposeOptionPill` 是选项条上的一枚胶囊，非默认值（`active`）才染成 `primaryContainer`，所以一个不常用的选择不打开面板也看得出来 |
| `avatar.dart` | `Avatar` | 头像，统一按 192 解码，右下角带按 `verifiedBadge` 6 色着色的 `InfVerifiedGlyph` V 标 |
| `live_card.dart` | `LiveCard` `LiveStatusBadge` | 信息流与转发块里的内联直播卡片（封面、状态胶囊与脉冲圆点、观看人数、标题与主播，点击进入 `LiveRoomPage`）以及直播广场/直播间共用的状态胶囊 |
| `cast_sheet.dart` | `showCastSheet` | DLNA 局域网投屏面板，由 `VideoPage` 与 `LiveRoomPage` 共用 |
| `inf_icons.dart` | `InfVerifiedGlyph` `InfVipGlyph` `InfGenderGlyph` `InfLiveGlyph` `InfTopPinGlyph` `InfPinBadge` `InfNavIcon` `InfComposeIcon` `InfRepostIcon` `InfCommentIcon` `InfLikeIcon` `InfFavoriteIcon` `InfSuperTopicIcon` `InfLinkIcon` `InfImageGlyph` `verifiedBadgeColor` | D3 实心镂空统一矢量图标库（纯 `CustomPainter` / 离线矢量徽章，零额外依赖，无装饰圆点）：未选中为圆润描边，选中为实心 `colorScheme.primary` + 负空间镂空线条，自动跟随 `AccentTheme` 与深浅色；认证 V 标为实心圆角方 + 清晰镂空「V」（保留微博 6 色认证语义色），会员标 `InfVipGlyph` 为离线矢量 `VIP` / `SVIP` / `VVIP` + `InfDisplay` 等级徽章（`VIP` 采用原微博亮黄色配深棕字），置顶徽章 `InfPinBadge` 复用 `InfTopPinGlyph`（`outlined: true` 为卡片右上角浮签，否则为超话公告紧凑胶囊），赞统一为随主题色的爱心，收藏为随主题色的五角星 |
| `user_marks.dart` | `GenderMark` `VerifiedMark` `VipMark` `UserCount` | 用户名旁的性别、按 `verified_type(_ext)` 上色的 V 徽章（经 `InfVerifiedGlyph` / `InfGenderGlyph`）、离线矢量会员徽章（经 `InfVipGlyph`），以及「关注 / 粉丝 / 微博 / 获赞」的等宽数字计数（`infDisplayStyle`）。用户主页、「我」页、信息流（V 标 + VIP）与评论（V 标 + 性别）共用这一份 |
| `user_row.dart` | `UserListRow` | 用户行：头像、昵称、简介/粉丝数、右侧关注按钮。关注状态由调用方传 `following`（现在来自 `RelationStore`），行本身不监听任何 Store |
| `chrome_classic.dart` | `ClassicChrome` | 风格之一的实现：全部不透明（`extendsBehindBars` 为 false，`fill` 把半透明色直接压到页面色上），经典纸张观感 |
| `chrome_glass.dart` | `GlassChrome` | 毛玻璃实现：顶栏与悬浮件用 `GlassSurface` 磨砂，输入面板仍是实心，模糊一律走 `FadeSafeBackdrop` |
| `chrome_liquid.dart` | `LiquidChrome` | 液态玻璃实现：悬浮控件用 `liquid_glass_widgets` 的 `GlassContainer` / `GlassButton`；极致档顶栏在内容滚上来时显出磨砂（`_LiquidBarFrost`） |
| `app.dart` | `InfApp` | 主题、`InfLook`、本地化、系统栏样式、字号缩放；只在外观类偏好变化时重建 `MaterialApp`，其他偏好写入不触发全局重建 |
| `main.dart` | — | 初始化单例（`Prefs` / `PageCache` / `EmojiStore` / 图片缓存管理器），`runApp` |
| `topic_timeline.dart` | `TopicEvent` `buildTopicTimeline` | 话题的时间线：微博没有公开的事件接口，这条线从「起始微博、上榜记录、阅读趋势、参与讨论的微博」拼出来。纯逻辑，不依赖单例，有测试 |
| `refresh.dart` | `InfRefreshIndicator` `nestedScrollRefreshPredicate` `NestedTabScrollGate` | 下拉刷新（触发距离 `min(120dp, 20% 窗口高)`——**不用内层滚动列表自己的 viewport**，详情页的 `NestedScrollView` 内层是「屏幕减页头」，页头一高同样的下拉就会变短；触发点触感、失败提示；同时绑定 `_activeContext` 防同 depth 多个滚动体叠加计数）；`NestedScrollView`（含套 `TabBarView` 的 depth 2 列表及 depth 0 页头）传 `nestedScrollRefreshPredicate`，且 `KeepAlivePage` Tab 内包 `NestedTabScrollGate` 拦截离屏 Tab 停在顶部时发出的负 overscroll |
| `shell_top_bar.dart` | `ShellTopBar` `ShellBarBand` | 四个 Tab 页的顶栏：随 `shellBarsVisible` 上滑收起，占位高度不变（页面 `extendBodyBehindAppBar: true`，列表不跳），状态栏那一条始终被背景盖住；`ShellBarBand` 给吸在顶栏下的控件（首页热搜榜单条）跟着走 |
| `transitions.dart` | `StateSwitcher` `RefreshingBar` `AppearIn` `RowListSkeleton` | 状态切换、后台刷新条、入场动画、骨架 |
| `common.dart` | `showMessage` `infSnackBar` `ErrorRetry` `EmptyHint` `CountBadge` `SectionHeader` `SkeletonBox` `StatusListSkeleton` `LoadingFooter` `KeepAlivePage` `formatBytes` `SizeReporter` | 杂项基础控件。提示条一律 `showMessage` / `infSnackBar`，由 `InfChrome.snackBar` 决定外观（液态是深色玻璃条）；要在 pop 之前建好再交给 messenger |
| `paper.dart` | `PaperBackground` | 页面背景，内容由 `InfChrome.backdrop` 决定：经典是纸感渐变，毛玻璃是顶部两团极淡的主色/第三色光晕，液态是纯页面色；`RootShell` 的每个 tab 各包一层（见 `shell/`），页面自己仍用透明 `Scaffold` |
| `covered_snapshot.dart` | `CoveredSnapshot` | 整页页面（`RootShell` 和 `pushInf` 打开的每一页）在另一整页打开/关闭/侧滑返回期间处理下层与前景性能：经典/毛玻璃把被遮挡的下层画成一张快照（Flutter 的 `SnapshotWidget`）；液态玻璃不对其 `toImageSync` 快照（避免损坏 `BackdropFilterLayer` 或复原时跳变），单页推送页默认挂页面级 `GlassBackdropGroup` 共享单次背景拷贝，转场期间只经 `GlassFrostBudget(frostEnabled: false)` 暂停双 Pass frost 模糊而不切换 `GlassQuality`、不拆装 `RenderLiquidGlassLayer` 与 `GlassMerge`；提供 `CoveredSnapshot.setOccluded` 供不透明盖屏的半透明路由（如全屏图片/视频查看器在静止纯黑背板时）直接跳过被盖页面的绘制与 `TickerMode`，避免下层液态玻璃在黑幕后空跑；底部面板、对话框、半透明浮层不触发 |
| `inf_webview.dart` | `InfWebViewController` `InfNavigationDelegate` `InfWebView` | 页面用的 WebView 抽象：Android/鸿蒙仍走 `webview_flutter`，Linux 走 `webview_all_linux`（WebKitGTK 4.1）。回调统一成 `InfNavigationDelegate`；`enableThirdPartyCookies()` 封装 Android 的跨域 Cookie 开关，Linux 由 vendored 插件统一放开；Linux 的 WebView 是盖在 Flutter 之上的 GTK 原生层，所以登录页/网页页在提示、加载遮罩或失败态出现时会临时卸载 WebView |
| `web_view.dart` | `InfWebView` `upgradeSinaimgScript` | 旧入口的兼容导出（`client_login_panel.dart` 仍直接传 `webview_flutter` 的 controller）和 `upgradeSinaimgScript`：页面加载后把 `http://*.sinaimg.cn` 图片改成 https（Android 不加载明文图片，生日页的礼物图就是这种） |

### 3.6 `lib/core/` —— 路由（L4）与平台（L0）

| 文件 | 职责 |
|---|---|
| `navigation.dart` | `rootNavigatorKey`、`solveCaptcha`（同时被拒的写操作共用一个验证框）；`pushInf()` 统一 push：传了 `pane` 且处在双栏里 → 进右栏（`DetailPane.open`）；`overlay` → 透明浮层；其余按 `Prefs.pageMotion`：展开 → `ContainerTransformRoute`（用捕获的 `ContainerOrigin`，没有就从手指按下处），推入 → `MaterialPageRoute`（主题里的 fade-forwards，返回是它的倒放），两种不混用，都推在根 Navigator 上。以及所有 `openXxx(context, …)` 入口：能进右栏的（微博详情、楼中楼、用户主页、话题、聊天）显式传 `pane` key，其余（图片、视频、编辑、登录、网页、设置等）始终全屏 |
| `native.dart` | `Native`：MethodChannel `app.inf.flutter/native`，对应 `android/app/src/main/kotlin/app/inf/flutter/MainActivity.kt` 和鸿蒙的 `ohos/entry/src/main/ets/plugins/NativePlugin.ets`；`Native.isOhos` 判断鸿蒙，`Native.isLinux` 判断 Linux 桌面（测试进程里 `FLUTTER_TEST` 会让它保持 false，走原有 mock 通道）。Linux 分支不经过 MethodChannel：Cookie 走 `webview_all_linux` 的 WebKitGTK jar，`openUrl` 走 `xdg-open`，存图/视频写到 `~/Pictures/INF`，`share` 降级为复制到 `~/Downloads/INF` + 剪贴板，`installApk` 返回 unsupported。`Native.currentLocation()` 给出设备粗定位（`({double lat, double lon})?`，拒绝授权 / 关定位 / 超时都是 null），同城用它反查城市 |
| `touches.dart` | 全局手指计数、最近一次按下的位置（`lastDown`） |
| `perf_log.dart` | 帧耗时统计（编译开关） |
| `version.dart` | `appVersion` `appBuild`，设置页、「我的」和检查更新用；须与 `pubspec.yaml`、`ohos/AppScope/app.json5` 一致，`test/version_test.dart` 检查 |
| `cast.dart` | 纯 Dart 的 SSDP 发现 + DLNA AVTransport 投屏 |

原生方法一览（`Native` ↔ `MainActivity` / `NativePlugin.ets`）：`getCookies` `setCookie` `clearCookies` `clearAuthCookies` `userAgent` `openUrl`（可指定包名，`sinaweibo://` 指定 `com.sina.weibo`，避免被其他声明了该 scheme 的 App 截走；支持 `intent:` 地址）`takeLink`（取外部传入的链接：`inf://open?url=<编码后的地址>`、系统交来的微博域名网页地址、Android 侧 `sinaweibo://` 内容链接；Android 还支持别的 App 通过 `ACTION_SEND` 分享过来的文字；`RootShell` 启动和回到前台时读取，经 `linkInText` 找出链接再 `openLink`）`openDefaultLinkSettings`（Android 12+ 直达系统「默认打开」页，低版本回退应用详情，鸿蒙返回 false）`sdkInt`（启动时 `Native.init()` 读入 `Native.sdkInt`，鸿蒙为 null）`isMetered` `isPipAvailable` `enterPip` `saveImage` `saveMotionPhoto` `saveVideo` `peakRefreshRate` `brightness` `setBrightness` `volume` `setVolume` `setAudioFocus` `keepScreenOn` `haptic` `currentLocation` `installApk`（Android 经 FileProvider 唤起系统安装器，未开「安装未知应用」时先跳转授权页；鸿蒙返回 `unsupported`）`weiboSign` `weiboI` `weiboCum` `clientDeviceInfo`（Android 经 `WeiboClientSign.kt` 调原版 `libwbutil.so` 为客户端长效登录签名；鸿蒙返回 null）。新增原生能力时两边同时改，Dart 侧只通过 `Native` 调用（`test/arch_guard_test.dart` 自动检查三端方法对齐）。

鸿蒙端（`NativePlugin.ets`）实现同一组方法，另加 `share`（share_plus 没有鸿蒙实现，`share.dart` 在鸿蒙上走它）。HDR 能力（`isHdrSupported` / `setHdrMode` / `hasHdrGainmap`）已接通，配合 `HdrImageView.ets` 与 `HdrVideoView.ets` 两个 HCPP PlatformView（`buildinfo.json5` 开启 `enable_ohos_hybrid_composition`）和 `third_party/video_player_ohos` 的外部 `surfaceId` 切换实现全屏 HDR 图片与视频。差异：画中画、`setVolume` 返回 false，`peakRefreshRate` 返回 null；存图存视频走系统保存弹窗，每次需用户确认；实况照片只存静态图；`takeLink` 由 `EntryAbility.ets` 的 `onCreate` / `onNewWant` 捕获并暂存。

鸿蒙相关的其余部分：`ohos/` 是鸿蒙工程（`EntryAbility.ets` 注册 `NativePlugin`、允许第三方 Cookie 并捕获外部链接；`module.json5` 声明 `inf://open` 与微博域名 skills）；`third_party/` 收纳了所有 vendored 鸿蒙插件、转发包和带本地补丁的 `liquid_glass_widgets`，各包上游来源、commit ref 与本地改动见 [`third_party/README.md`](third_party/README.md) 及 `third_party/liquid_glass_widgets/PATCHES.md`。主题里鸿蒙的页面转场按名字匹配 `TargetPlatform.ohos`，所以官方 Flutter 也能编译。

Linux 桌面：`linux/` 是 `flutter create --platforms=linux` 生成的 runner（窗口标题和应用显示名 `INF`、图标名 `inf`、默认 1280×800、最小 480×600）；`linux/packaging/` 放 `.desktop`、图标、`AppRun`、`build_packages.sh`（把 `build/linux/<arch>/release/bundle` 打成 `.deb`、AppImage 和 `.rpm`，架构按构建机取 x64/arm64）以及两种依赖清单，依赖与打包详见 `README.md`「Linux 桌面」。`third_party/webview_all_linux` 和 `third_party/fvp` 都只含 Linux 平台，Android/鸿蒙构建不会注册它们；`main.dart` 启动时先 `Native.initLinuxWebView()` 选定 WebKitGTK 数据目录，`Session` 及其后的 Cookie/WebView 读写都落在 `~/.local/share/app.inf.inf_flutter/webview`。Linux 不提供客户端长效登录（`libwbutil.so` 仅 Android arm64），只能扫码/网页登录；更新提示改为打开 Release 页。`VaultStorage` 在 Linux 上把应用支持目录设为 700、`session_vault.json` 设为 600，避免桌面多用户环境下 Cookie 被其他本地用户读取。Linux CI 是 `.github/workflows/build-linux.yml`（矩阵：`ubuntu-24.04` x64 + `ubuntu-24.04-arm` arm64，deb/AppImage/rpm；arm64 上从 3.47.7 tag 引导 Flutter），被 `release.yml` 调用且不阻塞 APK/HAP 发布。

### 3.7 `lib/features/` —— 功能页（L5）

| 目录 | 入口 | 说明 | 打开方式 |
|---|---|---|---|
| `shell/` | `RootShell` `InboxPage` | 底栏与侧边栏导航（按 `InfNavDest` 标识，顺序/显隐/默认 Tab/二合一「消息」页可自定义；`superTopics`/`liked`/`viewed`/`drafts`/`settings` 均作为完整 Tab 嵌入并共享同一套 `_tabFade` 切换动画，`search`/`compose` 作为快捷入口且不触发液态玻璃指示器跳动）、**新页面滑入覆盖 + 旧页面缩小退后**、底栏随滚动收起、可自定义范围与功能的悬浮按钮（FAB）；`InboxPage` 将通知与私信合二为一（顶部滑动切换 + 各自未读数 + `barTabsFrame` 共享玻璃胶囊内切换子 Tab + 保留滚动位置的双向滑入/淡出切换）；**每个 tab 自带一层 `PaperBackground`**；切 tab 期间 `GlassDuring(active:)` 把玻璃压到 standard；宽窗口或手机横屏下换成左侧 `_SideRail`（支持靠上/居中/靠下/自定义纵向位置、空白轨道或小横条上下拖动调整位置、悬浮按钮贴底或跟随面板） | `InfApp.home` |
| `feed/` | `FeedPage` + `FeedController` + `FeedReadingPosition` | 首页顶栏标签（「关注 / 推荐 / 热搜」顺序、显隐、默认页及右侧按钮均可自定义），每页再点一次标题打开它自己的选择器：关注（全部关注流，切分组，支持本地排序/置顶/隐藏与「管理分组」）、推荐（默认「热门」= 登录账号的 m.weibo.cn 102803 个性化流；「推荐」及其余频道 = weibo.com 推荐频道，支持本地排序/置顶/隐藏与「管理」入口，同城频道带当前城市）、热搜（标题是个只含「热搜 / 榜单」两项的弹出菜单；热搜页里是 `HotBoardChips` 切榜单，再点标题打开榜单管理；榜单页里是 `HotRankChips` 切的六个 `HotRankTab`，内容是这些子榜的微博，每页独立 `PagingController`）。三栏各记各的上次选择（`hotSection` / `hotBoard` / `hotRankTab`，都在 `Prefs`），换城市时同城微博与同城热搜都重新取。底栏「首页」单击作用于当前页（回顶/刷新）。**读到哪、来了几条新的、要不要给「上次读到」**这一套决定在 `feed_reading_position.dart`：它只吃「帖子 id 列表 + 某行的 y 位移」，不碰渲染，所以有 10 条测试直接钉它（`test/feed_reading_position_test.dart`）；页面只负责按它的要求滚动、按它算出的数字画胶囊。首页列表**只在内容真的变了时重建**：`_Timeline` 自己监听 pager，只有条数、首条、`refreshedAt`、`fresh` 或空/错状态变了才 `setState`；没变的行原样交回同一个 widget 实例（按所在 sliver、帖子对象、位置、是否隐藏、分隔标记缓存），Flutter 不再重建它；「N 条新微博 / 上次读到」胶囊走单独的 `ValueNotifier`，读者往下滑消掉计数时不带着列表重建；顶部刷新细条自己听 pager | Tab `home` |
| `notify/` | `NotifyPage` `NotifyTabBody` | 通知四个子 Tab；`NotifyTabBody` 供 `NotifyPage` 与二合一 `InboxPage` 复用 | Tab `notify` / `inbox` |
| `captcha/` | `showCaptchaDialog` | 微博安全验证：写接口返回 `error_type: captcha` 时，用 m.weibo.cn 自己的 `validate-loader` + 网易易盾弹出拼图，完成后把返回字段并进原请求重发一次；关闭则操作不执行 | `solveCaptcha`（`WeiboApi.captchaSolver`，经 `rootNavigatorKey` 弹在当前页面上） |
| `place/` | `showPlaceSheet` | 地点面板：图、名称、到访统计、地址（可复制），地点详情网页、用地图导航（`geo:` 交给地图 App，没有就开高德网页） | `openPlace`（正文里的位置链接、卡片位置行） |
| `message/` | `MessagePage` `MessageTabBody` `ChatPage` `chat_cards` `GroupInfoPage` `GroupNoticePage` `GroupMembersPage` `ChatSearchPage` `chat_link_sheet` | 私信列表（`MessageTabBody` 供 `MessagePage` 与二合一 `InboxPage` 复用）、单聊/群聊、私信链接面板；群聊优先走 `api.weibo.com` 的 webim 通道（支持收发图片、实况照片、GIF、视频与分片上传进度，未登 weibo.com 时回退 m.weibo.cn）；`chat_cards.dart` 渲染媒体气泡（`ChatMediaBubble`）和分类型链接卡片（`WeiboStatusChatCard` 展示微博作者/正文/转发摘要/图集或视频缩略/互动数据，点开直接带 seed 进详情页；另有 `WeiboUserChatCard` 和 `GeneralLinkChatCard`）。顶栏 ⋯ 打开 `GroupInfoPage`（群头像/简介/人数/成员网格预览/群公告多行预览/消息免打扰/分享群/复制群号/退出；点公告栏进 `GroupNoticePage` 查看全部内容、附带链接及群主/管理员编辑或清空）；成员区点进去是 `GroupMembersPage`（由 `query_group.json?query_all_member=1` 获取全量成员，群主/管理员置顶，支持按昵称/UID/拼音首字母搜索）；顶栏放大镜是 `ChatSearchPage`（在已加载的聊天记录里搜、高亮命中、可以「继续往前找」）。**群资料全部来自 api.weibo.com 的 webim**（`groupchat/query.json` 与 `query_group.json` 合并；`push_settings.json?dgid=` 给免打扰）——m.weibo.cn 没有任何群资料接口，只有消息页 `title` 里的 `群名(828)`。消息列表倒序（offset 0 是最新），首帧就停在底部；按会话在内存里记住最近消息，再次进入直接显示；对方头像用列表传进来的那张（`openChat(avatar:)`） | Tab `mail` / `inbox` / `openChat` `openGroupInfo` `openGroupNotice` `openGroupMembers` |
| `profile/` | `ProfilePage` `AccountsPage` | 「我」：资料头放在 `SliverAppBar` 的 flexible space 里，封面优先用本机自定义封面（按 uid 存在 `CoverFiles` + `Prefs.customCovers`，仅自己可见，点封面或右上角图标可更换/恢复默认），其次 `profileExtras` / m.weibo.cn 的封面；头像（点开用 `avatarLarge` 看大图）、昵称中线与头像居中对齐、有签名则排在昵称下方（无签名不占空位）、V 与会员等级、IP 属地/入站时间等事实、关注/粉丝/微博/获赞都在这一块；高度由 `SizeReporter` 量出来再定展开高度。下面是一张 4×2 的入口表（草稿箱 / 我的微博 / 浏览记录 / 赞过，我的好友 / 超话 / 设置 / 账号管理；未登录且没有已保存账号时最后一个是登录），再下面是自己的时间线（`userTimeline` 的 `PagingController<Status>`，`buildStatusCard` + `PagerTail`），发微博或编辑后经 `StatusStore.feedRevision` 刷新。未登录时资料头换成登录说明，入口保留。`AccountsPage` 是账号管理页：展示 `Session.accounts` 已保存账号并支持一键切换、通过 `openLogin(addAccount: true)` 添加账号、经锚定菜单移除非当前账号，以及退出当前账号 / 退出全部账号 | Tab 3 / `openAccounts` |
| `detail/` | `StatusDetailPage`（壳）`DiscussionLists` `CommentFloorPage` `EditHistoryPage` | 编辑记录是 `edit_history_page.dart`：微博的编辑记录列表（第一页 `editHistory` 已经读全，所以不用 pager），版本标「当前内容 / 原始内容」，可见范围变化单独一行；其余分三个文件：`status_detail_page.dart` 是页面壳（加载微博、两个 pager、底栏和分享菜单、NestedScrollView 的页头），`discussion_lists.dart` 是评论与转发两个列表加交叉淡化和左右滑切换（80dp / 400dp·s 才切），`comment_floor_page.dart` 是楼中楼，评论行在 `core/widgets/comment_tile.dart`。评论按热度/按时间（`comments/hotflow` 的 `max_id_type` 0/1；接口不回 `max_id_type` 时沿用请求的那个，否则「按时间」翻页会串回热度序）。**评论首屏有磁盘缓存**（`PageCache` 的 `comments-<statusId>-<0|1>`），所以详情页打开就是上次的讨论而不是骨架屏。`openStatus` 不阻塞路由推入（长文预取直接异步触发），页面首帧只画正文头部与框架，延后两帧再挂载 `DiscussionLists` 并异步回填磁盘缓存评论，降低首帧构建耗时。转场落定后的几次提交错开成三帧：恢复磨砂、评论上屏、微博本体与计数上屏（`_whenSettled`）。下拉刷新同时重取微博本体并**采用**它的结果。发评论和回复不整表刷新：刚发出的那条由 `CommentStore` 叠在列表顶部标「发送中…」，评论数在 `StatusStore` 里加。楼中楼收的是整条微博（`openCommentFloor(context, status:, root:)`），回复按这条微博发，`rootId` 与 `replyToId` 分开；楼中楼里回复的图片和评论列表一样直接画出来，不折叠成「查看图片」 | `openStatus` `openEditHistory` |
| `compose/` | `ComposePage` | 发博/转发：多图、视频、可见范围、内容声明、草稿。两种模式共用一套排版（取消 / 标题 / 发布，无边框正文，媒体预览，工具栏上方的选项条）。转发也能带图（走 weibo.com 的 `normal_repost`），带 `//@…` 预填时光标停在最前面——读者要写的是自己的话，打在末尾等于接进转发链；原微博可挂一段视频，图片和视频互斥，另一边的按钮留着并在点按时说明原因；上传视频/图片时工具栏上方显示进度条。`initialText` 也用于从话题页发起。`editing` 是编辑模式：正文预填、原有图片只读展示（按 `pid` 原样送回），不发草稿（关闭只问要不要放弃），工具栏保留图片按钮但点按说明「编辑只能改文字」——微博自己的编辑也只支持文字和图片，视频、文章、商品等附件不能编辑；保存走 `editStatus` | `openCompose` `openEditStatus` |
| `user/` | `UserPage` `UserSearchPage` `UserTimePage` | 他人主页（「我」页的「我的微博」也进这里）：整个资料头放在 `SliverAppBar` 里，封面顶到状态栏下，分栏是它的 `bottom`；资料头高度量出来再定展开高度。上滑收起后 `_HeaderLockPhysics` 锁住外层滚动，微博列表滑回顶部也不再展开（余量交给内层作下拉刷新），点顶栏才展开。资料头显示获赞、转评赞和 `ProfileExtras.facts`；封面优先用 weibo.com `profile/info` 的 `cover_image_phone`（`profileCover`：取 `;` 前第一张、640 裁切换 `mw2000`、两张默认封面换成网页版自己显示的那张），没有再用 m.weibo.cn 的；用户名旁是性别、按 `verified_type(_ext)` 上色的 V（`VerifiedBadge`）和会员图标（`VipIcon`，VIP 最高 7、SVIP 10、VVIP 5 级有图）；点头像用 `avatarLarge` 看大图。右上角 ⋯ 是 `showGlassActions`：分享用户、搜索微博（`UserSearchPage`，`openUserSearch`）、按时间查看（`UserTimePage`，`openUserTime`）、一键拉黑（`blacklist`）、举报用户（`userReportLink`）、屏蔽此人 / 取消屏蔽（本机）——菜单贴在按钮下方（`StatusMenuPlacement.anchored`），`Builder` 取按钮自己的 context 当锚点。`UserTimePage` 用自定义日期范围看 TA 的微博：菜单项先弹日期范围选择器，选好才进页面；页面右上角日历再换范围。列表走 weibo.com `statuses/searchProfile` 的时间筛选，用 `endtime` 往旧翻。分栏按 `ProfileTab`（`profileExtras` 返回的 `tabList`）增减。微博（全部 / 原创 / 图片 / 视频筛选，`ProfilePostFilter`）、精选、音频、文章用 `PagedStatusList`；视频是封面网格（点按播放，长按开微博）；相册是图片墙（点按进查看器，长按开原微博）。各分栏第一次显示时才加载 | `openUser` `openUserSearch` `openUserTime` |
| `topic/` | `HotTopicPage` `AiSearchView` `TopicPage` `LikedTabPage` `SuperTopicsPage` `SuperTopicDetailPage` `SuperTopicSearchPage` | 热搜/话题详情：头部只留排名与标签、两行导语、主持人、一行热度摘要（点开「热点数据」面板看热度/阅读/讨论、24 小时阅读趋势、上榜记录、贡献者/媒体）、单行相关搜索、相关用户和「参与讨论/全站搜索」，下方吸顶六个 Tab（`综合 / 智搜 / 实时 / 热门 / 视频 / 图片`）；`AiSearchView` 在切到「智搜」时懒加载 `ai.s.weibo.com` 并轮询补全，原生渲染折叠思考过程、Markdown 段落/高亮、引用来源芯片与媒体条，并提供网页版入口；`SuperTopicsPage` 是「我的超话（本地置顶常用超话 + 一键批量签到） / 经常访问（`chaohua/pcmain/objs`） / 发现广场（分类浏览） + 实时搜超话」三栏中心（支持 `standalone: false` 作为 `RootShell` Tab 嵌入，使用 `ShellTopBar` / `InfChrome.barTabs` / `ShellTabAware` 与平滑搜索栏折叠动画）；`SuperTopicDetailPage` 是独立超话主页（封面、高清头像、统计与评分、展开简介、关注/取关、签到、超话发帖、超话内搜索、相关超话、动态版块 Tab 与「最新评论/最新发帖」子排序）；`SuperTopicSearchPage` 支持在本超话内按 `综合 / 实时 / 热门 / 图片 / 视频` 搜索帖子并保留一键全微博搜索入口；`TopicPage` 用于赞过、普通 container 流和话题内关键词搜索，`LikedTabPage` 为其 `RootShell` Tab 包装（未登录内联提示、随账号切换重置） | Tab `superTopics` / `liked` / `openTopic` `openHotTopic` `openLiked` `openTopicFeed` `openSuperTopics` `openSuperTopic` `openSuperTopicSearch` |
| `search/` | `SearchPage` `showSearchChannelEditor` | 搜索框里粘贴微博/网页链接直接打开；输入时的搜索提示（联想词 + 用户）、热搜（与首页同款榜单切换条和详细行；我的热搜未登录时给登录提示，同城没选城市时给「设置城市」，选好了在榜单上方显示 `CityBannerBar`）、历史（默认折叠成两行，可展开，清空前确认）、结果是一行可横滑的频道 Tab（`SearchChannel`：综合 / 实时 / 热门 / 用户 / 视频 / 图片 / 关注 / 文章 / 话题 / 超话，`100103type=<n>`；第一页 `cardlistInfo` 的 `channel_list` 到了就换成微博给的列表），栏尾固定 `tune` 按钮打开 `search_channel_sheet.dart`（支持拖动排序、置顶、隐藏/恢复、星标设新搜索默认子栏及恢复默认，存 `Prefs.searchChannelOrder` / `hiddenSearchChannels` / `defaultSearchChannel`），按 `SearchResultKind` 显示微博、用户或话题类条目（`SearchEntry`） | `openSearch` |
| `relations/` | `RelationsPage` | 关注/粉丝 | `openRelations` |
| `friends/` | `FriendsPage` | 好友 | `openFriends` |
| `history/` | `DraftsPage` `ViewedPage` | 草稿箱、浏览记录（均支持 `standalone: false` 作为 `RootShell` Tab 嵌入）。草稿箱重发时照草稿里的可见范围 / 内容声明 / 视频 / 图片发；列表里带 `[视频]` 和可见范围标签，读者点发送之前就知道会发成什么 | Tab `drafts` / `viewed` / `openDrafts` `openViewed` |
| `live/` | `LiveSquarePage` `LiveRoomPage` | 微博直播：直播广场（最近看过横滑历史、响应式网格、昵称/标题筛选、直达直播间 ID/链接，支持 `standalone: false` 作为 `RootShell` Tab 嵌入）与自适应直播间（竖屏 9:16 沉浸全屏、横屏自然比例、宽屏分栏、完整/铺满画面切换、应用内悬浮小窗复用 `VideoSession`、亮度/音量/回放进度手势、回放长按 2× 倍速与断点续播、静音、锁屏防误触、HLS 直播与回放、清晰度记忆与切换、12–15s 抖动轮询在线状态与人数、基于关联微博 `mid` 的实时评论与可配置持久化多轨道滚动弹幕、关注/点赞/投屏/画中画/分享、未开播倒计时/已结束/付费受限态） | Tab `live` / `openLive` `openLiveSquare` |
| `media/` | `ImageViewerPage` `VideoPage` `OhosHcppPlatformView` | 媒体查看器（全屏沉浸：打开前由 `openImage` 锁住系统栏 padding，进出时切换 `SystemUiMode`，隐藏状态栏和导航条，返回动画一开始就恢复系统栏；支持图片与视频混合或多项左右滑动，图片页无顶部按钮、单击直接关闭、仅在左右滑动时短暂显示 `1 / N` 计数并在停稳后自动淡出，视频页切入自动播、切走即停、支持长按顶部小字倍速提示与进入完整 `VideoPage`；Hero、缩放、拖动关闭；`viewerPictureBox` 定布局：比竖屏还细长的才算长图，在屏幕短边宽的一栏里滚动，平板横屏不会放大到整屏宽，其余图片完整放进屏幕；长按菜单可保存全部；实况照片带声音播放；`viewerDecodeWidth` 让超过 GPU 最大纹理（鸿蒙平板 8192）的长图按比例缩窄解码，Impeller 超限时会把宽高各自截断，长图被压扁成放大、裁边、发糊；HDR 图片与视频在 Android 走 Hybrid Composition `ImageView` / `SurfaceView`，在鸿蒙走 `ohos_hdr_view.dart` 的纯 Flutter HCPP 协议桥接 `HdrImageView.ets` / `HdrVideoView.ets`）、独立视频页（PiP、下载、投屏、顶部小字长按 2× 倍速提示；`openVideo` 带上 `statusId`，地址签名过期或起播失败时重新取一次这条微博换新地址，只换一次；左上角 ✕ 关掉，紧挨着的缩小键把播放器交给 `VideoSession` 变成浮动小窗；进页面时若小窗或信息流正在播同一条，直接接管那个播放器，不重新起播）。视频用哪条渲染路径、播放器怎么在纹理失败时换 SurfaceView，见 3.4 的 `video_surface.dart` | `openImage` `openVideo` |
| `longimage/` | `LongImagePage` | 长图截图分享：底色随主题 `surface`、无外边距，`InfLogo` 放在底部「长图由 INF 生成」左边 | `openLongImage` |
| `login/` | `LoginPage` `ClientLoginPanel` `QrLoginPanel` `SilentLogin` `SilentLoginHost` | 登录方式选择：Android 支持客户端长效登录（`client_login_panel.dart`，短信/密码拿 `gsid` 每 6 小时静默续签四域 Cookie，兼容图形码、登录保护短信与 `wbjs.js` H5 安全验证）、扫码 / 本机微博 App 确认（`qr_login_panel.dart`，`Prefs.pendingQr` 防后台被杀丢失）与官方网页登录；打开登录页不再无条件清空 Cookie。掉登录自愈在 `silent_login.dart`：依次尝试 `gsid` 换新 → 纯 Dart HTTP SSO 网关（捕获被 Chromium 丢弃的跨域 `ALC`/`ALF`）→ 1 像素 WebView 兜底 | `openLogin` |
| `settings/` | `SettingsPage` `SettingsCustomizePage` `NavCustomizePage` `HomeCustomizePage` `FabCustomizePage` `FeedFiltersCustomizePage` `SettingsAppearancePage` `SettingsInteractionPage` `SettingsPrivacyPage` `SettingsStoragePage` `SettingsAboutPage` `SettingsOpenSourcePage` `showUpdateSheet` `showUpdateChannelSheet` | 拆分为目录主页（支持 `standalone: false` 作为 `RootShell` Tab 嵌入） + 多个二级子页：界面与布局自定义（底栏/侧栏与首页顶栏右侧按钮共用 `InfNavDest` 选项池、二合一消息页、平板侧栏竖直位置与拖动、首页顶栏子页、FAB 范围与功能、关注分组与推荐频道本地排序/置顶/隐藏）、外观与动效、操作与视频、隐私与屏蔽、存储与缓存；应用栏包含「检查更新」（`update_sheet.dart`，含面板内切换镜像通道）、「更新通道」（直连 / 内置镜像 / 自定义前缀）、「自动检查更新」开关与「关于」（`about_page.dart` 含许可协议、「开源项目与引用说明」`open_source_page.dart` 及 Flutter `showLicensePage`） | Tab `settings` / `openSettings` `openSettings*` `openCustomize*` |
| `web/` | `WebPage` `LinkFallbackPage` | 通用网页（http 升级 https、加载失败页、用浏览器打开；左上角返回 + 关闭，返回后 2 秒内又跳回刚离开的地址视为跳转页回弹，直接关闭；页内 `sinaweibo://` 的微博/用户/话题跳回 INF，其他 App 跳转弹出「网页想打开「X」」由用户决定；标题栏显示网页标题和域名）；兜底页给只有微博客户端能开的链接和找不到地址的卡片：说明原因，提供在微博客户端打开 / 浏览器打开 / 复制链接 | `openLink`（所有正文链接、卡片的统一入口）`openWeb` `openLinkFallback` |

功能页之间现有的直接依赖（除 `RootShell` 引用各 `isTab` 页面外）：

- `history/drafts_page` → `compose/compose_page.dart`（重发草稿）
- `media/image_viewer_page` → `media/video_page.dart`（同模块，共用 `VideoSpeedBoostPill`）

被两个以上功能页用到的组件应放进 `core/widgets/`，不要让功能页之间互相 import。

## 4. 状态管理方式

项目**没有使用 Provider / Riverpod / Bloc**。如果以后要引入，需要整体迁移，不要和单例模式混用。约定如下：

- **全局状态 = 单例 + `ChangeNotifier`**：`Session` `Prefs` `StatusStore` `UnreadMonitor` `EmojiStore` `RelationStore` `CommentStore` 都是 `Xxx.instance`；`WeiboApi` `PageCache` `ImagePrefetcher` 也是单例，但不通知监听者。
- **只显示一条微博或一条评论的控件，不要监听整个 Store**：用 `StatusStore.instance.of([id])` 拿到只对该 id 醒来的 `Listenable`。监听整个 Store 会让列表里的每一行在任何一条被点赞时重建；`test/status_store_scope_test.dart` 数的是重建次数，钉住这件事。
- **页面状态 = `StatefulWidget` + `setState`**；页面逻辑较复杂时拆出页面级 `ChangeNotifier` 控制器（目前只有 `FeedController`）。
- **列表 = `PagingController<T>`**，由页面 `State` 创建和 `dispose`，用 `AnimatedBuilder` / `ListenableBuilder` 监听。
- **跨页面共享的可变实体状态放进 Store**：例如点赞状态只存在 `StatusStore`，列表渲染时用 `StatusStore.instance.apply(status)` 取当前值。
- **Tab 页**不依赖 `initState` 发请求，而是混入 `ShellTabAware`，在 `onTabShown(first:)` 里加载，因为 Tab 是预构建并常驻的。

## 5. 数据流（以一个列表为例）

```
Widget  ──创建──▶ PagingController<T>(fetch: (cursor) => WeiboApi.instance.xxx(cursor), id: …)
  ▲                    │ seed(WeiboApi.instance.cachedXxx())   ← PageCache 首屏
  │                    │ refresh() / loadMore()
  │                    ▼
  │             WeiboApi._get/_post ── Dio 拦截器(UA/Cookie/XSRF，取自 Session)
  │                    │
  │                    ▼  原始 JSON → parseWeiboResult → parseXxx/toXxx (parse.dart)
  │                    ▼
  └──notifyListeners── PageResult<T>(items, nextCursor)        (models.dart)
```

错误约定：未登录抛 `LoginRequiredException`（`Session.onLoginRequired()` 先用 `api/config` 确认确实没登录，再切到未登录态；返回体不是 JSON 时 `unparsable` 为真，本地仍有登录 SUB 就只算暂时连不上），业务错误抛 `ApiException(message)`，UI 用 `showMessage` / `ErrorRetry` 展示。

## 6. 新功能放在哪里

| 要做的事 | 放在哪里 / 怎么做 |
|---|---|
| 新接口 | 在对应的 `api_<域名>.dart` part 文件里加方法（`extension WeiboApiXxx on WeiboApi`），只能用类里的 `_get` / `_post` / `_postMultipart` / `_numberedPage`；**不要把这些传输方法搬进 extension**，extension 调不到另一个 extension 的私有成员。JSON 解析写到 `parse.dart`；需要新模型就加到 `models.dart` |
| 发私信 | 用 `MessageSender.text` / `MessageSender.image`，不要在页面里直接调 `sendMessage` / `sendChatImage` |
| 未读数 | 用 `UnreadMonitor.instance.refresh(immediately: true)` 表示"读者正要看"；不要自己加定时器或直接调 `unread()` |
| 列表首屏秒开 | 在顶层函数里定义 `CachedPage`，API 方法用 `accept(data, isFirstPage:)`；回包大的列表改成传 `parse: cache.detacher(isFirstPage:)` 给 `_get`，再 `cache.attach(...)`，让解析留在后台 isolate。再提供 `cachedXxx()`，页面里 `pager.seed(...)` |
| 新页面 | `features/<模块>/<名字>_page.dart`；在 `navigation.dart` 里加 `openXxx(context, …)`，**其他地方只调 `openXxx`，不要直接 `Navigator.push`** |
| 新底栏 Tab 的子页面 | 混入 `ShellTabAware`，在 `onTabShown` 里加载 |
| 微博列表 | 直接用 `PagedStatusList(pager: …)`；用户列表用 `PeoplePagerList`；列表尾部 `PagerTail(pager)`；要自己画一行的用 `buildStatusCard(context, status, heroScope:)`，不要把十几行回调再抄一遍 |
| 页面顶栏 | `Scaffold(extendBodyBehindAppBar: InfLook.of(context).glass, appBar: AppBar(flexibleSpace: lookBarBackground(context), …))`，列表顶部留 `MediaQuery.paddingOf(context).top`，与现有页面保持一致 |
| 底部面板 / 长按菜单 | 底部面板用 `showInfSheet` / `showActionSheet`（`motion.dart`）；**一条微博或一条评论的操作菜单**用 `showStatusMenu` / `showGlassActions`（`core/widgets/status_menu_route.dart`），它从被点的位置长到落点、松手不执行、三种风格共用同一份行；**大图页长按**走同一个 `showGlassActions` + `imageActions()`，起点是手指落点（`menuOriginAt`）；**要打字的卡片**（评论框、回复框）用 `showSurfaceCard`（`core/widgets/surface_card_route.dart`），统一从底边弹出并收回到底边 |
| 动画时长、曲线 | 用 `InfMotion` 的常量，不要在页面里写魔法数字 |
| 卡片/按钮展开成新页面 | 点击时先 `ContainerOrigin.capture(context, …)`，紧接着调用 `openXxx` |
| 震动 | 只用 `Haptic.xxx.play()` / `HapticThreshold`，不要直接调 `HapticFeedback` |
| 新偏好项 | `Prefs` 里加字段和 `setXxx()`；如果影响外观，同步加进 `app.dart` 的 `_Appearance` |
| 风格相关的视觉 | 读 `InfLook.of(context)`，不要直接读 `Prefs.visualStyle`。液态玻璃的档位用 `InfLook.liquidUltra` / `glassQualityOf` / `glassIsPremium`，不要读 `Prefs.liquidTier`（`glassIsPremium` 还兼查 `ImageFilter.isShaderFilterSupported`） |
| 按屏幕宽度调整布局 | 只用 `WindowClass.of(context)`，不要自己比较 `MediaQuery.sizeOf(context).width`（它已经算上「设备布局」偏好）。滚动列表把 `contentGutter(context)` 加进列表自己的左右 padding（两侧空白仍可滑动）；不滚动的头部、Tab 条、底部输入栏包 `ContentColumn`，`AppBar.bottom` 用 `ContentBar` |
| Tab 页列表底部留白 | `ShellLayout.clearance(context, 底栏高度)`：有底栏时让出底栏，侧边栏布局下只留 24 |
| 网络图片 | `SmartImage` / `Avatar`（带防盗链头），不要直接用 `Image.network`；磁盘读写一律走 `InfImageCache.manager`，不要用 `DefaultCacheManager()`（会落到没有上限的另一份缓存里）。预取只取列表实际绘制的 `thumbnailUrl`，原图留给点开的那一下 |
| 临时文件 / 草稿图片 | 用 `TempFiles.file(name)` 和 `DraftFiles.add(file)`，不要自己往 `getTemporaryDirectory()` 里写：不在这两个地方的文件没有生命周期 |
| 表情 | 是 `Prefs.emojis` 里的短码→URL 映射加 `libCachedImageData` 里的图片，不是可回收的缓存。图片要被 `EmojiStore.urls` 认出来才不会被字节上限删掉，新增表情来源也要走 `EmojiStore.learn` |
| WebView | `InfWebView` |
| 跨页面同步的状态（如收藏、关注） | 仿照 `StatusStore` 建 Store：乐观更新、失败回滚、触感 |
| 原生能力 | `MainActivity.kt` 的 `when` 分支 + `NativePlugin.ets` 的 `switch` 分支 + `Native` 静态方法 |
| 测试 | `test/`：`widget_test.dart` 测解析，`fixture_parse_test.dart` 用 `test/fixtures/` 里的真实回包测每个解析器（**改 `parse.dart` 的字段名会让它红**），`endpoint_matrix_test.dart` 把 `core/endpoints.dart` 和 `api_*.dart` 里真实的传输调用对齐，`arch_guard_test.dart` 守住分层依赖、`PagerTail` 重试、缓存统一落点、细粒度监听和双端 MethodChannel 契约，`paging_test.dart` 测分页，`layout_test.dart` 测宽度分档与内容留白，`image_cache_test.dart` 测缓存回收与缩略图档位，`temp_files_test.dart` 测临时文件与草稿图片的生命周期。不依赖单例的纯逻辑都应该补测试；碰文件系统的测试用 `PathProviderPlatform` 的假实现指到临时目录 |
| 新增接口的 fixture | 在 `test/fixtures/` 放一份真实回包（按那里的 `README.md` 裁列表长度、抹掉 `user_token`），在 `fixture_parse_test.dart` 加断言，再在 `core/endpoints.dart` 补一行 |

## 7. 持久化一览

| 存储 | 位置 | 内容 |
|---|---|---|
| SharedPreferences | `Prefs` | 外观、触感、首页来源、搜索历史、草稿、浏览记录（最多 60 条）、表情、上次 uid、欢迎页、图片缓存上限、视频续播位置、浮动小窗的位置、信息流内联播放开关 |
| 文件 `app_support/page_cache/*.json` | `PageCache` | `feed` `profile` `notify-<kind>` `conversations-<strangers>` `comments-<statusId>-<0\|1>` 的第一页原始 JSON，按 `Session.cacheScope` 隔离。详情页的评论首屏靠它秒开 |
| 图片缓存 `cache/libCachedImageData/` | `InfImageCache` | 唯一的图片磁盘缓存：`SmartImage`、预取、看图页、存图共用。上限在设置里选（200 MB / 500 MB / 1 GB / 2 GB / 不清理，默认 500 MB），按字节从最久没看过的开始删，降到上限的 90%（`doomed`）。启动、回到前台、预取队列跑空时各检查一次，5 分钟内不重复。表情图片（`EmojiStore.urls`）不参与回收，清空缓存时也留下 |
| 暂存文件 `cache/inf-temp/` | `TempFiles` | 存图、分享、视频下载、长图、私信发图写出的副本。用完当场删，`sweep` 在启动时删掉留下超过 24 小时的，顺带清理旧版本直接写在 cache 根目录的 `INF-*` / `inf-long-*` / `chat-*` |
| 草稿图片 `documents/drafts/` | `DraftFiles` | 发微博选的图，从 picker 复制进来（草稿要活过系统清缓存）。发送、删稿、从微博里移除时删对应文件，`sweep` 拿草稿列表比对、删掉没人引用的孤儿 |
| 文件 `app_support/session_vault.json` | `CookieVault` / `Session` | v2 多账号仓库（按 `uid` 分桶存五域 Cookie、昵称/头像缓存、客户端长效 `gsid`、续签/心跳/最近使用时间），外加设备级 `aid`/`did`；本地为登录态唯一真源，WebView `CookieManager` 仅用于登录采集与站内页同步 |

## 8. 体量较大的文件（改动前先通读相关部分）

**这一节的数字由脚本生成，不要手改。** 运行：

```bash
python3 tools/doc_facts.py            # 打印当前文件数、总行数和超过 700 行的文件
python3 tools/doc_facts.py --check    # 与本文档第 8 节对比，不一致就失败
python3 tools/doc_facts.py --update   # 把本文档里的数字改对
```

`--check` 同时检查**第 3 节是否漏了文件**：每个 `lib/**.dart` 要么有自己的表格行，要么它的目录（`| `detail/` |`）有行。改了模块职责或新增文件后跑一次，比人肉核对可靠。

判断标准不是行数，而是**一个文件里装了几个概念**。已经拆过的：详情页 1900 → 424 行（壳），其余在 `discussion_lists.dart` / `comment_floor_page.dart` / `comment_tile.dart` / `detail_bottom_bar.dart`；`api.dart` 的群聊后端（`group_chat_api.dart`）和 weibo.com 的 Cookie（`weibo_com_session.dart`）已独立；`parse.dart` 的时间、计数、HTML 在各自文件里；`status_card.dart` 的文章/链接/转发块在 `status_card_blocks.dart`。

`user_page.dart` 是剩下最大的一块，但它是自洽的：资料头吸顶、分栏懒加载、封面展开高度是同一套状态。要动时按「资料头 / 分栏列表 / 分栏各自的墙」切，不要为了行数把它拆散。

## 9. 有意保留的结构

1. `core/api.dart` 和 `core/session.dart` 互相 import：`WeiboApi` 从 `Session` 取 Cookie，`Session.refresh()` 又调用 `WeiboApi.config()` 检查登录。Dart 允许循环 import，两者都是懒加载的单例，不会有初始化顺序问题。拆开需要引入接口或回调注入，复杂度大于收益，所以保留。
2. `StatusStore.toggleLike` 里直接调用 `Haptic`，状态层带了 UI 副作用。所有点赞入口都需要同样的手感，放在一处比每个调用方各写一遍更不容易漏。
