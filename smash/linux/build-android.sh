#!/usr/bin/env bash
# SMASH-IT-OUT fork: build the Android APK (arm64) and the Flutter-Rust bridge files.
#
# Runs inside the Docker image smash/linux/Dockerfile (BuildBot on Blackbox, through
# smash/build.ps1) or on any Ubuntu 22.04+ with the Dockerfile's packages. It mirrors
# upstream's CI (.github/workflows/bridge.yml and flutter-build.yml, Android job),
# which this fork never runs on GitHub.
#
#   smash/linux/build-android.sh <out-dir> [version]      e.g. out V1.12345
#
# Environment:
#   TOOLS        where toolchains are kept between builds (default ~/.cache/rustdesk-tools)
#   KEYSTORE_DIR where the APK signing key is kept (default $TOOLS/keys). The key is made
#                once and must never be lost: every APK is signed with it, so each build
#                installs over the last.
#   ONLY         bridge | apk | all (default all)
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:?usage: build-android.sh <out-dir> [version]}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
# smash\build.ps1 passes the number in: git in the container may refuse the
# mounted repo (safe.directory) before it is configured below.
COUNT="${SMASH_BUILD_NUMBER:-$(git -C "$REPO" rev-list --count HEAD 2>/dev/null || echo 0)}"
export SMASH_BUILD_NUMBER="$COUNT"
VERSION="${2:-V1.$COUNT}"
TOOLS="${TOOLS:-$HOME/.cache/rustdesk-tools}"
KEYSTORE_DIR="${KEYSTORE_DIR:-$TOOLS/keys}"
ONLY="${ONLY:-all}"
mkdir -p "$TOOLS" "$KEYSTORE_DIR"

# Versions: the same as upstream's CI (flutter-build.yml / bridge.yml env).
FLUTTER_VERSION=3.24.5
BRIDGE_FLUTTER_VERSION=3.22.3
RUST_VERSION=1.75
CARGO_NDK_VERSION=3.1.2
CARGO_EXPAND_VERSION=1.0.95
FRB_VERSION=1.80.1
NDK_VERSION=r28c
VCPKG_COMMIT_ID="$(grep -m1 'VCPKG_COMMIT_ID:' "$REPO/.github/workflows/flutter-build.yml" | sed -E 's/.*"([0-9a-f]+)".*/\1/')"
ANDROID_PLATFORM=android-36
ANDROID_BUILD_TOOLS=36.0.0

log() { echo "[$(date +%H:%M:%S)] $*"; }

export CARGO_HOME="$TOOLS/cargo" RUSTUP_HOME="$TOOLS/rustup"
export PATH="$CARGO_HOME/bin:$PATH"

ensure_rust() {
  if [ ! -x "$CARGO_HOME/bin/rustup" ]; then
    log "installing rustup"
    curl -sSfL -o "$TOOLS/rustup-init" https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init
    chmod +x "$TOOLS/rustup-init"
    "$TOOLS/rustup-init" -y --no-modify-path --default-toolchain none --profile minimal
    rm -f "$TOOLS/rustup-init"
  fi
  rustup toolchain install "$RUST_VERSION" --profile minimal -c rustfmt >/dev/null
  rustup default "$RUST_VERSION" >/dev/null
  rustup target add aarch64-linux-android >/dev/null
  have() { cargo install --list | grep -q "^$1 v$2:"; }
  have cargo-ndk "$CARGO_NDK_VERSION" || cargo install cargo-ndk --version "$CARGO_NDK_VERSION" --locked
}

ensure_flutter() {   # $1 = version; prints its bin dir
  local v="$1" dir="$TOOLS/flutter-$1"
  if [ ! -x "$dir/bin/flutter" ]; then
    log "downloading Flutter $v" >&2
    curl -sSfL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${v}-stable.tar.xz" \
      | tar -xJ -C "$TOOLS"
    mv "$TOOLS/flutter" "$dir"
    if [ "$v" = "3.24.5" ]; then   # upstream patches 3.24.x the same way (dropdown menu filter)
      git -C "$dir" apply "$REPO/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff"
    fi
    "$dir/bin/flutter" config --no-analytics >/dev/null 2>&1 || true
  fi
  # Every run: the container is new each build, so a safe.directory set when Flutter was
  # downloaded is gone next time, and Flutter then reads its version as 0.0.0-unknown (31 Dec 2026).
  git config --global --get-all safe.directory | grep -qxF "$dir" \
    || git config --global --add safe.directory "$dir"
  echo "$dir/bin"
}

ensure_android() {
  export ANDROID_HOME="$TOOLS/android-sdk" ANDROID_SDK_ROOT="$TOOLS/android-sdk"
  export ANDROID_NDK_HOME="$TOOLS/android-ndk-$NDK_VERSION" ANDROID_NDK_ROOT="$TOOLS/android-ndk-$NDK_VERSION"
  if [ ! -d "$ANDROID_NDK_HOME" ]; then
    log "downloading Android NDK $NDK_VERSION"
    curl -sSfL -o "$TOOLS/ndk.zip" "https://dl.google.com/android/repository/android-ndk-${NDK_VERSION}-linux.zip"
    unzip -q "$TOOLS/ndk.zip" -d "$TOOLS" && rm "$TOOLS/ndk.zip"
  fi
  local sdkm="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
  if [ ! -x "$sdkm" ]; then
    log "downloading Android command-line tools"
    mkdir -p "$ANDROID_HOME/cmdline-tools"
    curl -sSfL -o "$TOOLS/clt.zip" "https://dl.google.com/android/repository/commandlinetools-linux-13114758_latest.zip"
    unzip -q "$TOOLS/clt.zip" -d "$ANDROID_HOME/cmdline-tools" && rm "$TOOLS/clt.zip"
    mv "$ANDROID_HOME/cmdline-tools/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest"
  fi
  if [ ! -d "$ANDROID_HOME/platforms/$ANDROID_PLATFORM" ] || [ ! -d "$ANDROID_HOME/build-tools/$ANDROID_BUILD_TOOLS" ]; then
    yes | "$sdkm" --licenses >/dev/null 2>&1 || true
    "$sdkm" "platform-tools" "platforms;$ANDROID_PLATFORM" "build-tools;$ANDROID_BUILD_TOOLS" >/dev/null
  fi
}

ensure_vcpkg() {
  export VCPKG_ROOT="$TOOLS/vcpkg"
  if [ ! -d "$VCPKG_ROOT/.git" ]; then
    log "cloning vcpkg"
    git clone -q https://github.com/microsoft/vcpkg "$VCPKG_ROOT"
  fi
  if [ "$(git -C "$VCPKG_ROOT" rev-parse HEAD)" != "$VCPKG_COMMIT_ID" ]; then
    git -C "$VCPKG_ROOT" fetch -q origin
    git -C "$VCPKG_ROOT" checkout -q "$VCPKG_COMMIT_ID"
    rm -f "$VCPKG_ROOT/vcpkg"
  fi
  [ -x "$VCPKG_ROOT/vcpkg" ] || "$VCPKG_ROOT/bootstrap-vcpkg.sh" -disableMetrics
}

BRIDGE_FILES=(src/bridge_generated.rs src/bridge_generated.io.rs flutter/lib/generated_bridge.dart
  flutter/lib/generated_bridge.freezed.dart flutter/macos/Runner/bridge_generated.h flutter/ios/Runner/bridge_generated.h)

build_bridge() {
  # The bridge depends only on src/flutter_ffi.rs: skip when it has not changed.
  local stamp="$TOOLS/smash-bridge.stamp" want
  want="$(sha256sum "$REPO/src/flutter_ffi.rs" | cut -d' ' -f1)-$FRB_VERSION"
  local all=1
  for f in "${BRIDGE_FILES[@]}"; do [ -f "$REPO/$f" ] || all=0; done
  if [ "$all" = 1 ] && [ "$(cat "$stamp" 2>/dev/null)" = "$want" ]; then
    log "bridge: up to date"; return
  fi
  local fb; fb="$(ensure_flutter "$BRIDGE_FLUTTER_VERSION")"
  cargo install --list | grep -q "^cargo-expand v$CARGO_EXPAND_VERSION:" \
    || cargo install cargo-expand --version "$CARGO_EXPAND_VERSION" --locked
  cargo install --list | grep -q "^flutter_rust_bridge_codegen v$FRB_VERSION:" \
    || cargo install flutter_rust_bridge_codegen --version "$FRB_VERSION" --features uuid --locked
  # Upstream generates the bridge with Flutter 3.22 and an older pubspec: do it in a
  # copy, so the workspace's pubspec stays as it is.
  local work="$TOOLS/bridge-work"
  rm -rf "$work" && mkdir -p "$work"
  log "bridge: copying the source"
  tar -C "$REPO" --exclude=./target --exclude=./flutter/build --exclude=./flutter/.dart_tool --exclude=./.git -cf - . | tar -C "$work" -xf -
  ( cd "$work"
    sed -i -e 's/extended_text: 14.0.0/extended_text: 13.0.0/g' flutter/pubspec.yaml
    patch -s -p1 < .github/patches/flutter_3.22_bridge_pubspec.lock.diff
    ( cd flutter && PATH="$fb:$PATH" flutter pub get --enforce-lockfile >/dev/null )
    log "bridge: generating"
    PATH="$fb:$PATH" CARGO_TARGET_DIR="$TOOLS/bridge-target" flutter_rust_bridge_codegen \
      --rust-input ./src/flutter_ffi.rs --dart-output ./flutter/lib/generated_bridge.dart \
      --c-output ./flutter/macos/Runner/bridge_generated.h
    cp ./flutter/macos/Runner/bridge_generated.h ./flutter/ios/Runner/bridge_generated.h )
  for f in "${BRIDGE_FILES[@]}"; do cp "$work/$f" "$REPO/$f"; done
  echo "$want" > "$stamp"
  log "bridge: done"
}

ensure_key() {
  local jks="$KEYSTORE_DIR/rustdesk-smash.jks" pw="$KEYSTORE_DIR/rustdesk-smash.password"
  if [ ! -f "$jks" ]; then
    log "making the APK signing key (once; keep $KEYSTORE_DIR safe)"
    head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' > "$pw"
    keytool -genkeypair -noprompt -keystore "$jks" -alias rustdesk-smash -keyalg RSA -keysize 4096 \
      -validity 36500 -storepass "$(cat "$pw")" -keypass "$(cat "$pw")" \
      -dname "CN=SMASH-IT-OUT RustDesk, O=SMASH-IT-OUT" >/dev/null
  fi
  cat > "$REPO/flutter/android/key.properties" <<KP
storePassword=$(cat "$pw")
keyPassword=$(cat "$pw")
keyAlias=rustdesk-smash
storeFile=$jks
KP
}

build_apk() {
  ensure_android
  ensure_vcpkg
  log "vcpkg: arm64-v8a libraries (the first build takes a long time)"
  "$REPO/flutter/build_android_deps.sh" arm64-v8a
  log "rust: librustdesk for arm64"
  # bindgen (hwcodec, scrap) gets no Android sysroot from cargo-ndk without --bindgen, so clang
  # read the build box's /usr/include and stopped at "'bits/libc-header-start.h' file not
  # found" (31 Dec 2026). Give it the NDK's, as `cargo ndk --bindgen` would.
  local sysroot="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/sysroot"
  export BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android="--sysroot=$sysroot -I$sysroot/usr/include/aarch64-linux-android"
  ( cd "$REPO" && ./flutter/ndk_arm64.sh )
  local jni="$REPO/flutter/android/app/src/main/jniLibs/arm64-v8a"
  mkdir -p "$jni"
  cp "${CARGO_TARGET_DIR:-$REPO/target}/aarch64-linux-android/release/liblibrustdesk.so" "$jni/librustdesk.so"
  cp "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" "$jni/"
  ensure_key
  local fl; fl="$(ensure_flutter "$FLUTTER_VERSION")"
  sed -i "s/org.gradle.jvmargs=-Xmx1024M/org.gradle.jvmargs=-Xmx2g/g" "$REPO/flutter/android/gradle.properties"
  log "flutter: APK"
  ( cd "$REPO/flutter"
    PATH="$fl:$PATH" flutter pub get --enforce-lockfile >/dev/null
    PATH="$fl:$PATH" flutter build apk --release --target-platform android-arm64 --split-per-abi \
      --build-number "$COUNT" )
  git -C "$REPO" checkout -q -- flutter/android/gradle.properties
  cp "$REPO/flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk" "$OUT/rustdesk-$VERSION.apk"
  log "APK: $OUT/rustdesk-$VERSION.apk"
}

git config --global --add safe.directory "$REPO" 2>/dev/null || true
git -C "$REPO" submodule update --init --recursive -q
ensure_rust
case "$ONLY" in
  bridge) build_bridge ;;
  apk) build_apk ;;
  all) build_bridge; build_apk ;;
  *) echo "ONLY must be bridge, apk or all" >&2; exit 2 ;;
esac
