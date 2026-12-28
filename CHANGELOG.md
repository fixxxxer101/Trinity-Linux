# Trinity Linux - Changelog

## v1.7.1 - 2026-12-28

- **The provisioner now proves SDR++ and butt before it
  stamps their layers.** The overnight audit found both apps
  missing behind DONE stamps. SDR++: the sdr layer grabbed
  the first Debian .deb in the release (bookworm) - its dep
  names don't exist on this sid-lineage system, so nothing
  installed and `apt-get -f` quietly removed the pieces; the
  layer's check never included sdrpp. The layer now prefers
  the sid build, then trixie, then any Debian amd64 build,
  installs through apt in one step, and `sdrpp` is in the
  layer's verification list. butt: the radio layer fetched
  it from the project's GitHub releases, which do not exist
  (the repo has no releases at all), warned, and moved on.
  Kali carries butt in its own repo now, so the layer
  installs it with aptins like everything else, and the
  radio layer's final check covers butt alongside icecast2
  and liquidsoap. A missing app now fails its layer - no
  stamp - instead of passing silently.

## v1.7.0 - 2026-12-27

- **The media keys beside the rescue button got jobs too.**
  The rescue-button service now maps all three F-row media
  keys: play (KEY_PLAYPAUSE) opens the Ghost Righter Radio
  listen page with exactly the desktop link's command
  (xdg-open http://localhost:8000/listen.html), and
  previous-song (KEY_PREVIOUSSONG) opens Mixxx with its
  desktop link's command (flatpak run org.mixxx.Mixxx) -
  or raises Mixxx's window if it is already running, never
  a second copy. New helper: trinity-session-open.sh, which
  drops from root into the live session with the session's
  own environment, the same pattern the rescue uses. Clint
  asked for both the same night the rescue button shipped.

## v1.6.0 - 2026-12-27

- **Desktop rescue button (new `rescue` provision layer).**
  Pressing the next-song key (KEY_NEXTSONG, beside the
  airplane key on this laptop's F-row) runs the desktop
  rescue: stuck glycin thumbnail loaders are killed,
  xfce4-panel is restarted (or relaunched if it died),
  xfdesktop is reloaded, and xfwm4 is relaunched if dead.
  A root service (trinity-rescue-button.service) watches
  every input device passively - no grab, nothing swallowed.
  The airplane key itself was the first choice, but three
  captures (input layer, rfkill, kernel log) proved the
  bare press never reaches Linux on this machine - the
  firmware keeps it, and Fn+airplane is plain F12 - so the
  trigger is its neighbor. Born from the 2026-12-27 freeze
  (dead taskbar + a glycin loader pegged at 99%); verified
  live the night it shipped: one press, taskbar back in
  about a second, 11 stuck loaders cleared.

## v1.5.2 - 2026-12-27

- **Listener count now covers both station mounts.** The
  now-playing harvester published only the Vorbis mount's
  listener count, so anyone listening on the MP3 mount -
  the Roku TV app - never counted. The published count is
  now the sum across /stream and /stream.mp3 (same
  broadcast, two encodings). Verified live with test
  listeners: MP3-only = 1, both mounts = 2, none = 0.

## v1.5.1 - 2026-12-27

- **AI Chat (Open WebUI) sees its models again.** The
  container could not reach Ollama: it ran on the bridge
  network pointing at host.docker.internal, a name the
  Dec 26 hand-recreate never mapped (no --add-host), and
  Ollama listens on 127.0.0.1 only, so even a resolved
  bridge gateway would have been refused. The container
  now runs on the host network with host.docker.internal
  mapped to 127.0.0.1 and PORT=3000 (provision.sh carries
  the same spec that was fixed live on the box). Verified
  live: container healthy, :3000 answering, all four
  Ollama models (qwen2.5vl:7b, qwen2.5-coder:7b,
  qwen3:4b, nomic-embed-text) visible to the chat.

## v1.5.0 - 2026-12-26

- The player page shows the track's **waveform**: a
  240-bucket peak envelope drawn on a canvas under the
  track info, gold for the part already played, dim cyan
  for what's ahead, tracking the stream position. A small
  generator (trinity-peaks.py, ffmpeg decode, no model)
  precomputes the peaks once per song into the
  now-playing data dir - resumable, and it picks up
  library additions on re-run; the harvester (v4) serves
  them in nowplaying.json, noticing a peaks file that
  lands mid-track. All 183 library tracks were generated
  the night this shipped.

## v1.4.1 - 2026-12-26

- The station is renamed **Ghost Righter Radio** (Clint's
  call): the on-air stream name and description, the
  listener page title and heading, the portal tile, and
  the Desktop listen shortcut all carry the new name. The
  box itself stays Trinity Linux - only the station was
  renamed.
- The portal's **Radio Stream tile is removed**: the raw
  /stream address handed playback to outside apps and
  their players. The station's own player page is the one
  way to listen now. The build summary no longer prints
  the raw stream address either.

## v1.4.0 - 2026-12-26

- The radio listener page is now a real player page: the
  track's embedded cover art, full ID3 metadata (album,
  genre, year), elapsed/total time, and the stationary
  lyric sheet. A small harvester (trinity-nowplaying, a
  gh0st user service) watches the Icecast status and keeps
  nowplaying.json + cover.jpg current in the webroot; the
  two files are gh0st-owned so it can rewrite them in
  place. Lyrics are cleaned the way Clint specified: the
  Suno placeholder text on instrumentals counts as no
  lyrics, the lone "LYRICS" sheet header is dropped, and
  everything inside [ ] brackets - Suno's stage directions
  and section tags - is parsed out and never shown.
- A Whisper timed-lyrics pass was built, measured, and
  REMOVED at Clint's call the same night: the medium model
  does not fit in the box's free RAM next to the running
  station (OOM-killed at 2.2-2.8 GB in every
  configuration), and the small model's alignments on
  these dense, phonetically-spelled mixes were not
  trustworthy. Stationary lyrics it is. The experiment's
  numbers are in the night's work log, not in the tree.

## v1.3.0 - 2026-12-26

- Sync Z moved house, at Clint's direction: the tool
  itself now lives ON the Z drive (a Trinity-Sync folder
  at the drive's root), so the drive carries its own sync.
  Trinity keeps a pair of launchers in the Desktop's
  Scripts_Tools folder - Clint's tool shelf, where he
  already keeps the fix icons:
    * "Put Sync Z on Z" writes the tool onto the drive,
      checksum-verified, and says plainly if the drive
      came up read-only (Windows hibernation does that).
    * "Sync Z" is now a stub that finds the drive and
      runs the copy that lives there.
  The canonical tool source stays in the repo as
  provision/trinity-zsync.py; the installer's embedded
  copy (provision/put-sync-z-on-z.sh) is generated from
  it, and the provisioner embeds the installer in turn.

## v1.2.0 - 2026-12-26

- New tool: Sync Z. A desktop icon that pulls new and
  changed files from the Z: drive (KingSpec Z5) into
  Trinity in one click - ComfyUI models to /trinity/models
  (Trinity's own Ollama folder excluded), the ACE-Step
  tree to /trinity/knowledge, and the Suno archive into
  /trinity/music as tagged full mixes under the harvest
  rules. Incremental (rsync + a music manifest kept outside
  the music folder, where the AutoDJ would try to decode
  it) and non-destructive: Z is the source of truth, and
  the sync adds and updates but never deletes a Trinity
  copy. Clint's ask the night the first harvest landed:
  changes made on Z should sync over quickly, not by
  re-copying 207 GB. The tool is embedded in the
  provisioner, which plants the icon on every run.

## v1.1.0 - 2026-12-26 (first build, healed)

- The version bump itself is a fix: the first box's branding
  layer had already stamped its papers "1.0.0", and the
  updater only moves on a version change - so the day's
  fixes had no ride to the box until the number moved. (The
  provisioner now also refreshes /etc/trinity-release at
  completion, so a heal-pull updates the papers to match.)
- The updater now cache-busts its fetches (a unique query
  string per run): GitHub's raw server caches files for
  ~5 minutes, which made the first heal attempt read the
  pre-bump VERSION and declare itself up to date.
- Deeper fix, same hour, Clint's catch: a staged updater
  can never update ITSELF - the box kept re-running the same
  script while the fixes sat in the repo. The box now stages
  a tiny stub whose only job is fetching the current updater
  from the repo and running it (the Current Update Logic
  pattern, applied to the updater itself). One manual fetch
  bootstraps the stub onto the first box; every box after
  that self-updates.
- Harbor mount name: input.harbor's first argument IS the
  mountpoint on this Liquidsoap - "live" registered /live
  and Mixxx (connecting to /stream) got a 404. The harbor
  is named "stream" so the DJ's existing /stream setting
  is the door. Caught live on the first box.
- The station is ONE station now: the AutoDJ lives inside
  it via a Liquidsoap harbor (port 8005). Mixxx connects
  to the harbor and takes over the player on /stream;
  disconnecting hands it back to the AutoDJ. The old
  two-mount design (AutoDJ on /autodj, Icecast fallback)
  left listeners stranded on the wrong mount - Clint
  caught it live. Icecast carries a single /stream mount.
- ComfyUI's extra_model_paths pointed at ~/models, which
  is a real root-owned folder on the first box, not the
  shared store - ComfyUI saw none of the harvested models.
  It now points at /trinity/models with the full folder
  list under the names the library actually uses.
- New portal layer: a Vesper-Gate-style service page on
  port 80 (Trinity Radio, the direct stream, AI Chat,
  ComfyUI, station status), no login - the box is only
  reached through private doors. Tile links follow the
  address the page was reached at, so the same page works
  from localhost, the LAN, and the tailnet.
- The radio layer seeded its README inside /trinity/music,
  where the AutoDJ playlist tries to decode every file -
  the .txt wedged the request queue and silenced the
  station on the first box. The README now lands on the
  pool root instead; the music folder holds music only.
- Kali's own /etc/default/grub.d/kali-themes.cfg was
  countermanding the boot branding (it is sourced after
  /etc/default/grub and forced the Kali theme at
  1280x720). The branding layer now also writes a
  later-sorting zz-trinity.cfg drop-in carrying the
  Trinity theme and native 1920x1080 - the drop-in is
  what actually wins.
- The boot menu wears a real Trinity GRUB theme: colors
  matched to the load screen itself - black field, cyan
  glow (#49b6c0) sampled from the splash artwork's circuit
  light, the splash itself as the menu background, a cyan
  highlight bar on the selected entry. A stock theme was overriding
  GRUB_BACKGROUND, which is why the menu stayed blue and
  white. Theme assets ship in branding/ (grub-theme.txt +
  selected_* slices) through the seed like the other art.
- Boot branding actually lands now: the Plymouth splash
  is drawn cover-fit fullscreen (the old script shrank the
  1920x1080 artwork to 62% height as if it were a logo -
  the "offset loading screen" Clint flagged), and GRUB
  gets an explicit GRUB_DISTRIBUTOR="Trinity Linux" plus
  native 1920x1080 gfxmode, so the boot menu stops
  introducing itself as Kali.
- The admin-terminal autostart is gone (Clint's order,
  2026-12-26: the boot terminal that asked for a password
  and dropped to a root shell was "useless"). Autologin
  and sudo-once-per-boot stay; the finish pass and the
  branding layer now remove the autostart file if an
  earlier build planted it.
- Ollama's store lives on the models volume from birth:
  OLLAMA_MODELS=/trinity/models/ollama in the unit, plus
  RequiresMountsFor so the service never starts against
  the unmounted directory. The default store had put
  ~13.5 GB of weights on the live box's 57 GB root.
- Pool volumes now mount via systemd automount (fstab:
  defaults,nofail,x-systemd.automount). On the first live
  box a slow USB dock lost the boot race - the thin pool
  activated after the mount units had already failed, so
  /trinity/* sat unmounted for the whole boot and the box
  looked "almost full" at its 57G root. Automount mounts
  on first touch, whenever the device actually arrives.
- Remote layer: Tailscale joins with --accept-dns=false
  (both the authkey path and the Join Tailscale shortcut).
  Tailscale is transport, not the box's phone book - its
  DNS takeover fought NetworkManager on the first live box
  and left resolv.conf with no nameserver at all: tailnet
  up, web dead. Existing boxes: tailscale set
  --accept-dns=false, then bounce the Wi-Fi connection so
  NetworkManager rewrites resolv.conf.
- trinity-add-drive is resumable: the already-member check
  matches on fields (column padding broke the old grep and
  the check never fired), and a disk that is already a PV
  skips the wipe/create and picks up at the join - a second
  pvcreate on an existing PV is what stranded the first
  docked drive half-joined on 2026-12-26.
- trinity-finish.sh: ONE pull that does everything left
  after the main build - desktop rules, the Icecast group
  heal, the Sniffnet GUI watcher, and folding a docked
  drive into the pool - spawned on the owner's own screen
  over SSH so he watches it and answers its prompts.
- First full-completion heal round (verified live on the
  first finished box): the source-built Icecast died on
  the XML's changeowner group "icecast", which only the
  Debian package creates - the fallback now creates it.
  And the completion version refresh read the branding
  era's trinity-version.txt ahead of the live VERSION
  file, so a healed box kept its old papers; precedence
  swapped.
- Clint's desktop rules, baked into the tuning layer and
  shipped standalone as trinity-admin-setup.sh for boxes
  already built: LightDM autologin on boot, sudo asks
  once per boot (24h cache in /run, shared across
  terminals), and an admin terminal autostarts at login
  holding a root shell.
- THE models layer could never execute either - same
  call-before-definition defect as radio, and the earlier
  radio fix only moved radio's call. All run calls are now
  consolidated into ONE run list after every layer
  definition, in canonical order. The class is dead.
  Packages absent from Kali's index (verified against the
  official index: icecast2 + mixxx are simply not in
  kali-rolling right now) gained fallbacks: Mixxx and OBS
  Studio via their official Flathub builds; Icecast built
  from Xiph's sha256-verified source tarball, preserving
  the station design whole.
- The builder now PINS that source itself at the start of
  every run (rewrites the file if it differs, refreshes the
  index at once) - so a GitHub pull through the updater
  carries the mirror fix with it; no separate manual swap
  on the box. (Clint's terms for the night: the next
  command he runs has the pull in it, or it doesn't run.)
- The apt source the self-heal writes is now kali.download
  (Kali's own CDN mirror), not the http.kali.org redirector:
  the redirector kept landing the first box on a stale
  community mirror (kali.mirror.rafal.ca) whose index has
  NO candidate at all for mixxx, icecast2 or obs-studio -
  the three packages that failed identically on every run
  while everything mainstream installed fine.
- The version gate is GONE (Clint's call, same evening): the
  updater no longer compares versions and walks away - every
  run downloads the current builder AND the helper tools
  (trinity-watch, trinity-build-menu, trinity-get-models)
  fresh and re-applies them. A same-version fix can never
  again be stranded in the repo while the box shows the old
  version.
- Second heal round, from the first box's second diagnostic:
  package installs now run DEBIAN_FRONTEND=noninteractive (a
  provisioner must never stall on a debconf prompt), the
  thin-pool size math strips the "<" vgs prints in front of
  free space, and the diagnostic gained full last-run
  sections for the models/media/radio layers plus the apt
  error lines.
- Carries everything developed after the first pull: the
  radio layer's call order, per-package installs, the
  thin-provisioning guard, the apt-sources self-heal, the
  live Desktop status checklist, the build control as a repo
  pull, the qFlipper and vision-model corrections, the
  diagnostic tool - and the TRINITY_DOWNLOAD_MODELS=later
  option with trinity-get-models (the feature that earns
  the middle number).

## v1.0.0 - 2026-12-26 (first build)

- Stick-maker fixes from the first live run (2026-12-26): MAKE-USB.bat
  now relaunches itself from TEMP before doing anything - cmd reads
  batch files live, so running it from the very drive being formatted
  deleted the script mid-run. And build-stick.ps1 only initializes
  the target disk when it is actually RAW: Clear-Disk empties a disk
  but leaves it initialized, so the old sequence died with "The disk
  has already been initialized" on any previously-used card.
  Second live run: files copied off an ISO image land read-only,
  and the builder's direct write of the splash image was refused
  ("Access denied") where Copy-Item -Force had succeeded. All
  generated files (splash, preseed, config) now go through a
  temp-file + Copy-Item -Force path that clears the attribute.
  Third live run: with Wi-Fi left blank, the preseed's empty
  wireless keys made netcfg attempt WPA with a 0-character
  passphrase and halt the unattended install on an "Invalid
  passphrase" dialog. When no Wi-Fi is given, the builder now
  strips the wireless keys from the generated preseed entirely
  and adds netcfg/enable=false, so network configuration is
  skipped outright (the install is offline by design).
  Also at Clint's direction: the builder now lowercases the
  login name and the machine name at entry (announcing when it
  does) and rejects names that are not valid Linux login /
  host names - the uppercase "Gh0st" login was a coin flip on
  whether the installer and the provisioner would agree about
  the account, and the flip is no longer Clint's problem.
  Fourth live run: the partition recipe executed cleanly (the
  LVM layout is proven on hardware) but partman stopped on its
  no-swap warning - the layout deliberately has no disk swap
  (zram covers it), and that check has its own preseed key.
  Added partman-basicfilesystems/no_swap=false ("do not return
  to the menu, proceed without swap") to the preseed.
  Fifth live run - the install completed and booted, with two
  findings: (1) The installer lowercased the login to "gh0st"
  while the planted config said "Gh0st" - the provisioner now
  resolves the config's user against /etc/passwd ignoring case
  and uses the real account name everywhere (the account on
  disk wins). (2) No desktop: on Kali's simple-cdd media the
  tasksel xfce-desktop task is not carried and was silently
  skipped; the preseed now pulls the desktop in explicitly
  via pkgsel/include kali-desktop-xfce.
  Stick builder rework (Clint's design): the Kali ISO is now
  unpacked ONCE into a folder beside the ISO on the PC and
  kept there - the unpack never has to happen again. Each
  build formats the card, copies the full Kali install from
  that kept unpack, then lays the Trinity parts on top, fresh,
  like the original plan: the Kali base never changes, the
  Trinity parts change all the time, so they are applied last,
  every run. The unpack re-happens only if the ISO itself
  changes (the tree is stamped against it).
  The build is now VISIBLE while it works (Clint, after the
  first live build ran silently): the seed keeps a status
  file on the Desktop from its first breath (starting /
  waiting for network / builder started), and plants a login
  watcher that opens a terminal tailing the live build log
  at every graphical login until the build completes - then
  the provisioner removes it. A working build no longer
  looks like a dead one. Same fix, second half: the
  provisioner now also writes a live layer checklist to the
  Desktop status file when a run starts and after every
  layer - the full report used to be written only at the end
  of a run, which on a first build means hours of nothing to
  look at.
  Live-build finding: an offline install leaves the system
  with NO apt sources at all (the installer never writes a
  mirror), so every package layer would starve silently. The
  seed and the provisioner now both check for a Kali source
  and write the standard kali-rolling repo before using apt.
  (On the first live box the fix is one manual command; the
  builder resuming afterwards re-runs the starved layers.)
  Terminal fix: Kali's XFCE ships QTerminal, not
  xfce4-terminal - the build watcher now detects whichever
  terminal the system actually has instead of naming one.
  The hand-made build control (stop / resume / watch menu)
  Clint had built by hand on the first live box is now a
  repo pull: the seed installs the menu to
  /usr/local/bin/trinity-build-menu and the provisioner
  plants its "Trinity Build" Desktop launcher at run start,
  removing it when the build completes.
  Two first-build bugs fixed, both deterministic (they would
  have failed on every retry forever): the vision model's
  Ollama name is qwen2.5vl, not qwen2.5-vl (the hyphenated
  name has no registry manifest); and the qFlipper download
  URL was a guessed path that 404s - the RF layer now
  resolves the current release AppImage from Flipper's own
  update directory and verifies its sha256.
  New tool: provision/trinity-diag.sh - one script that
  gathers builder state, layer stamps, filesystems, LVM pool
  usage, memory, network and log errors into a single
  TRINITY-DIAG.txt on the user's Desktop, fetched and run
  with one curl line. (Clint's ask: one file to hand over,
  not a dozen terminal photos.) The diag also gained a
  layer-verdicts section.
  First-build layer fixes, all read off the first box's own
  diagnostic: the radio layer's run call sat BEFORE its
  function definition, so it could never execute - the call
  moved to the final run group. Package installs now go one
  package at a time, so a single bad name can no longer
  starve a whole layer's install list. The models layer now
  makes sure thin-provisioning-tools exists before creating
  the thin pool (without it the pool silently never was).
  New option, Clint's design: TRINITY_DOWNLOAD_MODELS=later
  (asked at stick-build time) - the build installs the full
  AI stack but defers the heavy model downloads; the new
  trinity-get-models command fetches the exact deferred set
  on demand. His image-gen runs his own ComfyUI API
  workflow, so the stock weights are optional weight.

- Architecture: bootable USB (stock Kali ISO + Trinity overlay) installs Kali
  unattended via preseed, plants a seed; the seed pulls this repo on first
  boot and starts the provisioner.
- Provisioner rebuilt as a step engine: 15 layers (tuning, base, models,
  security, sdr, maker, dev, media, ai, control, imagegen, rf, radio,
  remote, branding), each stamped only after its own verification passes;
  the flow resumes at the first unfinished step after any interruption.
- Boot + stick (the final pieces): boot/ carries the Trinity boot overlay
  authored against the real Kali 2026.4 ISO layout - GRUB gets a Trinity
  automated entry first with a 5-second timeout and the stock entries
  kept below; isolinux gets the same timeout + ontimeout into the same
  entry; the stock splash path is replaced with Trinity's, branding
  both boot modes. usb/MAKE-USB.bat is a thin launcher: it elevates,
  downloads this repo, and hands off to usb/build-stick.ps1, which asks
  the setup questions, resolves and downloads the current stock Kali
  installer ISO, formats the picked USB disk (typed YES), lays the ISO
  down, overlays boot/preseed/seed/config/payload, and verifies the
  stick's file list before calling it done.
- Verification pass: shellcheck over every shell script (clean at
  warning level); the AutoDJ Liquidsoap script rendered with real
  values and passed liquidsoap --check; the Icecast config rendered
  and XML-validated with all three passwords landing; the radio layer
  now proves Icecast answers on :8000 before stamping, and the AutoDJ
  block gates on liquidsoap --check on the target machine.
- Media layer includes GIMP (Clint's image editor from his Windows work)
  alongside Audacity, Blender, ffmpeg, OBS Studio and VLC.
- FL Studio: no native Linux version exists, so the media layer installs
  Bottles (Wine) - current FL builds need Wine 11.21+, which Bottles'
  downloadable runners provide; Clint's license activates by signing in
  to his Image-Line account inside FL. The provisioner also stages the
  official FL installer in ~/Downloads during the build (via Image-Line's
  own redirect, verified pointing at flstudio_win64_26.2.3.5893.exe).
- ASIO bridge: PipeASIO (ASIO -> PipeWire direct, no JACK layer) - the
  provisioner installs the PipeWire stack, realtime audio limits, and
  stages the checksum-verified PipeASIO manager + Debian driver from
  the project's GitHub releases; registration into the FL bottle is a
  one-time step after FL installs (steps written in the build report).
- OpenClaw: rides the install stick as payload (its Docker tarball from
  Clint's Drive - too large and too binary for this repo). The AI layer
  now deploys it during the build when present: extract into ~/openclaw
  and docker compose up; the outcome is written in the build report.
- Partition layout (Clint's design): LVM - root 60 GB and home 40 GB
  as regular volumes; the AI's concerns are THIN volumes in a
  shared pool (models 400 GB, music 300 GB, memory 40 GB, skills
  40 GB, databases 60 GB, knowledge 150 GB - virtual sizes, raised
  once extended storage became the plan). Thin volumes only consume
  disk as they fill and the pool auto-extends from the VG reserve
  (dmeventd), so the partitions effectively resize themselves - plain
  ext4 partitions cannot do that. Database data dirs are moved onto
  their volume and linked back; Open WebUI data binds to memory;
  ComfyUI custom nodes link to skills.
- Storage growth path: trinity-add-drive - plug in any extra drive,
  run one command, and it is wiped and folded into the LVM volume
  group; the thin pool extends into it, so every /trinity partition
  gains the room with no path changes. Membership is a lock-in by
  design (Clint's spec): typed-YES confirmation, hard guards (never
  the system drive, never a mounted drive, never one already in),
  an LVM member tag burned onto the drive, and a ledger kept at
  /opt/trinity/storage-members.txt. (The 256 GB internal disk is
  a starter; models + music outgrow it by design.) The pool likewise
  sizes itself to 90% of free VG space at build time, so swapping
  in a bigger internal drive changes nothing in the recipe.
- Music gets its own thin volume (Clint): /trinity/music, 100 GB
  virtual - ONE music source for every system. ~/Music symlinks to
  it, so every app's default library is the same folder, and the
  radio AutoDJ reads it directly.
- Shared models folder: ~/models links to /trinity/models and every
  app reads from it (ComfyUI extra_model_paths, kohya by path, Ollama's
  store symlinked in); the map ships as ~/models/MODELS.md.
- Agent control layer: xdotool/ydotool, screenshots (trinity-see),
  window control, clipboard, OCR + a vision model (qwen2.5-vl:7b) -
  agents can drive ANY desktop software, local only, no listener.
- Image generation layer: ComfyUI server (ready to use, SD 1.5
  checkpoint staged into the shared folder) + kohya sd-scripts for
  LoRA training; CPU mode on this laptop (no CUDA) - works, not fast.
- Radio layer: a private station. Icecast2 server (the open server
  that does the SHOUTcast job; the real DNAS is proprietary and
  directory-centric) with the public directory OFF and generated
  source/admin passwords kept in /opt/trinity/radio-passwords.txt.
  Broadcast interfaces: BUTT (best-effort from its GitHub releases)
  and Mixxx (repo package - DJ decks + native broadcast). Feed the
  encoder from the Mix Bus and the whole virtual mixer is the station.
  Listener side: a one-click play page served by the server itself
  (/listen.html - big play button, live title + listener count) plus
  a Desktop shortcut; the raw /stream URL works in VLC and apps.
  AutoDJ: Liquidsoap shuffles ~/Radio/Music (watched folder) with
  crossfades into an /autodj mount; /stream falls back to it and
  fallback-override hands listeners to a live DJ on connect and
  back on disconnect. MP3 encoding when the lame plugin is present,
  AAC next, Vorbis as the floor.
- Virtual mixer (grew out of the virtual cable ask): four permanent
  PipeWire channels (Cable - Browser / Game / Apps / Soundboard) plus
  a duplex Trinity Mix Bus. Every channel gets an A loopback feed
  (his ears) and a B feed (the bus OBS/FL/Discord record), each feed
  its own node with its own level + mute in pavucontrol; the mic gets
  a bus feed. Routing in qpwgraph. Soundboard: Soundux (Flathub),
  aimed at its own channel, clips folder at ~/Soundboard.
- AI core: Ollama from its GitHub release, Qwen models sized to installed
  RAM (7B coder tier at 8 GB, 14B tier at 16 GB), claude-code-router reroutes
  Claude-shaped traffic to the local models, Open WebUI chat front-end,
  OpenClaw scaffold.
- Dual versioning: Trinity version in `VERSION` + `/etc/trinity-release`,
  recorded alongside the Kali base; `trinity-version` prints both.
- `trinity-update` stub (Current Update Logic): fetches the current layer
  from this repo at run time; never touches Kali packages.
- Branding: Trinity splash (Plymouth + GRUB), login background, wallpaper.
- Hardware target: HP Laptop 15-dy1031nr (i5-1035G1, 8 GB, 256 GB NVMe).
  Known pending hardware: second 8 GB DDR4-2666 stick (Samsung
  M471A1K43CB1-CTD) for the 16 GB AI tier.
