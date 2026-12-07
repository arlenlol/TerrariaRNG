@echo off
setlocal
chcp 65001 >nul
title Terraria RNG - Auto Updater (GitHub -^> tModLoader)
set "BAT_PATH=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw = Get-Content -LiteralPath $env:BAT_PATH -Raw -Encoding UTF8; $parts = [regex]::Split($raw, '(?m)^::___POWERSHELL_BELOW___\r?$'); if ($parts.Length -lt 2) { throw 'Updater script corrupted.' }; & ([ScriptBlock]::Create($parts[1]))"
set "EXIT_CODE=%ERRORLEVEL%"
echo.
pause
exit /b %EXIT_CODE%

::___POWERSHELL_BELOW___
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$repo   = 'arlenlol/TerrariaRNG'
$apiUrl = "https://api.github.com/repos/$repo/releases/latest"

Write-Host '============================================================' -ForegroundColor Cyan
Write-Host '  Terraria RNG - Auto Updater (GitHub Releases -> tModLoader)' -ForegroundColor White
Write-Host "  Repository: https://github.com/$repo" -ForegroundColor DarkCyan
Write-Host '============================================================' -ForegroundColor Cyan
Write-Host ''

# 1. Locate tModLoader Mods folder reliably (supports moved Documents / OneDrive)
$docs = [Environment]::GetFolderPath('MyDocuments')
if ([string]::IsNullOrWhiteSpace($docs)) {
    $docs = Join-Path $env:USERPROFILE 'Documents'
}
$modsDir = Join-Path $docs 'My Games\Terraria\tModLoader\Mods'

if (-not (Test-Path -LiteralPath $modsDir)) {
    Write-Host "[INFO] Creating tModLoader Mods folder: $modsDir" -ForegroundColor Yellow
    New-Item -ItemType Directory -Path $modsDir -Force | Out-Null
}
Write-Host "[INFO] Mods folder: $modsDir" -ForegroundColor Gray

# 2. Fetch latest GitHub Release metadata
Write-Host '[INFO] Checking latest release on GitHub...' -ForegroundColor Cyan
$headers = @{
    'User-Agent' = 'TerrariaRNG-AutoUpdater/3.0'
    'Accept'     = 'application/vnd.github+json'
}

try {
    $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -TimeoutSec 25
}
catch {
    Write-Host "[ERROR] Failed to contact GitHub API: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host '        Check your internet connection and try again.' -ForegroundColor Yellow
    exit 1
}

$tag     = [string]$release.tag_name
$relName = [string]$release.name
Write-Host "[OK] Latest release: $relName ($tag)" -ForegroundColor Green

$tmodAssets = @($release.assets | Where-Object { $_.name -like '*.tmod' })
if ($tmodAssets.Count -eq 0) {
    Write-Host '[ERROR] No .tmod files were found in the latest GitHub Release!' -ForegroundColor Red
    exit 1
}

# 3. Check if already on the latest tag and all .tmod files are present
$verFile      = Join-Path $modsDir 'TerrariaRNG_github_version.txt'
$installedVer = if (Test-Path -LiteralPath $verFile) { (Get-Content -LiteralPath $verFile -Raw).Trim() } else { '' }
$allPresent   = $true
foreach ($a in $tmodAssets) {
    if (-not (Test-Path -LiteralPath (Join-Path $modsDir $a.name))) {
        $allPresent = $false
    }
}

if ($installedVer -eq $tag -and $allPresent) {
    Write-Host "[INFO] Version $tag is already installed!" -ForegroundColor Yellow
    $ans = Read-Host 'Re-download and overwrite anyway? (Y/N)'
    if ($ans -notin @('Y', 'y', 'Yes', 'yes')) {
        Write-Host '[OK] Mod is already up to date. Nothing to do!' -ForegroundColor Green
        exit 0
    }
}

Write-Host ''

# 4. Download each .tmod atomically, verify TMOD magic header, and replace old file
foreach ($asset in $tmodAssets) {
    $fileName = [string]$asset.name
    $sizeMb   = [Math]::Round($asset.size / 1MB, 2)
    $destPath = Join-Path $modsDir $fileName
    $tmpPath  = "$destPath.downloading"

    Write-Host "[DOWNLOAD] $fileName ($sizeMb MB)..." -ForegroundColor Cyan
    try {
        if (Test-Path -LiteralPath $tmpPath) {
            Remove-Item -LiteralPath $tmpPath -Force
        }

        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add('User-Agent', 'TerrariaRNG-AutoUpdater/3.0')
        $wc.DownloadFile($asset.browser_download_url, $tmpPath)
        $wc.Dispose()

        # Verify valid TMOD magic bytes ("TMOD")
        $fs = [System.IO.File]::OpenRead($tmpPath)
        $magic = New-Object byte[] 4
        $read = $fs.Read($magic, 0, 4)
        $fs.Close()
        $magicStr = [System.Text.Encoding]::ASCII.GetString($magic, 0, $read)
        if ($magicStr -ne 'TMOD') {
            throw "Downloaded file '$fileName' is not a valid .tmod archive."
        }

        if (Test-Path -LiteralPath $destPath) {
            Remove-Item -LiteralPath $destPath -Force
        }
        Move-Item -LiteralPath $tmpPath -Destination $destPath -Force
        Write-Host "[OK] Installed: $fileName" -ForegroundColor Green
    }
    catch {
        if (Test-Path -LiteralPath $tmpPath) {
            Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        }
        Write-Host "[ERROR] Failed to update ${fileName}: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host '        Close tModLoader completely if it is running, then run this updater again.' -ForegroundColor Yellow
        exit 1
    }
}

# 5. Save installed version tag and ensure mods are enabled in enabled.json
Set-Content -LiteralPath $verFile -Value $tag -Encoding UTF8

$enabledPath = Join-Path $modsDir 'enabled.json'
if (Test-Path -LiteralPath $enabledPath) {
    try {
        $rawJson = Get-Content -LiteralPath $enabledPath -Raw -Encoding UTF8
        $enabled = New-Object System.Collections.ArrayList
        $parsed = ConvertFrom-Json $rawJson
        foreach ($item in @($parsed)) {
            if ($null -ne $item) { [void]$enabled.Add([string]$item) }
        }
        $changed = $false
        foreach ($asset in $tmodAssets) {
            $modId = [System.IO.Path]::GetFileNameWithoutExtension([string]$asset.name)
            if (-not $enabled.Contains($modId)) {
                [void]$enabled.Add($modId)
                $changed = $true
            }
        }
        if ($changed) {
            ConvertTo-Json -InputObject $enabled.ToArray() | Set-Content -LiteralPath $enabledPath -Encoding UTF8
            Write-Host '[OK] Enabled updated mods in tModLoader enabled.json.' -ForegroundColor Green
        }
    }
    catch {
        # Never disturb enabled.json if it has unexpected formatting
    }
}

Write-Host ''
Write-Host '============================================================' -ForegroundColor Green
Write-Host "  UPDATE COMPLETE! Terraria RNG $tag installed!" -ForegroundColor Green
Write-Host '  Launch or restart tModLoader to play.' -ForegroundColor Green
Write-Host '============================================================' -ForegroundColor Green
exit 0
