# ============================================================
#  TRINITY LINUX - USB stick builder (called by MAKE-USB.bat)
#  Asks a few questions, downloads the stock Kali ISO, formats
#  the chosen USB stick, lays the ISO on it, then overlays the
#  Trinity boot files, the generated preseed + config, the seed,
#  and any payload sitting next to MAKE-USB.bat.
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

# --- pick the stick -------------------------------------------------
$usb = Get-Disk | Where-Object { $_.BusType -eq 'USB' }
if (-not $usb) { throw "No USB disk found. Plug the stick in and run again." }
Write-Host ""
Write-Host "USB disks found:"
$usb | ForEach-Object { Write-Host ("  Disk {0}  {1}  {2} GB" -f $_.Number, $_.FriendlyName, [math]::Round($_.Size / 1GB, 1)) }
$num = Read-Host "Type the disk NUMBER to wipe and build on"
$disk = $usb | Where-Object { $_.Number -eq [int]$num }
if (-not $disk) { throw "That number is not one of the USB disks listed." }
$sure = Read-Host ("About to WIPE Disk {0} ({1}). Type YES to continue" -f $disk.Number, $disk.FriendlyName)
if ($sure -ne 'YES') { throw "Aborted - nothing was touched." }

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

# --- format the stick + lay the ISO on it ----------------------------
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

Write-Host "Copying the Kali ISO files to the stick (several minutes)..."
$img = Mount-DiskImage -ImagePath $isoPath -PassThru
try {
    $src = "$(($img | Get-Volume).DriveLetter):\"
    robocopy $src $drive /E /NFL /NDL /NJH /NJS | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copying the ISO to the stick failed (robocopy $LASTEXITCODE)." }
} finally {
    Dismount-DiskImage -ImagePath $isoPath | Out-Null
}

# --- Trinity overlay ---------------------------------------------------
Write-Host "Laying down the Trinity files..."
Copy-Item (Join-Path $Root 'boot\grub\grub.cfg') (Join-Path $drive 'boot\grub\grub.cfg') -Force
Copy-Item (Join-Path $Root 'boot\isolinux\isolinux.cfg') (Join-Path $drive 'isolinux\isolinux.cfg') -Force
$b64 = (Get-Content (Join-Path $Root 'branding\splash.png.b64') -Raw).Trim()
Write-Generated (Join-Path $drive 'isolinux\splash.png') ([Convert]::FromBase64String($b64))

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
Write-Generated (Join-Path $drive 'preseed.cfg') ($utf8.GetBytes($preseed))

$triDir = Join-Path $drive 'trinity'
$payDir = Join-Path $triDir 'payload'
New-Item $triDir -ItemType Directory -Force | Out-Null
New-Item $payDir -ItemType Directory -Force | Out-Null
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
