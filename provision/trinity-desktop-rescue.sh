#!/bin/bash
# trinity-desktop-rescue.sh - unstick a frozen Xfce desktop.
#
# What it does, in order:
#   1. Kills glycin image loaders that are actually stuck (pegging a
#      core, or alive far longer than a thumbnail load ever takes).
#      Healthy loaders doing normal icon work are left alone.
#   2. Restarts xfce4-panel - or relaunches it if it died (that was
#      the "taskbar is gone" half of the 2026-12-27 freeze).
#   3. Reloads xfdesktop, or relaunches it if it died.
#   4. Relaunches xfwm4 if it died (windows lose their frames
#      without it).
#
# Runs as the session user or as root (the rescue-button service
# runs it as root; the session steps drop to the session user).
# Every run appends a dated record to /tmp/trinity-desktop-rescue.log.

SESSION_USER="gh0st"
SESSION_UID="1000"
LOG="/tmp/trinity-desktop-rescue.log"
DISP=":0"
XRUN="/run/user/${SESSION_UID}"
BUS="unix:path=/run/user/${SESSION_UID}/bus"

log() { echo "$(date '+%F %T') rescue: $*" >> "$LOG"; }

as_user() {
    if [ "$(id -un)" = "$SESSION_USER" ]; then
        env DISPLAY="$DISP" XDG_RUNTIME_DIR="$XRUN" \
            DBUS_SESSION_BUS_ADDRESS="$BUS" "$@"
    else
        runuser -u "$SESSION_USER" -- env DISPLAY="$DISP" \
            XDG_RUNTIME_DIR="$XRUN" \
            DBUS_SESSION_BUS_ADDRESS="$BUS" "$@"
    fi
}

log "run started (invoked by $(id -un))"

# 1. Stuck glycin loaders: >50% of a core, or >60 seconds old.
stuck=$(ps -eo pid,pcpu,etimes,comm --no-headers \
        | awk '$4 ~ /^glycin/ && ($2 > 50 || $3 > 60) {print $1}')
if [ -n "$stuck" ]; then
    kill $stuck 2>/dev/null
    log "killed stuck glycin loaders: $(echo $stuck | tr '\n' ' ')"
else
    log "no stuck glycin loaders"
fi

# 2. Panel (the taskbar).
if pgrep -u "$SESSION_USER" -x xfce4-panel >/dev/null; then
    as_user xfce4-panel --restart >/dev/null 2>&1
    log "xfce4-panel restarted"
else
    as_user setsid nohup xfce4-panel >/dev/null 2>&1 &
    log "xfce4-panel was dead - relaunched"
fi

# 3. Desktop icons.
if pgrep -u "$SESSION_USER" -x xfdesktop >/dev/null; then
    as_user xfdesktop --reload >/dev/null 2>&1
    log "xfdesktop reloaded"
else
    as_user setsid nohup xfdesktop >/dev/null 2>&1 &
    log "xfdesktop was dead - relaunched"
fi

# 4. Window manager.
if ! pgrep -u "$SESSION_USER" -x xfwm4 >/dev/null; then
    as_user setsid nohup xfwm4 >/dev/null 2>&1 &
    log "xfwm4 was dead - relaunched"
fi

log "run finished"
