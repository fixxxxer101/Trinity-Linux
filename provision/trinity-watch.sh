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
exec xfce4-terminal --title "Trinity is building itself - live build log" \
  -e "tail -n 60 -f /var/log/trinity-provision.log"
