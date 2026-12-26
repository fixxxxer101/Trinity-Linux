# ============================================================
#  TRINITY LINUX - USB stick builder (called by MAKE-USB.bat)
#  Asks a few questions, downloads the stock Kali ISO, and
#  unpacks it ONCE into a folder next to the ISO on this PC.
#  Trinity's files (boot overlay, generated preseed + config,
#  seed, payload from beside MAKE-USB.bat) are laid into that
#  unpacked tree, and the tree is copied to the card. A card
#  that already carries a Trinity stick is only REFRESHED -
#  changed files copied, no format, no full copy - so fixing
#  a small thing never costs the whole ISO copy again.
#  The stick it makes installs Trinity by itself.
# ============================================================
param([string]$KitDir = "")
$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot -Parent
$Timezone = 'America/New_York'

function Ask($Prompt, $Default) {
    $v = Read-Host "$Prompt [$Default]"
    if ([string]::IsNullOrWhiteSpace($v)) { return $Default }
    return $v.Trim()
}
function AskSecret($Prompt) {
    $sec = Read-Host $Prompt -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringAuto($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}
function CheckChars($Name, $Value) {
    if ($Value -match '["''$`\\]') {
        throw "$Name contains a character the config files cannot carry (quote, dollar, backtick, backslash). Pick another one."
    }
}
function Write-Generated($Target, $Bytes) {
    # Files copied off an ISO image land READ-ONLY, and a direct
    # .NET write refuses to overwrite a read-only file. Write to
    # a temp file and Copy-Item -Force over the target instead -
    # Force is the one that clears the attribute. (First live run
    # died on exactly this, at the splash image.)
    $tmp = Join-Path $env:TEMP ([IO.Path]::GetRandomFileName())
    [IO.File]::WriteAllBytes($tmp, $Bytes)
    Copy-Item $tmp $Target -Force
    Remove-Item $tmp -Force
}

Write-Host ""
Write-Host "  TRINITY LINUX - USB stick maker" -ForegroundColor Cyan
Write-Host "  The stick gets WIPED. The laptop it boots will have its" -ForegroundColor Yellow
Write-Host "  internal drive WIPED and rebuilt as Trinity. Be sure." -ForegroundColor Yellow
Write-Host ""

$FullName = Ask "Your full name" "Clint"
$UserInput = Ask "Login name for the new system" "clint"
# Linux login names are lowercase-only in this builder (Clint's
# call after the Gh0st run, 2026-12-26): an uppercase name can be
# silently lowercased by the installer while other tools keep the
# capitals, and the two then disagree about the account. Lowercase
# it here, at the source, and say so when it changes.
$User = $UserInput.ToLower()
if ($User -ne $UserInput) { Write-Host "Login name lowercased to '$User'." }
if ($User -notmatch '^[a-z_][a-z0-9_-]*$') {
    throw "Login name '$UserInput' is not a valid Linux login name (letters, digits, - and _ only, starting with a letter or _)."
}
$Password = AskSecret "Password for $User (typed once here, baked into the stick)"
if ([string]::IsNullOrWhiteSpace($Password)) { throw "A password is required." }
CheckChars "Password" $Password
$HostInput = Ask "Machine name on the network" "trinity"
$Hostname = $HostInput.ToLower()
if ($Hostname -ne $HostInput) { Write-Host "Machine name lowercased to '$Hostname'." }
if ($Hostname -notmatch '^[a-z0-9][a-z0-9-]*$') {
    throw "Machine name '$HostInput' is not a valid hostname (letters, digits and - only)."
}
$WifiSsid = Ask "Wi-Fi name (blank = Ethernet only)" ""
$WifiPass = ""
if ($WifiSsid) { $WifiPass = AskSecret "Wi-Fi password"; CheckChars "Wi-Fi password" $WifiPass }
$TsKey    = Ask "Tailscale auth key (blank = join later from the desktop)" ""

# --- get the stock Kali ISO -----------------------------------------
$idx = (Invoke-WebRequest -UseBasicParsing 'https://cdimage.kali.org/current/').Content
$isoName = [regex]::Match($idx, 'kali-linux-[\d.]+-installer-amd64\.iso').Value
if (-not $isoName) { throw "Could not find the Kali installer ISO in the cdimage current/ listing." }
$isoPath = Join-Path $env:TEMP $isoName
if (Test-Path $isoPath) {
    Write-Host "ISO already downloaded: $isoPath"
} else {
    Write-Host "Downloading $isoName (about 5 GB)..."
    curl.exe -L -C - -o $isoPath "https://cdimage.kali.org/current/$isoName"
    if ($LASTEXITCODE -ne 0) { throw "ISO download failed." }
}

# --- unpack the ISO ONCE, into a folder beside it -------------------
# The stock Kali tree does not change between builds, so it is
# unpacked a single time and kept on this PC. Trinity's files
# are laid into the tree (next section) and the tree is what
# goes to the card - so a rebuild after a small fix only moves
# the files that changed. (Clint's design, 2026-12-26.)
$Tree = Join-Path $env:TEMP 'kali-unpacked'
$isoItem = Get-Item $isoPath
$stampText = "$isoName|$($isoItem.Length)|$($isoItem.LastWriteTimeUtc.Ticks)"
$stampPath = Join-Path $Tree 'trinity-tree-stamp.txt'
$treeOk = $false
if ((Test-Path $stampPath) -and (Test-Path (Join-Path $Tree 'install.amd\vmlinuz'))) {
    $treeOk = ((Get-Content $stampPath -Raw).Trim() -eq $stampText)
}
if ($treeOk) {
    Write-Host "Kali tree already unpacked: $Tree"
} else {
    Write-Host "Unpacking the ISO beside it (one time only)..."
    if (Test-Path $Tree) { Remove-Item $Tree -Recurse -Force }
    New-Item $Tree -ItemType Directory -Force | Out-Null
    $img = Mount-DiskImage -ImagePath $isoPath -PassThru
    try {
        $src = "$(($img | Get-Volume).DriveLetter):\"
        # /COPY:DT = data + timestamps, NOT attributes: files off
        # an ISO arrive read-only, and the tree must stay writable
        # so Trinity's files can be laid into it below.
        robocopy $src $Tree /E /COPY:DT /NFL /NDL /NJH /NJS | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "Unpacking the ISO failed (robocopy $LASTEXITCODE)." }
    } finally {
        Dismount-DiskImage -ImagePath $isoPath | Out-Null
    }
    [IO.File]::WriteAllText($stampPath, $stampText)
}

# --- Trinity overlay (laid into the unpacked tree) --------------------
Write-Host "Laying down the Trinity files..."
Copy-Item (Join-Path $Root 'boot\grub\grub.cfg') (Join-Path $Tree 'boot\grub\grub.cfg') -Force
Copy-Item (Join-Path $Root 'boot\isolinux\isolinux.cfg') (Join-Path $Tree 'isolinux\isolinux.cfg') -Force
$b64 = (Get-Content (Join-Path $Root 'branding\splash.png.b64') -Raw).Trim()
Write-Generated (Join-Path $Tree 'isolinux\splash.png') ([Convert]::FromBase64String($b64))

$utf8 = New-Object Text.UTF8Encoding $false
$preseed = Get-Content (Join-Path $Root 'preseed\preseed.cfg') -Raw
$preseed = $preseed.Replace('__USER__', $User).Replace('__FULLNAME__', $FullName)
$preseed = $preseed.Replace('__PASSWORD__', $Password).Replace('__HOSTNAME__', $Hostname)
$preseed = $preseed.Replace('__TIMEZONE__', $Timezone)
if ($WifiSsid) {
    $preseed = $preseed.Replace('__WIFI_SSID__', $WifiSsid).Replace('__WIFI_PASSWORD__', $WifiPass)
} else {
    # No Wi-Fi given: the wireless keys must NOT go in empty -
    # netcfg treats an empty passphrase as a real (invalid) one
    # and stops the unattended install on an error dialog.
    # Drop the keys entirely and tell netcfg to skip network
    # configuration; the install is fully offline anyway and
    # the desktop joins Wi-Fi after. (First live run, 2026-12-26.)
    $lines = $preseed -split "`r?`n" | Where-Object { $_ -notmatch 'netcfg/wireless' }
    $preseed = ($lines -join "`n") + "`nd-i netcfg/enable boolean false`n"
}
Write-Generated (Join-Path $Tree 'preseed.cfg') ($utf8.GetBytes($preseed))

$triDir = Join-Path $Tree 'trinity'
$payDir = Join-Path $triDir 'payload'
New-Item $triDir -ItemType Directory -Force | Out-Null
New-Item $payDir -ItemType Directory -Force | Out-Null
# The payload is rebuilt from scratch each run, so a file Clint
# removed from beside MAKE-USB.bat does not linger in the tree.
Remove-Item (Join-Path $payDir '*') -Recurse -Force -ErrorAction SilentlyContinue
Copy-Item (Join-Path $Root 'seed\trinity-seed.sh') (Join-Path $triDir 'seed.sh') -Force
Copy-Item (Join-Path $Root 'seed\trinity-seed.service') (Join-Path $triDir 'trinity-seed.service') -Force
Copy-Item (Join-Path $Root 'payload\README.txt') (Join-Path $payDir 'README.txt') -Force
if ($KitDir -and (Test-Path (Join-Path $KitDir 'payload'))) {
    Copy-Item (Join-Path $KitDir 'payload\*') $payDir -Recurse -Force
    Write-Host "Payload from beside MAKE-USB.bat copied in."
}
$conf = @"
TRINITY_USER="$User"
TRINITY_FULLNAME="$FullName"
TRINITY_PASSWORD="$Password"
TRINITY_HOSTNAME="$Hostname"
TRINITY_WIFI_SSID="$WifiSsid"
TRINITY_WIFI_PASSWORD="$WifiPass"
TRINITY_TAILSCALE_KEY="$TsKey"
TRINITY_TIMEZONE="$Timezone"
"@
Write-Generated (Join-Path $triDir 'trinity.conf') ($utf8.GetBytes($conf))

# --- pick the card + put the tree on it -------------------------------
$usb = Get-Disk | Where-Object { $_.BusType -eq 'USB' }
if (-not $usb) { throw "No USB disk found. Plug the stick in and run again." }
Write-Host ""
Write-Host "USB disks found:"
$usb | ForEach-Object { Write-Host ("  Disk {0}  {1}  {2} GB" -f $_.Number, $_.FriendlyName, [math]::Round($_.Size / 1GB, 1)) }
$num = Read-Host "Type the disk NUMBER to build on"
$disk = $usb | Where-Object { $_.Number -eq [int]$num }
if (-not $disk) { throw "That number is not one of the USB disks listed." }

# A card that already carries a Trinity stick gets a REFRESH:
# the tree is mirrored onto it and only changed files move -
# no format, no full copy. Anything else gets the full build.
$drive = $null
Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue |
    Where-Object { $_.DriveLetter } | ForEach-Object {
        $dl = "$($_.DriveLetter):\"
        if ((Test-Path (Join-Path $dl '.disk\info')) -and (Test-Path (Join-Path $dl 'trinity\trinity.conf'))) { $drive = $dl }
    }
if ($drive) {
    $sure = Read-Host ("Disk {0} ({1}) already carries a Trinity stick. Type YES to refresh it (only changed files are copied)" -f $disk.Number, $disk.FriendlyName)
    if ($sure -ne 'YES') { throw "Aborted - nothing was touched." }
    # Files from the old ISO-copy builds sit on the card
    # read-only; clear that so the mirror can overwrite them.
    try { & attrib -R (Join-Path $drive '*') /S /D 2>$null | Out-Null } catch {}
    Write-Host "Refreshing the stick - copying only what changed..."
    robocopy $Tree $drive /MIR /FFT /XD 'System Volume Information' '$RECYCLE.BIN' /NFL /NDL /NJH /NJS | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Refreshing the stick failed (robocopy $LASTEXITCODE)." }
} else {
    $sure = Read-Host ("About to WIPE Disk {0} ({1}). Type YES to continue" -f $disk.Number, $disk.FriendlyName)
    if ($sure -ne 'YES') { throw "Aborted - nothing was touched." }
    Write-Host "Formatting Disk $($disk.Number)..."
    try { Clear-Disk -Number $disk.Number -RemoveData -Confirm:$false }
    catch { Write-Host "Clear-Disk note: $($_.Exception.Message)" }
    # Clear-Disk empties the disk but leaves it initialized, so only
    # initialize when the disk is actually RAW. (First live run found
    # this the hard way on a card Clint had just formatted by hand.)
    if ((Get-Disk -Number $disk.Number).PartitionStyle -eq 'RAW') {
        Initialize-Disk -Number $disk.Number -PartitionStyle MBR
    }
    $part = New-Partition -DiskNumber $disk.Number -UseMaximumSize -IsActive -AssignDriveLetter
    Format-Volume -Partition $part -FileSystem FAT32 -NewFileSystemLabel 'TRINITY' -Confirm:$false | Out-Null
    $drive = "$($part.DriveLetter):\"
    Write-Host "Copying the Trinity tree to the stick (several minutes)..."
    robocopy $Tree $drive /E /FFT /XD 'System Volume Information' '$RECYCLE.BIN' /NFL /NDL /NJH /NJS | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copying the tree to the stick failed (robocopy $LASTEXITCODE)." }
}

# --- verify the stick ---------------------------------------------------
$missing = @()
foreach ($f in @('preseed.cfg', 'trinity\seed.sh', 'trinity\trinity-seed.service',
                 'trinity\trinity.conf', 'boot\grub\grub.cfg', 'isolinux\isolinux.cfg',
                 'isolinux\splash.png', 'install.amd\vmlinuz')) {
    if (-not (Test-Path (Join-Path $drive $f))) { $missing += $f }
}
if ($missing) { throw ("Stick is missing files: " + ($missing -join ', ')) }

Write-Host ""
Write-Host "  DONE. Your Trinity stick is built and verified." -ForegroundColor Green
Write-Host "  Boot the laptop from it (UEFI). Do nothing else - the"
Write-Host "  install runs itself, then the machine builds Trinity"
Write-Host "  on its own. Watch TRINITY-STATUS.txt on its Desktop."
Write-Host "  Note: this stick boots UEFI systems (yours is UEFI)."
