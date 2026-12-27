#!/usr/bin/env python3
"""Ghost Righter Radio waveform peaks generator.

Computes a fixed-width peak envelope for every MP3 in the
music library - 240 buckets of peak amplitude across the
track, normalized to 1.0 - and writes one small JSON per
song next to the now-playing harvester's data. The player
page draws those peaks as the track's waveform with a
played/unplayed split at the stream position.

Decoding is the ffmpeg CLI to 8 kHz mono float; no model,
no network. Resumable: songs whose peaks file already
exists are skipped, so the batch can be re-run any time
(and picks up library additions the same way).
"""
import glob
import json
import os
import struct
import subprocess
import sys

MUSIC_DIR = os.environ.get("NOWPLAYING_MUSIC", "/trinity/music")
OUT_DIR = os.environ.get(
    "NOWPLAYING_PEAKS",
    os.path.expanduser("~/.local/share/trinity-nowplaying/peaks"))
BUCKETS = 240
RATE = 8000


def peaks_for(path):
    from mutagen.mp3 import MP3
    duration = round(MP3(path).info.length, 2)
    proc = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path,
         "-ac", "1", "-ar", str(RATE), "-f", "f32le", "-"],
        capture_output=True)
    raw = proc.stdout
    n = len(raw) // 4
    if n == 0:
        return None, duration
    samples = struct.unpack("<%df" % n, raw[:n * 4])
    per = n / BUCKETS
    peaks = []
    for b in range(BUCKETS):
        lo = int(b * per)
        hi = max(lo + 1, int((b + 1) * per))
        seg = samples[lo:hi]
        peaks.append(max(abs(min(seg)), abs(max(seg))) if seg else 0.0)
    top = max(peaks) or 1.0
    return [round(p / top, 3) for p in peaks], duration


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    files = sorted(glob.glob(os.path.join(MUSIC_DIR, "*.mp3")))
    done = skipped = failed = 0
    for i, path in enumerate(files, 1):
        stem = os.path.splitext(os.path.basename(path))[0]
        out = os.path.join(OUT_DIR, stem + ".peaks.json")
        if os.path.exists(out):
            skipped += 1
            continue
        try:
            peaks, duration = peaks_for(path)
            if peaks is None:
                print(f"FAIL {i}/{len(files)} {stem}: no audio decoded",
                      flush=True)
                failed += 1
                continue
            with open(out, "w", encoding="utf-8") as fh:
                json.dump({"peaks": peaks, "duration": duration}, fh)
            done += 1
            print(f"done {i}/{len(files)} {stem}", flush=True)
        except Exception as exc:
            print(f"FAIL {i}/{len(files)} {stem}: {exc}", flush=True)
            failed += 1
    print(f"peaks: {done} generated, {skipped} already present, "
          f"{failed} failed, {len(files)} total", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
