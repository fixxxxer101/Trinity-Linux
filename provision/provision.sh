#!/bin/bash
# ============================================================
#  TRINITY LINUX - provisioner (the step engine)
#  Runs at every boot until the build is complete.
#  Each layer runs ONLY if its stamp is missing; a layer is
#  stamped only after its own verification passes. Power
#  loss, reboots and network drops just pause the flow -
#  the next boot detects the first unfinished step and
#  resumes there. When every layer is stamped, it writes
#  the build report, disables itself, and reboots into
#  the finished Trinity Linux.
# ============================================================

CONF=/opt/trinity/trinity.conf
LOG=/var/log/trinity-provision.log
STAMP=/opt/trinity/DONE
STATE=/opt/trinity/state

# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF"
USER_NAME="${TRINITY_USER:-clint}"
# The account on disk wins over the config's spelling: an
# installer may lowercase the login name the stick carried
# (the Gh0st run did - account came out "gh0st"), so resolve
# the config value against /etc/passwd ignoring case and use
# the account's real name everywhere below.
REAL_USER=$(getent passwd | awk -F: -v u="$USER_NAME" 'tolower($1) == tolower(u) {print $1; exit}')
[ -n "$REAL_USER" ] && USER_NAME="$REAL_USER"
USER_HOME=$(getent passwd "$USER_NAME" | cut -d: -f6)
[ -z "$USER_HOME" ] && USER_HOME="/home/$USER_NAME"

export DEBIAN_FRONTEND=noninteractive
mkdir -p /opt/trinity/results "$STATE"
exec > >(tee -a "$LOG") 2>&1

declare -A RESULT
say()  { echo "[trinity] $*"; }
warn() { echo "[trinity] WARN: $*"; }
record() { RESULT["$1"]="$2"; echo "$2" > "/opt/trinity/results/$1.txt"; }
aptup() { apt-get update -y || warn "apt-get update returned $?"; }
aptins() { # install packages ONE AT A TIME: a single bad name
  # (a stale mirror file, a headers package the rolling repo has
  # already dropped) must not starve every other package in the
  # call - the first live build lost whole layers to exactly
  # that. Each layer's own check() judges what truly matters.
  local p
  for p in "$@"; do
    # noninteractive: a provisioner must NEVER stop on a
    # debconf prompt (icecast2 asks questions at install
    # time; run under a service with no TTY, that way lies
    # a stalled or failed install).
    DEBIAN_FRONTEND=noninteractive apt-get install -y "$p" || warn "apt could not install: $p"
  done
}
check() { # check binary... -> 0 if all present
  local missing=""
  for b in "$@"; do command -v "$b" >/dev/null 2>&1 || missing="$missing $b"; done
  [ -z "$missing" ] || warn "missing binaries:$missing"
  [ -z "$missing" ]
}

run_layer() { # run_layer <name> <function>
  local name="$1" fn="$2"
  if [ -f "$STATE/$name.done" ]; then
    say "Layer $name: stamped complete on an earlier run - skipping"
    record "$name" "DONE"
    return 0
  fi
  say "Layer $name: running..."
  if $fn; then
    touch "$STATE/$name.done"
    record "$name" "PASS"
    say "Layer $name: verified + stamped"
  else
    record "$name" "FAILED - will resume here next boot"
    warn "Layer $name did not verify - flow pauses at this step"
  fi
  write_status_note
}

# Live status note: a compact layer checklist written to the
# Desktop report file when the run starts and after EVERY
# layer, so the build is VISIBLE while it works. The full
# report at the end of this script overwrites the same file.
# (The first live build wrote the report only at the end of
# a run - for hours the Desktop showed nothing, and a working
# build looked dead. Clint caught it, 2026-12-26.)
write_status_note() {
  [ -n "$USER_HOME" ] || return 0
  mkdir -p "$USER_HOME/Desktop" 2>/dev/null || return 0
  {
    echo "TRINITY LINUX - build in progress  ($(date))"
    echo
    for l in tuning base models security sdr maker dev media ai control imagegen rf radio remote branding rescue; do
      if [ -f "$STATE/$l.done" ]; then echo "  [done]    $l"; else echo "  [pending] $l"; fi
    done
    echo
    echo "The full report replaces this note when the run ends."
    echo "Live log: /var/log/trinity-provision.log"
  } > "$USER_HOME/Desktop/TRINITY-STATUS.txt" 2>/dev/null
  chown "$USER_NAME":"$USER_NAME" "$USER_HOME/Desktop/TRINITY-STATUS.txt" 2>/dev/null
  return 0
}

# The "Trinity Build" Desktop launcher: stop / resume / watch
# the build from one icon. Planted at run start; removed when
# the build completes (there is no build left to control).
# Terminal is detected, never named - Kali ships QTerminal.
plant_build_shortcut() {
  local t term_app=""
  for t in qterminal xfce4-terminal gnome-terminal xterm; do
    command -v "$t" >/dev/null 2>&1 && { term_app="$t"; break; }
  done
  [ -n "$term_app" ] || return 0
  [ -x /usr/local/bin/trinity-build-menu ] || return 0
  mkdir -p "$USER_HOME/Desktop" 2>/dev/null || return 0
  {
    echo "[Desktop Entry]"
    echo "Type=Application"
    echo "Name=Trinity Build"
    echo "Comment=Stop or resume the Trinity build"
    echo "Exec=$term_app -e \"bash /usr/local/bin/trinity-build-menu\""
    echo "Icon=system-run"
    echo "Terminal=false"
    echo "Categories=System;"
  } > "$USER_HOME/Desktop/Trinity Build.desktop"
  chmod +x "$USER_HOME/Desktop/Trinity Build.desktop" 2>/dev/null
  chown "$USER_NAME":"$USER_NAME" "$USER_HOME/Desktop/Trinity Build.desktop" 2>/dev/null
  return 0
}

# The Sync Z pair, planted in the Desktop's Scripts_Tools
# folder (Clint's tool shelf - he keeps the fix icons there).
# The tool itself lives ON the Z drive; Trinity carries only
# the two launchers and their workers:
#   Put Sync Z on Z - writes the tool onto the drive
#                     (Trinity-Sync folder, checksum-verified;
#                     the installer below embeds the tool)
#   Sync Z          - a stub that runs the copy on the drive
# The canonical tool source is provision/trinity-zsync.py;
# the installer's embedded copy is generated from it.
plant_zsync_shortcut() {
  local t term_app=""
  for t in qterminal xfce4-terminal gnome-terminal xterm; do
    command -v "$t" >/dev/null 2>&1 && { term_app="$t"; break; }
  done
  [ -n "$term_app" ] || return 0
  mkdir -p "$USER_HOME/.local/bin" "$USER_HOME/Desktop/Scripts_Tools" 2>/dev/null || return 0
  cat > "$USER_HOME/.local/bin/put-sync-z-on-z.sh" <<'ZINSTEOF'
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
ZINSTEOF
  cat > "$USER_HOME/.local/bin/show-put-zsync.sh" <<'ZPUTEOF'
#!/usr/bin/env bash
exec > >(tee /tmp/trinity-put-zsync-result.txt) 2>&1
echo "=== Put Sync Z on Z - $(date) ==="
"$HOME/.local/bin/put-sync-z-on-z.sh"
rc=$?
echo
if [ "$rc" -eq 0 ]; then
  echo "=== finished - press Enter to close ==="
else
  echo "=== ended with a problem (code $rc) - press Enter to close ==="
fi
read -r _
ZPUTEOF
  cat > "$USER_HOME/.local/bin/show-zsync.sh" <<'ZSTUBEOF'
#!/usr/bin/env bash
# Sync Z launcher: the tool itself lives on the Z drive
# (Trinity-Sync folder). This stub finds the drive and runs
# the copy that lives there.
exec > >(tee /tmp/trinity-zsync-result.txt) 2>&1
echo "=== Trinity Z Sync - $(date) ==="
ROOT="$(findmnt -rn -o TARGET -S "LABEL=SSD 1T" 2>/dev/null | head -1)"
if [ -z "$ROOT" ] && [ -d "/run/media/$USER/SSD 1T" ]; then
  ROOT="/run/media/$USER/SSD 1T"
fi
TOOL=""
[ -n "$ROOT" ] && TOOL="$ROOT/Trinity-Sync/trinity-zsync.py"
if [ -z "$TOOL" ] || [ ! -f "$TOOL" ]; then
  echo "The Sync Z tool lives on the Z drive, and it is not ready:"
  echo "  - plug the KingSpec Z5 into Trinity and let it mount, and"
  echo "  - if the tool is not on the drive yet, run"
  echo "    'Put Sync Z on Z' (same Scripts_Tools folder) first."
  rc=2
else
  python3 "$TOOL"
  rc=$?
fi
echo
if [ "$rc" -eq 0 ]; then
  echo "=== finished - press Enter to close ==="
else
  echo "=== ended with a problem (code $rc) - press Enter to close ==="
fi
read -r _
ZSTUBEOF
  {
    echo "[Desktop Entry]"
    echo "Type=Application"
    echo "Name=Put Sync Z on Z"
    echo "Comment=Write the Sync Z tool onto the Z drive itself"
    echo "Exec=$term_app -e \"bash $USER_HOME/.local/bin/show-put-zsync.sh\""
    echo "Icon=drive-removable-media-usb"
    echo "Terminal=false"
    echo "Categories=System;"
  } > "$USER_HOME/Desktop/Scripts_Tools/Put Sync Z on Z.desktop"
  {
    echo "[Desktop Entry]"
    echo "Type=Application"
    echo "Name=Sync Z"
    echo "Comment=Run the Sync Z tool that lives on the Z drive"
    echo "Exec=$term_app -e \"bash $USER_HOME/.local/bin/show-zsync.sh\""
    echo "Icon=drive-removable-media-usb"
    echo "Terminal=false"
    echo "Categories=System;"
  } > "$USER_HOME/Desktop/Scripts_Tools/Sync Z.desktop"
  rm -f "$USER_HOME/Desktop/Sync Z.desktop" 2>/dev/null
  chmod +x "$USER_HOME/.local/bin/put-sync-z-on-z.sh" "$USER_HOME/.local/bin/show-put-zsync.sh" "$USER_HOME/.local/bin/show-zsync.sh" "$USER_HOME/Desktop/Scripts_Tools/Put Sync Z on Z.desktop" "$USER_HOME/Desktop/Scripts_Tools/Sync Z.desktop" 2>/dev/null
  chown "$USER_NAME":"$USER_NAME" "$USER_HOME/.local/bin/put-sync-z-on-z.sh" "$USER_HOME/.local/bin/show-put-zsync.sh" "$USER_HOME/.local/bin/show-zsync.sh" "$USER_HOME/Desktop/Scripts_Tools/Put Sync Z on Z.desktop" "$USER_HOME/Desktop/Scripts_Tools/Sync Z.desktop" 2>/dev/null
  return 0
}

# The now-playing harvester: a gh0st user service that keeps
# the listener page's data (cover art, metadata, lyrics) in
# the Icecast webroot. Canonical source:
# provision/trinity-nowplaying.py; the copy below is
# generated from it.
plant_nowplaying() {
  mkdir -p "$USER_HOME/.local/bin" "$USER_HOME/.config/systemd/user" 2>/dev/null || return 0
  cat > "$USER_HOME/.local/bin/trinity-nowplaying.py" <<'NPYEOF'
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
NPYEOF
  cat > "$USER_HOME/.config/systemd/user/trinity-nowplaying.service" <<'NPUEOF'
[Unit]
Description=Ghost Righter Radio now-playing harvester
After=network.target

[Service]
ExecStart=/usr/bin/python3 /home/gh0st/.local/bin/trinity-nowplaying.py
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
NPUEOF
  cat > "$USER_HOME/.local/bin/trinity-peaks.py" <<'NPEOF'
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
NPEOF
  chmod +x "$USER_HOME/.local/bin/trinity-nowplaying.py" "$USER_HOME/.local/bin/trinity-peaks.py" 2>/dev/null
  chown "$USER_NAME":"$USER_NAME" "$USER_HOME/.local/bin/trinity-nowplaying.py" "$USER_HOME/.config/systemd/user/trinity-nowplaying.service" 2>/dev/null
  local uid; uid="$(id -u "$USER_NAME" 2>/dev/null || echo 1000)"
  runuser -u "$USER_NAME" -- env XDG_RUNTIME_DIR="/run/user/$uid" systemctl --user enable trinity-nowplaying.service >/dev/null 2>&1 || true
  return 0
}

say "=================================================="
say " TRINITY LINUX provisioner - $(date)"
say " user=$USER_NAME home=$USER_HOME"
say "=================================================="

# ---------- Gate (every run, never stamped): real network ----------
say "Gate: waiting for network"
NET_OK=0
for i in $(seq 1 36); do
  if curl -fsI --max-time 5 http://http.kali.org >/dev/null 2>&1; then NET_OK=1; break; fi
  sleep 5
done
if [ "$NET_OK" != 1 ]; then
  warn "no network after 3 minutes - ending this run; will retry next boot"
  record network "FAIL - no network this run"
  exit 0
fi
record network "PASS"

# ---------- APT sources: an offline install leaves NONE ----------
# The stick installs Kali with the network off, so the installer
# never writes a software source - the installed system has NO
# apt sources at all and every package install starves silently
# (the first live build's seed log carried apt's own notice:
# "you don't have any APT data sources configured"). Ensure the
# standard Kali repo exists before anything in this build uses
# apt. Idempotent, runs every run, harms nothing if present.
# The Trinity apt source is AUTHORITATIVE: this file is
# (re)pinned to Kali's own CDN mirror on any run where it
# differs, and the index refreshes immediately so THIS run
# installs from the good mirror. (First build: the offline
# install left no source at all; second lesson: the
# redirector's community-mirror pick had no candidate for
# mixxx/icecast2/obs-studio - a stale mirror quietly
# starving three layers while the mainstream installed.)
KALI_LINE='deb http://kali.download/kali kali-rolling main contrib non-free non-free-firmware'
if [ "$(cat /etc/apt/sources.list.d/kali.list 2>/dev/null)" != "$KALI_LINE" ]; then
  say "Pinning the Kali apt source to kali.download (Kali's CDN mirror)"
  printf '%s\n' "$KALI_LINE" > /etc/apt/sources.list.d/kali.list
  apt-get update -y || warn "apt-get update after pinning the Kali source returned $?"
fi

# ---------- Layer: tuning ----------
layer_tuning() {
  mkdir -p /etc/systemd/logind.conf.d
  printf '[Login]\nHandleLidSwitch=ignore\nHandleLidSwitchExternalPower=ignore\n' > /etc/systemd/logind.conf.d/trinity.conf
  systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target 2>/dev/null
  aptins systemd-zram-generator
  printf '[zram0]\nzram-size = ram / 2\ncompression-algorithm = zstd\n' > /etc/systemd/zram-generator.conf
  printf 'vm.swappiness=10\n' > /etc/sysctl.d/99-trinity.conf
  hostnamectl set-hostname "${TRINITY_HOSTNAME:-trinity}" 2>/dev/null
  # Clint's desktop rules (same steps as the standalone
  # trinity-admin-setup.sh - keep the two in step):
  # autologin on boot, sudo asks once per boot. (An admin
  # terminal autostart shipped briefly and was removed
  # 2026-12-26 at Clint's order: "thats useless.")
  mkdir -p /etc/lightdm/lightdm.conf.d
  printf '[Seat:*]\nautologin-user=%s\nautologin-user-timeout=0\n' "$USER_NAME" > /etc/lightdm/lightdm.conf.d/60-trinity-autologin.conf
  printf 'Defaults:%s timestamp_timeout=1440\nDefaults:%s !tty_tickets\n' "$USER_NAME" "$USER_NAME" > /tmp/trinity-sudoers
  if visudo -cf /tmp/trinity-sudoers >/dev/null 2>&1; then
    install -m 440 /tmp/trinity-sudoers /etc/sudoers.d/trinity-once
  else
    warn "sudoers drop-in failed validation - skipped"
  fi
  rm -f /tmp/trinity-sudoers
  # No admin-terminal autostart (removed at Clint's order,
  # 2026-12-26) - and clear one if an earlier build planted it.
  rm -f "$USER_HOME/.config/autostart/trinity-admin-terminal.desktop"
  [ "$(hostname)" = "${TRINITY_HOSTNAME:-trinity}" ]
}

# ---------- Layer: base toolchain ----------
layer_base() {
  aptup
  aptins curl wget git unzip xz-utils build-essential dkms "linux-headers-$(uname -r)" \
         python3 python3-pip pipx jq htop tmux vim nano file rsync lvm2 thin-provisioning-tools
  check curl git gcc python3 pipx jq
}

# ---------- Layer: Kali security toolset + REA ----------
layer_security() {
  aptins kali-linux-default
  aptins ghidra radare2 rizin binwalk apktool jadx dex2jar libimage-exiftool-perl \
         steghide foremost sleuthkit testdisk wireshark aircrack-ng hashcat john \
         hydra sqlmap nikto gobuster enum4linux-ng responder netexec
  usermod -aG wireshark "$USER_NAME" 2>/dev/null
  setcap cap_net_raw,cap_net_admin+eip /usr/bin/dumpcap 2>/dev/null
  check nmap radare2 binwalk apktool wireshark hashcat john
}

# ---------- Layer: SDR ----------
layer_sdr() {
  aptins rtl-sdr hackrf gnuradio gnuradio-dev gqrx-sdr soapysdr-tools librtlsdr-dev \
         libhackrf-dev osmo-sdr gr-osmosdr multimon-ng direwolf
  printf 'blacklist dvb_usb_rtl28xxu\nblacklist rtl2832\nblacklist rtl2830\n' > /etc/modprobe.d/blacklist-rtlsdr.conf
  # SDR++ ships one .deb per distro and the names matter: the
  # bookworm build's dep names don't exist on this sid-lineage
  # box, so the old first-match grab installed nothing and
  # apt-get -f quietly removed the pieces (audit, 2026-12-28).
  # Prefer sid, then trixie, then any Debian amd64 build - and
  # the check below now includes sdrpp, so a miss fails the
  # layer instead of stamping over it.
  SDRPP_REL=$(curl -fsSL https://api.github.com/repos/AlexandreRouma/SDRPlusPlus/releases/latest 2>/dev/null)
  SDRPP_URL=""
  for dist in sid trixie bookworm; do
    SDRPP_URL=$(echo "$SDRPP_REL" | grep -o "\"browser_download_url\": *\"[^\"]*debian_${dist}_amd64.deb\"" | head -1 | cut -d'"' -f4)
    [ -n "$SDRPP_URL" ] && break
  done
  if [ -z "$SDRPP_URL" ]; then
    SDRPP_URL=$(echo "$SDRPP_REL" | grep -o '"browser_download_url": *"[^"]*debian[^"]*amd64.deb"' | head -1 | cut -d'"' -f4)
  fi
  if [ -n "$SDRPP_URL" ]; then
    curl -fsSL -o /tmp/sdrpp.deb "$SDRPP_URL" && apt-get install -y /tmp/sdrpp.deb \
      || warn "SDR++ package did not install"
  else
    warn "SDR++ release not found"
  fi
  usermod -aG plugdev "$USER_NAME" 2>/dev/null
  check rtl_sdr gqrx hackrf_info sdrpp
}

# ---------- Layer: maker bench (Arduino / Raspberry Pi) ----------
layer_maker() {
  aptins avrdude esptool openocd picotool screen minicom dfu-util
  curl -fsSL https://raw.githubusercontent.com/arduino/arduino-cli/master/install.sh \
    | BINDIR=/usr/local/bin sh || warn "arduino-cli install failed"
  if command -v arduino-cli >/dev/null 2>&1; then
    runuser -u "$USER_NAME" -- arduino-cli config init >/dev/null 2>&1
    runuser -u "$USER_NAME" -- arduino-cli core update-index >/dev/null 2>&1
    runuser -u "$USER_NAME" -- arduino-cli core install arduino:avr \
      || warn "arduino:avr core failed"
    runuser -u "$USER_NAME" -- arduino-cli core install arduino:mbed_giga \
      || warn "arduino:mbed_giga core failed (Giga R1) - install later from IDE"
  fi
  runuser -u "$USER_NAME" -- pipx install platformio || warn "platformio failed"
  curl -fsSL -o /tmp/imager.deb https://downloads.raspberrypi.com/imager/imager_latest_amd64.deb \
    && { dpkg -i /tmp/imager.deb 2>/dev/null || apt-get install -f -y; } \
    || warn "Raspberry Pi Imager failed"
  usermod -aG dialout "$USER_NAME" 2>/dev/null
  check arduino-cli avrdude picotool
}

# ---------- Layer: compilers, databases, web server, Docker ----------
layer_dev() {
  aptins golang-go nodejs npm rustc cargo sqlite3 \
         postgresql mariadb-server redis-server nginx
  aptins docker.io docker-buildx docker-compose-v2 || aptins docker.io docker-compose
  # Databases live on their own partition: move the data dirs onto
  # /trinity/databases and link the stock paths back to them.
  if [ -d /trinity/databases ]; then
    systemctl stop postgresql mariadb redis-server 2>/dev/null
    if [ -d /var/lib/postgresql ] && [ ! -L /var/lib/postgresql ]; then
      rsync -a /var/lib/postgresql/ /trinity/databases/postgresql/ \
        && mv /var/lib/postgresql /var/lib/postgresql.stock \
        && ln -s /trinity/databases/postgresql /var/lib/postgresql
    fi
    if [ -d /var/lib/mysql ] && [ ! -L /var/lib/mysql ]; then
      rsync -a /var/lib/mysql/ /trinity/databases/mariadb/ \
        && mv /var/lib/mysql /var/lib/mysql.stock \
        && ln -s /trinity/databases/mariadb /var/lib/mysql
    fi
    if [ -d /var/lib/redis ] && [ ! -L /var/lib/redis ]; then
      rsync -a /var/lib/redis/ /trinity/databases/redis/ \
        && mv /var/lib/redis /var/lib/redis.stock \
        && ln -s /trinity/databases/redis /var/lib/redis
    fi
  fi
  systemctl enable --now postgresql 2>/dev/null
  systemctl enable --now nginx 2>/dev/null
  systemctl enable --now docker 2>/dev/null
  systemctl disable --now mariadb redis-server 2>/dev/null
  usermod -aG docker "$USER_NAME" 2>/dev/null
  check go node cargo psql sqlite3 docker nginx
}

# ---------- Layer: media (audio edit / Blender video / FL Studio) ----------
layer_media() {
  aptins audacity blender gimp ffmpeg obs-studio vlc
  # FL Studio has NO Linux version (Image-Line, Windows/macOS only).
  # It runs well under Wine - but current FL builds need Wine 11.21+,
  # newer than distro packages ship. Bottles solves that: it fetches
  # current runners itself, and FL installs inside it by clicking
  # the official installer. License = sign in to Image-Line in FL.
  aptins flatpak
  flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo \
    || warn "flathub remote failed"
  flatpak install -y --noninteractive flathub com.usebottles.bottles \
    || warn "Bottles install failed - FL Studio path needs it"
  # Stage the official FL Studio installer (Image-Line's redirect always
  # points at the current build) so the only manual steps left are:
  # open Bottles -> run this installer -> sign in to Image-Line.
  mkdir -p "$USER_HOME/Downloads"
  FL_EXE="$USER_HOME/Downloads/fl-studio-installer.exe"
  if [ ! -s "$FL_EXE" ]; then
    curl -fSL --retry 2 --max-time 1800 -o "$FL_EXE" \
      https://support.image-line.com/redirect/flstudio_win_installer \
      || warn "FL Studio installer download failed - get it from image-line.com"
  fi
  chown "$USER_NAME":"$USER_NAME" "$FL_EXE" 2>/dev/null
  # ASIO bridge: PipeASIO - an ASIO driver for Wine that talks DIRECTLY
  # to PipeWire (one hop, no JACK detour, no libjack dependency).
  # Verified upstream with FL Studio. Registration is per-prefix, so
  # the manager + driver are staged here; Clint registers PipeASIO
  # into the FL bottle once FL is installed (steps in the report).
  aptins pipewire pipewire-pulse pipewire-jack wireplumber rtkit
  usermod -aG audio "$USER_NAME" 2>/dev/null
  printf '@audio   -  rtprio     95\n@audio   -  memlock    unlimited\n' \
    > /etc/security/limits.d/99-trinity-audio.conf
  say " PipeWire version: $(pipewire --version 2>/dev/null | tail -1) (PipeASIO wants 1.4.2+)"
  PA_REL=$(curl -fsSL https://api.github.com/repos/M0n7y5/pipeasio/releases/latest 2>/dev/null)
  PA_MGR=$(echo "$PA_REL" | grep -o '"browser_download_url": *"[^"]*pipeasio-manager-[^"]*-x86_64.AppImage"' | head -1 | cut -d'"' -f4)
  if [ -n "$PA_MGR" ]; then
    PA_T=$(mktemp -d)
    if curl -fsSL -o "$PA_T/$(basename "$PA_MGR")" "$PA_MGR" \
       && curl -fsSL -o "$PA_T/$(basename "$PA_MGR").sha256" "$PA_MGR.sha256"; then
      if (cd "$PA_T" && sha256sum -c "$(basename "$PA_MGR").sha256" >/dev/null 2>&1); then
        cp "$PA_T/$(basename "$PA_MGR")" /opt/trinity/apps/PipeASIO-Manager.AppImage
        chmod +x /opt/trinity/apps/PipeASIO-Manager.AppImage
      else
        warn "PipeASIO manager checksum FAILED - not installed"
      fi
    else
      warn "PipeASIO manager download failed"
    fi
    rm -rf "$PA_T"
  fi
  PA_DRV=$(echo "$PA_REL" | grep -o '"browser_download_url": *"[^"]*pipeasio-[^"]*-debian-x86_64.tar.gz"' | head -1 | cut -d'"' -f4)
  if [ -n "$PA_DRV" ]; then
    mkdir -p /opt/trinity/apps/pipeasio
    curl -fsSL "$PA_DRV" | tar -xz -C /opt/trinity/apps/pipeasio 2>/dev/null \
      || warn "PipeASIO driver tarball failed"
  fi
  # Virtual MIXER (the Voicemeeter pattern, native PipeWire): four
  # app channels + a Mix Bus, all permanent devices. Each app points
  # at its own channel; every channel gets two loopback feeds, each
  # its own node with its own level + mute:
  #   A feed -> his ears (the default output)
  #   B feed -> the Mix Bus (what OBS / FL / Discord record)
  # The mic gets a B feed too. Levels/mutes live in pavucontrol,
  # routing in the qpwgraph patchbay. Soundux is the soundboard,
  # aimed at its own channel.
  aptins qpwgraph pavucontrol
  mkdir -p /etc/pipewire/pipewire.conf.d
  cat > /etc/pipewire/pipewire.conf.d/99-trinity-cable.conf <<'VCEOF'
# Trinity virtual mixer: four app channels + the Mix Bus.
context.objects = [
  { factory = adapter
    args = {
      factory.name = support.null-audio-sink
      node.name = "trinity-ch-browser"
      node.description = "Cable - Browser"
      media.class = Audio/Sink
      audio.position = [ FL FR ]
    }
  }
  { factory = adapter
    args = {
      factory.name = support.null-audio-sink
      node.name = "trinity-ch-game"
      node.description = "Cable - Game"
      media.class = Audio/Sink
      audio.position = [ FL FR ]
    }
  }
  { factory = adapter
    args = {
      factory.name = support.null-audio-sink
      node.name = "trinity-ch-apps"
      node.description = "Cable - Apps"
      media.class = Audio/Sink
      audio.position = [ FL FR ]
    }
  }
  { factory = adapter
    args = {
      factory.name = support.null-audio-sink
      node.name = "trinity-ch-soundboard"
      node.description = "Cable - Soundboard"
      media.class = Audio/Sink
      audio.position = [ FL FR ]
    }
  }
  { factory = adapter
    args = {
      factory.name = support.null-audio-sink
      node.name = "trinity-mix"
      node.description = "Trinity Mix Bus"
      media.class = Audio/Duplex
      audio.position = [ FL FR ]
    }
  }
]
VCEOF
  cat > /usr/local/bin/trinity-mix-loops <<'LBEOF'
#!/bin/bash
# Trinity virtual mixer feeds. A = his ears, B = the Mix Bus.
sleep 3
EARS=$(pactl get-default-sink 2>/dev/null)
for ch in browser game apps soundboard; do
  if [ -n "$EARS" ]; then
    pw-loopback -C "trinity-ch-$ch" -P "$EARS" \
      --capture-props "{ node.description = \"Mix A $ch - ears\" }" &
  fi
  pw-loopback -C "trinity-ch-$ch" -P "trinity-mix" \
    --capture-props "{ node.description = \"Mix B $ch - bus\" }" &
done
pw-loopback -P "trinity-mix" \
  --capture-props "{ node.description = \"Mix B mic - bus\" }" &
wait
LBEOF
  chmod +x /usr/local/bin/trinity-mix-loops
  cat > /etc/systemd/user/trinity-mix.service <<'USEOF'
[Unit]
Description=Trinity virtual mixer feeds
After=pipewire.service wireplumber.service
Wants=pipewire.service

[Service]
ExecStart=/usr/local/bin/trinity-mix-loops
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
USEOF
  systemctl --global enable trinity-mix.service 2>/dev/null || true
  flatpak install -y --noninteractive flathub io.github.Soundux \
    || warn "Soundux soundboard install failed (get it from Flathub later)"
  mkdir -p "$USER_HOME/Soundboard"
  cat > "$USER_HOME/Soundboard/README.txt" <<'SBEOF'
Drop sound clips in this folder, add the folder as a tab in Soundux,
and set Soundux's output to "Cable - Soundboard" so clips land on
their own mixer channel with their own level and mute.
SBEOF
  chown -R "$USER_NAME":"$USER_NAME" "$USER_HOME/Soundboard"
  # obs-studio sometimes drops out of Kali's rolling index
  # mid-transition; the official Flathub build is the fallback.
  if ! command -v obs-studio >/dev/null 2>&1; then
    flatpak install -y --noninteractive flathub com.obsproject.Studio \
      || warn "obs-studio flatpak install failed"
  fi
  check audacity blender gimp ffmpeg flatpak pipewire qpwgraph || return 1
  command -v obs-studio >/dev/null 2>&1 || flatpak info com.obsproject.Studio >/dev/null 2>&1
}

# (The run list lives AFTER every layer definition, at the
# bottom of this file - see RUN LIST there. Bash reads
# definitions in file order; a call placed before its
# function is "command not found" when it fires. The first
# build lost radio AND models to exactly that.)

# ---------- Layer: shared models folder (ONE folder for every app) ----------
# Every AI/image app on the box reads from ~/models - no duplicate
# multi-GB weights scattered per program. Apps point at it (ComfyUI
# via extra_model_paths, kohya by path) or are linked into it
# (Ollama's store is symlinked in). The map lives in MODELS.md.
layer_models() {
  # The five AI partitions are THIN LVM volumes: each is provisioned
  # large but only consumes disk as it actually fills, and the pool
  # auto-extends from the VG reserve (dmeventd) - in effect they
  # resize themselves. The installer left ~134G of the VG free for
  # exactly this. (Plain ext4 partitions could NOT do this.)
  if ! lvs trinity/pool >/dev/null 2>&1; then
    # Thin pools need the thin-provisioning tools (thin_check);
    # without them lvcreate refuses the pool outright - and the
    # first live build's pool silently never existed.
    command -v thin_check >/dev/null 2>&1 || aptins thin-provisioning-tools
    command -v thin_check >/dev/null 2>&1 || warn "thin_check STILL missing after install attempt - thin pool cannot be created"
    # Pool takes 90% of whatever the VG has free - ~120G on the
    # 256G disk, ~750G on a 1T disk. Bigger drive, same recipe.
    # (vgs prints free space as "<141.68" - keep digits only,
    # or the size math silently falls back.)
    FREE=$(vgs --noheadings -o vg_free --units g --nosuffix trinity 2>/dev/null | tr -dc '0-9.')
    POOLG=$(python3 -c "print(max(20, int(float('${FREE:-134}') * 0.9)))" 2>/dev/null || echo 120)
    lvcreate -y -L "${POOLG}G" -T trinity/pool || warn "thin pool create failed (POOLG=$POOLG FREE=$FREE)"
  fi
  sed -i 's/^[[:space:]#]*thin_pool_autoextend_threshold.*/	thin_pool_autoextend_threshold = 70/' /etc/lvm/lvm.conf 2>/dev/null
  sed -i 's/^[[:space:]#]*thin_pool_autoextend_percent.*/	thin_pool_autoextend_percent = 20/' /etc/lvm/lvm.conf 2>/dev/null
  systemctl enable --now lvm2-monitor 2>/dev/null || true
  mklv() { # mklv <name> <virtual size> <mountpoint>
    if ! lvs "trinity/$1" >/dev/null 2>&1; then
      lvcreate -y -V "$2" -T trinity/pool -n "$1" && mkfs.ext4 -q "/dev/trinity/$1" \
        || warn "thin volume $1 create failed"
    fi
    mkdir -p "$3"
    local uuid
    uuid=$(blkid -s UUID -o value "/dev/trinity/$1" 2>/dev/null)
    if [ -n "$uuid" ] && ! grep -q "$uuid" /etc/fstab; then
      echo "UUID=$uuid $3 ext4 defaults,nofail,x-systemd.automount 0 2" >> /etc/fstab
    fi
    mountpoint -q "$3" || mount "$3" 2>/dev/null || warn "mount $3 failed"
  }
  if lvs trinity/pool >/dev/null 2>&1; then
    mklv models    400G /trinity/models
    mklv music     300G /trinity/music
    mklv memory     40G /trinity/memory
    mklv skills     40G /trinity/skills
    mklv databases  60G /trinity/databases
    mklv knowledge 150G /trinity/knowledge
  fi
  # Growth path: the internal disk is a starter. Any extra drive
  # can be folded into the volume group later with ONE command -
  # the pool extends into it and every /trinity partition gains
  # the room. No path changes, no repartitioning.
  cat > /usr/local/bin/trinity-add-drive <<'ADEOF'
#!/bin/bash
# Usage: sudo trinity-add-drive /dev/sdX
# Locks a drive into THIS PC: after a typed YES the drive is wiped
# and made a permanent member of the trinity storage pool, and the
# pool is extended into ~90% of the new free space. There is no
# casual undo - un-joining means shrinking the pool first.
set -e
DEV="${1:-}"
if [ -z "$DEV" ] || [ ! -b "$DEV" ]; then
  echo "Usage: sudo trinity-add-drive /dev/sdX  (the NEW drive - it gets WIPED)"
  exit 1
fi
case "$DEV" in
  /dev/nvme0n1*) echo "That is this PC's system drive. Refusing."; exit 1 ;;
esac
if pvs --noheadings -o pv_name,vg_name 2>/dev/null | awk -v d="$DEV" '$1==d && $2=="trinity" {f=1} END{exit !f}'; then
  echo "$DEV is already locked into this PC's pool. Nothing to do."
  exit 0
fi
if lsblk -n -o MOUNTPOINT "$DEV" 2>/dev/null | grep -q .; then
  echo "$DEV has mounted partitions. Unmount it first. Refusing."
  exit 1
fi
echo "About to WIPE $DEV and lock it into this PC as pool storage."
echo "This is permanent: the PC will expect this drive from now on."
read -r -p "Type YES to continue: " OK
[ "$OK" = "YES" ] || { echo "Aborted."; exit 1; }
# Resume-friendly (learned live 2026-12-26): if an earlier
# run already made the PV, do not wipe/create again - a
# second pvcreate on an existing PV fails and stranded a
# half-joined disk. Pick up at the join instead.
if pvs --noheadings "$DEV" >/dev/null 2>&1; then
  echo "$DEV is already a physical volume - resuming at the join."
else
  wipefs -a "$DEV"
  pvcreate -y "$DEV"
fi
pvchange --addtag trinity-pool-member "$DEV"
vgextend trinity "$DEV"
FREE=$(vgs --noheadings -o vg_free --units g --nosuffix trinity | tr -dc '0-9.')
EXT=$(python3 -c "print(max(1, int(float('$FREE') * 0.9)))")
lvextend -y -L "+${EXT}G" trinity/pool
mkdir -p /opt/trinity
printf '%s  %s  %s  locked into the trinity pool\n' \
  "$(date '+%Y-%m-%d %H:%M')" "$DEV" "$(lsblk -dn -o SIZE "$DEV" | tr -d ' ')" \
  >> /opt/trinity/storage-members.txt
echo "Done - $DEV is now a permanent part of this PC (pool +~${EXT}G)."
echo "Recorded in /opt/trinity/storage-members.txt. See it with: sudo pvs"
ADEOF
  chmod +x /usr/local/bin/trinity-add-drive
  if [ -d /trinity/models ]; then MODELS=/trinity/models; else MODELS="$USER_HOME/models"; fi
  mkdir -p "$MODELS"/{checkpoints,loras,vae,controlnet,embeddings,upscale-models,clip,text-encoders,gguf}
  mkdir -p /trinity/memory/{open-webui,openclaw,agents} \
           /trinity/skills/{openclaw,comfyui-nodes,scripts} \
           /trinity/knowledge/{books,datasets,rag,training-data} \
           /trinity/databases/{postgresql,mariadb,redis,chroma} 2>/dev/null
  [ ! -e "$USER_HOME/models" ] && ln -s "$MODELS" "$USER_HOME/models" 2>/dev/null
  chown -R "$USER_NAME":"$USER_NAME" /trinity/memory /trinity/skills /trinity/knowledge /trinity/music 2>/dev/null
  # ~/Music points at the music partition: ONE music source that
  # every app (and the radio AutoDJ) reads - not ten trees deep.
  if [ -d /trinity/music ]; then
    if [ -L "$USER_HOME/Music" ]; then
      :
    elif [ -d "$USER_HOME/Music" ] && [ -z "$(ls -A "$USER_HOME/Music" 2>/dev/null)" ]; then
      rmdir "$USER_HOME/Music" 2>/dev/null && ln -s /trinity/music "$USER_HOME/Music"
    elif [ ! -e "$USER_HOME/Music" ]; then
      ln -s /trinity/music "$USER_HOME/Music"
    fi
  fi
  cat > "$MODELS/MODELS.md" <<'MEOF'
# Trinity shared models folder - the file table

One folder: ~/models. Every app reads from here; nothing is duplicated.

| What | Folder | Used by | How it links |
|---|---|---|---|
| SD checkpoints | checkpoints/ | ComfyUI, kohya | ComfyUI extra_model_paths; kohya --pretrained_model_name_or_path |
| LoRAs | loras/ | ComfyUI; kohya trains INTO here | extra_model_paths; kohya --output_dir |
| VAE | vae/ | ComfyUI | extra_model_paths |
| ControlNet | controlnet/ | ComfyUI | extra_model_paths |
| Embeddings | embeddings/ | ComfyUI | extra_model_paths |
| Upscalers | upscale-models/ | ComfyUI | extra_model_paths |
| CLIP / text encoders | clip/, text-encoders/ | ComfyUI | extra_model_paths |
| LLM weights (Ollama store) | ollama (symlink) | Ollama, Open WebUI, the router | link -> /usr/share/ollama/.ollama/models |
| Raw GGUF files | gguf/ | Ollama import, llama.cpp | by path / Modelfile FROM |

## The /trinity partitions

| Partition | Virtual size | Holds |
|---|---|---|
| /trinity/models | 400 GB | this folder - all model weights |
| /trinity/music | 300 GB | ALL music - ~/Music links here; the radio AutoDJ's library |
| /trinity/memory | 40 GB | agent memory: Open WebUI data, OpenClaw + agent memory stores |
| /trinity/skills | 40 GB | skills: OpenClaw skills, ComfyUI custom nodes (linked in), scripts |
| /trinity/databases | 60 GB | PostgreSQL / MariaDB / Redis data (linked from /var/lib), vector DBs |
| /trinity/knowledge | 150 GB | knowledgebase: books, datasets, RAG corpora, LoRA training data |

These are LVM THIN volumes: the virtual sizes are ceilings, not
reservations - each volume only consumes real disk as it fills, all
of them draw from one shared pool, and the pool auto-extends from
the volume group's reserve. Watch real usage with: sudo lvs
~/models is a link to /trinity/models.
Outgrow the internal disk? Plug in a drive and run:
  sudo trinity-add-drive /dev/sdX
It joins the pool and every partition gets the room - all paths
stay exactly the same.
MEOF
  echo "$MODELS" > /opt/trinity/models-dir.txt
  chown -R "$USER_NAME":"$USER_NAME" "$MODELS"
  [ -d "$MODELS/checkpoints" ] && [ -f "$MODELS/MODELS.md" ]
}

# ---------- Layer: AI core (Ollama + Qwen + Claude reroute) ----------
layer_ai() {
  MEMGB=$(awk '/MemTotal/{print int($2/1048576)}' /proc/meminfo)
  if [ "${MEMGB:-0}" -ge 14 ]; then
    CODE_MODEL="qwen2.5-coder:14b"; CHAT_MODEL="qwen3:8b"
  else
    CODE_MODEL="qwen2.5-coder:7b";  CHAT_MODEL="qwen3:4b"
  fi
  EMBED_MODEL="nomic-embed-text"
  VL_MODEL="qwen2.5vl:7b"
  say " RAM tier: ${MEMGB}GB -> coder=$CODE_MODEL chat=$CHAT_MODEL vision=$VL_MODEL"
  echo "$CODE_MODEL" > /opt/trinity/code-model.txt
  echo "$CHAT_MODEL" > /opt/trinity/chat-model.txt
  echo "$VL_MODEL" > /opt/trinity/vl-model.txt
  # Ollama from its official GitHub release tarball (no curl-pipe-sh).
  aptins zstd
  OLLAMA_TAG=$(curl -fsSL https://api.github.com/repos/ollama/ollama/releases/latest 2>/dev/null | grep -o '"tag_name": *"[^"]*"' | head -1 | cut -d'"' -f4)
  if [ -n "$OLLAMA_TAG" ] && [ ! -x /usr/bin/ollama ]; then
    curl -fsSL -o /tmp/ollama.tar.zst "https://github.com/ollama/ollama/releases/download/$OLLAMA_TAG/ollama-linux-amd64.tar.zst" \
      && tar --zstd -xf /tmp/ollama.tar.zst -C /usr || warn "ollama tarball install failed"
  fi
  id ollama >/dev/null 2>&1 || useradd -r -s /usr/sbin/nologin -U -m -d /usr/share/ollama ollama
  usermod -aG ollama "$USER_NAME" 2>/dev/null
  cat > /etc/systemd/system/ollama.service <<'OLEOF'
[Unit]
Description=Ollama Service
After=network-online.target
RequiresMountsFor=/trinity/models

[Service]
ExecStart=/usr/bin/ollama serve
User=ollama
Group=ollama
Restart=always
RestartSec=3
Environment="HOME=/usr/share/ollama"
Environment="OLLAMA_HOST=127.0.0.1:11434"
Environment="OLLAMA_MODELS=/trinity/models/ollama"

[Install]
WantedBy=default.target
OLEOF
  # The store lives on the models volume, not the system
  # drive (learned live 2026-12-26: the default store put
  # ~13.5 GB of weights on the 57 GB root and squeezed it).
  mkdir -p /trinity/models/ollama
  chown ollama:ollama /trinity/models/ollama
  systemctl daemon-reload
  systemctl enable --now ollama 2>/dev/null
  # Link Ollama's store into the shared models folder (one folder total)
  mkdir -p "$USER_HOME/models"
  ln -sfn /trinity/models/ollama "$USER_HOME/models/ollama" 2>/dev/null
  chown -h "$USER_NAME":"$USER_NAME" "$USER_HOME/models/ollama" 2>/dev/null
  for i in $(seq 1 24); do curl -fs http://127.0.0.1:11434/api/version >/dev/null 2>&1 && break; sleep 5; done
  # Model downloads are the build's heaviest weight, and they
  # are OPTIONAL weight: with TRINITY_DOWNLOAD_MODELS=later the
  # stack installs now and the models wait - trinity-get-models
  # fetches the exact same set on demand. (Clint's image-gen
  # runs his own ComfyUI API workflow; the stock weights are
  # his choice to pull, not the build's to force.)
  if [ "${TRINITY_DOWNLOAD_MODELS:-now}" = "later" ]; then
    say " Model downloads DEFERRED (TRINITY_DOWNLOAD_MODELS=later) - trinity-get-models fetches them on demand"
    printf '%s\n' "$CODE_MODEL" "$CHAT_MODEL" "$EMBED_MODEL" "$VL_MODEL" > /opt/trinity/models-pending.txt
  else
    for m in "$CODE_MODEL" "$CHAT_MODEL" "$EMBED_MODEL" "$VL_MODEL"; do
      runuser -u ollama -- env HOME=/usr/share/ollama ollama pull "$m" || warn "model pull failed: $m"
    done
  fi
  # Router: Claude-shaped traffic in, Ollama/Qwen underneath.
  npm install -g @musistudio/claude-code-router || warn "claude-code-router install failed"
  npm install -g @anthropic-ai/claude-code || warn "claude-code install failed"
  CCR_DIR="$USER_HOME/.claude-code-router"
  mkdir -p "$CCR_DIR"
  cat > "$CCR_DIR/config.json" <<EOF
{
  "LOG": false,
  "Providers": [
    {
      "name": "ollama",
      "api_base_url": "http://127.0.0.1:11434/v1/chat/completions",
      "api_key": "ollama",
      "models": ["$CODE_MODEL", "$CHAT_MODEL", "$EMBED_MODEL"]
    }
  ],
  "Router": {
    "default": "ollama,$CODE_MODEL",
    "background": "ollama,$CHAT_MODEL",
    "think": "ollama,$CODE_MODEL",
    "longContext": "ollama,$CODE_MODEL"
  }
}
EOF
  cat > /etc/systemd/system/trinity-router.service <<EOF
[Unit]
Description=Trinity AI router (Claude API shape -> local Ollama/Qwen)
After=network-online.target ollama.service
Wants=network-online.target

[Service]
Type=simple
User=$USER_NAME
ExecStart=$(command -v ccr || echo /usr/local/bin/ccr) start
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable --now trinity-router.service 2>/dev/null
  cat > /etc/profile.d/trinity-ai.sh <<'PDEOF'
# Trinity Linux: Claude-shaped tools talk to the LOCAL router -> Ollama/Qwen.
export ANTHROPIC_BASE_URL=http://127.0.0.1:3456
export ANTHROPIC_AUTH_TOKEN=trinity-local
export OLLAMA_HOST=127.0.0.1:11434
PDEOF
  # Chat front-end (Open WebUI in Docker, talks to Ollama)
  if command -v docker >/dev/null 2>&1; then
    # Open WebUI's data (accounts, chats, its own db) lives on the
    # memory partition when it exists.
    if [ -d /trinity/memory ]; then
      mkdir -p /trinity/memory/open-webui
      WEBUI_VOL="-v /trinity/memory/open-webui:/app/backend/data"
    else
      docker volume create open-webui >/dev/null 2>&1
      WEBUI_VOL="-v open-webui:/app/backend/data"
    fi
    docker rm -f open-webui >/dev/null 2>&1
    # Host networking is REQUIRED here (v1.5.1): Ollama listens on
    # 127.0.0.1 only, so from a bridge container the host-gateway
    # address is refused - and the Dec 26 hand-recreate of this
    # container also lost the --add-host mapping entirely, so the
    # name did not even resolve and the AI Chat saw no models.
    # On the host network the name maps to 127.0.0.1, Ollama's
    # loopback answers, and WebUI binds PORT directly on the host.
    docker run -d --name open-webui --restart unless-stopped --network host \
      --add-host=host.docker.internal:127.0.0.1 \
      -e PORT=3000 \
      -e OLLAMA_BASE_URL=http://host.docker.internal:11434 \
      $WEBUI_VOL ghcr.io/open-webui/open-webui:main \
      || warn "open-webui container failed"
  fi
  # OpenClaw: if its tarball rode in with the install payload, DEPLOY it
  # (extract + docker compose up). Otherwise leave the scaffold + a note.
  mkdir -p "$USER_HOME/openclaw"
  OC_TAR=$(ls /opt/trinity/payload/*.tar* 2>/dev/null | head -1)
  if [ -n "$OC_TAR" ]; then
    tar -xf "$OC_TAR" -C "$USER_HOME/openclaw" 2>/dev/null || warn "OpenClaw extract failed"
    OC_COMPOSE=$(find "$USER_HOME/openclaw" -maxdepth 2 \( -name 'docker-compose.yml' -o -name 'compose.yaml' -o -name 'docker-compose.yaml' \) 2>/dev/null | head -1)
    if [ -n "$OC_COMPOSE" ]; then
      if (cd "$(dirname "$OC_COMPOSE")" && docker compose up -d); then
        OPENCLAW_NOTE="OpenClaw deployed from the payload tarball (docker compose up in $(dirname "$OC_COMPOSE"))."
      else
        OPENCLAW_NOTE="OpenClaw extracted to ~/openclaw but docker compose up failed - see the build log."
      fi
    else
      OPENCLAW_NOTE="OpenClaw tarball extracted to ~/openclaw - no compose file near its top; start it per its own README."
    fi
  else
    OPENCLAW_NOTE="No OpenClaw tarball was in the install payload. Drop it in ~/openclaw and run its Docker setup."
  fi
  echo "$OPENCLAW_NOTE" > "$USER_HOME/openclaw/README.txt"
  echo "$OPENCLAW_NOTE" > /opt/trinity/openclaw-note.txt
  chown -R "$USER_NAME":"$USER_NAME" "$USER_HOME/openclaw" "$CCR_DIR" 2>/dev/null
  if [ -f /opt/trinity/models-pending.txt ]; then
    # Deferred mode: the stack answering at all is the pass.
    runuser -u ollama -- env HOME=/usr/share/ollama ollama list >/dev/null 2>&1
  else
    runuser -u ollama -- env HOME=/usr/share/ollama ollama list 2>/dev/null | grep -q qwen
  fi
}

# ---------- Layer: agent PC control (ANY software, local desktop) ----------
# The agents can drive the whole desktop, not just cooperating apps:
# mouse/keyboard injection, window control, screenshots for the vision
# model, clipboard, and OCR. Local only - this layer opens no listener.
layer_control() {
  aptins xdotool ydotool scrot wmctrl xclip tesseract-ocr \
         python3-pyatspi python3-xlib imagemagick
  usermod -aG input "$USER_NAME" 2>/dev/null
  systemctl enable --now ydotoold 2>/dev/null || true
  cat > /usr/local/bin/trinity-see <<'SEOF'
#!/bin/bash
# Agent eyes: screenshot the desktop for the vision model (qwen2.5vl).
OUT="${1:-/tmp/trinity-screen.png}"
DISPLAY=:0 scrot -o "$OUT" && echo "$OUT"
SEOF
  chmod +x /usr/local/bin/trinity-see
  check xdotool ydotool scrot wmctrl tesseract
}

# ---------- Layer: image generation server (Stable Diffusion + LoRA) ----------
# ComfyUI server (LoRA support built in) + kohya sd-scripts (the
# standard LoRA trainer). HONEST HARDWARE NOTE: this laptop has Intel
# integrated graphics, no CUDA - generation runs in CPU mode (works,
# minutes per image) and training is installed but will be very slow.
# The capability is in the box; a real GPU is what makes it fast.
layer_imagegen() {
  aptins python3-venv libgl1 libglib2.0-0
  IMG_DIR="$USER_HOME/imagegen"
  mkdir -p "$IMG_DIR"
  if [ ! -d "$IMG_DIR/ComfyUI" ]; then
    runuser -u "$USER_NAME" -- git clone --depth 1 https://github.com/comfyanonymous/ComfyUI.git "$IMG_DIR/ComfyUI" \
      || warn "ComfyUI clone failed"
  fi
  if [ -d "$IMG_DIR/ComfyUI" ]; then
    runuser -u "$USER_NAME" -- python3 -m venv "$IMG_DIR/ComfyUI/venv"
    runuser -u "$USER_NAME" -- "$IMG_DIR/ComfyUI/venv/bin/pip" install --upgrade pip >/dev/null 2>&1
    runuser -u "$USER_NAME" -- "$IMG_DIR/ComfyUI/venv/bin/pip" install torch torchvision \
      --index-url https://download.pytorch.org/whl/cpu || warn "torch CPU install failed"
    runuser -u "$USER_NAME" -- "$IMG_DIR/ComfyUI/venv/bin/pip" install -r "$IMG_DIR/ComfyUI/requirements.txt" \
      || warn "ComfyUI requirements failed"
    # Checkpoints live in the SHARED models folder; ComfyUI reads them
    # from there via extra_model_paths (written below) - no duplicates.
    mkdir -p "$USER_HOME/models/checkpoints"
    CKPT="$USER_HOME/models/checkpoints/v1-5-pruned-emaonly.safetensors"
    if [ "${TRINITY_DOWNLOAD_MODELS:-now}" = "later" ]; then
      # Deferred like the Ollama set: ComfyUI still installs;
      # only the stock checkpoint waits for trinity-get-models.
      echo "$CKPT" > /opt/trinity/checkpoint-pending.txt
      say " SD checkpoint DEFERRED (TRINITY_DOWNLOAD_MODELS=later)"
    elif [ ! -s "$CKPT" ]; then
      runuser -u "$USER_NAME" -- curl -fSL --retry 2 --max-time 1800 -o "$CKPT" \
        https://huggingface.co/runwayml/stable-diffusion-v1-5/resolve/main/v1-5-pruned-emaonly.safetensors \
        || warn "SD 1.5 checkpoint download failed"
    fi
    # ComfyUI custom nodes live on the skills partition, linked in.
    if [ -d /trinity/skills ] && [ -d "$IMG_DIR/ComfyUI/custom_nodes" ] && [ ! -L "$IMG_DIR/ComfyUI/custom_nodes" ]; then
      mkdir -p /trinity/skills/comfyui-nodes
      cp -rn "$IMG_DIR/ComfyUI/custom_nodes/." /trinity/skills/comfyui-nodes/ 2>/dev/null
      mv "$IMG_DIR/ComfyUI/custom_nodes" "$IMG_DIR/ComfyUI/custom_nodes.stock"
      ln -s /trinity/skills/comfyui-nodes "$IMG_DIR/ComfyUI/custom_nodes"
      chown -R "$USER_NAME":"$USER_NAME" /trinity/skills 2>/dev/null
    fi
    cat > "$IMG_DIR/ComfyUI/extra_model_paths.yaml" <<YEOF
trinity_shared:
  base_path: /trinity/models
  checkpoints: checkpoints
  loras: loras
  vae: vae
  vae_approx: vae_approx
  controlnet: controlnet
  embeddings: embeddings
  upscale_models: upscale_models
  clip: clip
  clip_vision: clip_vision
  text_encoders: text_encoders
  diffusion_models: diffusion_models
  unet: unet
  style_models: style_models
  photomaker: photomaker
  hypernetworks: hypernetworks
  gligen: gligen
  detection: detection
  latent_upscale_models: latent_upscale_models
  model_patches: model_patches
  audio_encoders: audio_encoders
  background_removal: background_removal
  frame_interpolation: frame_interpolation
  geometry_estimation: geometry_estimation
  optical_flow: optical_flow
  diffusers: diffusers
  configs: configs
YEOF
    chown "$USER_NAME":"$USER_NAME" "$IMG_DIR/ComfyUI/extra_model_paths.yaml" 2>/dev/null
    cat > /etc/systemd/system/comfyui.service <<CEOF
[Unit]
Description=ComfyUI - Stable Diffusion server (CPU mode on this hardware)
After=network-online.target

[Service]
Type=simple
User=$USER_NAME
WorkingDirectory=$IMG_DIR/ComfyUI
ExecStart=$IMG_DIR/ComfyUI/venv/bin/python main.py --listen 127.0.0.1 --port 8188 --cpu
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
CEOF
    systemctl daemon-reload
    systemctl enable comfyui.service 2>/dev/null
  fi
  if [ ! -d "$IMG_DIR/sd-scripts" ]; then
    runuser -u "$USER_NAME" -- git clone --depth 1 https://github.com/kohya-ss/sd-scripts.git "$IMG_DIR/sd-scripts" \
      || warn "kohya sd-scripts clone failed"
  fi
  if [ -d "$IMG_DIR/sd-scripts" ]; then
    runuser -u "$USER_NAME" -- python3 -m venv "$IMG_DIR/sd-scripts/venv"
    runuser -u "$USER_NAME" -- "$IMG_DIR/sd-scripts/venv/bin/pip" install --upgrade pip >/dev/null 2>&1
    runuser -u "$USER_NAME" -- "$IMG_DIR/sd-scripts/venv/bin/pip" install torch torchvision \
      --index-url https://download.pytorch.org/whl/cpu || warn "kohya torch install failed"
    runuser -u "$USER_NAME" -- "$IMG_DIR/sd-scripts/venv/bin/pip" install -r "$IMG_DIR/sd-scripts/requirements.txt" \
      || warn "kohya requirements failed (some trainer deps are GPU-flavored)"
  fi
  chown -R "$USER_NAME":"$USER_NAME" "$IMG_DIR" 2>/dev/null
  [ -d "$IMG_DIR/ComfyUI" ] && [ -d "$IMG_DIR/sd-scripts" ]
}

# ---------- Layer: RF bench tools (Flipper-function side) ----------
layer_rf() {
  aptins libnfc-bin mfoc pcscd pcsc-tools libccid
  mkdir -p /opt/trinity/apps
  # qFlipper: Flipper's update directory names the current
  # release AppImage - resolve it live and verify its sha256.
  # (The original guessed URL 404'd on every run of the first
  # live build; a pinned asset name would rot the same way.)
  QF_JSON=$(curl -fsSL --max-time 30 https://update.flipperzero.one/qFlipper/directory.json 2>/dev/null)
  QF_URL=$(printf '%s' "$QF_JSON" | jq -r '[.channels[] | select(.id=="release")][0].versions[0].files[] | select(.target=="linux/amd64" and .type=="AppImage") | .url' 2>/dev/null)
  QF_SHA=$(printf '%s' "$QF_JSON" | jq -r '[.channels[] | select(.id=="release")][0].versions[0].files[] | select(.target=="linux/amd64" and .type=="AppImage") | .sha256' 2>/dev/null)
  if [ -n "$QF_URL" ] && [ "$QF_URL" != "null" ] \
     && curl -fsSL -o /opt/trinity/apps/qFlipper.AppImage "$QF_URL"; then
    chmod +x /opt/trinity/apps/qFlipper.AppImage
    if [ -n "$QF_SHA" ] && [ "$QF_SHA" != "null" ]; then
      echo "$QF_SHA  /opt/trinity/apps/qFlipper.AppImage" | sha256sum -c - >/dev/null 2>&1 \
        || warn "qFlipper checksum mismatch"
    fi
  else
    warn "qFlipper download failed"
  fi
  runuser -u "$USER_NAME" -- pipx install urh || warn "Universal Radio Hacker failed"
  check rtl_sdr pcscd
}

# (run list at the bottom of this file)

# ---------- Layer: radio (Icecast station + AutoDJ) ----------
layer_radio() {
  # Private radio station. The server is Icecast2: the open server
  # that does the SHOUTcast job and talks to every SHOUTcast/Icecast
  # broadcast tool (the real SHOUTcast DNAS is proprietary and built
  # around its public directory - wrong fit for a private station).
  # Directory listing is OFF; broadcasting is password-gated.
  aptins icecast2 mixxx
  # Fallbacks for packages Kali's rolling index sometimes
  # drops mid-transition (verified 2026-12-26 against the
  # official index itself: icecast2 and mixxx ABSENT while
  # obs-studio and liquidsoap sit in it - no mirror choice
  # fixes an index that does not carry the package).
  # Mixxx is a GUI app: the Flathub build serves it whole.
  if ! command -v mixxx >/dev/null 2>&1; then
    flatpak install -y --noninteractive flathub org.mixxx.Mixxx \
      || warn "mixxx flatpak install failed"
  fi
  # Icecast paths: the Debian package layout by default; the
  # source build below overrides them.
  ICEBASE=/usr/share/icecast2
  ICEWEB=/usr/share/icecast2/web
  ICEADMIN=/usr/share/icecast2/admin
  if ! command -v icecast2 >/dev/null 2>&1; then
    # No package candidate: build Icecast from Xiph's own
    # source tarball (sha256-verified) so the station design
    # - mounts, AutoDJ fallback, listen page - stands as
    # designed instead of waiting on the index.
    say " icecast2 not in the Kali index - building 2.4.4 from Xiph source"
    aptins build-essential pkg-config libxml2-dev libxslt1-dev \
           libvorbis-dev libtheora-dev libspeex-dev \
           libcurl4-openssl-dev libssl-dev
    ICT=/tmp/icecast-2.4.4.tar.gz
    if curl -fsSL -o "$ICT" https://downloads.xiph.org/releases/icecast/icecast-2.4.4.tar.gz \
       && echo "49b5979f9f614140b6a38046154203ee28218d8fc549888596a683ad604e4d44  $ICT" | sha256sum -c - >/dev/null 2>&1; then
      rm -rf /tmp/icecast-2.4.4
      tar -xzf "$ICT" -C /tmp
      ( cd /tmp/icecast-2.4.4 \
        && ./configure --prefix=/usr --sysconfdir=/etc >/dev/null \
        && make -j"$(nproc)" >/dev/null \
        && make install >/dev/null ) \
        || warn "icecast source build failed"
    else
      warn "icecast source tarball download/verify failed"
    fi
    if [ -x /usr/bin/icecast ]; then
      ln -sf /usr/bin/icecast /usr/local/bin/icecast2
      ICEBASE=/usr/share/icecast
      ICEWEB=/usr/share/icecast/web
      ICEADMIN=/usr/share/icecast/admin
      id icecast2 >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin icecast2
      # The XML's changeowner names group "icecast" (the
      # Debian package creates it; a source build does not)
      # - without it the server dies on startup.
      getent group icecast >/dev/null 2>&1 || groupadd --system icecast
      mkdir -p /etc/icecast2 /var/log/icecast2
      chown icecast2 /var/log/icecast2 2>/dev/null
      if [ ! -f /etc/systemd/system/icecast2.service ] && [ ! -f /lib/systemd/system/icecast2.service ]; then
        cat > /etc/systemd/system/icecast2.service <<'UEOF'
[Unit]
Description=Icecast2 streaming server (Trinity source build)
After=network.target

[Service]
ExecStart=/usr/bin/icecast -c /etc/icecast2/icecast.xml
Restart=on-failure

[Install]
WantedBy=multi-user.target
UEOF
        systemctl daemon-reload
      fi
    fi
  fi
  if [ ! -f /opt/trinity/radio-passwords.txt ]; then
    SRC_PW=$(tr -dc 'a-zA-Z0-9' </dev/urandom | head -c 16)
    ADM_PW=$(tr -dc 'a-zA-Z0-9' </dev/urandom | head -c 16)
    printf 'Ghost Righter Radio passwords (generated at build time)\nsource-password: %s\nadmin-password: %s\n' \
      "$SRC_PW" "$ADM_PW" > /opt/trinity/radio-passwords.txt
    chmod 600 /opt/trinity/radio-passwords.txt
  fi
  SRC_PW=$(grep '^source-password:' /opt/trinity/radio-passwords.txt | awk '{print $2}')
  ADM_PW=$(grep '^admin-password:' /opt/trinity/radio-passwords.txt | awk '{print $2}')
  cat > /etc/icecast2/icecast.xml <<XEOF
<icecast>
  <location>Trinity</location>
  <admin>trinity@localhost</admin>
  <limits>
    <clients>100</clients>
    <sources>2</sources>
    <queue-size>524288</queue-size>
    <client-timeout>30</client-timeout>
    <header-timeout>15</header-timeout>
    <source-timeout>10</source-timeout>
  </limits>
  <authentication>
    <source-password>$SRC_PW</source-password>
    <relay-user>relay</relay-user>
    <relay-password>$SRC_PW</relay-password>
    <admin-user>admin</admin-user>
    <admin-password>$ADM_PW</admin-password>
  </authentication>
  <hostname>localhost</hostname>
  <listen-socket>
    <port>8000</port>
  </listen-socket>
  <mount type="normal">
    <mount-name>/stream</mount-name>
    <public>0</public>
  </mount>
  <fileserve>1</fileserve>
  <paths>
    <basedir>$ICEBASE</basedir>
    <logdir>/var/log/icecast2</logdir>
    <webroot>$ICEWEB</webroot>
    <adminroot>$ICEADMIN</adminroot>
    <alias source="/" dest="/status.xsl"/>
  </paths>
  <logging>
    <accesslog>access.log</accesslog>
    <errorlog>error.log</errorlog>
    <loglevel>3</loglevel>
  </logging>
  <security>
    <chroot>0</chroot>
    <changeowner>
      <user>icecast2</user>
      <group>icecast</group>
    </changeowner>
  </security>
</icecast>
XEOF
  [ -f /etc/default/icecast2 ] && sed -i 's/^ENABLE=.*/ENABLE=true/' /etc/default/icecast2
  systemctl enable icecast2 2>/dev/null
  systemctl restart icecast2 2>/dev/null || systemctl start icecast2 2>/dev/null \
    || warn "icecast2 did not start"
  # Prove the server actually serves before calling it done.
  for i in $(seq 1 12); do
    curl -fsS http://127.0.0.1:8000/status-json.xsl >/dev/null 2>&1 && break
    sleep 2
  done
  curl -fsS http://127.0.0.1:8000/status-json.xsl >/dev/null 2>&1 \
    || warn "icecast2 is installed but not answering on :8000"
  # BUTT (broadcast using this tool) - the classic live-broadcast
  # interface: big start/stop button, VU meters, records while it
  # streams. It used to be fetched from the project's GitHub
  # releases - which do not exist (the repo has no releases at
  # all; the API 404s), so the old block warned and moved on
  # and butt was silently never installed (audit, 2026-12-28).
  # Kali carries butt in its own repo now; install it like
  # everything else, and the layer's final check proves it.
  aptins butt
  # AutoDJ (Liquidsoap): plays the music folder on shuffle with
  # crossfades whenever nobody is live. It sources the /autodj
  # mount; /stream falls back to it, and fallback-override pulls
  # listeners to a live DJ the moment one connects - and back to
  # the AutoDJ when the DJ hangs up. Fully automatic.
  aptins liquidsoap
  apt-get install -y -qq liquidsoap-plugin-lame >/dev/null 2>&1 \
    || apt-get install -y -qq liquidsoap-plugin-fdkaac >/dev/null 2>&1 || true
  if ls /usr/lib/liquidsoap/*/plugins/lame.cmxs >/dev/null 2>&1; then
    ENC='%mp3(bitrate=192)'
  elif ls /usr/lib/liquidsoap/*/plugins/fdkaac.cmxs >/dev/null 2>&1; then
    ENC='%fdkaac(bitrate=192)'
  else
    ENC='%vorbis(quality=0.6)'
  fi
  # Music lives on its own partition: /trinity/music is the ONE
  # music source for the whole system (the models layer links
  # ~/Music to it). The AutoDJ reads it directly - one spot,
  # not ten trees deep.
  mkdir -p /trinity/music
  # NOTE: this README must NOT land inside /trinity/music
  # itself - the AutoDJ playlist tries to decode every file
  # in that folder and a .txt wedges its request queue (hit
  # live on the first box, 2026-12-26). It lives one level
  # up, on the pool root.
  cat > /trinity/README-music.txt <<'RDEOF'
This is the ONE music folder for the whole system - its own
partition (/trinity/music), and ~/Music points here too, so every
app's library is this same folder. The radio AutoDJ shuffles from
here; drop files in and it picks them up on its own.
RDEOF
  chown -R "$USER_NAME":"$USER_NAME" /trinity/music
  mkdir -p /etc/liquidsoap
  cat > /etc/liquidsoap/trinity-radio.liq <<LIQEOF
# Ghost Righter Radio - ONE station. The AutoDJ lives inside the
# station: a live DJ (Mixxx) connects to the harbor on port
# 8005 and takes over the player; on disconnect the AutoDJ
# takes it back. Listeners never change address. (The first
# build ran the AutoDJ on its own /autodj mount with an
# Icecast fallback - two addresses, and listeners landed on
# the wrong one. The harbor is the fix.)
live = input.harbor("stream", port=8005, password="$SRC_PW")
music = playlist(mode="randomize", reload_mode="watch", "/trinity/music")
music = crossfade(music)
radio = fallback(track_sensitive=false, [live, music])
radio = fallback(track_sensitive=false, [radio, blank()])
output.icecast($ENC,
  host="localhost", port=8000,
  password="$SRC_PW", mount="/stream",
  name="Ghost Righter Radio", description="Ghost Righter Radio - AutoDJ and live",
  public=false, radio)
LIQEOF
  chown "$USER_NAME":"$USER_NAME" /etc/liquidsoap/trinity-radio.liq
  chmod 600 /etc/liquidsoap/trinity-radio.liq
  # The script must parse under Liquidsoap itself before its
  # service is trusted with it.
  liquidsoap --check /etc/liquidsoap/trinity-radio.liq >/dev/null 2>&1 \
    || warn "AutoDJ script failed liquidsoap --check on this machine"
  cat > /etc/systemd/system/trinity-autodj.service <<UEOF
[Unit]
Description=Ghost Righter Radio AutoDJ (Liquidsoap)
After=network.target icecast2.service
Wants=icecast2.service

[Service]
Type=simple
User=$USER_NAME
ExecStart=/usr/bin/liquidsoap /etc/liquidsoap/trinity-radio.liq
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UEOF
  systemctl enable trinity-autodj 2>/dev/null
  systemctl restart trinity-autodj 2>/dev/null || warn "AutoDJ service did not start"
  # Listener page: one click and the station plays. Served by
  # Icecast itself from its webroot - big play button (browsers
  # block autoplay with sound, so the click IS the play), plus
  # the now-playing harvest: cover art, full metadata and the
  # stationary lyric sheet (bracketed stage directions parsed
  # out) from nowplaying.json, kept current by the harvester.
  cat > "$ICEWEB/listen.html" <<'HTMLEOF'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Ghost Righter Radio</title>
<style>
  body { background:#0b0e13; color:#e8e4d8; font-family:system-ui,sans-serif; display:flex; min-height:100vh; margin:0; align-items:flex-start; justify-content:center; }
  .card { text-align:center; padding:2rem 1.5rem; max-width:34rem; width:100%; box-sizing:border-box; }
  h1 { color:#d4af37; letter-spacing:.15em; margin:.2em 0; }
  .sub { color:#7fd4c1; letter-spacing:.3em; font-size:.75rem; text-transform:uppercase; }
  #coverwrap { margin:1.2rem auto .4rem; width:min(300px, 75vw); }
  #cover { width:100%; border-radius:.8rem; border:1px solid #22304a; box-shadow:0 0 44px rgba(73,182,192,.25); display:none; }
  #coverph { width:100%; aspect-ratio:1; border-radius:.8rem; border:1px solid #22304a; background:#101623; color:#d4af37; font-size:5rem; display:none; align-items:center; justify-content:center; }
  #play { width:6rem; height:6rem; border-radius:50%; border:2px solid #d4af37; background:#131926; color:#d4af37; font-size:2rem; cursor:pointer; margin:1.1rem 0 .8rem; }
  #play:hover { background:#1b2436; }
  #state { color:#9fb3c8; min-height:1.4em; }
  #title { font-size:1.35rem; min-height:1.5em; margin-top:.6rem; color:#e8e4d8; }
  #meta { color:#7fd4c1; font-size:.9rem; min-height:1.3em; margin-top:.2rem; }
  #elapsed { color:#5f7186; font-size:.85rem; margin-top:.2rem; min-height:1.2em; }
  #wave { width:100%; height:64px; margin-top:.9rem; display:none; }
  #listeners { color:#5f7186; font-size:.85rem; margin-top:.2rem; }
  input[type=range] { width:70%; accent-color:#d4af37; }
  #lyricshead { color:#d4af37; letter-spacing:.25em; font-size:.7rem; text-transform:uppercase; margin-top:1.5rem; display:none; }
  #lyrics { text-align:left; background:#101623; border:1px solid #22304a; border-radius:.6rem; padding:1rem 1.1rem; margin-top:.6rem; font-size:.98rem; line-height:1.55; max-height:52vh; overflow-y:auto; display:none; }
  #lyrics pre { white-space:pre-wrap; margin:0; font:inherit; }
  #nolyrics { color:#5f7186; font-size:.85rem; margin-top:1.2rem; display:none; }
</style>
</head>
<body>
<div class="card">
  <div class="sub">Private Station</div>
  <h1>GHOST RIGHTER RADIO</h1>
  <div id="coverwrap">
    <img id="cover" alt="Album art">
    <div id="coverph">&#9834;</div>
  </div>
  <button id="play" aria-label="Play or pause">&#9654;</button>
  <div id="state">Press play</div>
  <div id="title"></div>
  <div id="meta"></div>
  <div id="elapsed"></div>
  <canvas id="wave" height="64"></canvas>
  <div id="listeners"></div>
  <input id="vol" type="range" min="0" max="1" step="0.01" value="0.9" aria-label="Volume">
  <div id="lyricshead">Lyrics</div>
  <div id="lyrics"></div>
  <div id="nolyrics">No lyrics on file for this track.</div>
  <audio id="player" preload="none"></audio>
</div>
<script>
  var player = document.getElementById('player');
  var btn = document.getElementById('play');
  var state = document.getElementById('state');
  var playing = false;
  btn.onclick = function() {
    if (!playing) {
      player.src = '/stream';
      player.play();
      btn.innerHTML = '&#10074;&#10074;';
      state.textContent = 'Live';
      playing = true;
    } else {
      player.pause();
      player.removeAttribute('src');
      player.load();
      btn.innerHTML = '&#9654;';
      state.textContent = 'Paused';
      playing = false;
    }
  };
  document.getElementById('vol').oninput = function() { player.volume = this.value; };

  var track = null;
  var lastKey = null;
  function fmt(sec) {
    sec = Math.max(0, Math.floor(sec));
    return Math.floor(sec / 60) + ':' + ('0' + (sec % 60)).slice(-2);
  }
  function drawWave() {
    var cv = document.getElementById('wave');
    if (!track || !track.peaks || !track.peaks.length) { cv.style.display = 'none'; return; }
    cv.style.display = 'block';
    var w = cv.clientWidth, h = cv.clientHeight || 64;
    if (cv.width !== w) cv.width = w;
    if (cv.height !== h) cv.height = h;
    var ctx = cv.getContext('2d');
    ctx.clearRect(0, 0, w, h);
    var n = track.peaks.length;
    var frac = 0;
    if (track.started && track.duration) {
      frac = Math.min(1, Math.max(0, (Date.now() / 1000 - track.started) / track.duration));
    }
    var bw = w / n;
    for (var i = 0; i < n; i++) {
      var bh = Math.max(1, track.peaks[i] * (h - 4));
      ctx.fillStyle = (i / n <= frac) ? '#d4af37' : 'rgba(73,182,192,0.45)';
      ctx.fillRect(i * bw, (h - bh) / 2, Math.max(1, bw - 1), bh);
    }
  }
  function tick() {
    var el = document.getElementById('elapsed');
    if (track && track.started && track.duration) {
      el.textContent = fmt(Date.now() / 1000 - track.started) + ' / ' + fmt(track.duration);
    } else {
      el.textContent = '';
    }
    drawWave();
  }
  setInterval(tick, 500);

  function showTrack(d) {
    var key = (d.title || '') + '|' + (d.artist || '') + '|' + (d.started || 0);
    document.getElementById('listeners').textContent =
      d.title ? ((d.listeners || 0) + ' listening') : '';
    if (!playing) state.textContent = d.title ? 'On air - press play' : 'Off air - waiting for the broadcast';
    if (key === lastKey) { track = d; return; }
    lastKey = key;
    track = d;
    var cover = document.getElementById('cover');
    var ph = document.getElementById('coverph');
    if (d.has_art) {
      cover.src = '/cover.jpg?t=' + (d.started || Date.now());
      cover.style.display = 'block';
      ph.style.display = 'none';
    } else if (d.title) {
      cover.style.display = 'none';
      ph.style.display = 'flex';
    } else {
      cover.style.display = 'none';
      ph.style.display = 'none';
    }
    document.getElementById('title').textContent =
      d.artist && d.title ? (d.artist + ' - ' + d.title) : (d.title || '');
    document.getElementById('meta').textContent =
      [d.album, d.genre, d.year].filter(function(x) { return x; }).join('  \u2022  ');
    drawWave();
    var ly = document.getElementById('lyrics');
    var lh = document.getElementById('lyricshead');
    var nl = document.getElementById('nolyrics');
    ly.innerHTML = '';
    if (d.lyrics) {
      var pre = document.createElement('pre');
      pre.textContent = d.lyrics;
      ly.appendChild(pre);
      ly.style.display = 'block'; lh.style.display = 'block';
      nl.style.display = 'none';
      ly.scrollTop = 0;
    } else {
      ly.style.display = 'none'; lh.style.display = 'none';
      nl.style.display = d.title ? 'block' : 'none';
    }
  }

  function refreshFallback() {
    fetch('/status-json.xsl').then(function(r) { return r.json(); }).then(function(d) {
      var src = d.icestats && d.icestats.source;
      if (Array.isArray(src)) {
        src = src.filter(function(s) { return s.listenurl && s.listenurl.indexOf('/stream') >= 0; })[0];
      }
      if (src) {
        showTrack({ title: src.title || '', artist: src.artist || '', listeners: src.listeners, started: 0 });
      } else {
        showTrack({ title: '', artist: '', started: 0 });
      }
    }).catch(function() {});
  }
  function refresh() {
    fetch('/nowplaying.json', { cache: 'no-store' }).then(function(r) {
      if (!r.ok) throw new Error('no json');
      return r.json();
    }).then(function(d) {
      if (!d.updated || (Date.now() / 1000 - d.updated) > 30) { refreshFallback(); return; }
      showTrack(d);
    }).catch(function() { refreshFallback(); });
  }
  refresh();
  setInterval(refresh, 5000);
</script>
</body>
</html>
HTMLEOF
  # The now-playing harvester (a gh0st user service) keeps
  # these two files current; they must be gh0st-owned so it
  # can rewrite them in place inside the root-owned webroot.
  touch "$ICEWEB/nowplaying.json" "$ICEWEB/cover.jpg" 2>/dev/null
  chown "$USER_NAME":"$USER_NAME" "$ICEWEB/nowplaying.json" "$ICEWEB/cover.jpg" 2>/dev/null
  chmod 644 "$ICEWEB/nowplaying.json" "$ICEWEB/cover.jpg" 2>/dev/null
  cat > "$USER_HOME/Desktop/Ghost Righter Radio.desktop" <<DEOF
[Desktop Entry]
Type=Application
Name=Ghost Righter Radio - Listen
Comment=Play the Ghost Righter Radio station
Exec=xdg-open http://localhost:8000/listen.html
Icon=audio-speakers
Terminal=false
Categories=Audio;Player;
DEOF
  chmod +x "$USER_HOME/Desktop/Ghost Righter Radio.desktop"
  chown "$USER_NAME":"$USER_NAME" "$USER_HOME/Desktop/Ghost Righter Radio.desktop"
  check icecast2 liquidsoap butt || return 1
  command -v mixxx >/dev/null 2>&1 || flatpak info org.mixxx.Mixxx >/dev/null 2>&1
}

layer_remote() {
  curl -fsSL https://tailscale.com/install.sh | sh || warn "tailscale install failed"
  systemctl enable --now tailscaled 2>/dev/null
  if [ -n "${TRINITY_TAILSCALE_KEY:-}" ]; then
    # --accept-dns=false: Tailscale is transport, not the
    # box's phone book. Its DNS takeover fought
    # NetworkManager on 2026-12-26 and left resolv.conf
    # with no nameserver at all - tailnet up, web dead.
    tailscale up --authkey "$TRINITY_TAILSCALE_KEY" --ssh --accept-dns=false --hostname "${TRINITY_HOSTNAME:-trinity}" \
      || warn "tailscale up failed - join from the desktop shortcut instead"
  else
    mkdir -p "$USER_HOME/Desktop"
    cat > "$USER_HOME/Desktop/Join Tailscale.desktop" <<'TSEOF'
[Desktop Entry]
Type=Application
Name=Join Tailscale
Exec=sudo tailscale up --ssh --accept-dns=false
Icon=network-vpn
Terminal=true
Categories=Network;
TSEOF
    chmod +x "$USER_HOME/Desktop/Join Tailscale.desktop"
  fi
  RD_URL=$(curl -fsSL https://api.github.com/repos/rustdesk/rustdesk/releases/latest 2>/dev/null | grep -o '"browser_download_url": *"[^"]*rustdesk-[^"]*-x86_64.deb"' | head -1 | cut -d'"' -f4)
  if [ -n "$RD_URL" ]; then
    curl -fsSL -o /tmp/rustdesk.deb "$RD_URL" && { dpkg -i /tmp/rustdesk.deb 2>/dev/null || apt-get install -f -y; }
    systemctl enable rustdesk 2>/dev/null
  fi
  systemctl enable --now ssh 2>/dev/null || systemctl enable --now sshd 2>/dev/null
  check tailscale
}

# ---------- Layer: Trinity branding + identity + updater ----------
layer_branding() {
  mkdir -p /usr/share/trinity /usr/share/plymouth/themes/trinity
  cp /opt/trinity/branding/splash.png /usr/share/trinity/splash.png 2>/dev/null
  cp /opt/trinity/branding/wallpaper.png /usr/share/trinity/wallpaper.png 2>/dev/null
  cp /opt/trinity/branding/splash.png /usr/share/plymouth/themes/trinity/splash.png 2>/dev/null
  cp /opt/trinity/branding/bar.png /usr/share/plymouth/themes/trinity/bar.png 2>/dev/null
  cp /opt/trinity/branding/bar-bg.png /usr/share/plymouth/themes/trinity/bar-bg.png 2>/dev/null
  cat > /usr/share/plymouth/themes/trinity/trinity.plymouth <<'PLEOF'
[Plymouth Theme]
Name=Trinity
Description=Trinity Linux boot splash
ModuleName=script

[script]
ImageDir=/usr/share/plymouth/themes/trinity
ScriptFile=/usr/share/plymouth/themes/trinity/trinity.script
PLEOF
  cat > /usr/share/plymouth/themes/trinity/trinity.script <<'PSEOF'
Window.SetBackgroundTopColor(0.0, 0.0, 0.0);
Window.SetBackgroundBottomColor(0.0, 0.0, 0.0);
win_w = Window.GetWidth();
win_h = Window.GetHeight();
logo_img = Image("splash.png");
iw = logo_img.GetWidth();
ih = logo_img.GetHeight();
fx = win_w / iw;
fy = win_h / ih;
factor = fx;
if (fy > factor) factor = fy;
logo = Sprite(logo_img);
logo.SetScale(factor, factor);
logo.SetPosition(win_w / 2 - (iw * factor) / 2, win_h / 2 - (ih * factor) / 2, 0);
bar_bg_img = Image("bar-bg.png");
bar_bg = Sprite(bar_bg_img);
bar_bg.SetPosition(win_w / 2 - 300, win_h * 0.78, 1);
bar_img = Image("bar.png");
bar = Sprite(bar_img);
bar.SetPosition(win_w / 2 - 300, win_h * 0.78, 2);
bar.SetScale(0, 1);
fun boot_progress(duration, progress) {
  if (progress > 1) progress = 1;
  if (progress < 0) progress = 0;
  bar.SetScale(progress, 1);
}
Plymouth.SetBootProgressFunction(boot_progress);
PSEOF
  aptins plymouth
  plymouth-set-default-theme trinity 2>/dev/null
  # The boot menu carries the Trinity name outright (the
  # os-release subshell alone left a Kali-titled cfg on the
  # first live box), at the panel's native resolution.
  grep -q '^GRUB_DISTRIBUTOR=' /etc/default/grub \
    && sed -i 's|^GRUB_DISTRIBUTOR=.*|GRUB_DISTRIBUTOR="Trinity Linux"|' /etc/default/grub \
    || echo 'GRUB_DISTRIBUTOR="Trinity Linux"' >> /etc/default/grub
  grep -q '^GRUB_GFXMODE=' /etc/default/grub \
    && sed -i 's|^GRUB_GFXMODE=.*|GRUB_GFXMODE=1920x1080|' /etc/default/grub \
    || echo 'GRUB_GFXMODE=1920x1080' >> /etc/default/grub
  grep -q '^GRUB_GFXPAYLOAD_LINUX=' /etc/default/grub \
    || echo 'GRUB_GFXPAYLOAD_LINUX=keep' >> /etc/default/grub
  sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT=.*/GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"/' /etc/default/grub
  grep -q '^GRUB_BACKGROUND=' /etc/default/grub \
    && sed -i 's|^GRUB_BACKGROUND=.*|GRUB_BACKGROUND="/usr/share/trinity/splash.png"|' /etc/default/grub \
    || echo 'GRUB_BACKGROUND="/usr/share/trinity/splash.png"' >> /etc/default/grub
  # A real GRUB theme in Trinity colors (bronze on black,
  # sampled from the splash artwork) with the splash as the
  # background - while a stock theme is active it overrides
  # GRUB_BACKGROUND, which is how the first box kept the
  # blue-and-white menu Clint rejected.
  if [ -f /opt/trinity/branding/grub-theme.txt ]; then
    mkdir -p /usr/share/grub/themes/trinity
    cp /opt/trinity/branding/splash.png /usr/share/grub/themes/trinity/splash.png 2>/dev/null
    for s in c n s e w ne nw se sw; do
      cp "/opt/trinity/branding/selected_$s.png" "/usr/share/grub/themes/trinity/selected_$s.png" 2>/dev/null
    done
    cp /opt/trinity/branding/grub-theme.txt /usr/share/grub/themes/trinity/theme.txt
    grep -q '^GRUB_THEME=' /etc/default/grub \
      && sed -i 's|^GRUB_THEME=.*|GRUB_THEME="/usr/share/grub/themes/trinity/theme.txt"|' /etc/default/grub \
      || echo 'GRUB_THEME="/usr/share/grub/themes/trinity/theme.txt"' >> /etc/default/grub
    # Kali ships /etc/default/grub.d/kali-themes.cfg, which
    # grub-mkconfig sources AFTER /etc/default/grub - it
    # countermands both GRUB_THEME and GRUB_GFXMODE (the
    # first live box booted the Kali theme at 1280x720
    # despite every setting saying otherwise). A later-
    # sorting drop-in is what actually wins.
    mkdir -p /etc/default/grub.d
    printf 'GRUB_GFXMODE="1920x1080"\nGRUB_THEME="/usr/share/grub/themes/trinity/theme.txt"\n' > /etc/default/grub.d/zz-trinity.cfg
  fi
  update-grub 2>/dev/null
  update-initramfs -u 2>/dev/null
  if [ -f /etc/lightdm/lightdm-gtk-greeter.conf ]; then
    sed -i 's|^#\?background=.*|background=/usr/share/trinity/wallpaper.png|' /etc/lightdm/lightdm-gtk-greeter.conf
    grep -q '^background=' /etc/lightdm/lightdm-gtk-greeter.conf \
      || echo 'background=/usr/share/trinity/wallpaper.png' >> /etc/lightdm/lightdm-gtk-greeter.conf
  fi
  XFDIR="$USER_HOME/.config/xfce4/xfconf/xfce-perchannel-xml"
  mkdir -p "$XFDIR"
  cat > "$XFDIR/xfce4-desktop.xml" <<'XFEOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-desktop" version="1.0">
  <property name="backdrop" type="empty">
    <property name="screen0" type="empty">
      <property name="monitor0" type="empty">
        <property name="workspace0" type="empty">
          <property name="last-image" type="string" value="/usr/share/trinity/wallpaper.png"/>
          <property name="image-style" type="int" value="5"/>
        </property>
      </property>
    </property>
  </property>
</channel>
XFEOF
  mkdir -p /usr/share/backgrounds
  cp /usr/share/trinity/wallpaper.png /usr/share/backgrounds/trinity-wallpaper.png 2>/dev/null
  # Identity - Trinity version lives alongside the Kali version.
  TRINITY_VERSION=$(cat /opt/trinity/VERSION 2>/dev/null || echo "1.0.0")
  KALI_BASE=$(cat /opt/trinity/kali-base.txt 2>/dev/null || grep -oP '^VERSION="\K[^"]+' /etc/os-release 2>/dev/null || echo "rolling")
  echo "$TRINITY_VERSION" > /opt/trinity/trinity-version.txt
  echo "$KALI_BASE" > /opt/trinity/kali-base.txt
  {
    echo "TRINITY_VERSION=$TRINITY_VERSION"
    echo "KALI_BASE=$KALI_BASE"
    echo "BUILD_DATE=$(date -I)"
  } > /etc/trinity-release
  sed -i "s/^PRETTY_NAME=.*/PRETTY_NAME=\"Trinity Linux $TRINITY_VERSION (Kali Linux $KALI_BASE base)\"/" /etc/os-release
  sed -i 's/^NAME=.*/NAME="Trinity Linux"/' /etc/os-release
  cat > /usr/local/bin/trinity-version <<'VEOF'
#!/bin/bash
cat /etc/trinity-release 2>/dev/null
grep '^PRETTY_NAME=' /etc/os-release
VEOF
  chmod +x /usr/local/bin/trinity-version
  printf '\n  TRINITY LINUX %s  -  on Kali Linux %s\n  security - radio - maker - AI, one machine.\n  Built for Clint. Provisioned by Vox Verity Nexus.\n  Run "trinity-version" any time to see both versions.\n\n' "$TRINITY_VERSION" "$KALI_BASE" > /etc/motd
  # Updater stub (fetches the real updater logic from the repo at run time)
  if [ -f /opt/trinity/update.sh ]; then
    cp /opt/trinity/update.sh /usr/local/bin/trinity-update
    chmod +x /usr/local/bin/trinity-update
  fi
  chown -R "$USER_NAME":"$USER_NAME" "$USER_HOME/.config" 2>/dev/null
  [ -f /usr/share/trinity/splash.png ] && [ -f /etc/trinity-release ]
}

# ============================================================
#  RUN LIST - every layer definition is above this point.
#  (Bash executes definitions in file order; the first build
#  shipped run calls interleaved with the definitions, and
#  models + radio - defined below their calls - could never
#  execute. One list, at the end, in canonical order.)
# ============================================================
#  LAYER: portal - a Vesper-Gate-style service page on
#  port 80 (no login; the box is reached through private
#  doors only). nginx was already on the first box serving
#  the Debian default page; this layer claims its index.
# ============================================================
layer_portal() {
  say "Portal: service page on port 80"
  command -v nginx >/dev/null 2>&1 || apt-get install -y nginx || warn "nginx install failed"
  mkdir -p /var/www/html
  if [ -f /opt/trinity/src/portal/index.html ]; then
    if [ -f /var/www/html/index.html ] && [ ! -f /var/www/html/index.html.pre-trinity ]; then
      cp /var/www/html/index.html /var/www/html/index.html.pre-trinity
    fi
    cp /opt/trinity/src/portal/index.html /var/www/html/index.html
    cp /usr/share/trinity/splash.png /var/www/html/splash.png 2>/dev/null
    chmod 644 /var/www/html/index.html
    systemctl enable nginx 2>/dev/null
    systemctl restart nginx 2>/dev/null || warn "nginx restart failed"
    curl -s --max-time 5 http://127.0.0.1/ | grep -qm1 "Trinity Portal" \
      && ok "portal answering on port 80" || warn "portal not answering on port 80"
  else
    warn "portal page missing from the repo checkout - skipped"
  fi
}

# ============================================================
write_status_note
plant_build_shortcut
plant_zsync_shortcut
plant_nowplaying

# ---------- Layer: desktop rescue button ----------
# The next-song key (KEY_NEXTSONG, beside the airplane key on
# this laptop's F-row) runs the desktop rescue: kill stuck
# glycin thumbnail loaders, restart/relaunch xfce4-panel,
# reload xfdesktop, relaunch xfwm4 if it died. A root service
# watches every input device passively - no grab. (The
# airplane key itself is firmware-swallowed on this machine
# and never reaches Linux - three captures proved it,
# 2026-12-27 - which is why the trigger is its neighbor.)
# The same service also maps the play key to the Ghost
# Righter Radio listen page and previous-song to Mixxx
# (trinity-session-open.sh, the desktop links' commands).
layer_rescue() {
  cat > /usr/local/bin/trinity-desktop-rescue.sh <<'RESCUESHEOF'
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
RESCUESHEOF
  chmod +x /usr/local/bin/trinity-desktop-rescue.sh
  mkdir -p /usr/local/lib
  cat > /usr/local/lib/trinity-rescue-button.py <<'BUTTONPYEOF'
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
BUTTONPYEOF
  chmod +x /usr/local/lib/trinity-rescue-button.py
  cat > /etc/systemd/system/trinity-rescue-button.service <<'BUTTONSVCEOF'
[Unit]
Description=Trinity media keys - next-song runs the desktop rescue, play opens the radio page, previous-song opens Mixxx
After=multi-user.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 /usr/local/lib/trinity-rescue-button.py
Restart=always
RestartSec=2
# KillMode=process on purpose: the rescue script relaunches session
# programs (xfce4-panel and friends) from inside this service's
# process tree. Stopping or restarting the listener must never take
# the desktop down with it - only the listener process itself dies.
KillMode=process

[Install]
WantedBy=multi-user.target
BUTTONSVCEOF
  cat > /usr/local/bin/trinity-session-open.sh <<'BUTTONOPENEOF'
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
BUTTONOPENEOF
  chmod +x /usr/local/bin/trinity-session-open.sh
  systemctl daemon-reload
  systemctl enable trinity-rescue-button.service >/dev/null 2>&1 || true
  systemctl restart trinity-rescue-button.service || true
  sleep 2
  systemctl is-active --quiet trinity-rescue-button.service
}

run_layer tuning   layer_tuning
run_layer base     layer_base
run_layer models   layer_models
run_layer security layer_security
run_layer sdr      layer_sdr
run_layer maker    layer_maker
run_layer dev      layer_dev
run_layer media    layer_media
run_layer ai       layer_ai
run_layer control  layer_control
run_layer imagegen layer_imagegen
run_layer rf       layer_rf
run_layer radio    layer_radio
run_layer remote   layer_remote
run_layer branding layer_branding
run_layer portal   layer_portal
run_layer rescue   layer_rescue

# ============================================================
#  FLOW CONTROL - is every step stamped?
# ============================================================
ALL_LAYERS="tuning base models security sdr maker dev media ai control imagegen rf radio remote branding rescue"
MISSING=""
for l in $ALL_LAYERS; do [ -f "$STATE/$l.done" ] || MISSING="$MISSING $l"; done

TRINITY_VERSION=$(cat /opt/trinity/VERSION 2>/dev/null || cat /opt/trinity/trinity-version.txt 2>/dev/null || echo "1.0.0")
KALI_BASE=$(cat /opt/trinity/kali-base.txt 2>/dev/null || echo "rolling")
CODE_MODEL=$(cat /opt/trinity/code-model.txt 2>/dev/null || echo "?")
CHAT_MODEL=$(cat /opt/trinity/chat-model.txt 2>/dev/null || echo "?")
MEMGB=$(awk '/MemTotal/{print int($2/1048576)}' /proc/meminfo)
OPENCLAW_NOTE=$(cat /opt/trinity/openclaw-note.txt 2>/dev/null || echo "see ~/openclaw")

STATUS="$USER_HOME/Desktop/TRINITY-STATUS.txt"
mkdir -p "$USER_HOME/Desktop"
{
  echo "TRINITY LINUX - build report  ($(date))"
  echo "Trinity Linux v$TRINITY_VERSION  on  Kali Linux $KALI_BASE base"
  echo "Machine: ${TRINITY_HOSTNAME:-trinity}   User: $USER_NAME"
  echo "RAM: ${MEMGB}GB  ->  AI models: $CODE_MODEL / $CHAT_MODEL / nomic-embed-text"
  echo
  for l in $ALL_LAYERS; do
    if [ -f "$STATE/$l.done" ]; then echo "  [done]    $l"; else echo "  [pending] $l"; fi
  done
  echo
  if [ -z "$MISSING" ]; then
    echo "BUILD COMPLETE - every layer verified."
    echo "AI: Ollama on 127.0.0.1:11434 - router (Claude-shaped -> Qwen) on 127.0.0.1:3456"
    echo "Chat UI: http://localhost:3000 (Open WebUI, first visit = make your account)"
    echo "FL Studio + PipeASIO bridge (no Linux FL exists - Wine path):"
    echo "  1. Bottles is installed and the official FL installer is staged"
    echo "     in your Downloads. Current runner (Wine 11.21+), run the"
    echo "     installer in the bottle, sign in to Image-Line to activate."
    echo "  2. Open PipeASIO Manager (/opt/trinity/apps) and register"
    echo "     PipeASIO into the FL bottle - that is the ASIO -> PipeWire"
    echo "     bridge, one hop, low latency."
    echo "  3. In FL: Options > Audio settings > Device = PipeASIO,"
    echo "     sample rate 48000, and turn OFF 'Mix in buffer switch'."
    echo "Virtual mixer: channels Cable-Browser / -Game / -Apps / -Soundboard."
    echo "  Point each app at its channel. Every channel has an A feed (your"
    echo "  ears) and a B feed (the Trinity Mix Bus); your mic has a B feed."
    echo "  OBS / FL / Discord record the 'Trinity Mix Bus' device."
    echo "  Levels + mutes per feed: pavucontrol. Routing: qpwgraph."
    echo "  Soundboard: Soundux - output to Cable-Soundboard, clips in"
    echo "  ~/Soundboard. Headphones on when the mic feed is open."
    echo "Radio: your private station is at http://this-machine:8000/listen.html"
    echo "  (admin: http://localhost:8000/admin). Passwords are in"
    echo "  /opt/trinity/radio-passwords.txt. Go live with BUTT or Mixxx:"
    echo "  type Icecast, server localhost port 8000, mount /stream,"
    echo "  password = the source password. Feed BUTT from the Mix Bus"
    echo "  and the whole mixer - mic, browser, soundboard - is the station."
    echo "  Listeners: http://this-machine:8000/listen.html - one click to"
    echo "  play (a Ghost Righter Radio shortcut is on your Desktop as well)."
    echo "  AutoDJ: ON - it shuffles ~/Music with crossfades whenever"
    echo "  nobody is live. Go live and it steps aside; hang up and it"
    echo "  takes back over. Drop songs in ~/Music anytime."
    echo "OpenClaw: $OPENCLAW_NOTE"
    echo "Partitions (LVM thin - they grow as they fill): /trinity/models 400G,"
    echo "  music 300G, memory 40G, skills 40G, databases 60G, knowledge 150G."
    echo "  One models folder for every app (map: ~/models/MODELS.md)."
    echo "Image gen: ComfyUI http://localhost:8188 (CPU mode - works, not fast);"
    echo "  LoRA training via kohya in ~/imagegen/sd-scripts (very slow without CUDA)."
    echo "Agent control: xdotool/ydotool + trinity-see + OCR - your agents can"
    echo "  drive ANY desktop software. Local only; it opens no listener."
    echo "Updates: run  trinity-update  (Kali updates stay apt's job, as always)"
  else
    echo "BUILD IN PROGRESS - still to finish:$MISSING"
    echo "Leave the machine on and connected. The flow resumes by itself"
    echo "on the next boot, at exactly the first unfinished step."
  fi
  echo "Full build log: /var/log/trinity-provision.log"
} > "$STATUS"
chown "$USER_NAME":"$USER_NAME" "$STATUS" 2>/dev/null

if [ -n "$MISSING" ]; then
  say "Flow pausing - unfinished layers:$MISSING (will resume next boot)"
  exit 0
fi

# Keep the box's version papers honest after a heal-pull: if
# this run arrived via trinity-update, /etc/trinity-release
# may still name the older version the branding layer stamped
# (branding itself is already stamped and will not re-run).
# The updater keys on that file - refresh it to the version
# that actually ran, or every future check re-pulls forever.
if [ -f /etc/trinity-release ]; then
  sed -i "s/^TRINITY_VERSION=.*/TRINITY_VERSION=$TRINITY_VERSION/" /etc/trinity-release
fi

touch "$STAMP"
# The build stays visible until it is done: remove the login
# watcher the seed planted (it would remove itself at the
# next login anyway, but done means done).
rm -f "$USER_HOME/.config/autostart/trinity-build-watch.desktop"
rm -f "$USER_HOME/Desktop/Trinity Build.desktop"
systemctl disable trinity-provision.service 2>/dev/null
say "Every layer stamped. Provisioning complete - rebooting into Trinity Linux."
sync
sleep 10
systemctl reboot
