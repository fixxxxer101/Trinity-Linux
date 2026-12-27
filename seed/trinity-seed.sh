#!/bin/bash
# ============================================================
#  TRINITY LINUX - seed (planted by the installer)
#  Runs once on the first boot of the fresh Kali system.
#  Its whole job: fetch the Trinity layer from the GitHub
#  repo, stage it, start the provisioner, and get out of
#  the way. If the network is not there yet, it simply
#  tries again on the next boot.
# ============================================================
LOG=/var/log/trinity-seed.log
mkdir -p /opt/trinity
exec > >(tee -a "$LOG") 2>&1
say() { echo "[trinity-seed] $*"; }

[ -f /opt/trinity/SEEDED ] && { say "already seeded"; exit 0; }

# --- make the work VISIBLE --------------------------------------
# From its first breath the seed keeps a status file on the
# user's Desktop saying what it is doing, so a working build
# never looks like a dead one. (Clint, after the first live
# build ran silently: "this step should be visible so we know
# its working", 2026-12-26.)
if [ -f /opt/trinity/trinity.conf ]; then
  # shellcheck disable=SC1091
  . /opt/trinity/trinity.conf
fi
NOTE_USER="${TRINITY_USER:-}"
if [ -n "$NOTE_USER" ]; then
  REAL_USER=$(getent passwd | awk -F: -v u="$NOTE_USER" 'tolower($1) == tolower(u) {print $1; exit}')
  [ -n "$REAL_USER" ] && NOTE_USER="$REAL_USER"
fi
[ -n "$NOTE_USER" ] || NOTE_USER=$(awk -F: '$3>=1000 && $3<60000 {print $1; exit}' /etc/passwd)
note() {
  local home_dir
  home_dir=$(getent passwd "$NOTE_USER" | cut -d: -f6)
  [ -n "$home_dir" ] || return 0
  mkdir -p "$home_dir/Desktop" 2>/dev/null || return 0
  {
    echo "TRINITY LINUX - build status  ($(date))"
    echo
    echo "$1"
    echo
    echo "When the builder takes over, this file becomes the"
    echo "layer-by-layer build report. Full build log:"
    echo "/var/log/trinity-provision.log"
  } > "$home_dir/Desktop/TRINITY-STATUS.txt" 2>/dev/null
  chown "$NOTE_USER":"$NOTE_USER" "$home_dir/Desktop/TRINITY-STATUS.txt" 2>/dev/null
  return 0
}

note "Trinity build: STARTING - waiting for the network, then downloading the builder."
say "waiting for network..."
ok=0
for i in $(seq 1 36); do
  curl -fsI --max-time 5 https://github.com >/dev/null 2>&1 && { ok=1; break; }
  sleep 5
done
[ "$ok" = 1 ] || { note "Trinity build: WAITING FOR NETWORK. Connect Wi-Fi or Ethernet, then REBOOT - the build starts by itself on the next boot."; say "no network yet - will retry next boot"; exit 0; }

export DEBIAN_FRONTEND=noninteractive
# An offline install leaves the system with NO apt sources (the
# provisioner guards the same gap for its own runs). The seed
# needs git; give apt the standard Kali repo if it has none.
if ! grep -rqs "kali-rolling" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null; then
  say "no Kali apt source (offline install) - writing the standard one"
  printf 'deb http://kali.download/kali kali-rolling main contrib non-free non-free-firmware\n' \
    > /etc/apt/sources.list.d/kali.list
fi
apt-get update -y || say "apt update hiccup - continuing"
apt-get install -y git || { say "git install failed - will retry next boot"; exit 0; }

if [ -d /opt/trinity/src/.git ]; then
  git -C /opt/trinity/src pull --ff-only || say "repo pull failed - using what is here"
else
  git clone --depth 1 https://github.com/fixxxxer101/Trinity-Linux.git /opt/trinity/src \
    || { say "clone failed - will retry next boot"; exit 0; }
fi
SRC=/opt/trinity/src

# Stage the runtime files out of the repo checkout.
mkdir -p /opt/trinity/branding /opt/trinity/payload
cp "$SRC/provision/provision.sh" /opt/trinity/provision.sh
cp "$SRC/provision/trinity-watch.sh" /usr/local/bin/trinity-watch
chmod +x /usr/local/bin/trinity-watch
# The build control menu (stop / resume / watch). The
# provisioner plants its Desktop launcher.
cp "$SRC/provision/trinity-build-menu.sh" /usr/local/bin/trinity-build-menu
chmod +x /usr/local/bin/trinity-build-menu
# The deferred-models fetcher (TRINITY_DOWNLOAD_MODELS=later).
cp "$SRC/provision/trinity-get-models.sh" /usr/local/bin/trinity-get-models
chmod +x /usr/local/bin/trinity-get-models
cp "$SRC/provision/trinity-provision.service" /etc/systemd/system/trinity-provision.service
cp "$SRC/VERSION" /opt/trinity/VERSION
# The STUB is what lives on the box: it fetches the current
# updater from the repo at run time, so updater fixes reach
# the box instead of the box re-running its staged copy.
cp "$SRC/update/trinity-update-stub.sh" /opt/trinity/update.sh
chmod +x /opt/trinity/provision.sh /opt/trinity/update.sh
for img in splash wallpaper bar bar-bg selected_c selected_n selected_s selected_e selected_w selected_ne selected_nw selected_se selected_sw; do
  [ -f "$SRC/branding/$img.png.b64" ] && base64 -d "$SRC/branding/$img.png.b64" > "/opt/trinity/branding/$img.png"
done
# Which Kali release are we sitting on? (os-release is still Kali's here.)
grep -oP '^VERSION="\K[^"]+' /etc/os-release > /opt/trinity/kali-base.txt 2>/dev/null || echo "rolling" > /opt/trinity/kali-base.txt

# Config: the installer may have planted one from the USB stick.
# If not, generate it from this system (the human user + hostname).
if [ ! -f /opt/trinity/trinity.conf ]; then
  HUMAN_USER=$(awk -F: '$3>=1000 && $3<60000 {print $1; exit}' /etc/passwd)
  {
    echo "TRINITY_USER=\"${HUMAN_USER:-kali}\""
    echo "TRINITY_FULLNAME=\"\""
    echo "TRINITY_HOSTNAME=\"$(hostname)\""
    echo "TRINITY_WIFI_SSID=\"\""
    echo "TRINITY_WIFI_PASSWORD=\"\""
    echo "TRINITY_TAILSCALE_KEY=\"\""
    echo "TRINITY_TIMEZONE=\"America/New_York\""
  } > /opt/trinity/trinity.conf
fi

# Plant the login watcher: while the build runs, every
# graphical login opens a terminal showing the live build log.
# The provisioner removes it when the build completes.
WATCH_HOME=$(getent passwd "$NOTE_USER" | cut -d: -f6)
if [ -n "$WATCH_HOME" ]; then
  mkdir -p "$WATCH_HOME/.config/autostart"
  cat > "$WATCH_HOME/.config/autostart/trinity-build-watch.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Trinity build progress
Exec=/usr/local/bin/trinity-watch
NoDisplay=true
Comment=Shows the Trinity build log at login while the build runs
EOF
  chown -R "$NOTE_USER":"$NOTE_USER" "$WATCH_HOME/.config/autostart" 2>/dev/null
fi

systemctl daemon-reload
systemctl enable trinity-provision.service
touch /opt/trinity/SEEDED
systemctl disable trinity-seed.service 2>/dev/null
note "Trinity build: the builder has started. A terminal opens on this desktop at each login showing the live build log until the build is finished - this file becomes the layer-by-layer report."
say "seeded. Starting the provisioner - Trinity builds itself from here."
systemctl start trinity-provision.service
