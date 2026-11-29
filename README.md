# INF

一个用 Flutter 写的微博第三方 Android 客户端，通过微博网页版接口访问你自己的账号。

> 个人学习项目，与新浪微博官方无关。请只用它登录你自己的账号，并遵守微博的用户协议。

## 功能

- **首页**：关注流与分组、热门、热搜三页左右滑动；热搜页可切换热搜 / 文娱 / 社会 / 生活 / 体育榜。
- **微博**：正文、评论与楼中楼、转发列表、点赞、图片查看器、视频播放、生成长图；自己发的微博可以再编辑（文字），被编辑过的可以查看编辑记录。
- **热搜与话题**：榜单排名与标签、导语、主持人、热度与 24 小时阅读趋势、上榜记录、相关搜索，以及综合 / 实时 / 热门 / 视频分流。
- **搜索**：输入时的联想词与相关用户、热搜、历史、微博和用户结果。
- **发布**：发微博、转发、评论与回复，支持多图、@、话题、表情和草稿。
- **消息**：通知、私信与群聊。
- **个人**：主页封面、头像大图、简介、会员等级与我的微博；关注 / 粉丝、好友、超话、赞过、浏览记录、草稿箱。
- **外观**：经典与毛玻璃两种风格，浅色 / 深色，四种主题色，文字大小可调；全应用的触感反馈。

## 构建

需要 Flutter 3.x 和带 NDK 的 Android SDK。

```bash
flutter pub get
flutter build apk --release --target-platform android-arm64
```

产物在 `build/app/outputs/flutter-apk/app-release.apk`。

release 构建默认用 `android/app/debug.keystore` 签名，这个文件不在仓库里：自己生成一个，或者改 `android/app/build.gradle.kts` 里的 `signingConfig`。

### 鸿蒙 NEXT（手机与平板）

需要 OpenHarmony 版 Flutter（[flutter_flutter](https://gitcode.com/openharmony-tpc/flutter_flutter) 的 `oh-3.47.7-preview` 分支）和 HarmonyOS command-line-tools（`DEVECO_SDK_HOME` 指向其中的 `sdk`，`PATH` 里有 `ohpm`、`hvigorw`、`hdc`）。

```bash
flutter pub get
flutter build hap --release
```

产物在 `ohos/entry/build/default/outputs/default/`。仓库里没有签名配置，构建出来是 `entry-default-unsigned.hap`：用 DevEco Studio 打开 `ohos/`，在 File → Project Structure → Signing Configs 里勾选自动签名后再构建，才能装到设备上。

用官方 Flutter 构建 Android 不受影响：鸿蒙插件只在 `ohos` 平台注册。

## 在 GitHub Actions 上构建

### 打标签发版

版本号改好（`pubspec.yaml` 的 `version`、`ohos/AppScope/app.json5` 的 `versionName` / `versionCode`、`lib/core/version.dart` 三处一致）并在 `main` 上之后，打一个和版本号同名的标签推上去，就会自动编译并把 APK 和 HAP 发到 Release：

```bash
git tag -a 1.5.0 -m "INF 1.5.0" -m "（正文：这个项目有什么功能，概述即可）"
git push origin main 1.5.0
```

- 标签名必须是纯版本号（`1.5.0`，`v1.5.0` 也可以），且与 `pubspec.yaml` 里的版本一致；不一致时 `release.yml` 的第一个 job 几秒内就失败，不会白跑 Gradle。`clt-*`、`backup/*` 这类标签不触发。
- 标签正文原样成为 Release 说明，workflow 只补一行版本号和安装方式、sha256。正文按「这个项目有什么功能」写，概述即可，不必只列本版改动：Release 页是别人第一次看到这个项目的地方。
- 打轻量标签（`git tag 1.5.0`，没有 `-m`）也可以：说明改成「上个发布标签以来的提交」自动生成。
- 产物是 `INF-<版本>.apk` 和 `INF-<版本>-unsigned.hap`。重跑同一个标签会覆盖附件和说明，不会重复建 Release。
- 鸿蒙包在发版流程里只出 unsigned；要签名就在 Actions 页面手动跑 `build-hap.yml` 并勾上 `sign`。

### 其他 workflow

- `build-apk.yml`：Android 包，push 到 `main` 时会跑，也被 `release.yml` 调用。需要 secret `DEBUG_KEYSTORE_BASE64`（`base64 -w0 android/debug.keystore`），否则签名那步会失败。
- `build-hap.yml`：鸿蒙包，可在 Actions 页面手动触发，也被 `release.yml` 调用。要先有 `build-ohos-image.yml` 造出来的构建镜像。

### 鸿蒙的构建镜像

华为只允许登录后在官网下载 command-line-tools，CI 里拿不到，而完整装完是 7.1GB、单个发布附件又限 2GiB。所以镜像这样来：

1. 本地把一份安装好的 command-line-tools 打包（去掉纯 C++ 用的 `llvm`、`BiSheng` 和文档，7.1GB → 581MB）：

   ```bash
   tar -c -I "xz -T0 -3" -f clt.tar.xz \
     --exclude='command-line-tools/sdk/default/openharmony/native/llvm' \
     --exclude='command-line-tools/sdk/default/openharmony/native/docs' \
     --exclude='command-line-tools/sdk/default/hms/native/BiSheng' \
     --exclude='command-line-tools/sdk/default/hms/native/docs' \
     --exclude='command-line-tools/codelinter' \
     --exclude='command-line-tools/emulator' \
     --exclude='command-line-tools/arktsdoc' \
     command-line-tools
   ```

2. 传到某个 release 附件，然后跑 `build-ohos-image`，填这个 zip 的直链和版本号。镜像推到 `ghcr.io/<owner>/<repo>/ohos-clt`，`Dockerfile` 在 [`docker/ohos/`](docker/ohos/Dockerfile)。

`build-hap.yml` 里有个 `sign` 勾选框。不勾只出 `INF-<version>-unsigned.hap`；勾了需要 `OHOS_KEYSTORE_B64`、`OHOS_CERT_B64`、`OHOS_PROFILE_B64`、`OHOS_KEY_ALIAS`、`OHOS_KEY_PWD`、`OHOS_KEYSTORE_PWD` 六个 secret，对应 `.tools/ohos-signing/` 里那套材料。debug profile 只认登记过的设备，签出来的包给别人装不上。

## 代码结构

见 [`CODE_MAP.md`](CODE_MAP.md)。

## 测试

```bash
flutter test
```

## 许可

[MIT](LICENSE)。
