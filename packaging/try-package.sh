#!/usr/bin/env bash
# try-package.sh — install an openastroara-server package on a clean Debian and check that
# the server and the plate solver run.
#
# Usage: packaging/try-package.sh <file.deb>
#
# Run it as root in a fresh arm64 debian:trixie container, from the source the package was
# built from: it installs packages, and compares the version with the VERSION file. The
# container needs `--cap-add SYS_TIME`: the package may allow the server to set the clock
# (postinst, setcap), and a program with that right does not start without it.
#
#   docker run --rm --cap-add SYS_TIME -v "$PWD:/src:ro" debian:trixie \
#     bash /src/packaging/try-package.sh /src/dist/openastroara-server_<version>_arm64.deb

set -euo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }
[ "$#" = 1 ] || die "usage: $0 <file.deb>"
deb="$(realpath "$1")"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# The debian image has no python3, so this does not ask scripts/version.py.
version="$(tr -d '[:space:]' < VERSION)"
display="${version/\~beta/-beta.}"   # what the server says: 1.0.0-beta.1 for 1.0.0~beta1

echo "==> The package"
# The apt repository checks the same three.
facts="$(dpkg-deb -f "$deb" Package) $(dpkg-deb -f "$deb" Version) $(dpkg-deb -f "$deb" Architecture)"
[ "$facts" = "openastroara-server $version arm64" ] \
  || die "the package says it is '$facts', not 'openastroara-server $version arm64'"
# What the updater on the rig needs for its free-space check.
size="$(dpkg-deb -f "$deb" Installed-Size)"
[[ "$size" =~ ^[1-9][0-9]*$ ]] || die "the package has no Installed-Size (found '$size')"
echo "$facts, $size KiB installed."

echo "==> Install"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends "$deb"

echo "==> Shared libraries"
cd /opt/openastroara
failed=0
for file in OpenAstroAra.Server astap_cli *.so; do
  # .NET's optional LTTng tracing. .NET skips it when LTTng is not installed.
  [ "$file" != libcoreclrtraceptprovider.so ] || continue
  missing="$(ldd "$file" 2> /dev/null | grep 'not found' || true)"
  [ -z "$missing" ] || { echo "$file: $missing" >&2; failed=1; }
done
[ "$failed" = 0 ] || die "the package does not ask for every library it needs"

echo "==> Plate solver"
help="$(./astap_cli -h 2>&1 || true)"
[[ "$help" == *-threads* ]] || die "astap_cli does not run: ${help:0:500}"
echo "${help%%$'\n'*}"

echo "==> Server"
# As its service user, from its state folder, like the systemd unit.
log="$(mktemp)"
cd /var/lib/openastroara
runuser -u openastroara -- env HOME="$PWD" /opt/openastroara/OpenAstroAra.Server > "$log" 2>&1 &
health=""
for _ in {1..60}; do
  sleep 1
  health="$(curl -fsS -m 5 http://127.0.0.1:5555/healthz 2> /dev/null)" && break
done
info="$(curl -fsS -m 5 http://127.0.0.1:5555/api/v1/server/info || true)"
cat "$log"
echo "health: $health"
echo "info: $info"
[ "$health" = ok ] || die "the server did not answer /healthz with ok"
[[ "$info" == *"\"version\":\"$display\""* ]] || die "the server does not say it is $display"
# Without these it starts, and then fails at the first saved frame or slew.
for line in "CFITSIO loaded from" "Astrometry natives loaded (ERFA + SuperNOVAS)"; do
  grep -qF "$line" "$log" || die "the server log has no line '$line'"
done
echo "==> $facts installs and runs."
