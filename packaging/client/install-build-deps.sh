#!/usr/bin/env bash
# Install what a build of the Linux app needs, on Ubuntu 24.04 or Debian. ci.yml and
# release.yml call it; docs/RUNNING.md has the same list for a person.
#
# clang/cmake/ninja/pkg-config: the Flutter Linux toolchain.
# libgtk-3-dev: the Flutter Linux embedder.
# libwebkit2gtk-4.1-dev: linux/runner/planetarium_overlay.cc (§36 native-webview
#   planetarium, pkg_check_modules REQUIRED).
# libsecret-1-dev + libjsoncpp-dev: flutter_secure_storage_linux.
# libgstreamer1.0-dev + libgstreamer-plugins-base1.0-dev: audioplayers_linux (§35.5
#   safety alarm, pkg_check_modules REQUIRED).
set -euo pipefail

sudo apt-get update
sudo apt-get install -y --no-install-recommends \
  clang cmake ninja-build pkg-config \
  libgtk-3-dev libwebkit2gtk-4.1-dev \
  libsecret-1-dev libjsoncpp-dev \
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
