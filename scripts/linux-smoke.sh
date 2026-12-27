#!/usr/bin/env bash
# Start the built Linux client in a clean container that has only the runtime
# packages of docs/RUNNING.md, and check that it works (#1202).
#
#   scripts/linux-smoke.sh <family> <image> <smoke bundle>
#
# The bundle is one made with --dart-define=ARA_SMOKE=true: only that one opens
# Planning by itself. Needs docker and python3. ci.yml calls this for each
# supported distro. The same line works on any x86-64 computer with docker.
# linux-smoke-container.sh is what runs inside; it knows the family "debian" so far.
set -euo pipefail

family="$1"
image="$2"
bundle="$(cd "$3" && pwd)"
here="$(cd "$(dirname "$0")" && pwd)"

# A bundle that does not know the start would open the launch screens instead.
python3 "$here/check-linux-smoke.py" has-start "$bundle"
packages="$(python3 "$here/linux-runtime-packages.py" "$family")"

container="$(docker run --detach --init --volume "$bundle:/bundle:ro" --volume "$here:/smoke:ro" "$image" sleep infinity)"
trap 'docker rm --force "$container" >/dev/null' EXIT
# shellcheck disable=SC2086  # one argument for each package
docker exec "$container" /smoke/linux-smoke-container.sh install "$family" $packages
# The app plans with no network, and must start with none (ADR 0004).
docker network disconnect bridge "$container"
docker exec --user smoke "$container" /smoke/linux-smoke-container.sh run
