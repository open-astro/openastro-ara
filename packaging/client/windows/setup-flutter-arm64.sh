#!/usr/bin/env bash
# Put Flutter on a Windows runner with an ARM64 processor (#2398). Flutter has no archive for
# it, but a checkout of its tag gets the ARM64 Dart itself. ci.yml and release.yml call this.
#
#   packaging/client/windows/setup-flutter-arm64.sh <version> <new folder>
set -euo pipefail
version="$1" folder="$2"

# A tag can be moved. Flutter's own list of releases says which commit a version is.
commit="$(curl -fsSL --retry 3 https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json |
  python -c 'import json, sys; sys.stdout.write(" ".join({r["hash"] for r in json.load(sys.stdin)["releases"] if r["version"] == sys.argv[1]}))' "$version")"
git clone -q --depth 1 -b "$version" https://github.com/flutter/flutter.git "$folder"
got="$(git -C "$folder" rev-parse HEAD)"
if [ "$got" != "$commit" ]; then
  echo "::error::Flutter $version is commit $got, but Flutter's list of releases says '${commit}'"
  exit 1
fi
cygpath -w "$folder/bin" >> "$GITHUB_PATH"
