#!/bin/bash
# ============================================================
#  TRINITY LINUX - updater stub (Current Update Logic)
#  This small stub never changes. At run time it fetches the
#  CURRENT Trinity version + provisioner from the GitHub repo
#  and re-applies the Trinity layer if the repo is newer.
#  Kali itself is NOT touched - Kali updates are apt's job.
#  Ends in one of two states: UPDATED (with a verified
#  version read-back) or FAILED (nothing changed).
# ============================================================
REPO_RAW="https://raw.githubusercontent.com/fixxxxer101/Trinity-Linux/main"
WORK=/opt/trinity/update-run
say() { echo "[trinity-update] $*"; }

# Cache-bust every fetch: GitHub's raw file server caches each
# file for ~5 minutes - long enough for a just-pushed version
# to read stale. (The first heal-pull read the old VERSION
# twice and reported "already up to date" over a pile of
# waiting fixes.) A unique query string fixes it: the raw
# server ignores it for content, the cache counts it as a
# different file. (Clint's call, 2026-12-26.)
BUST="?ts=$(date +%s)$$"

CURRENT=$(grep '^TRINITY_VERSION=' /etc/trinity-release 2>/dev/null | cut -d= -f2)
[ -z "$CURRENT" ] && CURRENT="0.0.0"
say "installed Trinity version: $CURRENT"

REMOTE=$(curl -fsSL --max-time 30 "$REPO_RAW/VERSION$BUST" 2>/dev/null | tr -d ' \r\n')
if [ -z "$REMOTE" ]; then
  say "FAILED: could not reach the Trinity repo - nothing changed."
  exit 1
fi
say "repo Trinity version:      $REMOTE"

if [ "$1" = "--check" ]; then
  [ "$REMOTE" = "$CURRENT" ] && say "up to date" || say "update available: $CURRENT -> $REMOTE"
  exit 0
fi
if [ "$REMOTE" = "$CURRENT" ]; then
  say "already up to date - nothing to do."
  exit 0
fi

# Newer Trinity layer available: fetch it, sanity-check it, apply it.
mkdir -p "$WORK"
curl -fsSL --max-time 120 -o "$WORK/provision.sh" "$REPO_RAW/provision/provision.sh$BUST" \
  || { say "FAILED: provisioner download - nothing changed."; exit 1; }
curl -fsSL --max-time 30 -o "$WORK/VERSION" "$REPO_RAW/VERSION$BUST" \
  || { say "FAILED: version download - nothing changed."; exit 1; }
bash -n "$WORK/provision.sh" || { say "FAILED: downloaded provisioner does not parse - nothing changed."; exit 1; }

cp "$WORK/provision.sh" /opt/trinity/provision.sh
cp "$WORK/VERSION" /opt/trinity/VERSION
chmod +x /opt/trinity/provision.sh
rm -f /opt/trinity/DONE
say "applying Trinity $REMOTE (the provisioner re-runs its layers and reboots)..."
systemctl start trinity-provision.service
say "provisioner started - the machine will reboot into Trinity $REMOTE when it finishes."
