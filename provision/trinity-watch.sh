#!/bin/bash
# ============================================================
#  TRINITY LINUX - build watcher (planted by the seed)
#  While the build is unfinished, every graphical login opens
#  a terminal tailing the build log, so the work is VISIBLE.
#  Clint asked for this after the first live build ran
#  silently in the background and there was no way to tell
#  it was working (2026-12-26). When the build is done, the
#  watcher removes its own autostart entry and never opens
#  again.
# ============================================================
if [ -f /opt/trinity/DONE ]; then
  rm -f "$HOME/.config/autostart/trinity-build-watch.desktop"
  exit 0
fi
# Kali's XFCE ships QTerminal, not xfce4-terminal (the first
# live build's launcher error proved it) - use whichever
# terminal the system actually has.
TERM_APP=""
for t in qterminal xfce4-terminal gnome-terminal xterm; do
  command -v "$t" >/dev/null 2>&1 && { TERM_APP="$t"; break; }
done
[ -n "$TERM_APP" ] || exit 0
exec "$TERM_APP" -e "tail -n 60 -f /var/log/trinity-provision.log"
