#!/usr/bin/env bash
# Put Sync Z on Z - write the Sync Z tool onto the Z drive
# itself, into a Trinity-Sync folder at the drive's root, so
# the drive carries its own sync. Run with Z plugged into
# Trinity. The tool is embedded below; the write is verified
# by checksum before this script calls it done.
set -u
LABEL="SSD 1T"
ROOT="${ZSYNC_INSTALL_ROOT:-}"
if [ -z "$ROOT" ]; then
  ROOT="$(findmnt -rn -o TARGET -S "LABEL=$LABEL" 2>/dev/null | head -1)"
fi
if [ -z "$ROOT" ] && [ -d "/run/media/$USER/$LABEL" ]; then
  ROOT="/run/media/$USER/$LABEL"
fi
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "Z is not plugged in (or not mounted) on Trinity."
  echo "Plug the KingSpec Z5 in, click its drive once in Files"
  echo "if it does not open, then run this again."
  exit 2
fi
DEST="$ROOT/Trinity-Sync"
mkdir -p "$DEST" 2>/dev/null
PROBE="$DEST/.write-test"
if ! ( umask 022; : > "$PROBE" ) 2>/dev/null; then
  echo "Z is mounted READ-ONLY, so nothing can be written to it."
  echo "That usually means Windows left the drive hibernated"
  echo "(Fast Startup) or flagged dirty. On the PC, shut Windows"
  echo "all the way down (or restart it), then plug Z back into"
  echo "Trinity and run this again."
  exit 3
fi
rm -f "$PROBE"
TMP="$DEST/.trinity-zsync.py.tmp"
cat > "$TMP" <<'ZPYEOF'
#!/usr/bin/env python3
"""Trinity Z Sync - pull new and changed files from the Z:
drive (KingSpec Z5, label "SSD 1T") into Trinity, one click.

Z stays the source of truth. Sync is incremental and
non-destructive: it adds and updates, it never deletes a
Trinity copy.

  ComfyUI models   Z/ComfyUI/models   -> /trinity/models
                   (Trinity's own /ollama folder is excluded)
  ACE-Step         Z/ACE-Step         -> /trinity/knowledge/ACE-Step
  Suno archive     Z/Suno Downloads   -> /trinity/music
                   (full mixes only, tagged from each song's
                   own .md - the harvest rules, made repeatable)

Music state lives in ~/.local/share/trinity-zsync/ - never in
/trinity/music itself, where the AutoDJ playlist would try to
decode it.
"""
import fcntl
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

USER = os.environ.get("USER") or "gh0st"
SRC_OVERRIDE = os.environ.get("ZSYNC_SOURCE_ROOT")
DEST_ROOT = Path(os.environ.get("ZSYNC_DEST_ROOT", "/trinity"))
STATE_DIR = Path(os.environ.get(
    "ZSYNC_STATE_DIR", Path.home() / ".local" / "share" / "trinity-zsync"))
MANIFEST_PATH = STATE_DIR / "music-manifest.json"
ARTIST = "Ghost Righter"


def say(msg=""):
    print(msg, flush=True)


def looks_like_z(root):
    return any((root / name).is_dir()
               for name in ("ComfyUI", "ACE-Step", "Suno Downloads"))


def find_source():
    if SRC_OVERRIDE:
        return Path(SRC_OVERRIDE)
    # Already mounted? Ask the mount table for the label.
    try:
        out = subprocess.run(
            ["findmnt", "-rn", "-o", "TARGET", "-S", "LABEL=SSD 1T"],
            capture_output=True, text=True, timeout=15)
        for line in out.stdout.splitlines():
            p = Path(line.strip())
            if p.is_dir() and looks_like_z(p):
                return p
    except Exception:
        pass
    default_mount = Path(f"/run/media/{USER}/SSD 1T")
    if default_mount.is_dir() and looks_like_z(default_mount):
        return default_mount
    # Present but not mounted: try to mount it (works from the
    # desktop session the icon runs in).
    try:
        out = subprocess.run(["lsblk", "-rno", "NAME,LABEL"],
                             capture_output=True, text=True, timeout=15)
        dev = None
        for line in out.stdout.splitlines():
            parts = line.split(None, 1)
            if len(parts) == 2 and parts[1].strip() == "SSD 1T":
                dev = "/dev/" + parts[0].strip()
        if dev:
            say(f"Z drive is plugged in ({dev}) but not mounted - mounting it...")
            subprocess.run(["udisksctl", "mount", "-b", dev,
                            "--no-user-interaction"],
                           capture_output=True, text=True, timeout=60)
            if default_mount.is_dir() and looks_like_z(default_mount):
                return default_mount
    except Exception:
        pass
    return None


def rsync_tree(src, dst):
    dst.mkdir(parents=True, exist_ok=True)
    cmd = ["rsync", "-a", "--human-readable", "--itemize-changes",
           "--stats", "--exclude=/ollama/",
           str(src) + "/", str(dst) + "/"]
    return subprocess.run(cmd).returncode


# ---------------- music (the harvest, made incremental) ----------------

def parse_md(path):
    text = Path(path).read_text(encoding="utf-8", errors="replace")
    d = {}
    m = re.search(r"^#\s+(.+)$", text, re.M)
    d["title"] = m.group(1).strip() if m else None
    m = re.search(r"^-\s+Playlist:\s+(.+?)(?:\s+\(song\s+(\d+)\s+of\s+(\d+)\))?\s*$",
                  text, re.M)
    if m:
        d["album"] = m.group(1).strip()
        if m.group(2):
            d["track"] = [int(m.group(2)), int(m.group(3))]
    m = re.search(r"^-\s+Date made:\s+.*?(\d{4})\s*$", text, re.M)
    if m:
        d["year"] = int(m.group(1))
    m = re.search(r"^## Style summary[^\n]*\n\s*\n(.+?)\s*$", text, re.M)
    if m:
        d["genre"] = m.group(1).strip()
    m = re.search(r"^## Lyrics[^\n]*\n(.*)$", text, re.M | re.S)
    if m:
        d["lyrics"] = re.sub(r"\n{3,}", "\n\n", m.group(1).strip())
    return d


def build_candidates(src_music):
    """(mp3 path, dest filename, meta) in harvest order:
    strict per-song matches first, then everything else,
    deduplicated by title exactly like the original harvest."""
    candidates = []
    claimed = set()
    used = set()
    if not src_music.is_dir():
        return candidates
    for playlist in sorted(p.name for p in src_music.iterdir() if p.is_dir()):
        pdir = src_music / playlist
        for song in sorted(p.name for p in pdir.iterdir() if p.is_dir()):
            sdir = pdir / song
            mp3 = sdir / f"{song}.mp3"
            md = sdir / f"{song}.md"
            if not mp3.is_file():
                continue
            meta = parse_md(md) if md.is_file() else {}
            dest = f"{song}.mp3"
            if dest[:-4] in claimed:
                dest = f"{song} ({playlist}).mp3"
            claimed.add(dest[:-4])
            used.add(str(mp3))
            candidates.append((mp3, dest, {
                "title": meta.get("title") or song,
                "album": meta.get("album") or playlist,
                "genre": meta.get("genre"),
                "track": meta.get("track"),
                "year": meta.get("year"),
                "lyrics": meta.get("lyrics"),
            }))
    for path in sorted(src_music.rglob("*.mp3")):
        if str(path) in used:
            continue
        parts = path.relative_to(src_music).parts
        playlist = parts[0] if len(parts) > 1 else "Singles"
        m = re.match(r"^(\d+)\s*-\s*(.+)$", path.stem)
        track, title = (int(m.group(1)), m.group(2)) if m else (None, path.stem)
        if title in claimed:
            continue
        meta = {"title": title, "album": playlist, "genre": None,
                "track": [track, None] if track else None,
                "year": None, "lyrics": None}
        for cand in sorted(path.parent.glob("*.md")):
            mm = parse_md(cand)
            meta["genre"] = mm.get("genre")
            meta["year"] = mm.get("year")
            meta["lyrics"] = mm.get("lyrics")
            break
        claimed.add(title)
        used.add(str(path))
        candidates.append((path, f"{title}.mp3", meta))
    return candidates


def signature(meta):
    blob = json.dumps(meta, sort_keys=True, default=str)
    return hashlib.sha256(blob.encode("utf-8")).hexdigest()


def tag_file(path, meta, eyed3):
    f = eyed3.load(str(path))
    if f is None:
        raise ValueError("eyed3 could not load the copied mp3")
    if f.tag is None:
        f.initTag()
    tag = f.tag
    tag.title = meta["title"]
    tag.artist = ARTIST
    tag.album = meta["album"]
    if meta.get("genre"):
        tag.genre = meta["genre"]
    if meta.get("track"):
        tag.track_num = tuple(meta["track"])
    if meta.get("year"):
        tag.recording_date = meta["year"]
    if meta.get("lyrics"):
        tag.lyrics.set(meta["lyrics"])
    tag.save(version=(2, 3, 0))


def sync_music(src_music, dest_music):
    try:
        import eyed3
        eyed3.log.setLevel("ERROR")
    except Exception as e:
        say(f"  music sync unavailable: eyed3 import failed ({e})")
        return 1
    dest_music.mkdir(parents=True, exist_ok=True)
    manifest = {"version": 1, "songs": {}}
    if MANIFEST_PATH.is_file():
        try:
            manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        except Exception:
            pass
    copied = skipped = failed = 0
    for mp3, dest_name, meta in build_candidates(src_music):
        key = str(mp3.relative_to(src_music))
        st = mp3.stat()
        sig = signature(meta)
        entry = manifest["songs"].get(key)
        dest = dest_music / dest_name
        if (entry and entry.get("dest") == dest_name
                and entry.get("size") == st.st_size
                and entry.get("mtime_ns") == st.st_mtime_ns
                and entry.get("sig") == sig
                and dest.is_file()):
            skipped += 1
            continue
        try:
            shutil.copy2(mp3, dest)
            tag_file(dest, meta, eyed3)
            manifest["songs"][key] = {
                "dest": dest_name, "size": st.st_size,
                "mtime_ns": st.st_mtime_ns, "sig": sig}
            copied += 1
            say(f"  + {dest_name}")
        except Exception as e:
            failed += 1
            say(f"  FAIL {dest_name}: {e}")
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    MANIFEST_PATH.write_text(json.dumps(manifest, indent=1), encoding="utf-8")
    say(f"  music: {copied} copied, {skipped} already current, {failed} failed")
    return 1 if failed else 0


# ---------------- main ----------------

def main():
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    lock = open(STATE_DIR / "lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        say("Z Sync is already running - this click is a no-op.")
        return 3
    root = find_source()
    if root is None:
        say("Z is not plugged in (or not mounted).")
        say("Plug the KingSpec Z5 into the Trinity laptop, click its")
        say("drive once in Files if it does not open, then run Sync Z again.")
        return 2
    say(f"Z found at: {root}")
    say("Z is the source of truth. This sync adds and updates;")
    say("it never deletes a Trinity copy.")
    failures = 0

    say("")
    say("== ComfyUI models -> /trinity/models ==")
    src = root / "ComfyUI" / "models"
    if src.is_dir():
        if rsync_tree(src, DEST_ROOT / "models") != 0:
            failures += 1
    else:
        say("  not on this drive - skipped")
        failures += 1

    say("")
    say("== ACE-Step -> /trinity/knowledge/ACE-Step ==")
    src = root / "ACE-Step"
    if src.is_dir():
        if rsync_tree(src, DEST_ROOT / "knowledge" / "ACE-Step") != 0:
            failures += 1
    else:
        say("  not on this drive - skipped")
        failures += 1

    say("")
    say("== Suno archive -> /trinity/music (full mixes, tagged) ==")
    src = root / "Suno Downloads"
    if src.is_dir():
        failures += sync_music(src, DEST_ROOT / "music")
    else:
        say("  not on this drive - skipped")
        failures += 1

    say("")
    if failures:
        say("Sync finished with problems - see the sections above.")
        return 1
    say("Sync complete. Notes:")
    say("  - The AutoDJ picks up new music on its own.")
    say("  - Restart ComfyUI to use newly synced models.")
    say("  - Rescan the library in Mixxx to see new tracks there.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
ZPYEOF
mv "$TMP" "$DEST/trinity-zsync.py"
cat > "$DEST/README.txt" <<'RDEOF'
Trinity-Sync - the Sync Z tool lives here, on the Z drive
itself, so the drive carries its own sync.

  trinity-zsync.py   the tool (runs on Trinity Linux)

On Trinity, the "Sync Z" launcher (in the desktop's
Scripts_Tools folder) runs the copy in this folder.
If this folder is ever lost, the "Put Sync Z on Z"
launcher writes a fresh copy from the one built into it.

Z stays the source of truth for the sync itself:
ComfyUI models, the ACE-Step tree, and the Suno archive
flow from this drive into Trinity, never the other way.
RDEOF
GOT="$(sha256sum "$DEST/trinity-zsync.py" | awk '{print $1}')"
if [ "$GOT" != "52c7812b40602f9789e1785f44a2fb0e169ab1268c132fddb4615ecb652c741a" ]; then
  echo "VERIFY FAILED: the copy on Z does not match (sha256 $GOT)."
  echo "Nothing was synced. Try the write again."
  exit 1
fi
echo "Sync Z is on the drive:"
echo "  $DEST/trinity-zsync.py"
echo "  sha256 verified: $GOT"
echo "The 'Sync Z' launcher in Scripts_Tools now runs this copy."
