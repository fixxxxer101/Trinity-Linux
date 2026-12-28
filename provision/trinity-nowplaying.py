#!/usr/bin/env python3
"""Ghost Righter Radio now-playing harvester (v4).

Watches the Icecast status JSON for the /stream source's
current track and publishes everything the listener page
needs into the Icecast webroot:

  nowplaying.json - title, artist, album, genre, year,
                    track, the track's start time on the
                    server clock, its duration, and the
                    track's lyrics with Suno's bracketed
                    stage directions parsed out, and its
                    waveform peaks when trinity-peaks.py
                    has generated them
  cover.jpg       - the track's embedded cover art

The lyrics are shown stationary, as a sheet - there is no
Whisper or timing pass in this process (Clint's call,
2026-12-26). A live (Mixxx) track that is not in the
library reports found=false: the page shows the stream's
own title/artist with no lyrics and no art. Read-only
against the library; the only writes are the two webroot
files.
"""
import glob
import json
import os
import re
import sys
import time
import urllib.request

MUSIC_DIR = os.environ.get("NOWPLAYING_MUSIC", "/trinity/music")
OUT_PATH = os.environ.get(
    "NOWPLAYING_OUT", "/usr/share/icecast/web/nowplaying.json")
COVER_PATH = os.environ.get(
    "NOWPLAYING_COVER", "/usr/share/icecast/web/cover.jpg")
PEAKS_DIR = os.environ.get(
    "NOWPLAYING_PEAKS",
    os.path.expanduser("~/.local/share/trinity-nowplaying/peaks"))
STATUS_URL = os.environ.get(
    "NOWPLAYING_STATUS", "http://127.0.0.1:8000/status-json.xsl")
POLL_SECONDS = 2


def norm(s):
    return " ".join((s or "").split()).casefold()


def build_index():
    from mutagen.mp3 import MP3
    index = {}
    for path in sorted(glob.glob(os.path.join(MUSIC_DIR, "*.mp3"))):
        try:
            audio = MP3(path)
            tags = audio.tags
            if tags is None:
                continue

            def txt(frame):
                f = tags.get(frame)
                return str(f) if f else ""

            lyrics = ""
            for uslt in tags.getall("USLT"):
                if uslt.text and uslt.text.strip():
                    lyrics = uslt.text
                    break
            if 'placeholder "Add lyrics"' in lyrics:
                # Suno's empty-sheet boilerplate on
                # instrumentals - not lyrics.
                lyrics = ""
            else:
                # Suno sheets often open with a lone "LYRICS"
                # header line - not a sung line.
                sheet = lyrics.splitlines()
                if sheet and sheet[0].strip().upper() == "LYRICS":
                    lyrics = "\n".join(sheet[1:]).lstrip("\n")
                # Parse out everything inside [ ] brackets -
                # Suno's stage directions and section tags
                # ([Intro: bouncy piano...], [Chorus]) are
                # production notes, not sung words, and are
                # never shown (Clint, 2026-12-26; the same
                # rule the Studio's lyric tools use). Lines
                # left empty drop out; one blank line still
                # separates sections.
                kept = []
                for raw_line in lyrics.splitlines():
                    line = re.sub(r"\[[^\]]*\]", " ", raw_line)
                    line = " ".join(line.split())
                    if line:
                        kept.append(line)
                    elif kept and kept[-1] != "":
                        kept.append("")
                while kept and kept[-1] == "":
                    kept.pop()
                lyrics = "\n".join(kept)
            entry = {
                "title": txt("TIT2"),
                "artist": txt("TPE1"),
                "album": txt("TALB"),
                "genre": txt("TCON"),
                "year": txt("TDRC") or txt("TYER"),
                "track": txt("TRCK"),
                "lyrics": lyrics or None,
                "duration": round(audio.info.length, 2),
                "file": os.path.basename(path),
            }
            for key in (entry["title"],
                        os.path.splitext(entry["file"])[0]):
                if key:
                    index.setdefault(norm(key), entry)
        except Exception:
            continue
    return index


def library_signature():
    try:
        files = glob.glob(os.path.join(MUSIC_DIR, "*.mp3"))
        newest = 0.0
        for f in files:
            try:
                newest = max(newest, os.path.getmtime(f))
            except OSError:
                pass
        return (len(files), newest)
    except Exception:
        return (0, 0.0)


def current_source():
    """(metadata source, total listeners). The station broadcasts
    on two mounts carrying the same audio - /stream (Vorbis) and
    /stream.mp3 (for the Roku TV) - so a listener on either mount
    is a station listener and the published count is the sum.
    Metadata comes from the Vorbis mount when it is present."""
    with urllib.request.urlopen(STATUS_URL, timeout=4) as r:
        data = json.load(r)
    src = data.get("icestats", {}).get("source")
    if src is None:
        return None, 0
    if not isinstance(src, list):
        src = [src]
    station = [s for s in src
               if "/stream" in (s.get("listenurl") or "")]
    total = sum(int(s.get("listeners") or 0) for s in station)
    chosen = next(
        (s for s in station
         if (s.get("listenurl") or "").rstrip("/").endswith("/stream")),
        station[0] if station else None)
    return chosen, total


def peaks_state(entry):
    """(peaks, mtime) for the entry's waveform file, or
    (None, None) when trinity-peaks.py has not generated it
    yet. The mtime lets the poll loop notice a peaks file
    that lands mid-track."""
    if not entry:
        return None, None
    stem = os.path.splitext(entry["file"])[0]
    path = os.path.join(PEAKS_DIR, stem + ".peaks.json")
    try:
        mtime = os.path.getmtime(path)
        with open(path, encoding="utf-8") as fh:
            peaks = json.load(fh).get("peaks")
        return (peaks or None), mtime
    except (OSError, ValueError):
        return None, None


def write_cover(entry):
    """Publish the entry's embedded cover art, or clear the
    cover file when the track has none."""
    data = None
    mime = ""
    if entry:
        from mutagen.mp3 import MP3
        try:
            audio = MP3(os.path.join(MUSIC_DIR, entry["file"]))
            pics = audio.tags.getall("APIC") if audio.tags else []
            if pics:
                data = pics[0].data
                mime = pics[0].mime or ""
        except Exception:
            data = None
    ok = False
    try:
        if data:
            with open(COVER_PATH, "wb") as fh:
                fh.write(data)
            ok = True
        else:
            with open(COVER_PATH, "wb") as fh:
                fh.write(b"")
    except OSError:
        ok = False
    return ok, mime


def main():
    index = build_index()
    signature = library_signature()
    print(f"now-playing: indexed {len(index)} titles", flush=True)
    cur_key = None          # (title, artist) of the live track
    cur_started = 0         # server epoch when first seen
    cur_entry = None
    cur_has_art = False
    cur_peaks = None
    cur_peaks_mtime = None
    last_blob = None
    write_warned = False
    while True:
        try:
            if library_signature() != signature:
                index = build_index()
                signature = library_signature()
                print(f"now-playing: re-indexed {len(index)} titles",
                      flush=True)
            src, total_listeners = current_source()
            now = int(time.time())
            if src:
                title = src.get("title") or ""
                artist = src.get("artist") or ""
                key = (title, artist)
                if key != cur_key:
                    cur_key = key
                    cur_started = now
                    cur_entry = index.get(norm(title))
                    cur_peaks, cur_peaks_mtime = peaks_state(cur_entry)
                    cur_has_art, _mime = write_cover(cur_entry)
                    print(f"now-playing: track '{title}' "
                          f"(library: {'yes' if cur_entry else 'no'}, "
                          f"art: {'yes' if cur_has_art else 'no'})",
                          flush=True)
                if cur_entry:
                    peaks, mtime = peaks_state(cur_entry)
                    if mtime != cur_peaks_mtime:
                        cur_peaks, cur_peaks_mtime = peaks, mtime
                payload = {
                    "title": title,
                    "artist": artist,
                    "album": "", "genre": "", "year": "",
                    "track": "", "lyrics": None, "peaks": None,
                    "duration": 0, "has_art": False,
                    "found": False,
                    "started": cur_started,
                    "listeners": total_listeners,
                    "updated": now,
                }
                if cur_entry:
                    payload.update({
                        "title": cur_entry["title"] or title,
                        "artist": cur_entry["artist"] or artist,
                        "album": cur_entry["album"],
                        "genre": cur_entry["genre"],
                        "year": cur_entry["year"],
                        "track": cur_entry["track"],
                        "lyrics": cur_entry["lyrics"],
                        "duration": cur_entry["duration"],
                        "found": True,
                    })
                    payload["peaks"] = cur_peaks
                    payload["has_art"] = cur_has_art
            else:
                if cur_key is not None:
                    cur_key = None
                    cur_entry = None
                    write_cover(None)
                payload = {"title": "", "artist": "", "found": False,
                           "lyrics": None, "peaks": None,
                           "has_art": False, "started": 0,
                           "listeners": 0, "updated": now}
            blob = json.dumps(payload, ensure_ascii=False)
            if blob != last_blob:
                try:
                    with open(OUT_PATH, "w", encoding="utf-8") as fh:
                        fh.write(blob)
                    last_blob = blob
                    write_warned = False
                except OSError as exc:
                    if not write_warned:
                        print(f"now-playing: cannot write {OUT_PATH}: "
                              f"{exc}", flush=True)
                        write_warned = True
        except Exception as exc:
            print(f"now-playing: poll failed: {exc}", flush=True)
        time.sleep(POLL_SECONDS)


if __name__ == "__main__":
    sys.exit(main())
