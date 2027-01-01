# fvp 0.41.0 patches

Source: <https://pub.dev/packages/fvp> (BSD-3-Clause, see `LICENSE`).

1. `pubspec.yaml` declares only the `linux` plugin platform. Upstream also registers on Android
   and HarmonyOS; keeping it out of those builds leaves the existing `video_player_android` /
   vendored `video_player_ohos` implementations untouched.
2. `linux/CMakeLists.txt` pins `mdk-sdk` to the v0.41.0 GitHub release instead of upstream's
   SourceForge nightly URL, with the matching archive SHA-256 for x64 (`mdk-sdk-linux-x64.tar.xz`)
   and arm64 (`mdk-sdk-linux.tar.xz`).
3. Only `lib/`, `linux/`, `cmake/`, `pubspec.yaml`, `README.md`, `CHANGELOG.md` and `LICENSE` are
   vendored; Android/iOS/macOS/Windows/OHOS/elinux sources and tests/example are omitted.

`linux/mdk-sdk/` and `linux/mdk-sdk-linux-x64.tar.xz` are build downloads, not committed (see
`.gitignore`).
