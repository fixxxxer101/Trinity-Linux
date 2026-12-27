#!/usr/bin/env bash
# Trinity admin setup - Clint's standing desktop rules:
#   1. The desktop logs in as the user on boot (no greeter
#      password stop).
#   2. Sudo asks ONCE per boot, in one place - the credential
#      cache is shared across terminals and lasts the day
#      (the cache lives in /run, so a reboot clears it).
#   3. An admin terminal opens at login already holding a
#      root shell, so work done from it never asks again.
# Idempotent; safe to re-run. The same three steps are baked
# into the provisioner's tuning layer for fresh builds -
# keep the two in step.
#   sudo bash trinity-admin-setup.sh
set -u

TARGET_USER="${SUDO_USER:-$USER}"
USER_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
[ -n "$USER_HOME" ] || { echo "cannot resolve home for $TARGET_USER"; exit 1; }
echo "[trinity-admin] setting up for $TARGET_USER ($USER_HOME)"

# --- 1. LightDM autologin --------------------------------
mkdir -p /etc/lightdm/lightdm.conf.d
cat > /etc/lightdm/lightdm.conf.d/60-trinity-autologin.conf <<EOF
[Seat:*]
autologin-user=$TARGET_USER
autologin-user-timeout=0
EOF
echo "[trinity-admin] autologin: $TARGET_USER"

# --- 2. Sudo: ask once per boot --------------------------
# timestamp_timeout is in minutes; 1440 = 24h, and the cache
# is wiped at reboot, so in practice: one prompt per boot.
# !tty_tickets shares that one prompt across every terminal
# instead of asking per window. Validated with visudo BEFORE
# install - a broken sudoers file would lock sudo entirely.
TMP_SUDO=$(mktemp)
{
  echo "Defaults:$TARGET_USER timestamp_timeout=1440"
  echo "Defaults:$TARGET_USER !tty_tickets"
} > "$TMP_SUDO"
if visudo -cf "$TMP_SUDO" >/dev/null 2>&1; then
  install -m 440 "$TMP_SUDO" /etc/sudoers.d/trinity-once
  echo "[trinity-admin] sudo: one prompt per boot for $TARGET_USER"
else
  echo "[trinity-admin] sudoers validation FAILED - nothing installed"
fi
rm -f "$TMP_SUDO"

# --- 3. Admin terminal at login --------------------------
# Detect the terminal the way trinity-watch does: Kali's
# XFCE ships QTerminal, not xfce4-terminal.
TERM=""
for t in qterminal xfce4-terminal gnome-terminal xterm; do
  if [ -x "/usr/bin/$t" ]; then TERM="/usr/bin/$t"; break; fi
done
if [ -n "$TERM" ]; then
  mkdir -p "$USER_HOME/.config/autostart"
  cat > "$USER_HOME/.config/autostart/trinity-admin-terminal.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Trinity Admin Terminal
Comment=Root shell, one password prompt per boot
Exec=$TERM -e "sudo -i"
Icon=utilities-terminal
Terminal=false
Categories=System;
X-GNOME-Autostart-enabled=true
EOF
  chown -R "$TARGET_USER":"$TARGET_USER" "$USER_HOME/.config/autostart"
  echo "[trinity-admin] admin terminal autostart: $TERM"
else
  echo "[trinity-admin] no known terminal found - autostart skipped"
fi

echo "[trinity-admin] done - takes effect next boot (autologin), next sudo (cache), next login (terminal)"
