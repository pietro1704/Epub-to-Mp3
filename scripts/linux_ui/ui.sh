#!/usr/bin/env bash
# Headless Linux UI automation for the Flutter app (synthetic books only).
# Usage: ui.sh start <bundle-dir> | shot <out.png> | click X Y | key KEY | type TEXT | stop
set -euo pipefail
D=${UI_DISPLAY:-:99}
SIZE=${UI_SIZE:-1280x800x24}
PIDS=${UI_PIDS:-/tmp/linux-ui-pids}
export DISPLAY=$D
case "${1:-}" in
  start)
    Xvfb "$D" -screen 0 "$SIZE" -nolisten tcp >/dev/null 2>&1 & echo $! >"$PIDS"
    sleep 1
    # A private session bus gives the app (and AT-SPI) a bus without touching the desktop.
    eval "$(dbus-launch --sh-syntax)"; echo "$DBUS_SESSION_BUS_PID" >>"$PIDS"
    H="${UI_HOME:-/tmp/linux-ui-home}"; mkdir -p "$H"; XDG_DATA_HOME="$H/data" XDG_CONFIG_HOME="$H/config" XDG_CACHE_HOME="$H/cache" GDK_BACKEND=x11 NO_AT_BRIDGE=0 "${2:?bundle dir}/flutter_app" >/tmp/linux-ui-app.log 2>&1 & echo $! >>"$PIDS"
    echo "export DISPLAY=$D DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS" >/tmp/linux-ui-env ;;
  shot) import -window root "${2:?out.png}" ;;
  click) xdotool mousemove "$2" "$3" click 1 ;;
  key) xdotool key "$2" ;;
  type) xdotool type --delay 20 "$2" ;;
  stop) [ -f "$PIDS" ] && xargs -r kill <"$PIDS" 2>/dev/null; rm -f "$PIDS" ;;
  *) echo "usage: $0 start|shot|click|key|type|stop" >&2; exit 2 ;;
esac
# Notes: data lives in $UI_HOME (default /tmp/linux-ui-home), never the real library.
# The GTK file chooser has no window manager: resize it with
#   xdotool windowsize <dialog id> 1000 760
# and type a path into a directory holding ONE file ("/tmp/one/"): GTK completes the name.
