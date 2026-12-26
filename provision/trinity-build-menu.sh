#!/bin/bash
# Trinity build control: stop / resume / watch the provisioner.
# The seed installs this to /usr/local/bin/trinity-build-menu;
# the provisioner plants the "Trinity Build" Desktop launcher
# that opens it (and removes the launcher when the build is
# done). Born as a hand-run command on the first live build at
# Clint's request, 2026-12-26 - then made a repo pull so every
# build carries it.
echo "Trinity build - what do you want to do?"
echo "  1) Stop the build"
echo "  2) Resume the build"
echo "  3) Watch the build log"
echo "  4) Nothing"
read -rp "Pick a number: " n
case "$n" in
  1) sudo systemctl stop trinity-provision; echo "Stopped. Finished layers are banked - resume any time." ;;
  2) sudo systemctl start trinity-provision; echo "Resumed - it picks up at the first unfinished layer." ;;
  3) exec tail -f /var/log/trinity-provision.log ;;
  *) echo "Nothing done." ;;
esac
read -rp "Press Enter to close."
