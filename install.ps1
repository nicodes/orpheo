# Install a published Orpheo release into a folder you own, on Windows.
#
#   powershell -ExecutionPolicy Bypass -c "irm https://nicodes.github.io/orpheo/install.ps1 | iex"
#   & ([scriptblock]::Create((irm https://nicodes.github.io/orpheo/install.ps1))) -Version v0.1.0
#   & ([scriptblock]::Create((irm https://nicodes.github.io/orpheo/install.ps1))) -Uninstall
#
# It downloads the Windows archive and the release's checksums.txt over HTTPS, checks the archive's SHA-256, and
# replaces orpheo.exe in one rename, so a failed or interrupted install leaves the old one in place. It needs no
# administrator rights and does not change PATH. Running it again upgrades to the latest release.
param(
    [string]$Version = 'latest',
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\orpheo'),
    [string]$From = '',
    [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
$ProgressPreference = 'SilentlyContinue'

$Repo = 'https://github.com/nicodes/orpheo'
$Asset = 'orpheo_Windows_x86_64.zip'
function Fail([string]$Message) { throw "orpheo: $Message" }

if (-not [System.IO.Path]::IsPathRooted($InstallDir)) { Fail 'The install directory must be an absolute path.' }
$Target = Join-Path $InstallDir 'orpheo.exe'

if ($Uninstall) {
    if (Test-Path -LiteralPath $Target -PathType Leaf) {
        Remove-Item -LiteralPath $Target -Force
        Write-Host "Removed $Target"
        if (-not (Get-ChildItem -LiteralPath $InstallDir -Force)) { Remove-Item -LiteralPath $InstallDir -Force }
    } else {
        Write-Host "Orpheo is not installed in $InstallDir"
    }
    Write-Host "Your configuration ($env:APPDATA\orpheo) and browser profiles left by a stopped Orpheo"
    Write-Host "($env:LOCALAPPDATA\orpheo) were kept; delete them if you like."
    return
}

$Arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
if ($Arch -ne 'AMD64' -and $Arch -ne 'ARM64') { Fail "Orpheo for Windows is built for x86-64 (this is $Arch)." }
# Windows on Arm runs the x86-64 build through its emulation.

$Work = Join-Path ([System.IO.Path]::GetTempPath()) ('orpheo-install-' + [System.Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $Work | Out-Null
$Stage = $null
try {
    if ($From) {
        foreach ($name in @('checksums.txt', $Asset)) {
            if (-not (Test-Path -LiteralPath (Join-Path $From $name) -PathType Leaf)) { Fail "$From must hold checksums.txt and $Asset." }
            Copy-Item -LiteralPath (Join-Path $From $name) -Destination $Work
        }
        Write-Host "Installing orpheo from $From (Windows x86_64)..."
    } else {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        if ($Version -eq 'latest') {
            $request = [System.Net.HttpWebRequest]::Create("$Repo/releases/latest")
            $request.AllowAutoRedirect = $true
            $response = $request.GetResponse()
            $latest = $response.ResponseUri.AbsoluteUri
            $response.Close()
            if (-not $latest.StartsWith("$Repo/releases/tag/")) { Fail 'No published release was found.' }
            $Version = $latest.Substring($latest.LastIndexOf('/') + 1)
        }
        if (-not $Version.StartsWith('v')) { $Version = "v$Version" }
        if ($Version -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+$') { Fail 'Use a release version such as v0.1.0.' }
        $Base = "$Repo/releases/download/$Version"
        Write-Host "Installing orpheo $Version (Windows x86_64)..."
        foreach ($name in @('checksums.txt', $Asset)) {
            $uri = [Uri]"$Base/$name"
            if ($uri.Scheme -ne 'https') { Fail 'Downloads must use HTTPS.' }
            (New-Object System.Net.WebClient).DownloadFile($uri, (Join-Path $Work $name))
        }
    }

    $lines = @(Get-Content -LiteralPath (Join-Path $Work 'checksums.txt') | Where-Object {
        $parts = $_ -split '\s+'; $parts.Count -ge 2 -and ($parts[1] -eq $Asset -or $parts[1] -eq "*$Asset")
    })
    if ($lines.Count -ne 1) { Fail 'The archive needs exactly one valid release checksum.' }
    $expected = ($lines[0] -split '\s+')[0].ToLowerInvariant()
    if ($expected -notmatch '^[0-9a-f]{64}$') { Fail 'The archive needs exactly one valid release checksum.' }
    # .NET rather than Get-FileHash, which Windows PowerShell cannot load when started from PowerShell 7.
    $stream = [System.IO.File]::OpenRead((Join-Path $Work $Asset))
    try {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $actual = -join ($sha.ComputeHash($stream) | ForEach-Object { $_.ToString('x2') })
    } finally {
        $stream.Dispose()
    }
    if ($actual -ne $expected) { Fail 'Checksum verification failed; the installed executable was not changed.' }

    # Take only orpheo.exe out of the archive, and only when it is there exactly once.
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead((Join-Path $Work $Asset))
    try {
        $entries = @($zip.Entries | Where-Object { $_.FullName -eq 'orpheo.exe' })
        if ($entries.Count -ne 1) { Fail 'The archive must contain one orpheo.exe.' }
        New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
        if (Test-Path -LiteralPath $Target -PathType Container) { Fail 'The install destination is a directory.' }
        $Stage = Join-Path $InstallDir ('.orpheo-install-' + [System.Guid]::NewGuid().ToString('N') + '.exe')
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0], $Stage)
    } finally {
        $zip.Dispose()
    }
    $reported = & $Stage --version
    if ($LASTEXITCODE -ne 0) { Fail 'The downloaded executable does not run on this system; nothing was changed.' }
    Move-Item -LiteralPath $Stage -Destination $Target -Force
    $Stage = $null
    Write-Host "Installed $reported at $Target"
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not (($env:Path + ';' + $userPath) -split ';' | Where-Object { $_.TrimEnd('\') -eq $InstallDir.TrimEnd('\') })) {
        Write-Host "Add $InstallDir to your PATH to run orpheo by name, for example:"
        Write-Host "  [Environment]::SetEnvironmentVariable('Path', [Environment]::GetEnvironmentVariable('Path', 'User') + ';$InstallDir', 'User')"
    }
    Write-Host 'Orpheo plays through Strudel in a Chromium-family browser (Edge, Chrome, Chromium or Brave). Without one it'
    Write-Host 'starts on its silent built-in engine and says how to name a browser.'
} finally {
    if ($Stage -and (Test-Path -LiteralPath $Stage)) { Remove-Item -LiteralPath $Stage -Force }
    Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
}
