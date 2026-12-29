#!/usr/bin/env bash
# Install and start the Linux app in a clean container of each supported distro
# (#1202, #1203), all of them at the same time.
#
#   scripts/linux-smoke-all.sh <smoke bundle> <packages folder>
#
# scripts/linux-smoke.sh does it for one distro and says what the arguments are. ci.yml
# calls this on each client pull request, and release.yml for the app of a release.
set -euo pipefail

[ $# = 2 ] || { echo "usage: $0 <smoke bundle> <packages folder>" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"

# One row for each supported distro: the package family and the image. No moving tag.
# Arch installs the packages of the date in its tag. To raise them: at each Fedora
# release the maintainer writes the new Fedora number and the newest archlinux:base-<date>
# here, in a pull request of its own, which the Linux build of ci.yml has to pass.
distros='
debian ubuntu:24.04
fedora fedora:45
arch archlinux:base-20261220.0.641360
'

logs="$(mktemp -d)"
trap 'rm -r "$logs"' EXIT
started=()
while read -r family image; do
  [ -n "$family" ] || continue
  "$here/linux-smoke.sh" "$family" "$image" "$1" "$2" </dev/null >"$logs/$family" 2>&1 &
  started+=("$! $family $image")
done <<<"$distros"
failed=0
for one in "${started[@]}"; do
  read -r pid family image <<<"$one"
  code=0
  wait "$pid" || code=$?
  echo "::group::$image"
  cat "$logs/$family"
  echo "::endgroup::"
  if [ "$code" != 0 ]; then
    echo "::error::The Linux app did not pass on $image"
    failed=1
  fi
done
ls /dev/dri/renderD* 2>/dev/null ||
  echo "The GPU path is not tried: this computer has no render device (docs/RUNNING.md)."
exit "$failed"
