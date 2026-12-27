#!/usr/bin/env bash
# Start the built Linux client in a clean container that has only the runtime
# packages of docs/RUNNING.md, and check that it works (#1202).
#
#   scripts/linux-smoke.sh <family> <image> <smoke bundle>
#
# The bundle is one made with --dart-define=ARA_SMOKE=true: only that one opens
# Planning by itself. Needs docker, python3 and a C compiler. ci.yml calls this
# for each supported distro, with the images. The same line works on any x86-64
# computer with docker. linux-smoke-container.sh is what runs inside; the
# families it knows are debian, fedora and arch.
set -euo pipefail

family="$1"
image="$2"
bundle="$(cd "$3" && pwd)"
here="$(cd "$(dirname "$0")" && pwd)"

# A bundle that does not know the start would open the launch screens instead.
python3 "$here/check-linux-smoke.py" has-start "$bundle"
packages="$(python3 "$here/linux-runtime-packages.py" "$family")"

stub="$(mktemp -d)"
trap 'rm -r "$stub"' EXIT
cc -shared -fPIC -o "$stub/gbm.so" "$here/linux-smoke-gbm.c"
# A download can fail for a moment. If this one does three times, docker run says why.
for pause in 5 20 0; do
  if docker pull --quiet "$image"; then break; fi
  sleep "$pause"
done
container="$(docker run --detach --init --volume "$bundle:/bundle:ro" --volume "$here:/smoke:ro" --volume "$stub:/stub:ro" "$image" sleep infinity)"
trap 'docker rm --force "$container" >/dev/null; rm -r "$stub"' EXIT
# shellcheck disable=SC2086  # one argument for each package
docker exec "$container" /smoke/linux-smoke-container.sh install "$family" "$image" $packages
# The app plans with no network, and must start with none (ADR 0004).
docker network disconnect bridge "$container"
docker exec "$container" /smoke/linux-smoke-container.sh probes
docker exec --user smoke "$container" /smoke/linux-smoke-container.sh run
