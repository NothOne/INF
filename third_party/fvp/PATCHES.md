# fvp 0.41.0 patches

Source: <https://pub.dev/packages/fvp> (BSD-3-Clause, see `LICENSE`).

1. `pubspec.yaml` declares only the `linux` and `windows` plugin platforms. Upstream also
   registers on Android and HarmonyOS; keeping it out of those builds leaves the existing
   `video_player_android` / vendored `video_player_ohos` implementations untouched.
2. `linux/CMakeLists.txt` and `windows/CMakeLists.txt` pin `mdk-sdk` to the v0.41.0 GitHub release
   instead of upstream's SourceForge nightly URL, with the matching archive SHA-256 for Linux x64
   (`mdk-sdk-linux-x64.tar.xz`), Linux arm64 (`mdk-sdk-linux.tar.xz`), Windows x64
   (`mdk-sdk-windows-x64-vs2026.7z`), and Windows arm64 (`mdk-sdk-windows-vs2026.7z`).
3. Only `lib/`, `linux/`, `windows/`, `cmake/`, `pubspec.yaml`, `README.md`, `CHANGELOG.md` and
   `LICENSE` are vendored; Android/iOS/macOS/OHOS/elinux sources and tests/example are omitted.

`linux/mdk-sdk/`, `linux/mdk-sdk-linux-x64.tar.xz`, `windows/mdk-sdk/`, and
`windows/mdk-sdk-windows-*.7z` are build downloads, not committed (see `.gitignore`).
