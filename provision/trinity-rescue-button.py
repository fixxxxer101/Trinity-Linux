#!/usr/bin/env python3
"""trinity-rescue-button.py - the next-song key is the desktop
rescue button.

Watches every input device (passively - no grab, nothing is
swallowed or passed through) for a press of KEY_NEXTSONG (163),
the media key beside the airplane key on this laptop's F-row:

  KEY_NEXTSONG press -> run /usr/local/bin/trinity-desktop-rescue.sh

Why not the airplane key itself: three captures (input layer,
rfkill, kernel log) proved the bare airplane press never
reaches Linux on this machine - the firmware keeps it - and
Fn+airplane is just F12. The next-song key is a real, visible
key whose own side effect (a "next track" nudge to whatever
player has focus) is harmless.

Why no grab: a passive evdev watcher sees every press in
parallel with the desktop, so nothing can beat it to the key,
and a watcher bug can never eat the keyboard - the worst case
is it stops noticing presses.

Runs as root under systemd (trinity-rescue-button.service).
Stdlib only - this box has no python3-evdev.
"""
import os
import select
import struct
import subprocess
import sys
import time

RESCUE = "/usr/local/bin/trinity-desktop-rescue.sh"
KEY_NEXTSONG = 163
EV_KEY = 0x01
EVENT = struct.Struct("@qqHHI")
DEBOUNCE_SECONDS = 5


def dev_name(entry):
    try:
        with open("/sys/class/input/%s/device/name" % entry) as fh:
            return fh.read().strip()
    except OSError:
        return "?"


def main():
    fds = {}
    for entry in sorted(os.listdir("/dev/input")):
        if not entry.startswith("event"):
            continue
        path = os.path.join("/dev/input", entry)
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
        except OSError:
            continue
        fds[fd] = (path, dev_name(entry))
    if not fds:
        print("rescue-button: no input devices readable", flush=True)
        return 1
    print("rescue-button: watching %d input devices - the "
          "next-song key is the rescue button now"
          % len(fds), flush=True)
    last_run = 0.0
    while True:
        ready, _, _ = select.select(list(fds), [], [], 1.0)
        for fd in ready:
            try:
                data = os.read(fd, EVENT.size * 64)
            except OSError:
                continue
            path, name = fds[fd]
            for o in range(0, len(data) - EVENT.size + 1,
                           EVENT.size):
                _s, _u, etype, code, value = EVENT.unpack(
                    data[o:o + EVENT.size])
                if (etype == EV_KEY and code == KEY_NEXTSONG
                        and value == 1
                        and time.time() - last_run > DEBOUNCE_SECONDS):
                    last_run = time.time()
                    print("rescue-button: next-song pressed on %s "
                          "(%s) - running the desktop rescue"
                          % (path, name), flush=True)
                    try:
                        subprocess.Popen(
                            [RESCUE], stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL)
                    except OSError as exc:
                        print("rescue-button: cannot run %s: %s"
                              % (RESCUE, exc), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
