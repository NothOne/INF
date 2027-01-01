
# INF

一个用 Flutter 写的微博第三方客户端，支持 Android、鸿蒙 NEXT 和 Linux 桌面（x64），通过微博网页版接口访问你自己的账号。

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

### Linux 桌面（x64）

需要 Flutter 3.47.x、clang/cmake/ninja、GTK3 开发包，以及 WebKitGTK 4.1 开发包（`libwebkit2gtk-4.1-dev`）；视频后端 `fvp` 首次构建会从 GitHub 下载约 11MB 的 `mdk-sdk` 并解压到 `third_party/fvp/linux/mdk-sdk/`（已在 `.gitignore` 里）。打包 RPM 还需要 `rpm`（提供 `rpmbuild`）：

```bash
sudo apt-get install clang cmake ninja-build pkg-config \
  libgtk-3-dev libwebkit2gtk-4.1-dev libass-dev libsqlite3-dev rpm
flutter pub get
flutter build linux --release
```

产物在 `build/linux/x64/release/bundle/`。要出安装包：

```bash
linux/packaging/build_packages.sh          # .deb、AppImage、.rpm 都打
# 也可以只打其中几种
linux/packaging/build_packages.sh deb
linux/packaging/build_packages.sh appimage
linux/packaging/build_packages.sh rpm
```

输出在 `build/linux/packages/`：`INF-<版本>-linux-<arch>.deb`、`.AppImage`、`.rpm`，`<arch>` 按构建机自动取 `x64` 或 `arm64`（也可用 `TARGET_ARCH=arm64` 覆盖；arm64 必须在 ARM64 主机上构建，Flutter 不允许 x64 交叉编译 arm64）。AppImage 在没有 FUSE 的环境里用 `--appimage-extract-and-run` 启动。三种包装完都是 `/opt/inf/` + `/usr/bin/inf`；依赖见 `linux/packaging/deb_depends.txt`（Debian/Ubuntu 系）和 `linux/packaging/rpm_requires.txt`（Fedora 系）。RPM 用 `sudo dnf install ./INF-<版本>-linux-<arch>.rpm` 安装。

Linux 版当前的行为与限制：

- 当前包在 Linux Mint 22.3（Ubuntu 24.04 基底）构建并验证，要求 `glibc` 与 `glib2.0 >= 2.79`（Ubuntu 24.04+、Mint 22.x、Debian 13+ 等），以及系统 WebKitGTK 4.1；老 UOS 20 / Deepin 20 / 麒麟 V10 SP1 只有 WebKitGTK 4.0，需要另走 Flatpak 或 CEF。
- 登录只支持扫码和网页登录（通过 WebKitGTK 内置 WebView）；没有 Android 的客户端长效登录（`libwbutil.so` 仅 arm64）。
- 视频/直播/实况/音频卡由 vendored `fvp` 播放；`fvp` 只声明 Linux 平台，不会影响 APK/HAP。
- 字体不随包：Linux 正文用系统 **Noto Sans**（拉丁）和 **Noto Sans CJK SC**（中文，存在 `Noto Sans SC` 时也会回退到它），不再用 Material 默认的 Roboto；Ubuntu/Mint 对应 `fonts-noto-core` + `fonts-noto-cjk`（deb 已放 Recommends），Fedora 对应 `google-noto-sans-fonts` + `google-noto-sans-cjk-fonts`。没有这些字体时会回退到 fontconfig 的默认无衬线字体。数字和展示文字仍用内置的 `InfDisplay`。
- 保存图片/视频写到 `~/Pictures/INF`；没有系统分享面板，“分享”会复制文件到 `~/Downloads/INF` 并把路径放进剪贴板（文本分享为复制到剪贴板）。
- 应用内更新在 Linux 上只打开 Release 页面，不会下载 APK；后续可加 AppImage 自更新。
- Linux 的 WebView 是盖在 Flutter 上面的 GTK 原生层，页面里的错误/加载遮罩出现时会临时卸载 WebView；登录、网页、验证码页都按这个方式处理。若某些 Wayland/NVIDIA 环境出现 WebView 黑屏，可用 `WEBKIT_DISABLE_DMABUF_RENDERER=1 inf` 启动。
- 本机/本地默认产 x64；ARM64 只能在 ARM64 主机（或 ARM64 CI runner）上原生构建，产物为 `-linux-arm64`。`fvp` 支持 Linux arm64（`mdk-sdk` 的 `lib/arm64`）；`webview_all_linux`、GTK/WebKitGTK 等依赖在 Ubuntu 24.04 arm64 上同样可用。

## 在 GitHub Actions 上构建

### 打标签发版

版本号改好（`pubspec.yaml` 的 `version`、`ohos/AppScope/app.json5` 的 `versionName` / `versionCode`、`lib/core/version.dart` 三处一致）并在 `main` 上之后，打一个和版本号同名的标签推上去，就会自动编译并把 APK、HAP 和 Linux 包发到 Release：

```bash
git tag -a 1.5.0 -m "INF 1.5.0" -m "（正文：这个项目有什么功能，概述即可）"
git push origin main 1.5.0
```

- 标签名必须是纯版本号（`1.5.0`，`v1.5.0` 也可以），且与 `pubspec.yaml` 里的版本一致；不一致时 `release.yml` 的第一个 job 几秒内就失败，不会白跑 Gradle。`clt-*`、`backup/*` 这类标签不触发。
- 标签正文原样成为 Release 说明，workflow 只补一行版本号和安装方式、sha256。正文按「这个项目有什么功能」写，概述即可，不必只列本版改动：Release 页是别人第一次看到这个项目的地方。
- 打轻量标签（`git tag 1.5.0`，没有 `-m`）也可以：说明改成「上个发布标签以来的提交」自动生成。
- 产物是 `INF-<版本>.apk`、`INF-<版本>-unsigned.hap`，以及 Linux 的 `INF-<版本>-linux-{x64,arm64}.{deb,AppImage,rpm}`。重跑同一个标签会覆盖附件和说明，不会重复建 Release。
- 鸿蒙包在发版流程里只出 unsigned；要签名就在 Actions 页面手动跑 `build-hap.yml` 并勾上 `sign`。
- Linux 构建失败不会阻塞 APK/HAP 发布；有产物就会一起上传并在 Release 说明里列出。

### 其他 workflow

- `build-apk.yml`：Android 包，push 到 `main` 时会跑，也被 `release.yml` 调用。需要 secret `DEBUG_KEYSTORE_BASE64`（`base64 -w0 android/debug.keystore`），否则签名那步会失败。
- `build-hap.yml`：鸿蒙包，可在 Actions 页面手动触发，也被 `release.yml` 调用。要先有 `build-ohos-image.yml` 造出来的构建镜像。
- `build-linux.yml`：Linux 包（x64 和 arm64 的 `.deb` / `.AppImage` / `.rpm`），push 到 `dev`/`main`、手动触发或 `release.yml` 调用；不需要 secret。矩阵里 x64 跑 `ubuntu-24.04`，arm64 跑 `ubuntu-24.04-arm`；两步都安装 `clang/cmake/ninja/libgtk-3-dev/libwebkit2gtk-4.1-dev/libass-dev/libsqlite3-dev/rpm`，缓存 `fvp` 的 `mdk-sdk` 下载；产物 artifact 名为 `inf-linux-{x64,arm64}-<sha>`。arm64 job 因为 Flutter 不发布 Linux arm64 SDK 包，会 clone 3.47.7 tag 后用 `flutter --version` / `flutter precache --linux` 引导原生 Dart SDK 和 ARM64 引擎。因为构建机是 Ubuntu 24.04，产物的 glib 下限仍是 2.80（Ubuntu 24.04+ / Mint 22.x）；要覆盖 22.04 / Debian 12 需要换到 22.04 构建环境并同步下调依赖下限。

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
