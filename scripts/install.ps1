# VLSub Bazarr+ Installer for Windows
param(
    [switch]$Force
)

# Set colors and encoding
$Host.UI.RawUI.ForegroundColor = "White"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Write-Host "================================================" -ForegroundColor Cyan
Write-Host "VLSub Bazarr+ Installer" -ForegroundColor Cyan
Write-Host "================================================" -ForegroundColor Cyan
Write-Host ""

# Source URL: raw file on the fork's default branch.
# Works before any GitHub release is published. Override with $env:VLSUB_BAZARR_PLUS_URL.
$downloadUrl = if ($env:VLSUB_BAZARR_PLUS_URL) { $env:VLSUB_BAZARR_PLUS_URL } else {
    "https://raw.githubusercontent.com/LavX/vlsub-bazarr-plus/main/vlsubcom.lua"
}
$expectedSha256 = $env:VLSUB_BAZARR_PLUS_SHA256

# Require HTTPS for downloads
if ($downloadUrl -notmatch '^https://') {
    Write-Host "[ERROR] Download URL must use https:// (got: $downloadUrl)" -ForegroundColor Red
    if (-not $Force) {
        Read-Host "Press Enter to exit"
    }
    exit 1
}

# Check PowerShell version
if ($PSVersionTable.PSVersion.Major -lt 3) {
    Write-Host "[ERROR] PowerShell 3.0 or higher is required" -ForegroundColor Red
    Write-Host "Please update PowerShell and try again." -ForegroundColor Red
    Read-Host "Press Enter to exit"
    exit 1
}

# Check execution policy
$executionPolicy = Get-ExecutionPolicy
if ($executionPolicy -eq "Restricted") {
    Write-Host "[WARNING] PowerShell execution policy is restricted" -ForegroundColor Yellow
    Write-Host "Run this command as Administrator to allow scripts:" -ForegroundColor Yellow
    Write-Host "Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser" -ForegroundColor Cyan
    if (-not $Force) {
        Read-Host "Press Enter to exit"
        exit 1
    }
}

# Detect VLC installation
Write-Host "Checking for VLC installation..." -ForegroundColor Blue

$vlcPaths = @(
    "${env:ProgramFiles}\VideoLAN\VLC\vlc.exe",
    "${env:ProgramFiles(x86)}\VideoLAN\VLC\vlc.exe",
    "${env:LOCALAPPDATA}\Programs\VideoLAN\VLC\vlc.exe"
)

$vlcFound = $false
foreach ($path in $vlcPaths) {
    if (Test-Path $path) {
        Write-Host "[OK] VLC found at: $path" -ForegroundColor Green
        $vlcFound = $true
        break
    }
}

if (-not $vlcFound) {
    Write-Host "[WARNING] VLC not found in standard locations" -ForegroundColor Yellow
    Write-Host "Download VLC: https://www.videolan.org/vlc/download-windows.html" -ForegroundColor Cyan
    if (-not $Force) {
        $continue = Read-Host "Continue installation anyway? (y/N)"
        if ($continue -ne "y" -and $continue -ne "Y") {
            exit 1
        }
    }
}

# Set installation directory
$vlcExtDir = "$env:APPDATA\vlc\lua\extensions"
Write-Host "Extension directory: $vlcExtDir" -ForegroundColor Blue

# Create directory if it doesn't exist
if (-not (Test-Path $vlcExtDir)) {
    Write-Host "Creating extension directory..." -ForegroundColor Blue
    try {
        New-Item -ItemType Directory -Path $vlcExtDir -Force | Out-Null
        Write-Host "[OK] Directory created" -ForegroundColor Green
    } catch {
        Write-Host "[ERROR] Failed to create directory: $_" -ForegroundColor Red
        Read-Host "Press Enter to exit"
        exit 1
    }
} else {
    Write-Host "[OK] Directory exists" -ForegroundColor Green
}

# Download to a staging temp file first so failed or invalid downloads never overwrite an existing install
$destinationFile = "$vlcExtDir\vlsubcom.lua"
$tempFile = [System.IO.Path]::GetTempFileName()

Write-Host "Downloading VLSub Bazarr+..." -ForegroundColor Blue
Write-Host "From: $downloadUrl" -ForegroundColor Cyan

try {
    # Enforce TLS 1.2 (and TLS 1.3 where supported)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
    } catch {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    }

    $progressPreference = 'Continue'
    Invoke-WebRequest -Uri $downloadUrl -OutFile $tempFile -UseBasicParsing -MaximumRedirection 5 -TimeoutSec 60 -ErrorAction Stop

    # Basic payload sanity check before touching destination
    $rawContent = Get-Content -Path $tempFile -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($rawContent) -or ($rawContent -notmatch 'function descriptor\(\)')) {
        throw "Downloaded file does not appear to be a valid VLSub Lua extension."
    }

    # Optional SHA-256 verification when VLSUB_BAZARR_PLUS_SHA256 is provided
    if ($expectedSha256) {
        $actualSha256 = (Get-FileHash -Path $tempFile -Algorithm SHA256).Hash.ToLowerInvariant()
        $expectedLower = $expectedSha256.Trim().ToLowerInvariant()
        if ($actualSha256 -ne $expectedLower) {
            throw "SHA-256 checksum mismatch (expected $expectedLower, got $actualSha256)."
        }
        Write-Host "[OK] SHA-256 checksum verified" -ForegroundColor Green
    }

    # Backup existing installation only after download and verification succeed
    if (Test-Path $destinationFile) {
        Write-Host "Found existing VLSub installation..." -ForegroundColor Blue
        $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
        $backupFile = "$destinationFile.backup.$timestamp"
        try {
            Copy-Item $destinationFile $backupFile -ErrorAction Stop
            Write-Host "[OK] Backup created: vlsubcom.lua.backup.$timestamp" -ForegroundColor Green
        } catch {
            Write-Host "[WARNING] Could not create backup: $_" -ForegroundColor Yellow
        }
    }

    Move-Item -Path $tempFile -Destination $destinationFile -Force -ErrorAction Stop

    Write-Host "[OK] Download successful" -ForegroundColor Green
    Write-Host "[OK] Installation complete" -ForegroundColor Green
    Write-Host "Installed to: $destinationFile" -ForegroundColor Blue
} catch {
    Write-Host "[ERROR] Download failed: $_" -ForegroundColor Red
    Write-Host "Please check your internet connection and try again." -ForegroundColor Red
    Write-Host "Or download manually from: https://github.com/LavX/vlsub-bazarr-plus" -ForegroundColor Cyan
    if (-not $Force) {
        Read-Host "Press Enter to exit"
    }
    exit 1
} finally {
    if (Test-Path $tempFile) {
        Remove-Item -Path $tempFile -Force -ErrorAction SilentlyContinue
    }
}

# Verify installation
if (Test-Path $destinationFile) {
    $fileSize = (Get-Item $destinationFile).Length
    Write-Host "[OK] File installed successfully ($([math]::Round($fileSize/1KB, 1)) KB)" -ForegroundColor Green
}

# Show completion message
Write-Host ""
Write-Host "================================================" -ForegroundColor Green
Write-Host "INSTALLATION COMPLETE!" -ForegroundColor Green
Write-Host "================================================" -ForegroundColor Green
Write-Host ""
Write-Host "Extension installed to:" -ForegroundColor Blue
Write-Host "   $destinationFile" -ForegroundColor Yellow
Write-Host ""
Write-Host "NEXT STEPS:" -ForegroundColor Yellow
Write-Host "1. Restart VLC Media Player" -ForegroundColor White
Write-Host "2. Go to View -> VLSub Bazarr+" -ForegroundColor White
Write-Host "3. Open Config and set Bazarr+ Base URL + API Key" -ForegroundColor White
Write-Host "   (Base URL example: https://your-bazarr-host:6767)" -ForegroundColor Cyan
Write-Host ""
Write-Host "SUPPORT & DOCUMENTATION:" -ForegroundColor Yellow
Write-Host "* Issues: https://github.com/LavX/vlsub-bazarr-plus/issues" -ForegroundColor Cyan
Write-Host "* Repo:   https://github.com/LavX/vlsub-bazarr-plus" -ForegroundColor Cyan
Write-Host ""
Write-Host "To uninstall: Delete the file at the path shown above" -ForegroundColor Blue
Write-Host ""

if (-not $Force) {
    Read-Host "Press Enter to exit"
}
