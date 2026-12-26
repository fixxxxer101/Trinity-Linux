#!/bin/bash
# ============================================================
#  TRINITY LINUX - updater STUB (Current Update Logic)
#  This stub is what lives on the box. It never changes -
#  because it does almost nothing: at run time it fetches the
#  CURRENT updater from the GitHub repo and runs THAT. The
#  real logic lives in the repo, so an updater fix reaches
#  every box on its next run.
#
#  Why: the first heal attempt ran a staged copy of the full
#  updater, and a staged updater can never update itself -
#  as Clint put it, "its just telling it to run the same
#  thing over and over - its not getting a new one."
#  (2026-12-26.) The cache-busting query string matters
#  here too: the stub's whole job is fetching fresh.
# ============================================================
REPO_RAW="https://raw.githubusercontent.com/fixxxxer101/Trinity-Linux/main"
TMP=$(mktemp /tmp/trinity-updater.XXXXXX.sh)
if curl -fsSL --max-time 60 -o "$TMP" "$REPO_RAW/update/trinity-update.sh?ts=$(date +%s)$$"; then
  bash "$TMP" "$@"
  RC=$?
  rm -f "$TMP"
  exit $RC
fi
echo "[trinity-update] FAILED: could not fetch the current updater - nothing changed."
rm -f "$TMP"
exit 1
