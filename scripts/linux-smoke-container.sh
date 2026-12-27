#!/usr/bin/env bash
# The part of the Linux smoke that runs inside the container (#1202, #1203); called by
# linux-smoke.sh, which says what it is for.
#
#   linux-smoke-container.sh install <family> <image> <app's package file> <optional package>...   as root
#   linux-smoke-container.sh probes                                                                as root
#   linux-smoke-container.sh run                                                                   as the user "smoke"
#
# The packages are in /packages, the smoke build of the app is in /bundle, these scripts are in
# /smoke, the libraries that the app is started with are in /stub, the AUR recipe is in /aur,
# and what they see is left in /tmp/smoke.
set -euo pipefail
export LC_ALL=C.UTF-8
seen=/tmp/smoke
app_folder=/opt/openastroara-client
here="$(cd "$(dirname "$0")" && pwd)"

# A download can fail for a moment.
retry() { "$@" || { sleep 5; "$@"; } || { sleep 20; "$@"; }; }

# What differs between the families: the package command, and in tools() the names
# of the packages that the smoke itself needs. No recommended packages: what the app's
# package depends on has to be enough.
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
    arch) pacman "$([ -f "$1" ] && echo -U || echo -S)" --noconfirm --needed "$@" ;;
  esac
}

# The optional packages are not installed. They must only be there: the package managers
# say nothing of a recommended package that does not exist.
known() {
  case "$family" in
    debian) apt-get install --simulate --no-install-recommends "$@" ;;
    fedora) for name in "$@"; do dnf repoquery --quiet "$name" | grep . || { echo "no package $name"; return 1; }; done ;;
    arch) pacman -Si "$@" ;;
  esac
}

tools() {
  case "$family" in
    debian) echo weston python3-minimal gstreamer1.0-tools lintian ;;
    fedora) echo weston python3 gstreamer1 dbus-daemon ;;
    arch) echo weston python gstreamer namcap ;;
  esac
}

packages() {
  retry "$@" >>"$seen/packages.log" 2>&1 || { tail -30 "$seen/packages.log"; echo "::error::failed three times: $*"; exit 1; }
}

# What the family's own tools say of the package, and on Arch of the AUR recipe too.
lint() {
  case "$family" in
    debian)
      dpkg-deb --info "$1"
      # Rules of Debian's own archive that a ready-made app under /opt does not follow: no
      # changelog of its own, Flutter's library with others inside, symbols left in, and libc
      # (every other package needs that too).
      lintian --allow-root --suppress-tags \
        dir-or-file-in-opt,no-changelog,embedded-library,unstripped-binary-or-object,missing-dependency-on-libc "$1"
      ;;
    fedora) rpm -qip "$1"; rpm -qpR "$1" ;;
    arch)
      pacman -Qip "$1"
      # makepkg does not run as root, nor in a folder that it can't write to. namcap ends
      # well with errors too.
      (cd /home/smoke && cp /aur/PKGBUILD . && runuser -u smoke -- makepkg --printsrcinfo)
      namcap /aur/PKGBUILD | tee "$seen/namcap.txt"
      ! grep ' E: ' "$seen/namcap.txt"
      ;;
  esac
}

install() {
  family="$1"
  image="$2"
  mkdir -p "$seen"
  packages refresh
  # The package manager gets everything that the package depends on.
  echo "Package: ${3##*/}"
  packages add "$3"
  packages known "${@:4}"

  # Before the packages of the smoke itself come in, which could bring a
  # library along that a person's computer would lack.
  find "$app_folder" -type f \( -name '*.so' -o -name '*.so.*' -o -perm -u+x \) -print0 |
    LD_LIBRARY_PATH="$app_folder/lib" xargs -0 ldd >"$seen/ldd.txt" 2>&1 || true
  # Load the app without running it, and say which library each unwind function comes from.
  LD_TRACE_LOADED_OBJECTS=1 LD_WARN=yes LD_BIND_NOW=1 LD_DEBUG=bindings "$app_folder/openastroara" 2>&1 |
    grep _Unwind_ >"$seen/unwind.txt" || true

  # shellcheck disable=SC2046  # one argument for each package
  packages add $(tools)
  python3 "$here/check-linux-smoke.py" libraries "$seen"
  python3 "$here/check-linux-smoke.py" no-start "$app_folder"
  useradd --create-home smoke
  chown -R smoke "$seen"
  lint "$3"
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

# The app from the package, by the name a person types and the menu entry runs. It opens
# its first screen, up to 60 s for a slow computer.
installed() {
  WAYLAND_DEBUG=client HOME="$(mktemp -d)" openastroara >"$seen/installed.log" 2>&1 &
  app=$!
  for _ in 1 2 3 4 5 6; do
    sleep 10
    if ! kill -0 "$app" 2>/dev/null || python3 "$here/check-linux-smoke.py" installed "$seen" >"$seen/installed.txt"; then break; fi
  done
  if ! kill -0 "$app" 2>/dev/null; then
    echo "::error::the installed app ended by itself" >"$seen/installed.txt"
  elif [ ! -s "$seen/installed.txt" ]; then
    echo "The installed app is up."
    kill "$app"
    wait "$app" || true
    return
  fi
  cat "$seen/installed.txt"
  echo "--- the installed app's log, without the Wayland messages"
  grep -v '^\[[ 0-9:.]*\]' "$seen/installed.log" | tail -60 || true
  return 1
}

# The parts of GStreamer the safety alarm needs. The first one plays the sound, the second
# sets its side, and the last one takes it to PipeWire. Making them needs no loudspeaker.
alarm_parts() {
  missing=
  for element in playbin audiopanorama pipewiresink; do
    gst-inspect-1.0 "$element" >/dev/null || { echo "::error::GStreamer can't make $element: the safety alarm is silent"; missing=1; }
  done
  [ -z "$missing" ]
}

# An alarm on a computer without GStreamer's plugins makes no sound. The app has to say so
# and stay: the audio plugin on its own ends it there (#1204). Up to 45 s to the alarm.
silent_alarm() {
  HOME="$(mktemp -d)" GST_PLUGIN_SYSTEM_PATH_1_0=/nowhere GST_REGISTRY_1_0="$seen/no-plugins" \
    /bundle/openastroara --smoke-planning --smoke-alarm >"$seen/alarm.log" 2>&1 &
  app=$!
  for _ in $(seq 45); do
    sleep 1
    if ! kill -0 "$app" 2>/dev/null || grep -q "alarm_sound: GStreamer can't make playbin" "$seen/alarm.log"; then break; fi
  done
  sleep 3
  if ! kill -0 "$app" 2>/dev/null; then
    echo "::error::the app ended by itself on an alarm without GStreamer's plugins"
  elif ! grep -q "alarm_sound: GStreamer can't make playbin" "$seen/alarm.log"; then
    kill "$app"
    echo "::error::the app did not say why its alarm is silent"
  else
    echo "The app says why its alarm is silent, and stays up."
    kill "$app"
    wait "$app" || true
    return
  fi
  tail -40 "$seen/alarm.log"
  return 1
}

# The app closes well with the sky up, by [$1]: its window's button or a signal.
closes() {
  HOME="$(mktemp -d)" LD_PRELOAD=/stub/exit.so \
    python3 "$here/linux-smoke-close.py" "$1" "$seen/close.log" /bundle/openastroara --smoke-planning && return
  tail -40 "$seen/close.log"
  return 1
}

# A step of the session on a screen of its own: [$@] starts the app once. The weston of Ubuntu
# 24.04 (13.0.0) crashes now and then once the app has come and gone on it a few times, and a
# step that fails has to say if it was the screen that ended.
on_new_screen() {
  if [ -n "${screen:-}" ]; then
    kill -KILL "$screen" 2>/dev/null || true
    wait "$screen" || true
  fi
  # A weston that ended badly leaves its socket behind, and that is no screen.
  rm -f "$XDG_RUNTIME_DIR"/wayland-smoke*
  weston --backend=headless --renderer=pixman --width=1600 --height=1000 --shell=kiosk \
    --socket=wayland-smoke --idle-time=0 --debug >"$seen/weston.log" 2>&1 &
  screen=$!
  for _ in $(seq 100); do
    [ -S "$XDG_RUNTIME_DIR/wayland-smoke" ] && break
    sleep 0.1
  done
  WAYLAND_DISPLAY=wayland-smoke "$@" && return
  echo "--- weston's log"
  tail -20 "$seen/weston.log"
  kill -0 "$screen" 2>/dev/null || echo "::error::the screen (weston) ended by itself, so look there first and not at the app"
  return 1
}

# The sky over Planning, with a picture of the screen, and the sound parts beside it.
planning() {
  WAYLAND_DEBUG=client ARA_OVERLAY_DEBUG=1 /bundle/openastroara --smoke-planning >"$seen/app.log" 2>&1 &
  app=$!
  started=$SECONDS
  local ok=1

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
  alarm_parts || ok=
  if [ -z "$ok" ]; then
    echo "--- the app's log, without the Wayland messages"
    grep -v '^\[[ 0-9:.]*\]' "$seen/app.log" | tail -60 || true
  fi
  kill "$app" 2>/dev/null || true
  wait "$app" || true
  [ -n "$ok" ]
}

# Under dbus-run-session: a screen and the app. There is no Secret Service, as on
# a small desktop (sway, Hyprland): the app must start without one.
session() {
  if grep -rl org.freedesktop.secrets /usr/share/dbus-1/services; then
    echo "::error::a package brought a Secret Service along, so this start does not show that the app needs none"
    return 1
  fi
  ok=1
  if on_new_screen installed; then
    on_new_screen planning || ok=
    on_new_screen silent_alarm || ok=
    on_new_screen closes window || ok=
    on_new_screen closes SIGTERM || ok=
  else
    ok=
  fi
  kill "$screen" 2>/dev/null || true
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
    timeout 450 dbus-run-session -- "$0" session 2>"$seen/session.log" ||
      { echo "--- the session's log"; tail -40 "$seen/session.log"; exit 1; }
    ;;
  session) session ;;
  *) echo "usage: $0 install|probes|run" >&2; exit 2 ;;
esac
