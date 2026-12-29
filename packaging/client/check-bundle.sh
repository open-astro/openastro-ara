#!/usr/bin/env bash
# Make a release bundle of the Linux app fit for other computers, and fail if it is not (#1202).
#
#   packaging/client/check-bundle.sh <release bundle>
#
# jni (via path_provider_android) builds libdartjni.so linked to libjvm.so whenever the
# computer that builds has a JDK, which GitHub runners do. Nothing in the Linux client loads
# it, so it is deleted. Then no file of the bundle may need libjvm.so or a GLIBC_ symbol
# version above 2.39 (RHEL 10's floor). ci.yml and release.yml call this. Needs binutils.
set -euo pipefail

[ $# = 1 ] || { echo "usage: $0 <release bundle>" >&2; exit 2; }
cd "$1"
find . -name libdartjni.so -print -delete
max=2.39
bad=0
checked=0
while IFS= read -r f; do
  checked=$((checked + 1))
  # No grep -q: it exits on the first match and readelf then dies of SIGPIPE, which pipefail turns into a miss.
  if readelf -d "$f" | grep 'NEEDED.*libjvm\.so' >/dev/null; then
    echo "::error::$f needs libjvm.so"
    bad=1
  fi
  for v in $(objdump -T "$f" | grep -o 'GLIBC_[0-9][0-9.]*' | sort -u | sed 's/^GLIBC_//'); do
    if [ "$(printf '%s\n%s\n' "$v" "$max" | sort -V | tail -1)" != "$max" ]; then
      echo "::error::$f needs GLIBC_$v, above $max"
      bad=1
    fi
  done
done < <(find . -type f \( -perm -u+x -o -name '*.so' -o -name '*.so.*' \) -exec sh -c 'for f; do head -c4 "$f" | grep -q ELF && echo "$f"; done' sh {} +)
if [ "$checked" = 0 ]; then
  echo "::error::no program in $1"
  bad=1
fi
exit "$bad"
