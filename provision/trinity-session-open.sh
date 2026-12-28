#!/bin/bash
# trinity-session-open.sh - open a desktop page or app from a
# media key, inside the user's live session.
#
# Called by the rescue-button service (root) when a media key
# is pressed:
#   trinity-session-open.sh radio  -> the Ghost Righter Radio
#       listen page, with exactly the desktop link's command
#       (xdg-open http://localhost:8000/listen.html)
#   trinity-session-open.sh mixxx  -> Mixxx, with the desktop
#       link's command (flatpak run org.mixxx.Mixxx); if it is
#       already running, raise its window instead of starting
#       a second copy.
#
# Both targets are session programs, so the root half finds
# the session and re-runs this script as the session user
# with the session's own environment - the same pattern the
# desktop rescue uses. Runs are logged to
# /tmp/trinity-session-open.log.
LOG="/tmp/trinity-session-open.log"
TARGET="${1:-}"
SESSION_USER="gh0st"
SELF="/usr/local/bin/trinity-session-open.sh"

log() { echo "$(date '+%F %T') open: $*" >> "$LOG"; }

if [ "$(id -u)" = "0" ]; then
  pid="$(pgrep -u "$SESSION_USER" -x xfce4-session | head -1)"
  if [ -z "$pid" ]; then
    log "no desktop session - nothing to open into"
    exit 0
  fi
  envs=""
  for var in DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS XDG_RUNTIME_DIR; do
    val="$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | grep "^$var=" | head -1 | cut -d= -f2-)"
    [ -n "$val" ] && envs="$envs $var=$val"
  done
  runuser -u "$SESSION_USER" -- env $envs /bin/bash "$SELF" "do-$TARGET"
  exit 0
fi

case "$TARGET" in
  do-radio)
    setsid -f xdg-open http://localhost:8000/listen.html >/dev/null 2>&1
    log "radio listen page opened"
    ;;
  do-mixxx)
    if pgrep -f "org.mixxx.Mixxx" >/dev/null 2>&1; then
      wid="$(xdotool search --name 'Mixxx' 2>/dev/null | head -1)"
      if [ -n "$wid" ]; then
        xdotool windowactivate "$wid" 2>/dev/null
        log "mixxx already running - window raised"
      else
        log "mixxx already running - no window found to raise"
      fi
    else
      setsid -f flatpak run org.mixxx.Mixxx >/dev/null 2>&1
      log "mixxx launched"
    fi
    ;;
  *)
    log "unknown target: $TARGET"
    ;;
esac
