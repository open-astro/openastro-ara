#!/usr/bin/env bash
# Try the .dmg of the app as a person does: open it, copy the app, start it, see that it stays
# up (#2400). For CI.
#
#   packaging/client/macos/try.sh <folder with the .dmg and its .sha256> <picture.png>
set -euo pipefail

[ -n "${CI:-}" ] || { echo "only for CI: this installs and starts the app" >&2; exit 1; }
[ $# = 2 ] || { echo "usage: $0 <folder> <picture>" >&2; exit 2; }
(cd "$1" && shasum -a 256 -c ./*.sha256)
volume="$(mktemp -d)"
apps="$(mktemp -d)"
hdiutil attach -nobrowse -readonly -mountpoint "$volume" "$1"/openastroara-client-*-macos-universal.dmg
[ "$(readlink "$volume/Applications")" = /Applications ]
[ -s "$volume/Licences/LICENSE" ]
ditto "$volume/OpenAstro Ara.app" "$apps/OpenAstro Ara.app"
hdiutil detach "$volume"
app="$apps/OpenAstro Ara.app"
codesign --verify --deep --strict "$app"
/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' -c 'Print CFBundleVersion' -c 'Print LSMinimumSystemVersion' "$app/Contents/Info.plist"

program="$app/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$app/Contents/Info.plist")"
open "$app"
sleep 40
screencapture -x "$2" || echo "no picture"
pid="$(pgrep -f "$program" | head -1)" || { echo "error: the app did not stay up" >&2; ls -t ~/Library/Logs/DiagnosticReports 2>/dev/null | head; exit 1; }
echo "the app stays up on $(uname -m), macOS $(sw_vers -productVersion): $(ps -o etime=,rss= -p "$pid")"
osascript -e "tell application \"System Events\" to get name of windows of (first process whose unix id is $pid)" || echo "not seen: the window's name (no permission)"
kill "$pid"
