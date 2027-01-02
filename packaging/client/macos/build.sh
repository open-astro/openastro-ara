#!/usr/bin/env bash
# Pack the release build of the Mac app as one .dmg for Apple silicon and Intel (#2400).
#
#   packaging/client/macos/build.sh <"OpenAstro Ara.app" of a release build> <output folder>
#
# The app has only an ad hoc signature, because there is no Apple Developer account yet. macOS
# then asks the person to allow it once. Needs macOS and python3. Bash 3.2, as macOS has it.
set -euo pipefail

[ $# = 2 ] || { echo "usage: $0 <app> <output folder>" >&2; exit 2; }
app="$(cd "$1" && pwd)"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
cd "$(dirname "${BASH_SOURCE[0]}")/../../.."

# A Mac can start only the programs that hold its own kind of processor.
checked=0
bad=0
while IFS= read -r -d '' f; do
  case "$(file -b "$f")" in *Mach-O*) ;; *) continue ;; esac
  checked=$((checked + 1))
  archs="$(lipo -archs "$f")"
  for arch in arm64 x86_64; do
    case " $archs " in *" $arch "*) ;; *) echo "error: ${f#"$app"/} has no $arch, only $archs" >&2; bad=1 ;; esac
  done
done < <(find "$app" -type f -print0)
[ "$checked" -gt 0 ] || { echo "error: no program in $app" >&2; exit 1; }
[ "$bad" = 0 ] || exit 1
echo "$checked programs, each for arm64 and x86_64"

# A broken signature makes macOS call the app damaged, with no way to allow it.
codesign --verify --deep --strict --verbose=2 "$app"

version="$(python3 scripts/version.py --semver)"
name="openastroara-client-$version-macos-universal.dmg"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/dmg/Licences"
ditto "$app" "$work/dmg/OpenAstro Ara.app"
ln -s /Applications "$work/dmg/Applications"
cp client/openastroara_client/LICENSE NOTICE.md 3rd-party-licenses.txt packaging/client/copyright "$work/dmg/Licences"

rm -f "$out"/openastroara-client-*-macos-universal.dmg
# hdiutil says "Resource busy" at times on a loaded computer.
for attempt in 1 2 3; do
  if hdiutil create -volname "OpenAstro Ara" -srcfolder "$work/dmg" -fs HFS+ -format UDZO -ov "$out/$name"; then break; fi
  [ "$attempt" -lt 3 ] || exit 1
  sleep 10
done
hdiutil verify "$out/$name"
(cd "$out" && shasum -a 256 "$name" | tee "$name.sha256")
