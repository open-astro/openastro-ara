#!/usr/bin/env bash
# The part of the Linux smoke that runs inside the container (#1202); called by
# linux-smoke.sh, which says what it is for.
#
#   linux-smoke-container.sh install <family> <image> <runtime package>...   as root
#   linux-smoke-container.sh probes                                          as root
#   linux-smoke-container.sh run                                             as the user "smoke"
#
# The app is in /bundle, these scripts are in /smoke, the library of the probes is in /stub,
# and what they see is left in /tmp/smoke.
set -euo pipefail
export LC_ALL=C.UTF-8
seen=/tmp/smoke
here="$(cd "$(dirname "$0")" && pwd)"

# A download can fail for a moment.
retry() { "$@" || { sleep 5; "$@"; } || { sleep 20; "$@"; }; }

# What differs between the families: the package command, and in tools() the names
# of the packages that the smoke itself needs. No recommended packages: the table
# alone has to be enough.
refresh() {
  case "$family" in
    debian) apt-get update -q --error-on=any ;;
    fedora) ;;
    arch)
      # The packages of the day in the image's name: a new one can't break the check overnight.
      [[ "$image" =~ :base-([0-9]{4})([0-9]{2})([0-9]{2})\. ]] || { echo "no date in the image's name: $image"; return 1; }
      day="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/${BASH_REMATCH[3]}"
      echo "Server = https://archive.archlinux.org/repos/$day/\$repo/os/\$arch" >/etc/pacman.d/mirrorlist
      pacman -Syu --noconfirm
      ;;
    *) echo "::error::unknown package family '$family'"; return 1 ;;
  esac
}

add() {
  case "$family" in
    debian) DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends "$@" ;;
    fedora) dnf install -y --setopt=install_weak_deps=False "$@" ;;
    arch) pacman -S --noconfirm --needed "$@" ;;
  esac
}

tools() {
  case "$family" in
    debian) echo weston python3-minimal gstreamer1.0-tools ;;
    fedora) echo weston python3 gstreamer1 dbus-daemon ;;
    arch) echo weston python gstreamer ;;
  esac
}

packages() {
  retry "$@" >>"$seen/packages.log" 2>&1 || { tail -30 "$seen/packages.log"; echo "::error::failed three times: $*"; exit 1; }
}

install() {
  family="$1"
  image="$2"
  shift 2
  mkdir -p "$seen"
  packages refresh
  echo "Runtime packages: $*"
  packages add "$@"

  # Before the packages of the smoke itself come in, which could bring a
  # library along that a person's computer would lack.
  find /bundle -type f \( -name '*.so' -o -name '*.so.*' -o -perm -u+x \) -print0 |
    LD_LIBRARY_PATH=/bundle/lib xargs -0 ldd >"$seen/ldd.txt" 2>&1 || true
  # Load the app without running it, and say which library each unwind function comes from.
  LD_TRACE_LOADED_OBJECTS=1 LD_WARN=yes LD_BIND_NOW=1 LD_DEBUG=bindings /bundle/openastroara 2>&1 |
    grep _Unwind_ >"$seen/unwind.txt" || true

  # shellcheck disable=SC2046  # one argument for each package
  packages add $(tools)
  python3 "$here/check-linux-smoke.py" libraries "$seen"
  useradd --create-home smoke
  chown -R smoke "$seen"
}

# The app chooses how WebKit draws before it looks for a screen. With no screen it
# says what it chose and ends, which takes a moment.
probe() {
  env WAYLAND_DISPLAY=none XDG_RUNTIME_DIR=/nowhere "${@:2}" timeout 30 /bundle/openastroara >"$seen/probe-$1.txt" 2>&1 || true
}

probes() {
  mkdir /dev/dri
  probe empty
  # Not a number that a card of this computer can have: /sys is the computer's own.
  touch /dev/dri/renderD999
  probe refused LD_PRELOAD=/stub/gbm.so
  probe preset LD_PRELOAD=/stub/gbm.so WEBKIT_DISABLE_DMABUF_RENDERER=1
  rm -r /dev/dri
  python3 "$here/check-linux-smoke.py" probes "$seen"
}

# Under dbus-run-session: a screen and the app. There is no Secret Service, as on
# a small desktop (sway, Hyprland): the app must start without one.
session() {
  if grep -rl org.freedesktop.secrets /usr/share/dbus-1/services; then
    echo "::error::a package brought a Secret Service along, so this start does not show that the app needs none"
    return 1
  fi
  weston --backend=headless --renderer=pixman --width=1600 --height=1000 --shell=kiosk \
    --socket=wayland-smoke --idle-time=0 --debug >"$seen/weston.log" 2>&1 &
  screen=$!
  for _ in $(seq 100); do
    [ -S "$XDG_RUNTIME_DIR/wayland-smoke" ] && break
    sleep 0.1
  done
  export WAYLAND_DISPLAY=wayland-smoke
  WAYLAND_DEBUG=client ARA_OVERLAY_DEBUG=1 /bundle/openastroara --smoke-planning >"$seen/app.log" 2>&1 &
  app=$!
  started=$SECONDS
  ok=1

  # 20 s at the least, and up to 90 s for a slow computer to draw its first sky.
  sleep 20
  while kill -0 "$app" 2>/dev/null; do
    (cd "$XDG_RUNTIME_DIR" && weston-screenshooter >/dev/null 2>&1 && mv wayland-screenshot-*.png "$seen/picture.png") ||
      { echo "::error::no picture of the screen could be taken"; ok=; break; }
    if python3 "$here/check-linux-smoke.py" drawn "$seen" || [ $((SECONDS - started)) -ge 90 ]; then break; fi
    sleep 3
  done
  if kill -0 "$app" 2>/dev/null; then
    echo "The app is up after $((SECONDS - started)) s."
    python3 "$here/check-linux-smoke.py" result "$seen" || ok=
  else
    echo "::error::the app ended by itself after $((SECONDS - started)) s"
    ok=
  fi
  # The safety alarm. The first one plays the sound, the other sets its side.
  for element in playbin audiopanorama; do
    gst-inspect-1.0 "$element" >/dev/null || { echo "::error::GStreamer can't make $element: the safety alarm is silent"; ok=; }
  done
  if [ -z "$ok" ]; then
    echo "--- the app's log, without the Wayland messages"
    grep -v '^\[[ 0-9:.]*\]' "$seen/app.log" | tail -60 || true
    echo "--- weston's log"
    tail -20 "$seen/weston.log"
  fi
  kill "$app" "$screen" 2>/dev/null || true
  [ -n "$ok" ]
}

case "$1" in
  install) shift; install "$@" ;;
  probes) probes ;;
  run)
    HOME="$(getent passwd "$(id -u)" | cut -d: -f6)"
    XDG_RUNTIME_DIR="$(mktemp -d)"
    export HOME XDG_RUNTIME_DIR GDK_BACKEND=wayland
    unset DISPLAY
    # In a container only: WebKit's own sandbox needs rights that a container has not.
    export WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1
    # The bus and the services it starts talk a lot: shown only when something is wrong.
    timeout 180 dbus-run-session -- "$0" session 2>"$seen/session.log" ||
      { echo "--- the session's log"; tail -40 "$seen/session.log"; exit 1; }
    ;;
  session) session ;;
  *) echo "usage: $0 install|probes|run" >&2; exit 2 ;;
esac
