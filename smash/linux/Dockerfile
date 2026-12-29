# SMASH-IT-OUT fork: the Linux build box for the Android APK and the Flutter-Rust bridge.
# smash/build.ps1 builds and runs it on Blackbox (Docker Desktop). Toolchains (Rust,
# Flutter, NDK, vcpkg) are not in the image: build-android.sh puts them in the /tools
# volume, so a new image does not download them again.
FROM ubuntu:22.04
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8
# build-essential brings `make`: vcpkg builds ffmpeg and libvpx with configure + make. Without
# it the ffmpeg step ended with "Error code: 127" (command not found), 27 Dec 2026.
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential ca-certificates clang cmake curl file git g++ libclang-dev libgtk-3-dev llvm-dev \
      make nasm ninja-build perl yasm \
      pkg-config unzip wget xz-utils zip patch openjdk-17-jdk-headless \
      libxdo-dev libxcb-randr0-dev libxcb-shape0-dev libxcb-xfixes0-dev libxfixes-dev libasound2-dev \
      libpulse-dev libva-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libunwind-dev \
      autoconf automake libtool python3 \
    && rm -rf /var/lib/apt/lists/*
ENV JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
WORKDIR /src
