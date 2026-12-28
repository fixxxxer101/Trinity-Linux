#!/usr/bin/env python3
"""trinity-rescue-button.py - the F-row media keys, repurposed.

Watches every input device (passively - no grab, nothing is
swallowed) for three media keys beside the airplane key:

  KEY_NEXTSONG     (163) -> the desktop rescue
                            (/usr/local/bin/trinity-desktop-rescue.sh)
  KEY_PLAYPAUSE    (164) -> open the Ghost Righter Radio
                            listen page, like the desktop link
  KEY_PREVIOUSSONG (165) -> open Mixxx, like the desktop link
                            (both via trinity-session-open.sh)

Why not the airplane key itself: three captures (input layer,
rfkill, kernel log) proved the bare airplane press never
reaches Linux on this machine - the firmware keeps it - and
Fn+airplane is just F12.

Why no grab: a passive evdev watcher sees every press in
parallel with the desktop, so nothing can beat it to a key,
and a watcher bug can never eat the keyboard - the worst
case is it stops noticing presses. Each key keeps its own
normal side effect too (a harmless "next track" nudge, etc.).

Runs as root under systemd (trinity-rescue-button.service).
Stdlib only - this box has no python3-evdev.
"""
import os
import select
import struct
import subprocess
import sys
import time

EV_KEY = 0x01
EVENT = struct.Struct("@qqHHI")

# code -> (argv, debounce seconds, label)
ACTIONS = {
    163: (["/usr/local/bin/trinity-desktop-rescue.sh"], 5,
          "next-song - desktop rescue"),
    164: (["/usr/local/bin/trinity-session-open.sh", "radio"], 2,
          "play - radio listen page"),
    165: (["/usr/local/bin/trinity-session-open.sh", "mixxx"], 2,
          "previous-song - Mixxx"),
}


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
    print("rescue-button: watching %d input devices - "
          "next-song = desktop rescue, play = radio page, "
          "previous-song = Mixxx" % len(fds), flush=True)
    last_run = {}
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
                if etype != EV_KEY or value != 1:
                    continue
                action = ACTIONS.get(code)
                if action is None:
                    continue
                argv, debounce, label = action
                now = time.time()
                if now - last_run.get(code, 0.0) < debounce:
                    continue
                last_run[code] = now
                print("rescue-button: %s pressed on %s (%s)"
                      % (label, path, name), flush=True)
                try:
                    subprocess.Popen(argv, stdout=subprocess.DEVNULL,
                                     stderr=subprocess.DEVNULL)
                except OSError as exc:
                    print("rescue-button: cannot run %s: %s"
                          % (argv[0], exc), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
