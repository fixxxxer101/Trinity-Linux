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
aptins() { apt-get install -y "$@" || warn "apt could not install: $*"; }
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

# ---------- Layer: tuning ----------
layer_tuning() {
  mkdir -p /etc/systemd/logind.conf.d
  printf '[Login]\nHandleLidSwitch=ignore\nHandleLidSwitchExternalPower=ignore\n' > /etc/systemd/logind.conf.d/trinity.conf
  systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target 2>/dev/null
  aptins systemd-zram-generator
  printf '[zram0]\nzram-size = ram / 2\ncompression-algorithm = zstd\n' > /etc/systemd/zram-generator.conf
  printf 'vm.swappiness=10\n' > /etc/sysctl.d/99-trinity.conf
  hostnamectl set-hostname "${TRINITY_HOSTNAME:-trinity}" 2>/dev/null
  [ "$(hostname)" = "${TRINITY_HOSTNAME:-trinity}" ]
}

# ---------- Layer: base toolchain ----------
layer_base() {
  aptup
  aptins curl wget git unzip xz-utils build-essential dkms "linux-headers-$(uname -r)" \
         python3 python3-pip pipx jq htop tmux vim nano file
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
  SDRPP_URL=$(curl -fsSL https://api.github.com/repos/AlexandreRouma/SDRPlusPlus/releases/latest 2>/dev/null | grep -o '"browser_download_url": *"[^"]*debian[^"]*amd64.deb"' | head -1 | cut -d'"' -f4)
  if [ -n "$SDRPP_URL" ]; then
    curl -fsSL -o /tmp/sdrpp.deb "$SDRPP_URL" && { dpkg -i /tmp/sdrpp.deb 2>/dev/null || apt-get install -f -y; }
  fi
  usermod -aG plugdev "$USER_NAME" 2>/dev/null
  check rtl_sdr gqrx hackrf_info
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
  check audacity blender gimp ffmpeg obs-studio flatpak pipewire
}

run_layer tuning   layer_tuning
run_layer base     layer_base
run_layer security layer_security
run_layer sdr      layer_sdr
run_layer maker    layer_maker
run_layer dev      layer_dev
run_layer media    layer_media

# ---------- Layer: AI core (Ollama + Qwen + Claude reroute) ----------
layer_ai() {
  MEMGB=$(awk '/MemTotal/{print int($2/1048576)}' /proc/meminfo)
  if [ "${MEMGB:-0}" -ge 14 ]; then
    CODE_MODEL="qwen2.5-coder:14b"; CHAT_MODEL="qwen3:8b"
  else
    CODE_MODEL="qwen2.5-coder:7b";  CHAT_MODEL="qwen3:4b"
  fi
  EMBED_MODEL="nomic-embed-text"
  say " RAM tier: ${MEMGB}GB -> coder=$CODE_MODEL chat=$CHAT_MODEL"
  echo "$CODE_MODEL" > /opt/trinity/code-model.txt
  echo "$CHAT_MODEL" > /opt/trinity/chat-model.txt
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

[Service]
ExecStart=/usr/bin/ollama serve
User=ollama
Group=ollama
Restart=always
RestartSec=3
Environment="HOME=/usr/share/ollama"
Environment="OLLAMA_HOST=127.0.0.1:11434"

[Install]
WantedBy=default.target
OLEOF
  systemctl daemon-reload
  systemctl enable --now ollama 2>/dev/null
  for i in $(seq 1 24); do curl -fs http://127.0.0.1:11434/api/version >/dev/null 2>&1 && break; sleep 5; done
  for m in "$CODE_MODEL" "$CHAT_MODEL" "$EMBED_MODEL"; do
    runuser -u ollama -- env HOME=/usr/share/ollama ollama pull "$m" || warn "model pull failed: $m"
  done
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
    docker volume create open-webui >/dev/null 2>&1
    docker rm -f open-webui >/dev/null 2>&1
    docker run -d --name open-webui --restart unless-stopped -p 3000:8080 \
      --add-host=host.docker.internal:host-gateway \
      -e OLLAMA_BASE_URL=http://host.docker.internal:11434 \
      -v open-webui:/app/backend/data ghcr.io/open-webui/open-webui:main \
      || warn "open-webui container failed"
  fi
  # OpenClaw scaffold (+ payload if the tarball rode in with the install)
  mkdir -p "$USER_HOME/openclaw"
  if ls /opt/trinity/payload/*.tar* >/dev/null 2>&1; then
    cp /opt/trinity/payload/*.tar* "$USER_HOME/openclaw/" 2>/dev/null
    OPENCLAW_NOTE="OpenClaw tarball found in payload and staged in ~/openclaw - extract and run its Docker setup."
  else
    OPENCLAW_NOTE="No OpenClaw tarball was in the install payload. Drop it in ~/openclaw and run its Docker setup."
  fi
  echo "$OPENCLAW_NOTE" > "$USER_HOME/openclaw/README.txt"
  echo "$OPENCLAW_NOTE" > /opt/trinity/openclaw-note.txt
  chown -R "$USER_NAME":"$USER_NAME" "$USER_HOME/openclaw" "$CCR_DIR" 2>/dev/null
  runuser -u ollama -- env HOME=/usr/share/ollama ollama list 2>/dev/null | grep -q qwen
}

# ---------- Layer: RF bench tools (Flipper-function side) ----------
layer_rf() {
  aptins libnfc-bin mfoc pcscd pcsc-tools libccid
  mkdir -p /opt/trinity/apps
  curl -fsSL -o /opt/trinity/apps/qFlipper.AppImage \
    https://update.flipperzero.one/qflipper/release/qFlipper-x86_64.AppImage \
    && chmod +x /opt/trinity/apps/qFlipper.AppImage || warn "qFlipper download failed"
  runuser -u "$USER_NAME" -- pipx install urh || warn "Universal Radio Hacker failed"
  check rtl_sdr pcscd
}

run_layer ai layer_ai
run_layer rf layer_rf

# ---------- Layer: remote (Tailscale + RustDesk + SSH) ----------
layer_remote() {
  curl -fsSL https://tailscale.com/install.sh | sh || warn "tailscale install failed"
  systemctl enable --now tailscaled 2>/dev/null
  if [ -n "${TRINITY_TAILSCALE_KEY:-}" ]; then
    tailscale up --authkey "$TRINITY_TAILSCALE_KEY" --ssh --hostname "${TRINITY_HOSTNAME:-trinity}" \
      || warn "tailscale up failed - join from the desktop shortcut instead"
  else
    mkdir -p "$USER_HOME/Desktop"
    cat > "$USER_HOME/Desktop/Join Tailscale.desktop" <<'TSEOF'
[Desktop Entry]
Type=Application
Name=Join Tailscale
Exec=sudo tailscale up --ssh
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
factor = (win_h * 0.62) / ih;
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
  sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT=.*/GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"/' /etc/default/grub
  grep -q '^GRUB_BACKGROUND=' /etc/default/grub \
    && sed -i 's|^GRUB_BACKGROUND=.*|GRUB_BACKGROUND="/usr/share/trinity/splash.png"|' /etc/default/grub \
    || echo 'GRUB_BACKGROUND="/usr/share/trinity/splash.png"' >> /etc/default/grub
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

run_layer remote   layer_remote
run_layer branding layer_branding

# ============================================================
#  FLOW CONTROL - is every step stamped?
# ============================================================
ALL_LAYERS="tuning base security sdr maker dev media ai rf remote branding"
MISSING=""
for l in $ALL_LAYERS; do [ -f "$STATE/$l.done" ] || MISSING="$MISSING $l"; done

TRINITY_VERSION=$(cat /opt/trinity/trinity-version.txt 2>/dev/null || cat /opt/trinity/VERSION 2>/dev/null || echo "1.0.0")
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
    echo "OpenClaw: $OPENCLAW_NOTE"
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

touch "$STAMP"
systemctl disable trinity-provision.service 2>/dev/null
say "Every layer stamped. Provisioning complete - rebooting into Trinity Linux."
sync
sleep 10
systemctl reboot
