#!/bin/bash
# ============================================================
#  TRINITY LINUX - diagnostic bundle
#  Gathers the whole machine's story into ONE text file on
#  the user's Desktop, to hand to whoever is helping:
#  builder state, layer stamps, filesystems, the LVM pool's
#  real usage, memory, network, and the build log's errors.
#
#  Get + run it with one line:
#    curl -fsSL -o /tmp/trinity-diag.sh https://raw.githubusercontent.com/fixxxxer101/Trinity-Linux/main/provision/trinity-diag.sh && sudo bash /tmp/trinity-diag.sh
#
#  Born on the first live build, 2026-12-26: Clint asked for
#  one script that drops one file instead of a dozen photos.
# ============================================================
TARGET_USER="${SUDO_USER:-$USER}"
TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
OUT="${1:-$TARGET_HOME/Desktop/TRINITY-DIAG.txt}"
{
echo "TRINITY DIAGNOSTIC - $(date)"
echo "host: $(hostname)   gathered for: $TARGET_USER"
echo
echo "===== BUILDER STATE ====="
systemctl is-active trinity-provision
echo "stamped layers:"
ls /opt/trinity/state/ 2>/dev/null
echo
echo "===== FILESYSTEMS (df -h) ====="
df -h
echo
echo "===== TRINITY MOUNTS ====="
mount | grep -i trinity
echo
echo "===== LVM (the pool's real usage) ====="
vgs
lvs
echo
echo "===== MEMORY ====="
free -h
echo
echo "===== NETWORK ====="
ip -brief address
ip route | head -n 3
echo
echo "===== LAYER VERDICTS (from the build log) ====="
grep -E "Layer .*:|missing binaries|Flow pausing|Flow complete" /var/log/trinity-provision.log | tail -n 60
echo
echo "===== LAST MODELS SECTION (full) ====="
tac /var/log/trinity-provision.log | awk '/Layer security/{cap=1} cap{print} /Layer models: running/{if(cap) exit}' | tac | head -n 80
echo
echo "===== LAST MEDIA SECTION (tail) ====="
tac /var/log/trinity-provision.log | awk '/Layer ai/{cap=1} cap{print} /Layer media: running/{if(cap) exit}' | tac | tail -n 40
echo
echo "===== LAST RADIO SECTION (full) ====="
tac /var/log/trinity-provision.log | awk '/Layer remote/{cap=1} cap{print} /Layer radio: running/{if(cap) exit}' | tac | head -n 80
echo
echo "===== APT ERRORS ====="
grep -E "^E:|Failed to fetch" /var/log/trinity-provision.log | tail -n 25
echo
echo "===== ERRORS IN BUILD LOG ====="
grep -iE "timed out|timeout|failed|error" /var/log/trinity-provision.log | tail -n 30
echo
echo "===== LAST 40 LINES OF BUILD LOG ====="
tail -n 40 /var/log/trinity-provision.log
echo
echo "===== KERNEL LOG (last 25 lines) ====="
dmesg | tail -n 25
} > "$OUT" 2>&1
chown "$TARGET_USER":"$TARGET_USER" "$OUT" 2>/dev/null
echo "Wrote: $OUT"
