#!/usr/bin/env bash
# Pack a release bundle of the Linux app as a tarball, a .deb, an .rpm and an Arch
# package (#1203), all with the same files and with the version of the VERSION file.
#
#   packaging/client/build.sh <release bundle> <output folder>
#
# ci.yml calls this on each client pull request, installs each package on its own distro
# (scripts/linux-smoke.sh) and throws them away. release.yml does the same, and puts only the
# tarball on the GitHub Release (docs/RELEASES.md). It removes the
# packages of an earlier run from the output folder. Needs curl and python3. It packs for
# the computer it runs on. The app is x86-64 only (ADR 0006); arm64 is here to try the
# packages on such a computer.
set -euo pipefail

# To raise nfpm: write the new version and its two checksums, from checksums.txt of
# https://github.com/goreleaser/nfpm/releases.
nfpm_version=2.49.2
case "$(uname -m)" in
  x86_64) arch=amd64 machine=x86_64 nfpm_sum=494554fc9105c0bcea5c5e8e6cb9b4ac155ff5b22f27501c9e9e8d8803ca1c15 ;;
  aarch64) arch=arm64 machine=aarch64 nfpm_sum=c8fbda66464c76d0dff238ac6edbca5d818c14b333a10611f7dd9a492b7cefde ;;
  *) echo "error: no Linux app for $(uname -m)" >&2; exit 1 ;;
esac

[ $# = 2 ] || { echo "usage: $0 <release bundle> <output folder>" >&2; exit 2; }
bundle="$(cd "$1" && pwd)"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

python3 scripts/check-linux-smoke.py no-start "$bundle"
version="$(python3 scripts/version.py --deb)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

nfpm="nfpm_${nfpm_version}_Linux_${machine/aarch64/arm64}.tar.gz"
curl -fsSL --retry 5 --retry-all-errors -o "$work/$nfpm" "https://github.com/goreleaser/nfpm/releases/download/v$nfpm_version/$nfpm"
(cd "$work" && echo "$nfpm_sum  $nfpm" | sha256sum -c -)
tar -xzf "$work/$nfpm" -C "$work" nfpm

# The tarball: the bundle, whose share/ has the desktop entry and the icon, and the licences.
name="openastroara-client-$(python3 scripts/version.py --semver)-linux-$machine"
cp -R "$bundle" "$work/$name"
docs="$work/$name/share/doc/openastroara-client"
mkdir -p "$docs"
cp client/openastroara_client/LICENSE NOTICE.md 3rd-party-licenses.txt packaging/client/copyright "$docs"
chmod -R u=rwX,go=rX "$work/$name"
rm -f "$out"/openastroara-client[-_]*.{tar.gz,deb,rpm,pkg.tar.zst}
tar -C "$work" --owner=0 --group=0 --numeric-owner -czf "$out/$name.tar.gz" "$name"

# The packages: the same files, with share/ in the system's own.
mkdir "$work/files"
mv "$work/$name" "$work/files/app"
mv "$work/files/app/share" "$work/files/share"

list() {
  printf '%s:\n' "$1"
  shift
  printf '  - %s\n' "$@"
}

pack() { # <package format of nfpm> <family in docs/RUNNING.md> <version>
  local needed recommended
  needed="$(python3 scripts/linux-runtime-packages.py "$2")"
  recommended="$(python3 scripts/linux-runtime-packages.py "$2" optional)"
  # shellcheck disable=SC2086  # one argument for each package
  { cat packaging/client/nfpm.yaml; list depends $needed; list recommends $recommended; } >"$work/$1.yaml"
  APP_VERSION="$3" APP_ARCH="$arch" APP_FILES="$work/files" \
    "$work/nfpm" package --config "$work/$1.yaml" --packager "$1" --target "$out/"
}
pack deb debian "$version"
pack rpm fedora "$version"
# pacman allows no ~ in a version. It sorts 1.0.0beta1 before 1.0.0 by itself.
pack archlinux arch "${version/\~/}"

(cd "$out" && sha256sum openastroara-client[-_]*.{tar.gz,deb,rpm,pkg.tar.zst})
