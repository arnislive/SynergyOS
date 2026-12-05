# Companion of set-profile-pictures.psd1: installs the pre-rendered Synergy account
# pictures at every size Windows uses, then clears the per-account picture cache so
# local accounts pick up the new default immediately.
$ErrorActionPreference = 'Stop'

$sourceRoot = Join-Path -Path ([Environment]::GetFolderPath('Windows')) -ChildPath 'SynergyModules\Other'
$destinationRoot = Join-Path -Path ([Environment]::GetFolderPath('CommonApplicationData')) -ChildPath 'Microsoft\User Account Pictures'
if (-not (Test-Path -LiteralPath $sourceRoot -PathType Container)) {
    throw "The Synergy account-picture source folder '$sourceRoot' is missing."
}
if (-not (Test-Path -LiteralPath $destinationRoot -PathType Container)) {
    $null = New-Item -Path $destinationRoot -ItemType Directory -Force
}

$pictures = @(
    'user.png'
    'user.bmp'
    'user-192.png'
    'user-48.png'
    'user-40.png'
    'user-32.png'
    'guest.png'
    'guest.bmp'
    'guest-192.png'
    'guest-48.png'
    'guest-40.png'
    'guest-32.png'
)
foreach ($picture in $pictures) {
    $source = Join-Path -Path $sourceRoot -ChildPath $picture
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw "The Synergy account picture '$source' is missing."
    }
    Copy-Item -LiteralPath $source -Destination (Join-Path -Path $destinationRoot -ChildPath $picture) -Force
}

# Windows uses the default tile for accounts that never picked a picture, but an
# existing cache can keep showing the previous artwork until it is cleared.
$explorerPolicy = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'
if (-not (Test-Path -LiteralPath $explorerPolicy)) {
    $null = New-Item -Path $explorerPolicy -Force
}
Set-ItemProperty -LiteralPath $explorerPolicy -Name 'UseDefaultTile' -Value 1 -Type DWord -Force

$accountPictureUsers = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AccountPicture\Users'
if (Test-Path -LiteralPath $accountPictureUsers) {
    foreach ($cachedUser in @(Get-ChildItem -LiteralPath $accountPictureUsers -Force -ErrorAction SilentlyContinue)) {
        Remove-Item -LiteralPath $cachedUser.PSPath -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Refresh the shell's icon and thumbnail cache. The command is best-effort: it is
# absent on some Server SKUs, and it never changes the pictures already copied.
$ie4uinit = Join-Path -Path ([Environment]::GetFolderPath('Windows')) -ChildPath 'System32\ie4uinit.exe'
if (Test-Path -LiteralPath $ie4uinit -PathType Leaf) {
    try {
        Start-Process -FilePath $ie4uinit -ArgumentList '-show' -Wait -WindowStyle Hidden -ErrorAction Stop
    }
    catch {
        Write-Warning "Could not refresh the icon cache: $($_.Exception.Message)"
    }
}
