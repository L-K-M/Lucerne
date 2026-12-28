#!/usr/bin/env bash
set -euo pipefail
# Install a Flatpak bundle and start it. The app must open a window and stay up.
#
# A bundle can build with every library in place and still quit at launch: the
# sandbox refuses the app's D-Bus name, or the runtime lacks something the app
# loads itself. Usage:
#   Scripts/test-flatpak.sh app.flatpak app.id [argument...]
#
# For an app that starts without a window, pass the arguments that open it. The
# app is then started a second time with them, which also checks that a second
# start reaches the first one.
#
# Needs flatpak, xvfb, xauth, xdotool and dbus-run-session. The app stays
# installed for this user.

readonly WINDOW_SECONDS=90
readonly STAY_SECONDS=5

die() {
  echo "test-flatpak.sh: $*" >&2
  exit 1
}

if (($# < 2)); then die "usage: Scripts/test-flatpak.sh app.flatpak app.id [argument...]"; fi
readonly BUNDLE=$1 APP_ID=$2
shift 2
[[ -f $BUNDLE ]] || die "not found: $BUNDLE"

# Everything below the first half runs on its own screen and session bus.
if [[ -z ${TEST_FLATPAK_LOG:-} ]]; then
  for tool in flatpak xvfb-run xauth xdotool dbus-run-session; do
    command -v "$tool" >/dev/null || die "$tool not found"
  done
  flatpak uninstall --user -y --noninteractive "$APP_ID" >/dev/null 2>&1 || true
  flatpak install --user -y --noninteractive --bundle "$BUNDLE"
  TEST_FLATPAK_LOG="$(mktemp)"
  export TEST_FLATPAK_LOG
  status=0
  # The bus comes second, so that the services it starts know the screen.
  xvfb-run --auto-servernum --server-args='-screen 0 1280x1024x24' \
    dbus-run-session -- "$0" "$BUNDLE" "$APP_ID" "$@" || status=$?
  rm -f "$TEST_FLATPAK_LOG"
  exit "$status"
fi

# Where the keyring service is installed, an app that looks for a password
# waits for the user to unlock or create a keyring. Give it one of its own.
KEYRING_DIR="$(mktemp -d)"
readonly KEYRING_DIR
trap 'flatpak kill "$APP_ID" 2>/dev/null || true; rm -rf "$KEYRING_DIR"' EXIT
if command -v gnome-keyring-daemon >/dev/null; then
  printf test | XDG_DATA_HOME="$KEYRING_DIR" gnome-keyring-daemon --unlock --components=secrets >/dev/null
fi

flatpak run --user "$APP_ID" >"$TEST_FLATPAK_LOG" 2>&1 &
readonly APP_PID=$!

fail() {
  echo "test-flatpak.sh: $APP_ID $*. Its output:" >&2
  tail -n 40 "$TEST_FLATPAK_LOG" >&2
  exit 1
}

check_running() {
  local status=0
  if kill -0 "$APP_PID" 2>/dev/null; then return; fi
  wait "$APP_PID" || status=$?
  fail "quit with exit status $status"
}

if (($#)); then
  # Without a window there is no sign that the app is ready.
  sleep 15
  check_running
  timeout 30 flatpak run --user "$APP_ID" "$@" || fail "did not accept a second start with $*"
fi

window=
for ((second = 1; second <= WINDOW_SECONDS; second++)); do
  check_running
  window="$(xdotool search --onlyvisible --name . 2>/dev/null | head -n 1 || true)"
  if [[ -n $window ]]; then break; fi
  sleep 1
done
[[ -n $window ]] || fail "opened no window in $WINDOW_SECONDS seconds"

sleep "$STAY_SECONDS"
check_running
echo "$APP_ID opened a window named \"$(xdotool getwindowname "$window" 2>/dev/null || true)\" and is still running."
