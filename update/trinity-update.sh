#!/bin/bash
# ============================================================
#  TRINITY LINUX - updater (Current Update Logic)
#  Fetched fresh by the on-box stub on every run - this file
#  IS the current logic, never a staged copy. Kali itself is
#  NOT touched - Kali updates are apt's job.
#
#  NO VERSION GATE (Clint's call, 2026-12-26): the earlier
#  design compared the repo VERSION against the box's papers
#  and skipped the download when they matched - which also
#  skipped every same-version fix while the box sat there
#  showing the old version. Now EVERY run downloads the
#  current builder and helper tools again and re-applies
#  them. The builder's own layer stamps make re-runs cheap:
#  finished layers skip themselves. Versions are printed
#  and recorded as information - never as a gate.
# ============================================================
REPO_RAW="https://raw.githubusercontent.com/fixxxxer101/Trinity-Linux/main"
WORK=/opt/trinity/update-run
say() { echo "[trinity-update] $*"; }

# Cache-bust every fetch: GitHub's raw file server caches
# each file for ~5 minutes - long enough for a just-pushed
# file to read stale. A unique query string fixes it: the
# raw server ignores it for content, the cache counts it
# as a different file. (Clint's call, 2026-12-26.)
BUST="?ts=$(date +%s)$$"

CURRENT=$(grep '^TRINITY_VERSION=' /etc/trinity-release 2>/dev/null | cut -d= -f2)
[ -z "$CURRENT" ] && CURRENT="(none stamped)"
REMOTE=$(curl -fsSL --max-time 30 "$REPO_RAW/VERSION$BUST" 2>/dev/null | tr -d ' \r\n')
if [ -z "$REMOTE" ]; then
  say "FAILED: could not reach the Trinity repo - nothing changed."
  exit 1
fi
say "box papers: Trinity $CURRENT   |   repo: Trinity $REMOTE"

if [ "${1:-}" = "--check" ]; then
  say "check only - nothing downloaded."
  exit 0
fi

# Download everything the build needs, fresh, every run.
mkdir -p "$WORK"
curl -fsSL --max-time 120 -o "$WORK/provision.sh" "$REPO_RAW/provision/provision.sh$BUST" \
  || { say "FAILED: provisioner download - nothing changed."; exit 1; }
curl -fsSL --max-time 30 -o "$WORK/VERSION" "$REPO_RAW/VERSION$BUST" \
  || { say "FAILED: version download - nothing changed."; exit 1; }
bash -n "$WORK/provision.sh" || { say "FAILED: downloaded provisioner does not parse - nothing changed."; exit 1; }

cp "$WORK/provision.sh" /opt/trinity/provision.sh
cp "$WORK/VERSION" /opt/trinity/VERSION
chmod +x /opt/trinity/provision.sh
say "builder refreshed from the repo."

# The helper tools ride along, so a box seeded before a
# helper existed still receives it here (trinity-get-models,
# the download-models-later fetcher, arrived after the first
# build was already seeded).
for h in trinity-watch trinity-build-menu trinity-get-models; do
  if curl -fsSL --max-time 60 -o "$WORK/$h.sh" "$REPO_RAW/provision/$h.sh$BUST"; then
    cp "$WORK/$h.sh" "/usr/local/bin/$h" && chmod +x "/usr/local/bin/$h" \
      && say "helper refreshed: $h"
  else
    say "WARN: helper $h did not download - keeping the old one."
  fi
done

rm -f /opt/trinity/DONE
say "applying Trinity $REMOTE - starting the builder (finished layers skip themselves)..."
systemctl start trinity-provision.service
say "builder started - the machine reboots into the finished Trinity when the last layer stamps."
