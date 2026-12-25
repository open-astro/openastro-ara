#!/usr/bin/env bash
# build-release.sh — build the openastroara-server package of a release, from this
# checkout to the .deb.
#
# Usage, as root on arm64 Debian 13 (trixie). A clean debian:trixie container will do:
#   packaging/build-release.sh --install-deps   install the build tools and the .NET SDK
#   packaging/build-release.sh [<output-dir>]   build the package (default: ./dist)
#
# Produces: <output-dir>/openastroara-server_<version>_arm64.deb, for the version in the
# VERSION file. The checkout needs its submodules.
#
# Two things run it for a release tag: .github/workflows/release.yml, as a check, and the
# OpenAstro apt repository (open-astro/apt-openastro-net), which publishes the package that it
# builds. The name of this file, the two ways to call it and the name of the package are a
# contract with that repository (docs/RELEASES.md).
#
# ci.yml has the same four build steps for every pull request, cross-compiled on x64.

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ "${1:-}" = "--install-deps" ]; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  # The last three are for .NET itself. visudo (sudo) and python3 are for the checks in build-deb.sh.
  apt-get install -y -qq --no-install-recommends \
    curl gcc libc6-dev fpc python3 sudo ca-certificates libicu76 libssl3t64
  # Debian has no .NET package. This is Microsoft's own installer, the one that
  # actions/setup-dotnet runs too. It takes the SDK that global.json names.
  installer="$(mktemp)"
  curl -fsSL --retry 3 -o "$installer" https://dot.net/v1/dotnet-install.sh
  bash "$installer" --jsonfile global.json --install-dir /usr/local/share/dotnet --no-path
  rm -f "$installer"
  ln -sf /usr/local/share/dotnet/dotnet /usr/local/bin/dotnet
  exit 0
fi

OUTPUT_DIR="${1:-./dist}"
VERSION="$(python3 scripts/version.py --deb)"
PUBLISH_DIR="$(mktemp -d)"
trap 'rm -rf "$PUBLISH_DIR"' EXIT

dotnet publish OpenAstroAra.Server/OpenAstroAra.Server.csproj \
  -c Release -r linux-arm64 --self-contained -p:PublishAot=false -o "$PUBLISH_DIR"
scripts/build-astrometry-natives.sh "$PUBLISH_DIR"
scripts/build-astap-cli.sh "$PUBLISH_DIR"
packaging/build-deb.sh "$PUBLISH_DIR" "$VERSION" "$OUTPUT_DIR"
