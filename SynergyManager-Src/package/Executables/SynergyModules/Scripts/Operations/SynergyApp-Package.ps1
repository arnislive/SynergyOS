# Synergy Optimizer installation: downloads the latest official Synergy Setup
# from optimizer.arnislive.com and runs it silently. The package does not carry
# an Optimizer binary, so the installer always follows the website's current
# download.
#
# The software phase runs as TrustedInstaller and dot-sources this file. The
# standalone launcher, Install-SynergyApp.ps1, does the same.

$script:SynergyOptimizerPage = 'https://optimizer.arnislive.com'
$script:SynergyOptimizerDirectUrls = @(
    'https://optimizer.arnislive.com/Synergy%20Setup.exe',
    'https://optimizer.arnislive.com/SynergySetup.exe'
)

function Test-SynergyOptimizerFile {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not [IO.File]::Exists($Path)) {
        return $false
    }
    $file = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $file -or $file.Length -lt 4096) {
        return $false
    }
    try {
        $stream = [IO.File]::OpenRead($Path)
        try {
            $header = New-Object byte[] 2
            $read = $stream.Read($header, 0, 2)
            return $read -eq 2 -and $header[0] -eq 0x4D -and $header[1] -eq 0x5A
        }
        finally {
            $stream.Dispose()
        }
    }
    catch {
        return $false
    }
}

function Save-SynergyOptimizerDownload {
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    try {
        if ([IO.File]::Exists($Destination)) {
            Remove-Item -LiteralPath $Destination -Force -ErrorAction SilentlyContinue
        }
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $Uri -OutFile $Destination -UseBasicParsing -ErrorAction Stop
        return (Test-SynergyOptimizerFile -Path $Destination)
    }
    catch {
        return $false
    }
}

function Get-SynergyOptimizerDownloadUrls {
    $urls = New-Object 'Collections.Generic.List[string]'
    foreach ($uri in $script:SynergyOptimizerDirectUrls) {
        $urls.Add($uri)
    }

    try {
        $ProgressPreference = 'SilentlyContinue'
        $page = Invoke-WebRequest -Uri $script:SynergyOptimizerPage -UseBasicParsing -ErrorAction Stop
        $base = [Uri]$script:SynergyOptimizerPage
        $links = New-Object 'Collections.Generic.List[object]'
        foreach ($link in @($page.Links)) {
            if ($null -ne $link -and -not [string]::IsNullOrWhiteSpace([string]$link.href)) {
                $links.Add([string]$link.href)
            }
        }
        $content = [string]$page.Content
        foreach ($match in [regex]::Matches(
                $content,
                'href\s*=\s*["''](?<href>[^"'']+\.exe(?:\?[^"'']*)?)["'']',
                [Text.RegularExpressions.RegexOptions]::IgnoreCase
            )) {
            $links.Add($match.Groups['href'].Value)
        }

        $candidates = @()
        foreach ($href in $links) {
            try {
                $absolute = [Uri]::new($base, $href)
            }
            catch {
                continue
            }
            if ($absolute.Scheme -ne 'https' -or
                -not $absolute.Host.Equals('optimizer.arnislive.com', [StringComparison]::OrdinalIgnoreCase) -or
                $absolute.AbsolutePath -notmatch '\.exe$') {
                continue
            }
            $name = [IO.Path]::GetFileName($absolute.LocalPath)
            if ($name -match '^(unins|uninstall|vc_redist)') {
                continue
            }
            $score = 10
            if ($name -match '^SynergySetup\.exe$') { $score = 100 }
            elseif ($name -match 'Synergy.*Setup|Setup.*Synergy') { $score = 80 }
            $candidates += [pscustomobject]@{ Uri = $absolute.AbsoluteUri; Score = $score }
        }
        foreach ($candidate in ($candidates | Sort-Object Score -Descending -Unique)) {
            $urls.Add([string]$candidate.Uri)
        }
    }
    catch {
        Write-SynergyLog -Level Warning -Message "Could not read $($script:SynergyOptimizerPage): $($_.Exception.Message)"
    }

    return @($urls | Select-Object -Unique)
}

function New-SynergyOptimizerShortcut {
    $desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
    if ([string]::IsNullOrWhiteSpace($desktop) -or -not [IO.Directory]::Exists($desktop)) {
        Write-SynergyLog -Level Warning -Message 'Could not find the common desktop folder for the Synergy Optimizer shortcut.'
        return
    }
    $shortcut = [IO.Path]::Combine($desktop, 'Install Synergy.url')
    $content = @(
        '[InternetShortcut]'
        'URL=https://optimizer.arnislive.com/'
        'IconFile=%SystemRoot%\System32\SHELL32.dll'
        'IconIndex=13'
    )
    try {
        [IO.File]::WriteAllLines($shortcut, $content, [Text.Encoding]::ASCII)
        Write-SynergyLog -Message "Created the offline Synergy Optimizer shortcut at '$shortcut'."
    }
    catch {
        Write-SynergyLog -Level Warning -Message "Could not create the Synergy Optimizer shortcut: $($_.Exception.Message)"
    }
}

function Get-SynergyOptimizerInstallerArguments {
    param([Parameter(Mandatory = $true)][string]$Path)

    $bytes = [IO.File]::ReadAllBytes($Path)
    $text = [Text.Encoding]::ASCII.GetString($bytes) + "`n" + [Text.Encoding]::Unicode.GetString($bytes)
    if ($text -match 'Inno Setup|InnoSetup') {
        return @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-')
    }
    if ($text -match 'Nullsoft Install System|NullsoftInst|\bNSIS\b') {
        return @('/S')
    }
    return @('/S')
}

function Install-SynergyAppPackage {
    [CmdletBinding()]
    param()

    $tempRoot = [IO.Path]::GetTempPath()
    if ([string]::IsNullOrWhiteSpace($tempRoot)) {
        $tempRoot = $env:TEMP
    }
    if ([string]::IsNullOrWhiteSpace($tempRoot)) {
        throw 'Windows did not provide a temporary folder.'
    }
    $destination = [IO.Path]::Combine($tempRoot, 'Synergy Setup.exe')
    $downloaded = $false
    try {
        Write-SynergyStep -Text 'Downloading the latest Synergy Optimizer...'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        foreach ($uri in Get-SynergyOptimizerDownloadUrls) {
            if (Save-SynergyOptimizerDownload -Uri $uri -Destination $destination) {
                Write-SynergyLog -Message "Downloaded the Synergy Optimizer from '$uri'."
                $downloaded = $true
                break
            }
            Write-SynergyLog -Level Warning -Message "Synergy Optimizer download failed from '$uri'."
        }

        if (-not $downloaded) {
            Write-SynergyLog -Level Warning -Message 'Synergy Optimizer could not be downloaded. Check the internet connection; the install can continue without it.'
            New-SynergyOptimizerShortcut
            return $false
        }

        $arguments = Get-SynergyOptimizerInstallerArguments -Path $destination
        $family = if ($arguments -contains '/VERYSILENT') { 'Inno Setup' } elseif ($arguments -contains '/S') { 'NSIS or compatible' } else { 'unknown' }
        Write-SynergyStep -Text "Installing Synergy Optimizer ($family)..."
        $process = Start-Process -FilePath $destination -ArgumentList $arguments -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
        if ($process.ExitCode -ne 0) {
            throw "Synergy Optimizer setup exited with code $($process.ExitCode)."
        }
        Write-SynergyLog -Message 'Synergy Optimizer installed successfully.'
        return $true
    }
    catch {
        Write-SynergyLog -Level Warning -Message "Synergy Optimizer installation failed: $($_.Exception.Message)"
        New-SynergyOptimizerShortcut
        return $false
    }
    finally {
        if ([IO.File]::Exists($destination)) {
            Remove-Item -LiteralPath $destination -Force -ErrorAction SilentlyContinue
        }
    }
}
