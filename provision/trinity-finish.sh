#!/usr/bin/env bash
# Trinity finish pass - everything left after the main build,
# in ONE script, meant to run in a terminal ON the desktop
# (Vox spawns it there over SSH) so the owner watches it
# work and answers its prompts in person:
#   1. Desktop rules: autologin on boot, sudo asks once per
#      boot, an admin terminal at login holding a root shell.
#   2. Icecast heal: create the "icecast" group the station
#      config names, restart the service.
#   3. Sniffnet: the GUI network watcher (vendor .deb).
#   4. Fold a big docked disk into the Trinity pool via
#      trinity-add-drive (its own YES prompt is the gate).
# Idempotent. Output is tee'd to /tmp/trinity-finish.log so
# Vox can follow along over SSH.
#   sudo bash trinity-finish.sh
set -u

[ "$(id -u)" = "0" ] || { echo "Run me with sudo."; read -r _; exit 1; }
exec > >(tee -a /tmp/trinity-finish.log) 2>&1

TARGET_USER="${SUDO_USER:-}"
[ -n "$TARGET_USER" ] || { echo "SUDO_USER unknown - run via sudo from your own shell."; exit 1; }
USER_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
echo "======================================================"
echo " TRINITY FINISH PASS - for $TARGET_USER"
echo "======================================================"

# ---------- 1. Desktop rules ------------------------------
echo
echo "== 1/4  Desktop rules: autologin, sudo-once, admin terminal"
mkdir -p /etc/lightdm/lightdm.conf.d
cat > /etc/lightdm/lightdm.conf.d/60-trinity-autologin.conf <<EOF
[Seat:*]
autologin-user=$TARGET_USER
autologin-user-timeout=0
EOF
echo "  autologin: $TARGET_USER"
TMP_SUDO=$(mktemp)
{
  echo "Defaults:$TARGET_USER timestamp_timeout=1440"
  echo "Defaults:$TARGET_USER !tty_tickets"
} > "$TMP_SUDO"
if visudo -cf "$TMP_SUDO" >/dev/null 2>&1; then
  install -m 440 "$TMP_SUDO" /etc/sudoers.d/trinity-once
  echo "  sudo: one prompt per boot"
else
  echo "  sudoers validation FAILED - skipped"
fi
rm -f "$TMP_SUDO"
TERM_BIN=""
for t in qterminal xfce4-terminal gnome-terminal xterm; do
  [ -x "/usr/bin/$t" ] && { TERM_BIN="/usr/bin/$t"; break; }
done
if [ -n "$TERM_BIN" ]; then
  mkdir -p "$USER_HOME/.config/autostart"
  cat > "$USER_HOME/.config/autostart/trinity-admin-terminal.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Trinity Admin Terminal
Comment=Root shell, one password prompt per boot
Exec=$TERM_BIN -e "sudo -i"
Icon=utilities-terminal
Terminal=false
Categories=System;
X-GNOME-Autostart-enabled=true
EOF
  chown -R "$TARGET_USER":"$TARGET_USER" "$USER_HOME/.config/autostart"
  echo "  admin terminal autostart: $TERM_BIN"
fi

# ---------- 2. Icecast heal -------------------------------
echo
echo "== 2/4  Icecast heal"
getent group icecast >/dev/null 2>&1 || groupadd --system icecast
echo "  group icecast: present"
systemctl restart icecast2 2>/dev/null
sleep 2
if curl -fs -m 4 http://127.0.0.1:8000/status-json.xsl >/dev/null 2>&1; then
  echo "  icecast2: ANSWERING on :8000"
else
  echo "  icecast2: not answering yet - check: systemctl status icecast2"
fi

# ---------- 3. Sniffnet -----------------------------------
echo
echo "== 3/4  Sniffnet (GUI network watcher)"
if command -v sniffnet >/dev/null 2>&1; then
  echo "  already installed"
else
  DEB="$USER_HOME/Downloads/Sniffnet_LinuxDEB_amd64.deb"
  if [ ! -f "$DEB" ]; then
    echo "  downloading the vendor .deb..."
    curl -fsSL -o "$DEB" https://github.com/GyulyVGC/sniffnet/releases/download/v1.6.0/Sniffnet_LinuxDEB_amd64.deb \
      && chown "$TARGET_USER":"$TARGET_USER" "$DEB"
  fi
  if [ -f "$DEB" ]; then
    apt-get install -y "$DEB" || echo "  sniffnet install hit a problem - see above"
  fi
fi
if command -v sniffnet >/dev/null 2>&1; then
  command -v setcap >/dev/null 2>&1 && setcap cap_net_raw,cap_net_admin=eip "$(command -v sniffnet)" 2>/dev/null
  echo "  sniffnet: installed - look for Sniffnet in the menu"
fi

# ---------- 4. Fold in the docked drive -------------------
echo
echo "== 4/4  Fold the docked drive into the pool"
CAND=""
for d in $(lsblk -dn -o NAME,TYPE 2>/dev/null | awk '$2=="disk"{print $1}'); do
  case "$d" in nvme*) continue ;; esac
  SZ=$(lsblk -dn -o SIZE -b "/dev/$d" 2>/dev/null | tr -dc '0-9')
  [ "${SZ:-0}" -gt 100000000000 ] || continue
  if pvs --noheadings -o pv_name 2>/dev/null | grep -qw "/dev/$d"; then
    echo "  /dev/$d is already a pool member - skipping"
    continue
  fi
  CAND="$d"; break
done
if [ -n "$CAND" ]; then
  echo "  candidate: /dev/$CAND ($(lsblk -dn -o SIZE "/dev/$CAND" 2>/dev/null | tr -d ' '), $(lsblk -dn -o MODEL "/dev/$CAND" 2>/dev/null | sed 's/ *$//'))"
  echo "  trinity-add-drive will ask you to type YES - that wipes the disk."
  # Full path: the root shell's PATH on Kali does not
  # reliably include /usr/local/bin (learned live 2026-12-26:
  # bare name = "command not found" under sudo).
  /usr/local/bin/trinity-add-drive "/dev/$CAND" || echo "  add-drive did not complete - see above"
else
  echo "  no new disk found"
fi

echo
echo "======================================================"
echo " FINISH PASS DONE - pool now:"
pvs 2>/dev/null | sed 's/^/  /'
vgs 2>/dev/null | sed 's/^/  /'
echo " Press Enter to close this window."
read -r _
