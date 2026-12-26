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

say "waiting for network..."
ok=0
for i in $(seq 1 36); do
  curl -fsI --max-time 5 https://github.com >/dev/null 2>&1 && { ok=1; break; }
  sleep 5
done
[ "$ok" = 1 ] || { say "no network yet - will retry next boot"; exit 0; }

export DEBIAN_FRONTEND=noninteractive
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
cp "$SRC/provision/trinity-provision.service" /etc/systemd/system/trinity-provision.service
cp "$SRC/VERSION" /opt/trinity/VERSION
cp "$SRC/update/trinity-update.sh" /opt/trinity/update.sh
chmod +x /opt/trinity/provision.sh /opt/trinity/update.sh
for img in splash wallpaper bar bar-bg; do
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

systemctl daemon-reload
systemctl enable trinity-provision.service
touch /opt/trinity/SEEDED
systemctl disable trinity-seed.service 2>/dev/null
say "seeded. Starting the provisioner - Trinity builds itself from here."
systemctl start trinity-provision.service
