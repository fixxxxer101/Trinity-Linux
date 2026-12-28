# Trinity Linux

<!-- README-STATUS -->
README status: current as of Trinity Linux v1.7.0

**Trinity Linux** is a layer that turns a stock Kali Linux install into a
single-purpose machine: security tooling, SDR radio, an Arduino / Raspberry Pi
maker bench, reverse-engineering tools, databases and a web server, media
production, and a local AI core (Ollama + Qwen) with Claude-shaped tools
rerouted to the local models. It has its own version number that lives
alongside Kali's: Kali updates flow through apt exactly as stock Kali, and the
Trinity version only moves when the Trinity layer changes.

## How an install works (nobody follows a guide)

1. **MAKE-USB.bat** (in `usb/`) downloads the *stock* Kali installer ISO from
   kali.org plus this repo, asks five short questions (name, password, Wi-Fi,
   optional Tailscale key), and builds a bootable USB stick from them.
2. Boot the target machine from the stick. Trinity's boot entry runs the Kali
   installer **unattended** (answers in `preseed/`) and plants a tiny seed.
3. First boot: the seed clones this repo, stages the layer, and starts the
   **provisioner** (`provision/provision.sh`) - a step engine. Each of its
   layers (tuning, base, security, SDR, maker, dev, media, AI, RF, remote,
   branding) is stamped only after its own verification passes. Power loss or
   a reboot just pauses the flow; the next boot detects the first unfinished
   step and resumes there.
4. Models and tools are pulled from their own official sources during the
   build (Ollama's registry, GitHub releases, the Kali repos). Nothing heavy
   is hosted here.
5. When every layer is stamped, the machine writes its own build report to
   `~/Desktop/TRINITY-STATUS.txt`, disables the provisioner, and reboots into
   the finished desktop.

## Versions

- `VERSION` is the single source of truth for the Trinity version.
  Feature -> middle number, fix -> last number, breaking -> first number.
- On an installed machine, `/etc/trinity-release` records the Trinity version
  AND the Kali base it sits on. `trinity-version` prints both.
- `CHANGELOG.md` tracks what each Trinity version changed.

## Updates

`trinity-update` (in `update/`) is a small permanent stub in the Current
Update Logic pattern: it fetches the repo's current `VERSION` and
provisioner at run time, and if the repo is newer, re-applies the Trinity
layer (the provisioner's stamps make this cheap - finished layers skip).
It never touches Kali packages; those are apt's job. An update ends either
UPDATED, verified by read-back, or FAILED with nothing changed.

## Hard rules for this repo

- **No secrets, ever.** No real passwords, Wi-Fi credentials, or Tailscale
  keys are committed. `config/trinity.conf.template` shows the shape; the
  real config exists only on the install USB and the installed machine
  (it is in `.gitignore` to keep it that way).
- Branding images live in `branding/` as base64 text (`*.png.b64`) so the
  whole layer travels as plain text; the seed decodes them on the machine.
- The stock Kali ISO is never modified or redistributed from here - the USB
  maker downloads it from kali.org at stick-build time.

## Layout

- `bootstrap` path: `seed/` - the first-boot seed + its systemd unit
- `provision/` - the step-engine provisioner + its systemd unit
- `preseed/` - unattended-install answers for the Kali installer
- `boot/` - Trinity boot-menu files that replace the stock ones on the stick
- `config/` - the config template (real config never enters this repo)
- `branding/` - splash / wallpaper / progress-bar art (base64)
- `update/` - the `trinity-update` stub
- `usb/` - MAKE-USB.bat, the Windows stick builder
- `payload/` - optional extras that ride the stick (e.g. the OpenClaw tarball)

Built for Clint (HP Laptop 15-dy1031nr, i5-1035G1) by Vox Verity Nexus.
