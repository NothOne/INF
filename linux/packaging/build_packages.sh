#!/usr/bin/env bash
# Packages an already-built `flutter build linux --release` bundle as a .deb, AppImage and/or .rpm.
# Usage: linux/packaging/build_packages.sh [deb] [appimage] [rpm]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${OUT:-$ROOT/build/linux/packages}"
PACKAGING="$ROOT/linux/packaging"
MAINTAINER="NothOne <348757580+NothOne@users.noreply.github.com>"

# Flutter Linux builds for the machine they run on: arm64 packages have to come from an arm64
# host (the tool refuses x64 -> arm64 cross builds). TARGET_ARCH overrides the host detection.
TARGET_ARCH="${TARGET_ARCH:-$(uname -m)}"
case "$TARGET_ARCH" in
  x86_64|amd64|x64)
    ARCH=x64; DEB_ARCH=amd64; RPM_ARCH=x86_64; APPIMAGE_ARCH=x86_64; APPIMAGE_TOOL_ARCH=x86_64 ;;
  aarch64|arm64)
    ARCH=arm64; DEB_ARCH=arm64; RPM_ARCH=aarch64; APPIMAGE_ARCH=aarch64; APPIMAGE_TOOL_ARCH=aarch64 ;;
  *) echo "unsupported target architecture: $TARGET_ARCH" >&2; exit 1 ;;
esac
BUNDLE="${BUNDLE:-$ROOT/build/linux/${ARCH}/release/bundle}"

read -r NAME BUILD <<<"$(sed -nE 's/^version:[[:space:]]*([^+[:space:]]+)\+([0-9]+).*/\1 \2/p' "$ROOT/pubspec.yaml")"
[ -n "${NAME:-}" ] && [ -n "${BUILD:-}" ] || { echo "pubspec.yaml has no version: x.y.z+build" >&2; exit 1; }
VERSION="${NAME}+${BUILD}"

[ -x "$BUNDLE/inf_flutter" ] || { echo "missing bundle: $BUNDLE (run flutter build linux --release first)" >&2; exit 1; }

TARGETS=("$@")
[ "${#TARGETS[@]}" -gt 0 ] || TARGETS=(deb appimage rpm)

# Shared payload: /opt/inf with the Flutter bundle, /usr/bin/inf plus desktop integration.
stage_payload() {
  local stage="$1"
  install -Dm755 "$BUNDLE/inf_flutter" "$stage/opt/inf/inf"
  cp -a "$BUNDLE/lib" "$BUNDLE/data" "$stage/opt/inf/"
  mkdir -p "$stage/usr/bin"
  ln -sfn /opt/inf/inf "$stage/usr/bin/inf"
  install -Dm644 "$PACKAGING/inf.png" "$stage/usr/share/icons/hicolor/256x256/apps/inf.png"
  install -Dm644 "$PACKAGING/inf.desktop" "$stage/usr/share/applications/inf.desktop"
  install -Dm644 "$PACKAGING/app.inf.inf_flutter.metainfo.xml" "$stage/usr/share/metainfo/app.inf.inf_flutter.metainfo.xml"
  install -Dm644 "$ROOT/LICENSE" "$stage/usr/share/doc/inf/copyright"
  install -Dm644 "$ROOT/third_party/fvp/LICENSE" "$stage/usr/share/doc/inf/licenses/fvp-LICENSE"
  install -Dm644 "$ROOT/third_party/webview_all_linux/LICENSE" "$stage/usr/share/doc/inf/licenses/webview_all_linux-LICENSE"
}

build_deb() {
  local stage="$OUT/deb/inf_${VERSION}_${DEB_ARCH}"
  rm -rf "$stage"
  stage_payload "$stage"

  local deps installed_size
  deps="$(paste -sd ',' "$PACKAGING/deb_depends.txt" | sed 's/,/, /g')"
  installed_size="$(du -sk "$stage" | cut -f1)"
  install -d "$stage/DEBIAN"
  cat > "$stage/DEBIAN/control" <<CONTROL
Package: inf
Version: $VERSION
Section: net
Priority: optional
Architecture: $DEB_ARCH
Installed-Size: $installed_size
Maintainer: $MAINTAINER
Depends: $deps
Recommends: fonts-noto-core, fonts-noto-cjk, fonts-noto-color-emoji
Homepage: https://github.com/NothOne/INF
Description: third-party Weibo client
 INF is a third-party Weibo client written in Flutter. It reads the mobile web
 endpoints with the cookies of your own account and supports timelines, posts,
 comments, direct messages, live rooms and more.
CONTROL
  cat > "$stage/DEBIAN/postinst" <<'POSTINST'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q /usr/share/applications || true; fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then gtk-update-icon-cache -q -t /usr/share/icons/hicolor || true; fi
exit 0
POSTINST
  cat > "$stage/DEBIAN/postrm" <<'POSTRM'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q /usr/share/applications || true; fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then gtk-update-icon-cache -q -t /usr/share/icons/hicolor || true; fi
exit 0
POSTRM
  chmod 755 "$stage/DEBIAN/postinst" "$stage/DEBIAN/postrm"
  if command -v desktop-file-validate >/dev/null 2>&1; then desktop-file-validate "$PACKAGING/inf.desktop"; fi

  local file="$OUT/INF-${NAME}-linux-${ARCH}.deb"
  rm -f "$file"
  dpkg-deb --root-owner-group -Zxz -b "$stage" "$file" >/dev/null
  echo "deb: $file"
}

build_rpm() {
  local rpmbuild="${RPMBUILD:-}"
  local rpm_env=()
  if [ -z "$rpmbuild" ] && ! command -v rpmbuild >/dev/null 2>&1 && [ "$ARCH" = x64 ]; then
    local local_root="$ROOT/.tools/linux-dev/rpm-root"
    if [ -x "$local_root/usr/bin/rpmbuild" ]; then
      rpmbuild="$local_root/usr/bin/rpmbuild"
      rpm_env=(env "PATH=$local_root/usr/bin:$PATH" "LD_LIBRARY_PATH=$local_root/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "RPM_CONFIGDIR=$local_root/usr/lib/rpm")
    fi
  fi
  if [ -z "$rpmbuild" ]; then
    if command -v rpmbuild >/dev/null 2>&1; then
      rpmbuild="$(command -v rpmbuild)"
    else
      echo "rpmbuild not found; install rpm (Ubuntu/Debian) or rpm-build (Fedora)" >&2
      return 1
    fi
  fi

  local topdir="$OUT/rpm/topdir" stage="$OUT/rpm/stage"
  rm -rf "$topdir" "$stage"
  mkdir -p "$topdir"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS}
  stage_payload "$stage"

  local spec="$topdir/SPECS/inf.spec"
  {
    echo "Name: inf"
    echo "Version: $NAME"
    echo "Release: $BUILD"
    echo "Summary: Third-party Weibo client"
    echo "License: MIT"
    echo "URL: https://github.com/NothOne/INF"
    echo "BuildArch: $RPM_ARCH"
    echo "AutoReqProv: no"
    sed 's/^/Requires: /' "$PACKAGING/rpm_requires.txt"
    echo "Recommends: google-noto-sans-fonts"
    echo "Recommends: google-noto-sans-cjk-fonts"
    echo "Recommends: google-noto-color-emoji-fonts"
    echo
    echo "%description"
    echo "INF is a third-party Weibo client written in Flutter. It reads the mobile web"
    echo "endpoints with the cookies of your own account and supports timelines, posts,"
    echo "comments, direct messages, live rooms and more."
    echo
    echo "%prep"
    echo "%build"
    echo "%install"
    echo 'rm -rf %{buildroot}'
    echo 'mkdir -p %{buildroot}'
    echo 'cp -a %{inf_stage}/. %{buildroot}/'
    echo
    echo "%post"
    echo 'if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q /usr/share/applications || true; fi'
    echo 'if command -v gtk-update-icon-cache >/dev/null 2>&1; then gtk-update-icon-cache -q -t /usr/share/icons/hicolor || true; fi'
    echo
    echo "%postun"
    echo 'if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q /usr/share/applications || true; fi'
    echo 'if command -v gtk-update-icon-cache >/dev/null 2>&1; then gtk-update-icon-cache -q -t /usr/share/icons/hicolor || true; fi'
    echo
    echo "%files"
    echo "/opt/inf"
    echo "/usr/bin/inf"
    echo "/usr/share/applications/inf.desktop"
    echo "/usr/share/icons/hicolor/256x256/apps/inf.png"
    echo "/usr/share/metainfo/app.inf.inf_flutter.metainfo.xml"
    echo "/usr/share/doc/inf"
  } > "$spec"

  "${rpm_env[@]}" "$rpmbuild" -bb \
    --define "_topdir $topdir" \
    --define "inf_stage $stage" \
    "$spec" >/dev/null

  local built
  built="$(find "$topdir/RPMS" -name '*.rpm' -print -quit)"
  [ -n "$built" ] || { echo "rpmbuild produced no package" >&2; return 1; }
  local file="$OUT/INF-${NAME}-linux-${ARCH}.rpm"
  cp -f "$built" "$file"
  echo "rpm: $file"
}

build_appimage() {
  local tool="${APPIMAGETOOL:-}"
  if [ -z "$tool" ]; then
    if command -v appimagetool >/dev/null 2>&1; then
      tool="$(command -v appimagetool)"
    elif [ -f "$ROOT/.tools/linux-dev/dl/appimagetool-${APPIMAGE_TOOL_ARCH}.AppImage" ]; then
      tool="$ROOT/.tools/linux-dev/dl/appimagetool-${APPIMAGE_TOOL_ARCH}.AppImage"
    else
      local cache="${XDG_CACHE_HOME:-$HOME/.cache}/inf-packaging"
      mkdir -p "$cache"
      tool="$cache/appimagetool-${APPIMAGE_TOOL_ARCH}.AppImage"
      if [ ! -f "$tool" ]; then
        echo "downloading appimagetool ($APPIMAGE_TOOL_ARCH)..." >&2
        curl -fsSL -o "$tool" "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-${APPIMAGE_TOOL_ARCH}.AppImage"
        chmod +x "$tool"
      fi
    fi
  fi
  [ -x "$tool" ] || chmod +x "$tool"

  local dir="$OUT/appimage/INF.AppDir"
  rm -rf "$dir"
  install -Dm755 "$BUNDLE/inf_flutter" "$dir/inf"
  cp -a "$BUNDLE/lib" "$BUNDLE/data" "$dir/"
  install -Dm644 "$PACKAGING/inf.png" "$dir/inf.png"
  ln -sfn inf.png "$dir/.DirIcon"
  install -Dm644 "$PACKAGING/inf.desktop" "$dir/inf.desktop"
  install -Dm755 "$PACKAGING/AppRun" "$dir/AppRun"

  local file="$OUT/INF-${NAME}-linux-${ARCH}.AppImage"
  rm -f "$file"
  APPIMAGE_EXTRACT_AND_RUN=1 ARCH="$APPIMAGE_ARCH" VERSION="$VERSION" NO_STRIP=1 "$tool" "$dir" "$file"
  chmod +x "$file"
  echo "appimage: $file"
}

mkdir -p "$OUT"
for target in "${TARGETS[@]}"; do
  case "$target" in
    deb) build_deb ;;
    appimage) build_appimage ;;
    rpm) build_rpm ;;
    *) echo "unknown target: $target" >&2; exit 1 ;;
  esac
done
echo "sha256:"
for f in "$OUT"/INF-"$NAME"-linux-"$ARCH".*; do [ -f "$f" ] && sha256sum "$f"; done
