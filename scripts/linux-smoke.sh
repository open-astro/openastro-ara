#!/usr/bin/env bash
# Install the Linux app's package in a clean container, with nothing but what the
# package asks for, and check that the app works (#1202, #1203).
#
#   scripts/linux-smoke.sh <family> <image> <smoke bundle> <packages folder>
#
# The app starts from the package, as a person starts it, and then from the smoke
# bundle, one made with --dart-define=ARA_SMOKE=true, because only that one opens
# Planning by itself: to look at the sky, for an alarm on top of it, and to be closed
# by its window and by a signal. packaging/client/build.sh writes the packages folder.
# Needs docker, python3 and a C compiler. ci.yml calls this for each supported distro,
# with the images. The same line works on any x86-64 computer with docker.
# linux-smoke-container.sh is what runs inside; the families it knows are debian,
# fedora and arch.
set -euo pipefail

family="$1"
image="$2"
bundle="$(cd "$3" && pwd)"
packages="$(cd "$4" && pwd)"
here="$(cd "$(dirname "$0")" && pwd)"

# A bundle that does not know the start would open the launch screens instead.
python3 "$here/check-linux-smoke.py" has-start "$bundle"
case "$family" in
  debian) kind=.deb ;;
  fedora) kind=.rpm ;;
  arch) kind=.pkg.tar.zst ;;
  *) echo "::error::unknown package family '$family'"; exit 1 ;;
esac
optional="$(python3 "$here/linux-runtime-packages.py" "$family" optional)"
found=("$packages"/openastroara-client*"$kind")
if [ ! -f "${found[0]}" ] || [ ${#found[@]} != 1 ]; then
  echo "::error::not one $kind in $packages: ${found[*]}"
  exit 1
fi

stub="$(mktemp -d)"
trap 'rm -r "$stub"' EXIT
# The app runs as another user, who has the number of this one on Ubuntu only.
chmod 755 "$stub"
cc -shared -fPIC -o "$stub/gbm.so" "$here/linux-smoke-gbm.c"
cc -shared -fPIC -o "$stub/exit.so" "$here/linux-smoke-exit.c"
# A download can fail for a moment. If this one does three times, docker run says why.
for pause in 5 20 0; do
  if docker pull --quiet "$image"; then break; fi
  sleep "$pause"
done
container="$(docker run --detach --init --volume "$bundle:/bundle:ro" --volume "$packages:/packages:ro" \
  --volume "$here:/smoke:ro" --volume "$here/../packaging/client/aur:/aur:ro" --volume "$stub:/stub:ro" "$image" sleep infinity)"
trap 'docker rm --force "$container" >/dev/null; rm -r "$stub"' EXIT
# shellcheck disable=SC2086  # one argument for each package
docker exec "$container" /smoke/linux-smoke-container.sh install "$family" "$image" "/packages/${found[0]##*/}" $optional
# The app plans with no network, and must start with none (ADR 0004).
docker network disconnect bridge "$container"
docker exec "$container" /smoke/linux-smoke-container.sh probes
docker exec --user smoke "$container" /smoke/linux-smoke-container.sh run
